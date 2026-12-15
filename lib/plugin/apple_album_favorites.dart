/// In-memory companion for the tested Apple Music Catalog plugin. It uses
/// the installed plugin's existing session without changing its files.
const appleFavoriteEntry = 'scott-album-favorites-entry.mjs';
const appleFavoriteModule = 'scott-album-favorites.mjs';
const appleFavoriteStatusOp = 'customAlbumFavorite';
const appleFavoriteListOp = 'customFavoriteAlbums';
const appleFavoriteSetOp = 'customSetAlbumFavorite';

const appleFavoritesEntrySource = r'''
export * from "./index.mjs";
export { customAlbumFavorite, customFavoriteAlbums, customSetAlbumFavorite } from "./scott-album-favorites.mjs";
''';

const appleFavoritesSource = r'''
import { error, personalClient } from "./account.mjs";
import { parseCatalogId } from "./catalog.mjs";
import { findLibraryId } from "./library.mjs";

const ownPattern = /^l\.[\w.-]+$/;
const catalogPattern = /^\d+$/;
const libraryPath = "/v1/me/library/albums";
const favoritesPath = "/v1/me/favorites";

function favoriteFlag(item) {
  return typeof item?.attributes?.inFavorites === "boolean"
    ? item.attributes.inFavorites : null;
}

async function resolve(client, id) {
  if (typeof id !== "string") throw error("unavailable", "Album unavailable.");
  const catalog = parseCatalogId(id, "albums");
  const own = ownPattern.test(id) ? id :
    catalog ? await findLibraryId(client, "albums", catalog) : null;
  if (!own) {
    if (!catalog) throw error("unavailable", "Album unavailable.");
    return { catalogId: catalog.id, favorite: false };
  }
  const data = await client.get(libraryPath + "/" + encodeURIComponent(own) + "?include=catalog&extend=inFavorites");
  const item = data?.data?.find((entry) => entry.id === own);
  if (!item) throw error("unavailable", "Album unavailable.");
  const fromRelation = item.relationships?.catalog?.data?.[0]?.id;
  return {
    catalogId: catalog?.id ?? fromRelation ?? item.attributes?.playParams?.catalogId,
    favorite: favoriteFlag(item),
  };
}

export async function customAlbumFavorite({ id }) {
  const result = await resolve(personalClient(), id);
  return result.favorite;
}

export async function customFavoriteAlbums({ ids = [] } = {}) {
  const client = personalClient();
  const unique = [...new Set(ids.filter((id) => typeof id === "string" && ownPattern.test(id)))];
  if (!unique.length) return [];
  const batches = [];
  // Apple documents up to 100 ids per request. Small parallel batches avoid
  // serial pagination and keep the request URL within practical limits.
  for (let i = 0; i < unique.length; i += 80) batches.push(unique.slice(i, i + 80));
  const albums = [];
  for (let i = 0; i < batches.length; i += 5) {
    const pages = await Promise.all(batches.slice(i, i + 5).map((batch) =>
      client.get(libraryPath + "?extend=inFavorites&ids=" + encodeURIComponent(batch.join(",")), {
        signal: AbortSignal.timeout(6500),
      }),
    ));
    for (const page of pages) albums.push(...(page?.data ?? []));
  }
  if (!albums.some((album) => favoriteFlag(album) !== null)) {
    throw error("unsupported", "Apple Music did not provide album favorite status.");
  }
  const requested = new Set(unique);
  return albums.filter((album) => requested.has(album.id) && favoriteFlag(album) === true)
    .map((album) => album.id);
}

export async function customSetAlbumFavorite({ id, on }) {
  const client = personalClient();
  if (typeof on !== "boolean") throw error("unavailable", "Invalid favorite state.");
  const current = await resolve(client, id);
  if (current.favorite === on) return on;
  if (!catalogPattern.test(current.catalogId ?? "")) {
    throw error("unsupported", "Apple Music did not identify this album for favorites.");
  }
  if (!on && current.favorite !== true) {
    throw error("unsupported", "Apple Music did not confirm that this album is a favorite.");
  }
  const query = new URLSearchParams({ "ids[albums]": current.catalogId });
  if (on) {
    await client.post(favoritesPath + "?" + query);
  } else {
    // Stars and legacy ratings are different. Never delete a library item or
    // a legacy rating to emulate removing a star.
    await client.delete(favoritesPath + "?" + query);
  }
  for (const delay of [0, 450, 1000]) {
    if (delay) await new Promise((done) => setTimeout(done, delay));
    const confirmed = await resolve(client, id);
    if (confirmed.favorite === on) return on;
  }
  throw error("failed", "Apple Music did not confirm the requested favorite state.");
}
''';

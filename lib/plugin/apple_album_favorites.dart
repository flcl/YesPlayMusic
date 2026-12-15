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
import { allPages } from "./pagination.mjs";

const ownPattern = /^l\.[\w.-]+$/;
const catalogPattern = /^\d+$/;
const libraryPath = "/v1/me/library/albums";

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
  const data = await client.get(libraryPath + "/" + encodeURIComponent(own) + "?include=catalog");
  const item = data?.data?.find((entry) => entry.id === own);
  if (!item) throw error("unavailable", "Album unavailable.");
  const fromRelation = item.relationships?.catalog?.data?.[0]?.id;
  return {
    catalogId: catalog?.id ?? fromRelation,
    favorite: favoriteFlag(item),
  };
}

export async function customAlbumFavorite({ id }) {
  const result = await resolve(personalClient(), id);
  return result.favorite;
}

export async function customFavoriteAlbums() {
  const client = personalClient();
  const items = await allPages(client.get, libraryPath + "?limit=100");
  const albums = items.filter((item) => item?.type === "library-albums");
  if (albums.length && !albums.some((album) => favoriteFlag(album) !== null)) {
    throw error("unsupported", "Apple Music did not provide album favorite status.");
  }
  return albums.filter((album) => favoriteFlag(album) === true).map((album) => album.id);
}

export async function customSetAlbumFavorite({ id, on }) {
  const client = personalClient();
  if (typeof on !== "boolean") throw error("unavailable", "Invalid favorite state.");
  const current = await resolve(client, id);
  if (current.favorite === on) return on;
  if (current.favorite === null || !catalogPattern.test(current.catalogId ?? "")) {
    throw error("unsupported", "Apple Music did not identify this album for favorites.");
  }
  if (on) {
    const query = new URLSearchParams({ "ids[albums]": current.catalogId });
    await client.post("/v1/me/favorites?" + query);
  } else {
    // Try the documented personal album rating removal, never library deletion.
    // Only acknowledge it if the real Favorites attribute changes.
    await client.delete("/v1/me/ratings/albums/" + current.catalogId);
  }
  for (const delay of [0, 350, 900]) {
    if (delay) await new Promise((done) => setTimeout(done, delay));
    const confirmed = await resolve(client, id);
    if (confirmed.favorite === on) return on;
  }
  throw error("failed", "Apple Music did not confirm the requested favorite state.");
}
''';

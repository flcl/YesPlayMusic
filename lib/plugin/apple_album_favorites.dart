/// In-memory companion for the tested Apple Music Catalog plugin. It uses
/// the installed plugin's existing session without changing its files.
const appleFavoriteEntry = 'scott-album-favorites-entry.mjs';
const appleFavoriteModule = 'scott-album-favorites.mjs';
const appleFavoriteStatusOp = 'customAlbumFavorite';
const appleFavoriteListOp = 'customFavoriteAlbums';
const appleFavoriteSetOp = 'customSetAlbumFavorite';
const appleEditorialReleaseOp = 'customAppleEditorialReleasePage';

const appleFavoritesEntrySource = r'''
export * from "./index.mjs";
export { customAlbumFavorite, customFavoriteAlbums, customSetAlbumFavorite, customAppleEditorialReleasePage } from "./scott-album-favorites.mjs";
''';

const appleFavoritesSource = r'''
import { error, personalClient } from "./account.mjs";
import { requestApple, publicCatalog } from "./apple-api.mjs";
import { parseCatalogId } from "./catalog.mjs";
import { findLibraryId } from "./library.mjs";

const ownPattern = /^l\.[\w.-]+$/;
const catalogPattern = /^\d+$/;
const libraryPath = "/v1/me/library/albums";
const favoritesPath = "/v1/me/favorites";
const catalogIdentity = new Map();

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
  const client = personalClient();
  const result = await resolve(client, id);
  if (catalogPattern.test(result.catalogId ?? "")) {
    // Cache only identity, never the favorite state. The next status read
    // still reaches Apple, but writes don't need a preflight GET.
    if (catalogIdentity.size >= 512) catalogIdentity.clear();
    catalogIdentity.set(client.id + ":" + id, result.catalogId);
  }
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
  const catalog = parseCatalogId(id, "albums");
  const catalogId = catalog?.id ?? catalogIdentity.get(client.id + ":" + id) ??
    (await resolve(client, id)).catalogId;
  if (!catalogPattern.test(catalogId ?? "")) {
    throw error("unsupported", "Apple Music did not identify this album for favorites.");
  }
  const query = new URLSearchParams({ "ids[albums]": catalogId });
  if (on) {
    await client.post(favoritesPath + "?" + query);
  } else {
    // Stars and legacy ratings are different. Never delete a library item or
    // a legacy rating to emulate removing a star.
    await client.delete(favoritesPath + "?" + query);
  }
  // Accepted is not confirmed. The app reconciles the actual state later.
  return on;
}

export async function customAppleEditorialReleasePage({ room, offset = 0, jazz = false } = {}) {
  if (!/^\d{1,15}$/.test(room ?? "") || !Number.isInteger(offset) ||
      offset < 0 || offset > 9999 || typeof jazz !== "boolean") {
    throw new Error("Invalid editorial page.");
  }
  // Public catalog only. No Apple Music session or media-user-token is sent.
  const signal = AbortSignal.timeout(15000);
  const root = await requestApple(
    "https://amp-api.music.apple.com/v1/editorial/cn/rooms/" + room +
      "/contents?l=zh-Hans-CN&offset=" + offset, { signal }
  );
  if (!jazz) return root;

  // The mainland Jazz editor curates new songs. Follow their catalog album
  // links, then request the actual CN album cards rather than showing song titles.
  const ids = [...new Set((root?.data ?? []).flatMap(item => {
    if (item.type !== "songs") return [];
    const href = item.attributes?.url ?? "";
    const a = href.match(/^https:\/\/music\.apple\.com\/cn\/album\/(?:[^/?]+\/)?(\d+)(?:\?|$)/);
    return a ? [a[1]] : [];
  }))];
  const requests = [];
  for (let i = 0; i < ids.length; i += 25) {
    requests.push(publicCatalog("/v1/catalog/cn/albums?l=zh-Hans-CN&ids=" +
      ids.slice(i, i + 25).join(","), { signal }));
  }
  const result = await Promise.all(requests);
  const byId = new Map(result.flatMap(page => (page?.data ?? []).map(a => [a.id, a])));
  return { data: ids.map(id => byId.get(id)).filter(Boolean), next: root?.next };
}
''';

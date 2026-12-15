import assert from "node:assert/strict";
import { mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { pathToFileURL } from "node:url";
import test from "node:test";

const code = await readFile(new URL("../lib/plugin/apple_album_favorites.dart", import.meta.url), "utf8");
const source = code.match(/const appleFavoritesSource = r'''([\s\S]*?)''';/)?.[1];
const entry = code.match(/const appleFavoritesEntrySource = r'''([\s\S]*?)''';/)?.[1];
assert.ok(source && entry);

async function fixture(t, { acknowledge = true, expose = true, requireFavoriteScope = false, revokeAllowed = true } = {}) {
  const dir = await mkdtemp(join(tmpdir(), "ypm-star-"));
  t.after(() => rm(dir, { recursive: true, force: true }));
  await Promise.all(Object.entries({
    "scott-album-favorites.mjs": source,
    "scott-album-favorites-entry.mjs": entry,
    "index.mjs": "export const other = () => 'original plugin export';",
    "catalog.mjs": "export const parseCatalogId = (id) => id === 'cn:12' ? {id:'12',storefront:'cn'} : null;",
    "library.mjs": "export const findLibraryId = async () => 'l.alpha';",
    "pagination.mjs": "export const allPages = async (get, url) => (await get(url)).data;",
    "account.mjs": "export const personalClient = () => globalThis.client;\nexport const error = (code, message) => Object.assign(Error(message), { code });",
  }).map(([name, body]) => writeFile(join(dir, name), body)));
  let marked = false;
  const writes = [];
  const reads = [];
  const album = () => ({
    type: "library-albums", id: "l.alpha",
    attributes: expose ? { inFavorites: marked } : {},
    relationships: { catalog: { data: [{ id: "12" }] } },
  });
  globalThis.client = {
    get: async (path) => {
      const url = new URL(path, "https://api.music.apple.com");
      reads.push(url);
      if (url.searchParams.get("extend") !== "inFavorites") {
        return { data: [{ ...album(), attributes: {} }] };
      }
      return { data: [album()] };
    },
    post: async (path) => {
      writes.push(["POST", path]);
      if (requireFavoriteScope) throw Error("Unauthorized");
      if (acknowledge) marked = true;
    },
    delete: async (path) => {
      writes.push(["DELETE", path]);
      if (!revokeAllowed) throw Error("Favorites removal denied");
      if (acknowledge) marked = false;
    },
  };
  return {
    ops: await import(pathToFileURL(join(dir, "scott-album-favorites-entry.mjs")).href),
    writes, reads,
  };
}

test("keeps existing exports and filters by Apple's favorite flag", async (t) => {
  const { ops, writes, reads } = await fixture(t);
  assert.equal(ops.other(), "original plugin export");
  assert.deepEqual(await ops.customFavoriteAlbums({ ids: ["l.alpha"] }), []);
  assert.equal(await ops.customAlbumFavorite({ id: "l.alpha" }), false);
  assert.equal(await ops.customSetAlbumFavorite({ id: "l.alpha", on: true }), true);
  assert.deepEqual(await ops.customFavoriteAlbums({ ids: ["l.alpha"] }), ["l.alpha"]);
  assert.equal(await ops.customSetAlbumFavorite({ id: "cn:12", on: false }), false);
  assert.deepEqual(await ops.customFavoriteAlbums({ ids: ["l.alpha"] }), []);
  assert.ok(reads.every((url) => url.searchParams.get("extend") === "inFavorites"));
  assert.ok(reads.some((url) => url.searchParams.get("ids") === "l.alpha"));
  assert.deepEqual(writes, [
    ["POST", "/v1/me/favorites?ids%5Balbums%5D=12"],
    ["DELETE", "/v1/me/favorites?ids%5Balbums%5D=12"],
  ]);
});

test("returns the write receipt without treating a delayed read as a failure", async (t) => {
  const { ops, reads, writes } = await fixture(t, { acknowledge: false });
  assert.equal(await ops.customAlbumFavorite({ id: "l.alpha" }), false);
  const readCount = reads.length;
  assert.equal(await ops.customSetAlbumFavorite({ id: "l.alpha", on: true }), true);
  assert.equal(writes.length, 1);
  assert.equal(reads.length, readCount, "cached catalog identity avoids GET and inline read-back");
  assert.equal(await ops.customAlbumFavorite({ id: "l.alpha" }), false);
});

test("missing status does not block a catalog-identified add", async (t) => {
  const { ops, writes } = await fixture(t, { expose: false });
  assert.equal(await ops.customAlbumFavorite({ id: "l.alpha" }), null);
  await assert.rejects(ops.customFavoriteAlbums({ ids: ["l.alpha"] }), /did not provide/);
  assert.equal(await ops.customSetAlbumFavorite({ id: "l.alpha", on: true }), true);
  assert.equal(await ops.customAlbumFavorite({ id: "l.alpha" }), null);
  assert.deepEqual(writes, [["POST", "/v1/me/favorites?ids%5Balbums%5D=12"]]);
});

test("does not remove a legacy rating or library album when unstar is denied", async (t) => {
  const { ops, writes } = await fixture(t, { revokeAllowed: false });
  assert.equal(await ops.customSetAlbumFavorite({ id: "l.alpha", on: true }), true);
  await assert.rejects(ops.customSetAlbumFavorite({ id: "l.alpha", on: false }), /denied/);
  assert.equal(await ops.customAlbumFavorite({ id: "l.alpha" }), true);
  assert.deepEqual(writes.at(-1), ["DELETE", "/v1/me/favorites?ids%5Balbums%5D=12"]);
  assert.equal(writes.length, 2);
});

test("large libraries are split into parallel batches instead of walking cursor pages", async (t) => {
  const { ops, reads } = await fixture(t);
  const ids = Array.from({ length: 730 }, (_, i) => "l." + i);
  const result = await ops.customFavoriteAlbums({ ids });
  assert.deepEqual(result, []);
  assert.equal(reads.length, 10);
  const batches = reads.map((url) => url.searchParams.get("ids").split(","));
  assert.ok(batches.every((batch) => batch.length <= 80));
  assert.deepEqual(batches.flat(), ids);
});

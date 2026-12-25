import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";
import { CaptureError, MAX_BYTES, PREFIX, byteLength, makePayload, withoutQuery } from "../capture.js";

const read = async (path) => JSON.parse(await readFile(new URL(path, import.meta.url), "utf8"));
const fixtures = await read("../../MarginCore/Tests/MarginCoreTests/Fixtures/captures.json");

for (const { name, valid, payload } of fixtures) {
  test(name, () => {
    if (!valid) return assert.throws(() => makePayload(payload), CaptureError);
    const [prefix, ...json] = makePayload(payload).split("\n");
    assert.equal(prefix, PREFIX);
    assert.deepEqual(JSON.parse(json.join("\n")), payload);
  });
}

test("counts the limit in UTF-8 bytes", () => {
  const capture = { title: "", url: "https://example.com/", selection: "" };
  const room = MAX_BYTES - byteLength(makePayload(capture));
  assert.equal(byteLength(makePayload({ ...capture, selection: "x".repeat(room) })), MAX_BYTES);
  assert.throws(() => makePayload({ ...capture, selection: "x".repeat(room + 1) }), CaptureError);
  assert.throws(() => makePayload({ ...capture, selection: "ş".repeat(room / 2 + 1) }), CaptureError);
});

test("removes the query and keeps the fragment", () => {
  assert.equal(withoutQuery("https://a.b/c?x=1&y=?2#part?z"), "https://a.b/c#part?z");
  assert.equal(withoutQuery("https://a.b/c"), "https://a.b/c");
});

test("asks for no more than the agreed permissions", async () => {
  const manifest = await read("../manifest.json");
  assert.deepEqual(manifest.permissions, ["activeTab", "scripting", "clipboardWrite"]);
  assert.equal(manifest.incognito, "not_allowed");
  for (const key of ["host_permissions", "optional_host_permissions", "content_scripts", "background"]) {
    assert.equal(key in manifest, false, key);
  }
});

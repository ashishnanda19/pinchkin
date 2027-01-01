import assert from "node:assert/strict";
import { createHash, generateKeyPairSync, sign } from "node:crypto";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { check, newEnough, open, toTrash } from "../bin/pinchkin.js";

const image = Buffer.from("an image");
const release = { version: "1.0.0", build: 1, file: "Pinchkin-1.0.0.dmg", size: image.length, sha256: createHash("sha256").update(image).digest("hex"), minimumSystem: "27.0", notes: "" };
const { publicKey, privateKey } = generateKeyPairSync("ed25519");
const raw = publicKey.export({ format: "der", type: "spki" }).subarray(-32).toString("base64");
const feed = (content) => {
  const bytes = Buffer.from(JSON.stringify(content));
  return JSON.stringify({ release: bytes.toString("base64"), signature: sign(null, bytes, privateKey).toString("base64") });
};

test("opens what is signed with the right key", () => assert.deepEqual(open(feed(release), raw), release));
test("refuses another key", () => assert.throws(() => open(feed(release)), /not signed/));
test("refuses a changed release", () => {
  const changed = JSON.parse(feed(release));
  changed.release = Buffer.from(JSON.stringify({ ...release, sha256: "0" })).toString("base64");
  assert.throws(() => open(JSON.stringify(changed), raw), /not signed/);
});
test("refuses a path instead of a file", () => assert.throws(() => open(feed({ ...release, file: "../x.dmg" }), raw), /strange/));
test("refuses a damaged image", () => {
  check(image, release);
  assert.throws(() => check(Buffer.from("an imagE"), release), /damaged/);
  assert.throws(() => check(Buffer.from("short"), release), /damaged/);
});
test("compares systems", () => {
  for (const [system, minimum, isEnough] of [["27.2.1", "27.0", true], ["27", "27.0", true], ["26.4", "27.0", false], ["28.0", "27.3", true], ["27.1", "27.3", false]]) assert.equal(newEnough(system, minimum), isEnough);
});
test("keeps what is already in the Trash", () => {
  const folder = mkdtempSync(join(tmpdir(), "pinchkin-test-")), trash = join(folder, "Trash");
  mkdirSync(trash);
  for (const text of ["first", "second"]) {
    writeFileSync(join(folder, "a"), text);
    toTrash(join(folder, "a"), trash);
  }
  assert.equal(readFileSync(join(trash, "a"), "utf8"), "first");
  assert.equal(readFileSync(join(trash, "a 2"), "utf8"), "second");
  assert.ok(!existsSync(join(folder, "a")));
});

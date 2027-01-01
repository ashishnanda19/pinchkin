#!/usr/bin/env node
// Installs, updates and removes the Pinchkin app. No dependencies, and nothing runs when npm installs this package.
import { execFileSync } from "node:child_process";
import { createHash, createPublicKey, verify } from "node:crypto";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const { version } = JSON.parse(readFileSync(new URL("../package.json", import.meta.url), "utf8"));
const releases = "https://github.com/ashishnanda19/pinchkin/releases/download";
const bundle = "local.notchstage.app";
// The same public key as in the app (Packages/Updates/Sources/Updates/UpdateFeed.swift).
const key = "PQSDZpaQy/vZaLzl0Y58VkkK8sxTR8XGTfGhxOtfUJ4=";

class Problem extends Error {}

/** What was published, or a Problem if it was not signed with our key. */
export function open(feed, publicKey = key) {
  const { release, signature } = JSON.parse(feed);
  const der = Buffer.concat([Buffer.from("302a300506032b6570032100", "hex"), Buffer.from(publicKey, "base64")]);
  const bytes = Buffer.from(release, "base64");
  if (!verify(null, bytes, createPublicKey({ key: der, format: "der", type: "spki" }), Buffer.from(signature, "base64"))) throw new Problem("The release is not signed by Pinchkin. Nothing was installed.");
  const found = JSON.parse(bytes);
  if (!/^[\w.-]+\.dmg$/.test(found.file)) throw new Problem("The release names a strange file. Nothing was installed.");
  return found;
}

/** Throws unless the image is the one that was published. */
export function check(image, release) {
  if (image.length !== release.size || createHash("sha256").update(image).digest("hex") !== release.sha256.toLowerCase()) throw new Problem("The download is damaged. Nothing was installed.");
}

export function newEnough(system, minimum) {
  const [a, b] = [system, minimum].map((text) => text.split(".").map(Number));
  return a[0] > b[0] || (a[0] === b[0] && (a[1] ?? 0) >= (b[1] ?? 0));
}

const run = (program, ...args) => execFileSync(program, args, { encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] }).trim();

async function load(url) {
  const answer = await fetch(url);
  if (answer.status === 404) throw new Problem(`There is no Pinchkin ${version} on GitHub yet.`);
  if (!answer.ok) throw new Problem(`GitHub answered with ${answer.status}. Try again later.`);
  return Buffer.from(await answer.arrayBuffer());
}

/** Only the app in this folder, never another copy. */
async function quit(app) {
  const isRunning = () => {
    try { return run("/bin/ps", "-Axo", "comm=").split("\n").includes(join(app, "Contents/MacOS/Pinchkin")); } catch { return false; }
  };
  if (!isRunning()) return false;
  try { run("/usr/bin/osascript", "-e", `tell application id "${bundle}" to quit`); } catch { /* The loop below tells. */ }
  for (let i = 0; i < 50 && isRunning(); i++) await new Promise((done) => setTimeout(done, 200));
  if (isRunning()) throw new Problem("Pinchkin is still running. Quit it from its menu, then try again.");
  return true;
}

/** Nothing is deleted for good. */
export function toTrash(path, trash = join(homedir(), ".Trash")) {
  const name = path.split("/").pop();
  let target = join(trash, name);
  for (let i = 2; existsSync(target); i++) target = join(trash, `${name} ${i}`);
  renameSync(path, target);
}

async function install(folder) {
  if (process.platform !== "darwin" || process.arch !== "arm64") throw new Problem("Pinchkin needs a Mac with Apple silicon.");
  if (folder === "/Applications" && existsSync("/opt/homebrew/Caskroom/pinchkin")) throw new Problem("Homebrew looks after your Pinchkin. Use: brew upgrade --cask --greedy pinchkin");
  console.log(`Loading Pinchkin ${version}…`);
  const release = open(await load(`${releases}/v${version}/update.json`));
  if (release.version !== version) throw new Problem("The release has another version. Nothing was installed.");
  if (!newEnough(run("/usr/bin/sw_vers", "-productVersion"), release.minimumSystem)) throw new Problem(`Pinchkin needs macOS ${release.minimumSystem} or later.`);
  const image = await load(`${releases}/v${version}/${release.file}`);
  check(image, release);

  const work = mkdtempSync(join(tmpdir(), "pinchkin-")), file = join(work, "app.dmg"), volume = join(work, "volume");
  const app = join(folder, "Pinchkin.app"), fresh = join(folder, `.Pinchkin-${process.pid}.app`);
  let isMounted = false;
  try {
    writeFileSync(file, image);
    mkdirSync(volume);
    run("/usr/sbin/diskutil", "image", "attach", "--readOnly", "--nobrowse", "--mountPoint", volume, file);
    isMounted = true;
    run("/usr/bin/ditto", join(volume, "Pinchkin.app"), fresh);
    run("/usr/bin/codesign", "--verify", "--deep", "--strict", fresh);
    const wasRunning = await quit(app);
    if (existsSync(app)) toTrash(app);
    renameSync(fresh, app);
    console.log(`Pinchkin ${version} is in ${folder}.`);
    if (wasRunning) run("/usr/bin/open", app);
    else console.log(`Start it with: open ${app}`);
  } finally {
    if (isMounted) try { run("/usr/sbin/diskutil", "eject", volume); } catch { /* macOS does it at the next restart. */ }
    rmSync(fresh, { recursive: true, force: true });
    if (!existsSync(join(volume, "Pinchkin.app"))) rmSync(work, { recursive: true, force: true });
  }
}

async function uninstall(folder, withData) {
  const app = join(folder, "Pinchkin.app");
  if (folder === "/Applications" && existsSync("/opt/homebrew/Caskroom/pinchkin")) throw new Problem("Homebrew looks after your Pinchkin. Use: brew uninstall --cask pinchkin");
  if (!existsSync(app)) throw new Problem(`There is no Pinchkin in ${folder}.`);
  await quit(app);
  toTrash(app);
  if (withData) {
    const library = join(homedir(), "Library");
    for (const path of [`Application Support/${bundle}`, `Caches/${bundle}`, `Preferences/${bundle}.plist`]) if (existsSync(join(library, path))) toTrash(join(library, path));
  }
  console.log(`Pinchkin is in the Trash${withData ? ", with its settings and caches" : ". Its settings are still there; --data removes them too"}.`);
}

const help = `pinchkin ${version}

  pinchkin install             install the app, or update it to ${version}
  pinchkin uninstall [--data]  move the app to the Trash, with --data its settings too
  pinchkin --version

  --to FOLDER                  another folder than /Applications`;

async function main(words) {
  const to = words.indexOf("--to"), folder = to >= 0 ? words[to + 1] : "/Applications";
  if (!folder?.startsWith("/") || !existsSync(folder)) throw new Problem("--to needs the full path of a folder.");
  switch (words[0]) {
    case "install": case "update": return install(realpathSync(folder));
    case "uninstall": case "remove": return uninstall(realpathSync(folder), words.includes("--data"));
    case "--version": case "-v": return console.log(version);
    default: return console.log(help);
  }
}

if (process.argv[1] && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main(process.argv.slice(2)).catch((error) => {
    console.error(error instanceof Problem ? error.message : `It did not work: ${error.stderr || error.message}`);
    process.exitCode = 1;
  });
}

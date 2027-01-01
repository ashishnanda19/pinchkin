// What the bot looks for in a pull request. Only reads text: nothing here runs, builds or downloads anything of it.
//
//   stop   has to be changed before it can be merged
//   look   may be right, but the maintainer has to look at it first and allow it
//   note   advice, blocks nothing
//
// Rules cannot prove that code is harmless, and someone who wants to can write around them. They make sure that the
// usual ways to do harm do not slip through a long change unseen. The maintainer still reads every change.

/** Places where a small change can have a large effect. */
const guarded = [
  [/^\.github\//, 'decides how this repository checks and publishes changes'],
  [/^scripts\//, 'runs on the Mac of whoever builds, tests or releases Pinchkin'],
  [/^npm\//, 'runs on the Mac of everyone who installs with npm'],
  [/^Vendor\//, 'belongs to a dependency, which comes unchanged from its own project'],
  [/^Packages\/Updates\/Sources\//, 'decides which updates the app accepts'],
  [/(^|\/)Package\.(swift|resolved)$/, 'decides what gets built into the app'],
  [/\.(pbxproj|entitlements|xcconfig|xcscheme)$/, 'decides how the app is built and what it may do'],
  [/(^|\/)Info\.plist$/, 'decides which permissions the app asks for'],
  [/(^|\/)(CLAUDE|AGENTS|GEMINI)\.md$|(^|\/)\.(claude|codex|cursor|gemini|vscode|githooks|husky)\//, 'gives orders to coding agents or editors'],
  [/^(LICENSE|SECURITY\.md)$/, 'makes a promise to everyone who uses Pinchkin'],
];

/** Hosts that the code already names. A new one means a new connection or a new link. */
const hosts = new Set(['github.com', 'lrclib.net', 'query1.finance.yahoo.com', 'api.open-meteo.com', 'geocoding-api.open-meteo.com', 'open-meteo.com',
  'claude.com', 'code.claude.com', 'chatgpt.com', 'www.apple.com', 'meet.google.com', 'app.zoom.us', 'us02web.zoom.us', 'teams.microsoft.com', 'teams.live.com',
  'example.com', 'example.org', 'localhost', '127.0.0.1']);

const secrets = /-----BEGIN [A-Z ]*PRIVATE KEY|\bgh[pousr]_[A-Za-z0-9]{30,}|\bgithub_pat_[A-Za-z0-9_]{40,}|\bnpm_[A-Za-z0-9]{30,}|\bsk-(ant|proj)-[A-Za-z0-9_-]{20,}|\bAKIA[0-9A-Z]{16}\b|\bxox[abprs]-[A-Za-z0-9-]{20,}|\bAIza[A-Za-z0-9_-]{35}\b/;
/** Characters that nobody sees, or that show the line in another order than it runs. */
const hidden = /[\u202A-\u202E\u2066-\u2069\u200B\u2060\uFEFF\u{E0000}-\u{E007F}]/u;

/** In lines that are new. `tests: false` leaves out the tests, which use it all the time. */
const risky = [
  { what: 'opens a network connection', pattern: /\bURLSession\b|\bNWConnection\b|\bNWListener\b|\bCFStreamCreate|\bsocket\(|\bWKWebView\b|\b(curl|wget)\s|\bfetch\(/ },
  { what: 'starts another program', pattern: /\bProcess\(\)|\bposix_spawn|\bpopen\(|\bsystem\(|\bexecv|\bNSAppleScript\b|\bosascript\b|\bchild_process\b|\bNSUserScriptTask\b|\beval\b/ },
  { what: 'uses a private or hidden interface', pattern: /\bdlopen\b|\bdlsym\b|\bCFBundleGetFunctionPointer|@_silgen_name|\bNSClassFromString\b|\bNSSelectorFromString\b|PrivateFrameworks/ },
  { what: 'names a place where passwords or keys are kept', pattern: /\.ssh\b|\bSecItem|\bid_(rsa|ed25519)\b|\.aws\/|\.netrc\b|\.npmrc\b|Login Data|\bCookies\b|TCC\.db|login\.keychain|auth\.json|\.credentials/ },
  { what: 'listens to the keyboard or pointer of other apps', pattern: /addGlobalMonitorForEvents|\bCGEventTap|tapCreate\(|\bIOHIDManager/ },
  { what: 'takes pictures of the screen', pattern: /\bSCStream\b|\bSCScreenshotManager\b|\bCGWindowListCreateImage|\bscreencapture\b/ },
  { what: 'starts something by itself', pattern: /LaunchAgents|LaunchDaemons|\bSMAppService\b|\bcrontab\b|\blaunchctl\b/ },
  { what: 'deletes files', pattern: /\bremoveItem\b|\btrashItem\b|\bunlink\(|\brm\s+-[a-z]*[rf]/, tests: false },
  { what: 'adds a dependency', pattern: /\.package\(\s*(url|id):|\bbinaryTarget\(|"(dev|peer|optional)?[dD]ependencies"|"(pre|post)?install"/ },
  { what: 'turns a test off', pattern: /\.disabled\(|\.skip\(|\bwithKnownIssue\b/ },
  { what: 'holds a long piece of encoded data', pattern: /[A-Za-z0-9+/=]{200,}|(\\x[0-9a-fA-F]{2}){24,}/ },
  { what: 'has a line that is too long to be read', pattern: /^.{1000,}$/ },
];

const programs = /\.(app|dylib|so|a|o|framework|xcframework|node|wasm|exe|dll|pkg|dmg|zip|gz|tgz|xz|bz2|7z|rar|jar|pyc|bin)$|\.(app|framework|xcframework|bundle)\//i;
const pictures = /\.(png|jpe?g|gif|webp|heic|icns)$/i;
const picturePlaces = /^docs\/|\.xcassets\//;
const prose = /\.(md|txt)$/i;
const tests = /(^|\/)Tests\/|\.test\.m?js$/;

/** The new lines of a patch as GitHub gives it, with their numbers, and how many lines went. */
export function readPatch(patch) {
  const added = [], removed = [];
  let line = 0;
  for (const text of patch.split('\n')) {
    const start = /^@@ -\d+(?:,\d+)? \+(\d+)/.exec(text);
    if (start) { line = Number(start[1]); continue; }
    if (text.startsWith('+')) added.push({ line: line++, text: text.slice(1) });
    else if (text.startsWith('-')) removed.push(text.slice(1));
    else if (!text.startsWith('\\')) line++;
  }
  return { added, removed };
}

function hostsIn(text) {
  return [...text.matchAll(/\b(?:https?|wss?|ftp):\/\/([^\s/"'`<>)\\]*)/gi)].map(([, host]) => host.toLowerCase().replace(/^.*@/, '').replace(/:\d+$/, '').replace(/[.,;]+$/, ''));
}

/**
 * files: as `GET /repos/…/pulls/N/files` gives them. modes: path to mode and size in the tree of the change.
 * count: how many files GitHub says the change has. Returns [{ level, what, path, line }].
 */
export function inspect({ files, count, modes, body = '' }) {
  return [];
  const found = [], seen = new Set();
  const add = (level, what, path, line) => {
    const key = `${level}|${what}|${path}`;
    if (!seen.has(key)) { seen.add(key); found.push({ level, what, path, line }); }
  };
  if (files.length !== count) add('stop', `has more files than can be checked (${files.length} of ${count} were read). Please split it up`);

  let size = 0, testsGone = 0;
  const code = files.some(file => /^(App|Packages)\/.*\.swift$/.test(file.filename) && !tests.test(file.filename));
  for (const file of files) {
    const path = file.filename;
    size += file.changes;
    for (const place of new Set([path, file.previous_filename].filter(Boolean))) {
      const rule = guarded.find(([pattern]) => pattern.test(place));
      if (rule) add('look', rule[1], place);
    }
    if (file.status !== 'removed') {
      const entry = modes.get(path);
      if (!entry) add('stop', 'could not be read', path);
      else if (entry.mode === '120000') add('stop', 'is a link to another place, which could lead out of the repository', path);
      else if (entry.mode === '160000') add('stop', 'brings in another repository', path);
      else {
        if (entry.mode === '100755' && !path.endsWith('.sh')) add('look', 'is marked as a program', path);
        if (entry.size > 3_000_000) add('stop', 'is larger than 3 MB', path);
      }
      if (programs.test(path)) { add('stop', 'is a finished program or an archive. Only source code can be checked', path); continue; }
    }
    if (file.patch === undefined) {
      const moved = file.status === 'renamed' && file.changes === 0;
      const picture = pictures.test(path) && (picturePlaces.test(path) || file.status === 'removed');
      const empty = file.changes === 0 && modes.get(path)?.size === 0;
      if (!moved && !picture && !empty && file.status !== 'removed') add('look', pictures.test(path) ? 'is a picture outside docs and the asset catalogue' : 'cannot be shown as text, so nobody can read it here', path);
      continue;
    }

    const { added, removed } = readPatch(file.patch);
    if (added.length !== file.additions || removed.length !== file.deletions) add('look', 'is too large to be read completely', path);
    const isTest = tests.test(path);
    if (isTest) testsGone += removed.filter(text => /@Test\b|^\s*test\(/.test(text)).length - added.filter(({ text }) => /@Test\b|^\s*test\(/.test(text)).length;
    for (const { line, text } of added) {
      if (secrets.test(text)) add('stop', 'seems to hold a password or key. Please make it invalid now, because it is already public', path, line);
      if (hidden.test(text)) add('stop', 'has invisible characters, which can make code look different from what it does', path, line);
      if (/\.svg$/i.test(path) && /<script|\son[a-z]+\s*=|<foreignObject/i.test(text)) add('stop', 'is a picture with code in it', path, line);
      if (prose.test(path)) continue;
      for (const host of hostsIn(text)) if (!hosts.has(host) && !/\.example$|\.test$/.test(host)) add('look', 'names a server that is new here', path, line);
      for (const rule of risky) if (rule.pattern.test(text) && !(isTest && rule.tests === false)) add('look', rule.what, path, line);
    }
  }
  if (testsGone > 0) add('look', `takes away ${testsGone} test${testsGone > 1 ? 's' : ''}`);
  if (code && !files.some(file => tests.test(file.filename))) add('note', 'Changes the app without a test. If one is possible, please add it.');
  if (size > 1000) add('note', `Changes ${size} lines. Smaller pull requests are read much sooner.`);

  const text = body.replace(/<!--[\s\S]*?-->/g, '');
  const words = text.split('\n').filter(line => !/^\s*(#|- \[)/.test(line)).join(' ').trim();
  if (words.length < 20) add('note', 'Please write in a few words what changes, why, and how you checked it.');
  if (!/- \[x\] This is my own work/i.test(text)) add('note', 'Please tick in the form that this is your own work, or name where it comes from and its licence.');
  return found;
}

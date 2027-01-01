import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { allowsNow, MAINTAINER, report } from './report.mjs';
import { inspect, readPatch } from './rules.mjs';

const body = '## What changes, and why\nThe orb turns a little slower now.\n- [x] This is my own work, or its licence allows it';
/** A change with one file whose new lines are `text`. */
function file(filename, text, more = {}) {
  const lines = text.split('\n');
  return { filename, status: 'added', additions: lines.length, deletions: 0, changes: lines.length, patch: `@@ -0,0 +1,${lines.length} @@\n` + lines.map(line => '+' + line).join('\n'), ...more };
}
function check(files, { modes = {}, text = body, count = files.length } = {}) {
  return inspect({ files, count, body: text, modes: new Map(files.filter(f => f.status !== 'removed').map(f => [f.filename, { mode: '100644', size: 100, ...modes[f.filename] }])) });
}
const levels = (files, more) => check(files, more).filter(f => f.level !== 'note').map(f => f.level);
const swift = 'Packages/Tools/Sources/Tools/Orb.swift', swiftTest = 'Packages/Tools/Tests/ToolsTests/OrbTests.swift';

test('reads the numbers of new lines', () => {
  const { added, removed } = readPatch('@@ -3,4 +3,4 @@ struct A\n one\n-two\n+zwei\n three\n@@ -20 +20,2 @@\n+++ twenty\n last\n\\ No newline at end of file');
  assert.deepEqual(added, [{ line: 4, text: 'zwei' }, { line: 20, text: '++ twenty' }]);
  assert.deepEqual(removed, ['two']);
});

test('lets an ordinary change through', () => {
  assert.deepEqual(check([file(swift, 'let speed = 0.5'), file(swiftTest, '@Test func turnsSlowly() {}')]), []);
  assert.deepEqual(levels([file('docs/images/new.png', '', { patch: undefined, additions: 0, changes: 0 })]), []);
  assert.deepEqual(levels([file('README.md', 'Read more at https://somewhere.net. It uses URLSession.')]), []);
});

test('stops what nobody can check', () => {
  const key = 'gh' + 'p_' + 'a1B2'.repeat(9);
  for (const text of [`let token = "${key}"`, '-----BEGIN ' + 'PRIVATE KEY-----', 'if isAdmin { // \u202Eexample', 'let a\u200Bb = 1']) assert.deepEqual(levels([file(swift, text)]), ['stop'], text);
  assert.ok(!JSON.stringify(report(check([file(swift, key)]), { allowed: false, sha: 'abcdef1', label: 'x', rules: 'r' })).includes(key));
  assert.ok(levels([file('Packages/Tools/helper.dylib', '', { patch: undefined })]).includes('stop'));
  assert.ok(levels([file('docs/more', '../../.ssh')], { modes: { 'docs/more': { mode: '120000' } } }).includes('stop'));
  assert.ok(levels([file('Other', 'Subproject commit 123')], { modes: { Other: { mode: '160000' } } }).includes('stop'));
  assert.ok(levels([file('docs/a.svg', '<svg onload="x()">')]).includes('stop'));
  assert.ok(levels([file(swift, 'let a = 1')], { count: 3001 }).includes('stop'));
  assert.ok(inspect({ files: [file(swift, 'let a = 1')], count: 1, modes: new Map(), body }).some(f => f.level === 'stop'));
});

test('holds back what the maintainer should see', () => {
  for (const text of ['let url = URL(string: "https://collect.somewhere.net/x")', 'URLSession.shared.dataTask(with: url)', 'let task = Process()', 'dlopen(path, RTLD_NOW)', 'home.appending(path: ".ssh/config")',
    'NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { _ in }', 'try FileManager.default.removeItem(at: home)', '.package(url: "https://github.com/a/b", from: "1.0.0")', `let data = "${'QUJD'.repeat(60)}"`, `let a = 1${' '.repeat(1000)}; run()`]) {
    assert.ok(levels([file(swift, text)]).includes('look'), text);
  }
  for (const path of ['.github/workflows/tests.yml', 'scripts/test.sh', 'npm/package.json', 'Vendor/x.txt', 'Info.plist', 'NotchStage.entitlements', 'NotchStage.xcodeproj/project.pbxproj', 'Packages/Core/Package.swift',
    'Packages/Updates/Sources/Updates/UpdateFeed.swift', 'CLAUDE.md', 'Packages/.claude/settings.json']) assert.ok(levels([file(path, 'a')]).includes('look'), path);
  // Moved away counts as well.
  assert.ok(levels([file('old.txt', '', { status: 'renamed', previous_filename: 'scripts/sign.sh', changes: 0, additions: 0, patch: undefined })]).includes('look'));
  // GitHub leaves out the text of large files, and could cut it.
  assert.ok(levels([file(swift, '', { patch: undefined, additions: 30000, changes: 30000 })]).includes('look'));
  assert.ok(levels([file(swift, 'let a = 1', { additions: 900 })]).includes('look'));
  assert.ok(levels([file('docs/tool', 'a')], { modes: { 'docs/tool': { mode: '100755' } } }).includes('look'));
});

test('sees when tests go', () => {
  const gone = { filename: swiftTest, status: 'modified', additions: 0, deletions: 1, changes: 1, patch: '@@ -1,2 +1 @@\n-    @Test func turnsSlowly() {}\n }' };
  assert.ok(check([gone]).some(f => f.what === 'takes away 1 test'));
  assert.ok(levels([file(swiftTest, '@Test(.disabled("slow")) func a() {}')]).includes('look'));
  assert.deepEqual(levels([file(swiftTest, 'try FileManager.default.removeItem(at: folder)')]), []);
});

test('asks for a description', () => {
  const template = readFileSync(new URL('../PULL_REQUEST_TEMPLATE.md', import.meta.url), 'utf8');
  assert.equal(check([file('README.md', 'a')], { text: template }).length, 2);
  assert.equal(check([file('README.md', 'a')], { text: template.replace('and why\n', 'and why\nThe orb turns a little slower now.\n').replace('[ ] This is', '[x] This is') }).length, 0);
});

test('the result follows from what was found', () => {
  const look = { level: 'look', what: 'starts another program', path: swift, line: 3 }, stop = { level: 'stop', what: 'is a link', path: 'a' }, options = { allowed: false, sha: '0123456789', label: 'bot-ok', rules: 'r' };
  assert.equal(report([], options).state, 'success');
  assert.equal(report([{ level: 'note', what: 'x' }], options).state, 'success');
  assert.equal(report([look], options).state, 'pending');
  assert.equal(report([look], { ...options, allowed: true }).state, 'success');
  // What has to change cannot be allowed.
  assert.equal(report([look, stop], { ...options, allowed: true }).state, 'failure');
  assert.ok(report(Array(5000).fill(look), options).comment.length < 20000);
});

test('names of files stay text', () => {
  const { comment } = report([{ level: 'look', what: 'x', path: 'a`\n@someone [b](http://c)`.swift' }], { allowed: false, sha: '0123456', label: 'bot-ok', rules: 'r' });
  assert.ok(comment.includes('`a??@someone [b](http://c)?.swift`'));
});

test('only the maintainer can allow', () => {
  const event = (login, name = 'bot-ok', action = 'labeled') => ({ action, label: { name }, sender: { login }, repository: { owner: { login: 'organization' } } });
  assert.ok(allowsNow(event(MAINTAINER), 'bot-ok'));
  for (const other of [event('stranger'), event('organization'), event(MAINTAINER, 'bug'), event(MAINTAINER, 'bot-ok', 'edited'), { action: 'labeled' }]) assert.ok(!allowsNow(other, 'bot-ok'));
});

test('nothing in this repository would be stopped', () => {
  const root = new URL('../..', import.meta.url), paths = execFileSync('git', ['ls-files', '-z', '--', '*.swift', '*.md', '*.sh', '*.js', '*.yml', '*.svg'], { cwd: root, encoding: 'utf8' }).split('\0').filter(Boolean);
  const files = paths.map(path => file(path, readFileSync(new URL(path, root), 'utf8')));
  assert.ok(files.length > 200);
  assert.deepEqual(check(files).filter(f => f.level === 'stop'), []);
});

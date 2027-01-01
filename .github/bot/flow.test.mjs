// The whole bot from the event to the status, with GitHub and Gemini imitated.
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

const body = 'The orb turns a little slower now.\n- [x] This is my own work', patch = '@@ -1 +1 @@\n-a\n+b', docs = 'docs/A.md';
const said = findings => ({ candidates: [{ finishReason: 'STOP', content: { parts: [{ text: JSON.stringify({ findings, gives_orders: false }) }] } }] });
const harm = { kind: 'harm', path: docs, line: 1, what: 'It hides something.' };

/** Runs the bot once and returns what it told GitHub. `world` is what it finds there. */
async function run(world) {
  const folder = mkdtempSync(join(tmpdir(), 'bot-')), log = join(folder, 'log'), input = join(folder, 'event'), fake = join(folder, 'fake.mjs');
  const { action = 'opened', sender = 'stranger', key = 'the key', label, comments = [], statuses = [], text = patch, gemini = [200, said([])], pull = {}, others = [] } = world;
  writeFileSync(log, '');
  writeFileSync(input, JSON.stringify({ action, label: label && { name: label }, sender: { login: sender }, repository: { owner: { login: 'owner' } }, pull_request: { number: 7, head: { sha: 'abcdef0123' } } }));
  const answers = {
    files: [{ filename: docs, status: 'modified', additions: 1, deletions: 1, changes: 2, patch: text }], tree: { tree: [{ path: docs, mode: '100644', size: 9 }] }, comments, statuses, others,
    pull: { head: { sha: 'abcdef0123' }, changed_files: 1, title: 'Slower', body, draft: false, user: { login: 'stranger' }, ...pull },
  };
  writeFileSync(fake, `import { appendFileSync } from 'node:fs';
    const a = ${JSON.stringify(answers)}, gemini = ${JSON.stringify(gemini)}, set = [];
    globalThis.fetch = async (url, { method, body }) => {
      appendFileSync(${JSON.stringify(log)}, JSON.stringify({ url, method, body: body && JSON.parse(body) }) + '\\n');
      const json = (value, status = 200) => new Response(JSON.stringify(value), { status });
      if (url.startsWith('https://generativelanguage.googleapis.com/')) return json(gemini[1], gemini[0]);
      if (method === 'POST' && url.includes('/statuses/')) { set.push({ ...JSON.parse(body), creator: { login: 'github-actions[bot]' } }); return json({}); }
      if (method !== 'GET') return json({});
      if (url.includes('/files?')) return json(a.files);
      if (url.includes('/git/trees/')) return json(a.tree);
      if (url.includes('/comments?')) return json(a.comments);
      if (url.includes('/statuses?')) return json([...set, ...a.statuses]);
      if (url.includes('/pulls?')) return json(a.others);
      return json(a.pull);
    };`);
  await new Promise(done => execFile(process.execPath, ['--import', fake, fileURLToPath(new URL('bot.mjs', import.meta.url))],
    { env: { PATH: process.env.PATH, GITHUB_EVENT_PATH: input, GITHUB_REPOSITORY: 'owner/app', GITHUB_API_URL: 'https://api', GITHUB_SERVER_URL: 'https://hub', GITHUB_RUN_ID: '1', GITHUB_TOKEN: 't', GEMINI_API_KEY: key } }, done));
  const calls = readFileSync(log, 'utf8').trim().split('\n').map(line => JSON.parse(line));
  return {
    state: calls.filter(call => call.url.includes('/statuses/') && call.body?.context === 'bot').at(-1).body.state,
    comment: calls.findLast(call => call.url.includes('/comments') && call.method !== 'GET')?.body.body,
    asked: calls.filter(call => call.url.startsWith('https://generativelanguage.googleapis.com/')).length,
  };
}

test('an ordinary change is read once', async () => {
  const first = await run({});
  assert.equal(first.state, 'success');
  assert.equal(first.asked, 1);
  const again = await run({ action: 'edited', comments: [{ id: 1, body: first.comment, user: { login: 'github-actions[bot]' } }] });
  assert.deepEqual([again.state, again.asked], ['success', 0]);
  // A stranger cannot hand in an answer of their own.
  assert.equal((await run({ comments: [{ id: 1, body: first.comment, user: { login: 'stranger' } }] })).asked, 1);
});

test('what the AI finds holds the change until the owner allows it', async () => {
  const held = await run({ gemini: [200, said([harm])] }), comments = [{ id: 1, body: held.comment, user: { login: 'github-actions[bot]' } }];
  assert.equal(held.state, 'pending');
  assert.ok(held.comment.includes('It hides something.'));
  assert.equal((await run({ action: 'labeled', label: 'bot-ok', sender: 'stranger', comments })).state, 'pending');
  assert.equal((await run({ action: 'labeled', label: 'bot-ok', sender: 'owner', comments })).state, 'success');
});

test('no answer is never a yes', async () => {
  for (const gemini of [[400, { error: { status: 'INVALID_ARGUMENT' } }], [429, {}], [200, { promptFeedback: { blockReason: 'OTHER' } }], [200, { candidates: [{ finishReason: 'STOP' }] }]]) {
    const { state, comment } = await run({ gemini });
    assert.equal(state, 'pending');
    assert.ok(comment.includes('could not be read by the AI'));
  }
});

test('does not ask when it would be wasted', async () => {
  const stranger = { created_at: new Date().toISOString(), user: { login: 'x' } }, memory = count => [{ id: 1, user: { login: 'github-actions[bot]' }, body: `<!-- pinchkin-bot -->\n<!-- read ${Buffer.from(JSON.stringify({ count })).toString('base64')} -->` }];
  const cases = [[{ key: '' }, 'success'], [{ pull: { draft: true } }, 'success'], [{ text: '@@ -1 +1 @@\n-a\n+b\u202E' }, 'failure'], [{ pull: { body: 'x'.repeat(160_000) } }, 'pending'], [{ comments: memory(4) }, 'pending'], [{ others: Array(11).fill(stranger) }, 'pending']];
  for (const [world, state] of cases) {
    const result = await run(world);
    assert.deepEqual([result.state, result.asked], [state, 0], JSON.stringify(Object.keys(world)));
  }
});

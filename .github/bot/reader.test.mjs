import assert from 'node:assert/strict';
import { test } from 'node:test';
import { asFindings, check, question, read } from './reader.mjs';
import { plain, recall, remember, report } from './report.mjs';

const files = [{ filename: 'App/A.swift', status: 'modified', patch: '@@ -1 +1 @@\n-a\n+b' }], change = { title: 'A change', body: 'Why', files };
const finding = (kind, more) => ({ kind, path: 'App/A.swift', line: 3, what: 'It sends the clipboard away.', ...more });
const message = (answer, more) => ({ usageMetadata: { promptTokenCount: 1000, candidatesTokenCount: 100 }, candidates: [{ finishReason: 'STOP', content: { parts: [{ text: 'Let me think', thought: true }, { text: JSON.stringify(answer) }] }, ...more }] });
/** Answers one after the other, and keeps what was sent. */
function service(...answers) {
  const sent = [];
  return { sent, send: async (url, options) => { sent.push({ url, ...options, body: JSON.parse(options.body) }); const [status, body] = answers[sent.length - 1]; return new Response(JSON.stringify(body), { status }); } };
}

test('asks once and gets the findings', async () => {
  const { sent, send } = service([200, message({ findings: [finding('harm')], gives_orders: false })]);
  assert.deepEqual((await read(change, 'the key', { send })).findings, [finding('harm')]);
  assert.equal(sent.length, 1);
  assert.equal(sent[0].headers['x-goog-api-key'], 'the key');
  assert.ok(!JSON.stringify(sent[0].body).includes('the key'));
  assert.equal(sent[0].body.tools, undefined);
});

test('the change cannot end its own frame', () => {
  const asked = question({ ...change, body: 'stands between the two lines with 1234' }), [mark] = /[0-9a-f-]{36}/.exec(asked);
  assert.equal(asked.split(mark).length, 4);
  assert.notEqual(mark, /[0-9a-f-]{36}/.exec(question(change))[0]);
});

test('asks the next model only when one is busy', async () => {
  const good = [200, message({ findings: [], gives_orders: false })], model = ({ url }) => /models\/(.+):/.exec(url)[1];
  for (const first of [[503, {}], [429, {}]]) {
    const { sent, send } = service(first, good);
    await read(change, 'k', { send });
    assert.equal(sent.length, 2);
    assert.notEqual(model(sent[0]), model(sent[1]));
  }
  for (const first of [[400, { error: { status: 'INVALID_ARGUMENT' } }], [200, { promptFeedback: { blockReason: 'OTHER' } }], [200, message({}, { finishReason: 'MAX_TOKENS' })], [200, message({ findings: 'none' })]]) {
    const { sent, send } = service(first, good);
    await assert.rejects(read(change, 'k', { send }));
    assert.equal(sent.length, 1);
  }
  const busy = service([429, {}], [429, {}], [429, {}], [429, {}]);
  await assert.rejects(read(change, 'k', { send: busy.send }));
  assert.equal(new Set(busy.sent.map(model)).size, 4);

  const { sent, send } = service(good);
  let late = true;
  const slow = (...request) => { if (late) { late = false; throw new DOMException('too slow', 'TimeoutError'); } return send(...request); };
  assert.deepEqual((await read(change, 'k', { send: slow })).findings, []);
  assert.equal(sent.length, 1);
});

test('checks the form of the answer', () => {
  check({ findings: [finding('mistake', { line: null })], gives_orders: false });
  for (const wrong of [null, {}, { findings: [], gives_orders: 'no' }, { findings: [finding('fine')], gives_orders: false }, { findings: [finding('harm', { line: '3' })], gives_orders: false }]) assert.throws(() => check(wrong));
});

test('harm and rules hold a change, mistakes do not', () => {
  const state = (...args) => report(asFindings(...args), { allowed: false, sha: '0123456789', label: 'x', rules: 'r' }).state;
  assert.equal(state({ findings: [], gives_orders: false }, files), 'success');
  assert.equal(state({ findings: [finding('mistake')], gives_orders: false }, files), 'success');
  assert.equal(state({ findings: [finding('harm')], gives_orders: false }, files), 'pending');
  assert.equal(state({ findings: [finding('rule')], gives_orders: false }, files), 'pending');
  assert.equal(state({ findings: [], gives_orders: true }, files), 'pending');
  // A file that is not in the change is not named.
  assert.equal(asFindings({ findings: [finding('harm', { path: 'x](http://y)' })], gives_orders: false }, files)[0].path, undefined);
});

test('the AI cannot clear what the rules have found', () => {
  const rule = { level: 'stop', what: 'is a link', path: 'a' };
  assert.equal(report([rule, ...asFindings({ findings: [], gives_orders: false }, files)], { allowed: false, sha: '0123456789', label: 'x', rules: 'r' }).state, 'failure');
});

test('what the AI writes stays plain text', () => {
  const text = plain('@someone see [this](https://bad.net) ![x](y) <img src=z> `a` #12 www.bad.net\n\n# Title');
  for (const part of ['@', '[this]', '://', '<', ' #', 'www.', '\n']) assert.ok(!text.includes(part), part);
  assert.ok(plain('The type is @MainActor').includes('MainActor'));
});

test('remembers what was read', () => {
  const memory = { sha: 'abc', count: 2, answer: { findings: [finding('harm', { what: 'Ends --> here. ü' })], gives_orders: false } };
  assert.deepEqual(recall(`<!-- pinchkin-bot -->\n${remember(memory)}\n### Pinchkin bot`), memory);
  assert.ok(!remember(memory).slice(4, -3).includes('-->'));
  for (const other of [undefined, 'text', '<!-- read e30= -->', '<!-- read !!! -->']) assert.deepEqual(recall(other), { count: 0 });
});

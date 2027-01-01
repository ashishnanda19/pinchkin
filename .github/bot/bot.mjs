// Checks a pull request and says what it found. Started by .github/workflows/bot.yml with the version of this file that
// is on main. It reads the change through GitHub's interface and never checks it out or runs it.
//
// The result is the status "bot" on the newest commit, which main requires. The maintainer allows what was held back by
// giving the label "bot-ok". That counts for the commit it was given to, and not for anything pushed later.
import { readFileSync } from 'node:fs';
import { inspect } from './rules.mjs';
import { allowsNow, report } from './report.mjs';

const LABEL = 'bot-ok', ALLOWED = 'bot: allowed by the maintainer', MARK = '<!-- pinchkin-bot -->';
const event = JSON.parse(readFileSync(process.env.GITHUB_EVENT_PATH, 'utf8'));
const repo = process.env.GITHUB_REPOSITORY, { number } = event.pull_request, sha = event.pull_request.head.sha;
const page = `${process.env.GITHUB_SERVER_URL}/${repo}/actions/runs/${process.env.GITHUB_RUN_ID}`;

async function api(method, path, body) {
  const answer = await fetch(`${process.env.GITHUB_API_URL}/repos/${repo}/${path}`, {
    method, body: body && JSON.stringify(body),
    headers: { authorization: `Bearer ${process.env.GITHUB_TOKEN}`, accept: 'application/vnd.github+json', 'x-github-api-version': '2022-11-28' },
  });
  if (!answer.ok && !(method === 'DELETE' && answer.status === 404)) throw new Error(`${method} ${path.split('?')[0]}: ${answer.status}`);
  return answer.status === 204 || method === 'DELETE' ? null : answer.json();
}

async function all(path) {
  const items = [];
  for (let n = 1; ; n++) {
    const some = await api('GET', `${path}?per_page=100&page=${n}`);
    items.push(...some);
    if (some.length < 100) return items;
  }
}

const status = (state, description, context = 'bot') => api('POST', `statuses/${sha}`, { state, context, description: description.slice(0, 140), target_url: page });

async function run() {
  await status('pending', 'Reading the change');
  if (event.action === 'labeled') {
    if (allowsNow(event, LABEL)) await status('success', 'For this commit only', ALLOWED);
    // A button more than a label: it has to be given again after the next push.
    await api('DELETE', `issues/${number}/labels/${LABEL}`);
  }

  const files = await all(`pulls/${number}/files`), now = await api('GET', `pulls/${number}`);
  // Something was pushed meanwhile. That starts a new run, and this commit stays undecided.
  if (now.head.sha !== sha) return console.log('There is a newer commit.');
  const tree = await api('GET', `git/trees/${sha}?recursive=1`);
  if (tree.truncated) throw new Error('the list of files is not complete');
  const modes = new Map(tree.tree.map(({ path, mode, size }) => [path, { mode, size }]));

  const findings = inspect({ files, count: now.changed_files, modes, body: now.body ?? '' });
  const allowed = (await all(`commits/${sha}/statuses`)).some(({ context, state, creator }) => context === ALLOWED && state === 'success' && creator?.login === 'github-actions[bot]');
  const { state, description, comment } = report(findings, { allowed, sha, label: LABEL, rules: `${process.env.GITHUB_SERVER_URL}/${repo}/blob/main/.github/bot/rules.mjs` });

  const mine = (await all(`issues/${number}/comments`)).find(({ body, user }) => user?.login === 'github-actions[bot]' && body.startsWith(MARK));
  const text = { body: `${MARK}\n${comment}` };
  await (mine ? api('PATCH', `issues/comments/${mine.id}`, text) : api('POST', `issues/${number}/comments`, text));
  await status(state, description);
  console.log(`${state}: ${description}`);
}

try { await run(); } catch (error) {
  console.error(error);
  // Undecided is never a yes.
  await status('error', 'The bot could not finish. The maintainer can start it again.').catch(() => {});
  process.exitCode = 1;
}

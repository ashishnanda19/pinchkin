// Checks a pull request and says what it found. Started by .github/workflows/bot.yml with the version of this file that
// is on main. It reads the change through GitHub's interface and never checks it out or runs it.
//
// The result is the status "bot" on the newest commit, which main requires. The maintainer allows what was held back by
// giving the label "bot-ok". That counts for the commit it was given to, and not for anything pushed later.
import { readFileSync } from 'node:fs';
import { asFindings, LONGEST, question, read } from './reader.mjs';
import { allowsNow, recall, remember, report } from './report.mjs';
import { inspect } from './rules.mjs';

const LABEL = 'bot-ok', ALLOWED = 'bot: allowed by the maintainer', MARK = '<!-- pinchkin-bot -->';
/** Every reading costs the maintainer money, and anyone can open a pull request. */
const READINGS = 4, CHANGES_A_DAY = 10;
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

/** What Claude says to this commit, and what has to be remembered for the next run. */
async function opinion({ pull, files, findings, allowed, before }) {
  const key = process.env.ANTHROPIC_API_KEY, none = { findings: [], memory: before };
  if (before.sha === sha) return { findings: asFindings(before.answer, files), memory: before };
  // Without a key there are only the rules. A draft is not finished, and what was stopped or allowed needs no second opinion.
  if (!key || pull.draft || allowed || pull.user.login === 'dependabot[bot]' || findings.some(({ level }) => level === 'stop')) return none;
  const held = what => ({ findings: [{ level: 'look', what }], memory: before });
  if (question({ title: pull.title, body: pull.body, files }).length > LONGEST) return held('is too long to be read by the AI');
  if (before.count >= READINGS) return held(`was read by the AI ${READINGS} times already, and has changed since`);
  const day = Date.now() - 24 * 3600 * 1000, others = (await api('GET', 'pulls?state=all&sort=created&direction=desc&per_page=50')).filter(({ created_at, user }) => Date.parse(created_at) > day && user?.login !== event.repository.owner.login);
  if (others.length > CHANGES_A_DAY) return held('came on a day with very many others, so the AI has not read it');
  try {
    const answer = await read({ title: pull.title, body: pull.body, files }, key);
    return { findings: asFindings(answer, files), memory: { sha, count: before.count + 1, answer } };
  } catch (error) {
    console.error(error.message);
    return { ...held('could not be read by the AI this time'), memory: { ...before, count: before.count + 1 } };
  }
}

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
  const mine = (await all(`issues/${number}/comments`)).find(({ body, user }) => user?.login === 'github-actions[bot]' && body.startsWith(MARK));
  const { findings: more, memory } = await opinion({ pull: now, files, findings, allowed, before: recall(mine?.body) });
  findings.push(...more);
  const { state, description, comment } = report(findings, { read: memory.sha === sha, allowed, sha, label: LABEL, rules: `${process.env.GITHUB_SERVER_URL}/${repo}/blob/main/.github/bot/rules.mjs` });

  const text = { body: `${MARK}\n${remember(memory)}\n${comment}` };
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

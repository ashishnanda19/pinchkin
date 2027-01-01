// Turns what was found into the status and the comment.
import { check } from './reader.mjs';

/** Only this person can allow what the bot holds back. By name, because the repository belongs to an organization. */
export const MAINTAINER = 'ashishnanda19';
export const allowsNow = (event, label) => event.action === 'labeled' && event.label?.name === label && event.sender?.login === MAINTAINER;

/** Names of files come from strangers. They must not be able to mention people, make links or end the code mark. */
const safe = path => '`' + path.replace(/[`\r\n\u0000-\u001f\u202A-\u202E\u2066-\u2069]/g, '?').slice(0, 160) + '`';

/** What the AI writes can repeat what a stranger wrote. It stays plain text: no mentions, links, pictures or marks. */
export const plain = text => text.replace(/[\u0000-\u001f\u202A-\u202E\u2066-\u2069\u200B]+/g, ' ').replace(/[\\`*_~|[\]()!]/g, '\\$&').replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
  .replace(/@/g, '\uFF20').replace(/#/g, '\uFF03').replace(/:\/\//g, ': //').replace(/www\./gi, 'www .').trim();

const entry = ({ what, path, line, by }) => {
  const words = by === 'ai' ? plain(what) : what;
  return path ? `- ${safe(path)}${line ? `, line ${line}` : ''}: ${words}` : by === 'ai' ? `- ${words}` : `- This pull request ${words}`;
};

/** Kept in the comment, where only the bot and the maintainer can write, so that no commit is read twice. */
export const remember = memory => `<!-- read ${Buffer.from(JSON.stringify(memory)).toString('base64')} -->`;
export function recall(comment = '') {
  const nothing = { count: 0 }, found = /^<!-- read ([A-Za-z0-9+/=]+) -->$/m.exec(comment);
  if (!found) return nothing;
  try {
    const memory = JSON.parse(Buffer.from(found[1], 'base64'));
    if (memory.answer) check(memory.answer);
    return Number.isInteger(memory.count) ? memory : nothing;
  } catch { return nothing; }
}

function list(findings) {
  const shown = findings.slice(0, 30).map(entry);
  if (findings.length > shown.length) shown.push(`- and ${findings.length - shown.length} more`);
  return shown.join('\n');
}

export function report(findings, { allowed, read = false, sha, label, rules }) {
  const of = level => findings.filter(finding => finding.level === level);
  const stop = of('stop'), look = of('look'), notes = of('note').filter(({ by }) => !by), mistakes = of('note').filter(({ by }) => by);
  const parts = [];
  let state = 'success', description = 'Nothing unusual found';
  if (stop.length) {
    [state, description] = ['failure', `${stop.length} thing${stop.length > 1 ? 's' : ''} to change, see the comment`];
    parts.push('**Something has to change before this can be merged.**', list(stop));
  }
  if (look.length && !allowed) {
    if (!stop.length) [state, description] = ['pending', 'Waits until the maintainer has looked at it'];
    parts.push(`**The maintainer has to look at ${stop.length ? 'this too' : 'this first'}.** It can be perfectly fine, and you do not have to do anything.`, list(look));
  } else if (look.length) {
    if (!stop.length) description = 'Allowed by the maintainer for this commit';
    parts.push(`**The maintainer has allowed this for commit ${sha.slice(0, 7)}:**`, list(look));
  }
  if (!stop.length && !look.length) parts.push('**Nothing unusual found.** Thank you for the pull request! The tests and the maintainer come next.');
  if (mistakes.length) parts.push('**Possible mistakes.** An AI noticed these and can be wrong, so please check them:', list(mistakes));
  if (notes.length) parts.push('**Would help:**\n' + notes.map(({ what }) => `- ${what}`).join('\n'));
  parts.push(`<sub>I read every change by [fixed rules](${rules})${read ? ', and Gemini has read this one too. It can be wrong' : ''}. I never run it. Maintainer: the label \`${label}\` allows what I hold back, for the newest commit only.</sub>`);
  return { state, description, comment: `### Pinchkin bot\n\n${parts.join('\n\n')}` };
}

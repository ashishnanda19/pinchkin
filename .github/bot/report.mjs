// Turns what was found into the status and the comment.

/** Only the owner of the repository can allow what the bot holds back. */
export const allowsNow = (event, label) => event.action === 'labeled' && event.label?.name === label && event.sender?.login === event.repository?.owner?.login;

/** Names of files come from strangers. They must not be able to mention people, make links or end the code mark. */
const safe = path => '`' + path.replace(/[`\r\n\u0000-\u001f\u202A-\u202E\u2066-\u2069]/g, '?').slice(0, 160) + '`';

function list(findings) {
  const shown = findings.slice(0, 30).map(({ what, path, line }) => path ? `- ${safe(path)}${line ? `, line ${line}` : ''}: ${what}` : `- This pull request ${what}`);
  if (findings.length > shown.length) shown.push(`- and ${findings.length - shown.length} more`);
  return shown.join('\n');
}

export function report(findings, { allowed, sha, label, rules }) {
  const of = level => findings.filter(finding => finding.level === level);
  const stop = of('stop'), look = of('look'), notes = of('note');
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
  if (notes.length) parts.push('**Would help:**\n' + notes.map(({ what }) => `- ${what}`).join('\n'));
  parts.push(`<sub>I read every change by [fixed rules](${rules}) and never run it. Maintainer: the label \`${label}\` allows what I hold back, for the newest commit only.</sub>`);
  return { state, description, comment: `### Pinchkin bot\n\n${parts.join('\n\n')}` };
}

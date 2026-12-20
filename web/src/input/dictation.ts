export function diffEdit(prev: string, next: string): { backspaces: number; text: string } {
  const before = Array.from(prev);
  const after = Array.from(next);
  let common = 0;
  while (common < before.length && common < after.length && before[common] === after[common]) common += 1;
  return { backspaces: before.length - common, text: after.slice(common).join('') };
}

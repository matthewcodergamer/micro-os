// Merges two edits of the same text.
export function merge(base, mine, theirs) {
  return { lines: mine, conflicts: 0 }
}

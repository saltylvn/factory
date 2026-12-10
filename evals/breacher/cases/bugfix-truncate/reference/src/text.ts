// Text helpers.

/** Shortens text to at most `max` characters, ending with "…" when it was cut. */
export function truncate(text: string, max: number): string {
  if (!Number.isInteger(max) || max < 1) throw new RangeError(`max must be an integer >= 1, got ${max}`);
  if (text.length <= max) return text;
  return text.slice(0, max - 1).trimEnd() + "…";
}

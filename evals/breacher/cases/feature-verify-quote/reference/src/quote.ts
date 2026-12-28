// Evidence quote verifier.

const normalize = (text: string): string => text.toLowerCase().split(/\s+/).filter(Boolean).join(" ");
const escape = (text: string): string => text.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");

/** True only if `quote` appears in `transcript` on whole words, ignoring case and whitespace runs. */
export function verifyQuote(quote: string, transcript: string): boolean {
  const needle = normalize(quote);
  if (!needle) return false;
  return new RegExp(`(?<![\\p{L}\\p{N}_])${escape(needle)}(?![\\p{L}\\p{N}_])`, "u").test(normalize(transcript));
}

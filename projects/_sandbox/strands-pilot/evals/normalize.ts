// Models format text with typographic characters (e.g. U+2011 non-breaking hyphen in
// "dialed‑kitchen"). Grade the content, not the typography: map them to ASCII first.
const DASHES = /[‐-―−]/g;
const SPACES = /[   ]/g;

export function normalizeAnswer(text: string): string {
  return text.replace(DASHES, '-').replace(SPACES, ' ');
}

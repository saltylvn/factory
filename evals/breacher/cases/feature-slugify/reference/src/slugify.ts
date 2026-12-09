// URL slugs from titles.

const MAX = 50;

/** Lowercase, accent-free, hyphen-separated slug of at most 50 characters. Throws RangeError when empty. */
export function slugify(input: string): string {
  const slug = input
    .normalize("NFKD")
    .replace(/\p{M}/gu, "")
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-+|-+$/g, "")
    .slice(0, MAX)
    .replace(/-+$/, "");
  if (slug === "") throw new RangeError(`nothing to slugify in ${JSON.stringify(input)}`);
  return slug;
}

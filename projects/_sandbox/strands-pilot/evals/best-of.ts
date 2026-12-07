// Best-of-N for LLM evals: a case passes when `need` of `runs` attempts pass.
// Stops as soon as the outcome is settled, to spend fewer free-tier calls.
/** rateLimited: the provider refused (429), so the attempt says nothing about quality. */
export interface Attempt { pass: boolean; problems: string[]; rateLimited?: boolean }
export interface Verdict { pass: boolean; passes: number; runs: number; problems: string[] }

export async function bestOf(attempt: () => Promise<Attempt>, { runs, need }: { runs: number; need: number }): Promise<Verdict> {
  let passes = 0;
  let done = 0;
  const problems: string[] = [];
  while (done < runs && passes < need && done - passes <= runs - need) {
    const a = await attempt();
    done++;
    if (a.pass) passes++;
    else problems.push(...a.problems);
  }
  return { pass: passes >= need, passes, runs: done, problems };
}

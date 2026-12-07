import assert from 'node:assert/strict';
import { test } from 'node:test';
import { normalizeAnswer } from './normalize.ts';

test('Unicode hyphens and dashes become ASCII hyphens (models emit U+2011 in names)', () => {
  for (const dash of ['‐', '‑', '‒', '–', '—', '―', '−']) {
    assert.equal(normalizeAnswer(`dialed${dash}kitchen`), 'dialed-kitchen');
  }
});

test('non-breaking and narrow spaces become plain spaces', () => {
  assert.equal(normalizeAnswer('0.67 per PR'), '0.67 per PR');
});

test('everything else is left alone, so wrong answers still fail', () => {
  assert.equal(normalizeAnswer('atlas-flow: 0.36'), 'atlas-flow: 0.36');
  assert.doesNotMatch(normalizeAnswer('dialed kitchen'), /dialed-kitchen/);
});

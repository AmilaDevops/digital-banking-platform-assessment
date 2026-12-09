import { test } from 'node:test';
import assert from 'node:assert/strict';
import { formatRate } from '../src/format.js';

test('formats rates to two decimals', () => {
  assert.equal(formatRate('4.25'), '4.25% p.a.');
  assert.equal(formatRate('5'), '5.00% p.a.');
});

test('handles bad input', () => {
  assert.equal(formatRate('abc'), 'n/a');
});

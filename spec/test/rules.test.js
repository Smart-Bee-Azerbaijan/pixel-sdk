import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import Ajv2020 from 'ajv/dist/2020.js';
import { parseRules, applyRules, fraction, olderThan, LIMITS } from '../rules.mjs';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const load = (p) => JSON.parse(readFileSync(join(root, p), 'utf8'));
const vectors = load('vectors/rules.json');
const ajv = new Ajv2020({ allErrors: true, strict: true, strictRequired: false });
const validateConfig = ajv.compile(load('schema/config.v1.schema.json'));

/** The SDK-visible shape of an applied event, as the vectors write it. */
const normal = (e) => ({ name: e.name, ...(e.props ? { props: e.props } : {}), ...(e.origin && e.origin !== 'code' ? { origin: e.origin } : {}), ...(e.rule_id ? { rule_id: e.rule_id } : {}) });

test('rules vectors: the reference implementation reproduces every case', () => {
  assert.ok(vectors.cases.length >= 25);
  for (const c of vectors.cases) {
    const rules = parseRules(c.rules, c.sdk || '1.2.0');
    const got = applyRules(rules, { name: c.event.name, props: c.event.props || null, origin: c.event.origin || 'code' }, { platform: c.platform || 'ios', anonId: c.anon_id || 'anon' });
    assert.deepEqual(got.events.map(normal), c.expected, c.name);
  }
});

test('fraction is the FNV-1a of the key-level sample (same values as the web tracker)', () => {
  assert.equal(fraction(''), 0x811c9dc5 / 4294967296);
  assert.ok(fraction('anon-0|half') < 0.5);
  assert.ok(fraction('anon-3|half') >= 0.5);
});

test('min_sdk comparison is numeric per part', () => {
  assert.equal(olderThan('1.2.0', '1.10.0'), true);
  assert.equal(olderThan('1.10.0', '1.2.0'), false);
  assert.equal(olderThan('1.2.0', '1.2.0'), false);
});

test('config schema accepts a valid rule list and rejects malformed rules', () => {
  const base = { v: 1, key: 'k7m2x9qa4t', rev: 1, enabled: true };
  const valid = vectors.cases.find((c) => c.name.startsWith('emit with copied props')).rules;
  assert.equal(validateConfig({ ...base, rules: valid }), true, JSON.stringify(validateConfig.errors));
  for (const bad of [
    [{ type: 'drop' }],
    [{ id: 'a', type: 'uppercase' }],
    [{ id: 'a', type: 'drop', when: { weekday: 'mon' } }],
    [{ id: 'a', type: 'drop', when: { prop: { x: { eq: 1, gt: 0 } } } }],
    [{ id: 'a', type: 'sample', rate: 2 }],
    [{ id: 'a', type: 'set', props: { nested: { a: 1 } } }],
    [{ id: 'a', type: 'emit', name: '1bad' }],
    Array.from({ length: 201 }, (_, i) => ({ id: `r${i}`, type: 'drop' })),
  ]) {
    assert.equal(validateConfig({ ...base, rules: bad }), false, JSON.stringify(bad).slice(0, 80));
  }
});

test('limits match the specification', () => {
  assert.deepEqual(LIMITS, { rules: 200, names: 50, propKeys: 10, inValues: 50, constants: 20, constantChars: 256, emits: 10, ruleChars: 4096, listChars: 131072 });
});

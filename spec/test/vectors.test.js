import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { createHash, createPublicKey, verify as cryptoVerify } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import Ajv2020 from 'ajv/dist/2020.js';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const load = (p) => JSON.parse(readFileSync(join(root, p), 'utf8'));

const ajv = new Ajv2020({ allErrors: true, strict: true, strictRequired: false });
const validateBatch = ajv.compile(load('schema/batch.v1.schema.json'));
const validateConfig = ajv.compile(load('schema/config.v1.schema.json'));

const validFiles = readdirSync(join(root, 'vectors/valid'));
const invalidFiles = readdirSync(join(root, 'vectors/invalid'));

test('vektorlar mövcuddur', () => {
  assert.ok(validFiles.length >= 4);
  assert.ok(invalidFiles.length >= 12);
});

for (const file of validFiles) {
  test(`valid/${file} sxemdən keçir`, () => {
    const { batch } = load(`vectors/valid/${file}`);
    assert.equal(validateBatch(batch), true, JSON.stringify(validateBatch.errors, null, 2));
  });
}

for (const file of invalidFiles) {
  test(`invalid/${file} rədd olunur`, () => {
    const { batch } = load(`vectors/invalid/${file}`);
    assert.equal(validateBatch(batch), false);
  });
}

test('susmaya görə konfiq sxemdən keçir', () => {
  assert.equal(validateConfig(load('vectors/config-default.json')), true, JSON.stringify(validateConfig.errors));
});

test('konfiqdə naməlum sahə rədd olunmur', () => {
  assert.equal(validateConfig({ ...load('vectors/config-default.json'), future: 1 }), true);
});

// Normallaşdırma qaydalarının istinad tətbiqi (PROTOCOL.md, 6.1).
const normEmail = (s) => s.trim().toLowerCase();
const normPhone = (s) => s.replace(/[^0-9]/g, '');
const sha256 = (s) => createHash('sha256').update(s, 'utf8').digest('hex');

test('e-poçt və telefon: normallaşdırma və SHA-256', () => {
  const v = load('vectors/hashing.json');
  for (const { input, normalized, sha256: expected } of v.email) {
    assert.equal(normEmail(input), normalized);
    assert.equal(sha256(normEmail(input)), expected);
  }
  for (const { input, normalized, sha256: expected } of v.phone) {
    assert.equal(normPhone(input), normalized);
    assert.equal(sha256(normPhone(input)), expected);
  }
});

// Ortaq təmizləmə vektorları: gözlənilən dəyərlər veb tracker-in nəticəsidir (tracker/test/vectors.test.js) və eyni
// fayllar Android (SanitizeVectorsTest.kt) və iOS (SanitizeVectorsTests.swift) testlərində işlədilir. Burada yalnız
// faylların quruluşu yoxlanır ki, yarımçıq və ya gözlənilən dəyəri olmayan giriş repo-ya düşməsin.
const sanitizeFiles = {
  'sanitize-url.json': { min: 60, check: (c) => typeof c.url === 'string' && typeof c.expected === 'string' && c.url.length <= 4096 && c.expected.length <= 2048 },
  // kind: label — ekran adı / səhifə başlığı: giriş və gözlənilən dəyər mətndir.
  'sanitize-props.json': { min: 40, check: (c) => (c.kind === 'label' ? typeof c.input === 'string' && typeof c.expected === 'string' :
    (c.kind === 'props' || c.kind === 'traits') && isObject(c.input) && (c.expected === null || isObject(c.expected))) },
  'identity.json': { min: 25, check: (c) => typeof c.input === 'string' && (c.expected === null || (typeof c.expected === 'string' && c.expected.length > 0 && c.expected.length <= 128)) },
  'campaign.json': { min: 20, check: (c) => typeof c.url === 'string' && (c.expected === null || (isObject(c.expected) && Object.values(c.expected).every((v) => typeof v === 'string' && v.length > 0 && v.length <= 512))) },
};
function isObject(v) {
  return v !== null && typeof v === 'object' && !Array.isArray(v);
}

for (const [file, { min, check }] of Object.entries(sanitizeFiles)) {
  test(`vectors/${file}: quruluş`, () => {
    const data = load(`vectors/${file}`);
    assert.equal(typeof data.description, 'string');
    assert.ok(Array.isArray(data.cases) && data.cases.length >= min, `ən azı ${min} giriş`);
    const names = new Set();
    for (const c of data.cases) {
      assert.ok(typeof c.name === 'string' && c.name.length > 0, 'ad boşdur');
      assert.ok(!names.has(c.name), `ad təkrarlanır: ${c.name}`);
      names.add(c.name);
      assert.ok('expected' in c, `expected yoxdur: ${c.name}`);
      assert.ok(check(c), `yararsız giriş: ${c.name}`);
      if ('ads' in c) assert.equal(typeof c.ads, 'boolean', c.name);
      if ('strip' in c) assert.ok(Array.isArray(c.strip) && c.strip.every((s) => typeof s === 'string'), c.name);
    }
  });
}

test('vectors/identity.json və sanitize-props.json: hash-lər hashing.json ilə eyni normallaşdırmadan alınır', () => {
  const identity = load('vectors/identity.json').cases;
  const byInput = (input) => identity.find((c) => c.input === input).expected;
  assert.equal(byInput('user@example.com'), sha256('user@example.com'));
  assert.equal(byInput('  user@example.com\t\n'), sha256('user@example.com'));
  assert.equal(byInput('User.Test@Example.COM'), sha256(normEmail('User.Test@Example.COM')));
  assert.equal(byInput('+994 (50) 123-45-67'), sha256(normPhone('+994 (50) 123-45-67')));
  const traits = load('vectors/sanitize-props.json').cases.find((c) => c.kind === 'traits' && c.input.email === '  User@Example.COM ');
  assert.equal(traits.expected.email_sha256, sha256('user@example.com'));
  assert.equal(traits.expected.phone_sha256, sha256('994501234567'));
});

// SKAdNetwork postback vectors (PROTOCOL.md 11.1): Apple's documented example postbacks and derived negatives. The
// signatures are recomputed here with Node's crypto and Apple's P-256 key from the file itself: no network, no server.
test('vectors/skan-postbacks.json: quruluş və imzalar', () => {
  const data = load('vectors/skan-postbacks.json');
  assert.equal(typeof data.description, 'string');
  assert.equal(data.separator, '\u2063');
  const pub = createPublicKey({ key: Buffer.from(data.public_key_p256_spki_base64, 'base64'), format: 'der', type: 'spki' });
  assert.equal(pub.asymmetricKeyDetails.namedCurve, 'prime256v1');
  for (const v of ['2.0', '2.1', '2.2', '3.0', '4.0']) assert.ok(Array.isArray(data.signed_fields[v]) && data.signed_fields[v][0] === 'version', v);
  const signedString = (p) => {
    const fields = data.signed_fields[p.version];
    if (!fields) return null;
    const parts = [];
    for (const f of fields) {
      const opt = f.endsWith('?');
      const name = opt ? f.slice(0, -1) : f;
      if (!(name in p)) { if (opt) continue; return null; }
      parts.push(String(p[name]));
    }
    return parts.join(data.separator);
  };
  const verifies = (p) => {
    const s = signedString(p);
    if (s === null || typeof p['attribution-signature'] !== 'string') return false;
    try { return cryptoVerify('sha256', Buffer.from(s, 'utf8'), { key: pub, dsaEncoding: 'der' }, Buffer.from(p['attribution-signature'], 'base64')); } catch { return false; }
  };
  assert.ok(Array.isArray(data.cases) && data.cases.length >= 10, 'ən azı 10 giriş');
  const names = new Set();
  let apple = 0;
  for (const c of data.cases) {
    assert.ok(typeof c.name === 'string' && c.name.length > 0, 'ad boşdur');
    assert.ok(!names.has(c.name), `ad təkrarlanır: ${c.name}`);
    names.add(c.name);
    assert.ok(isObject(c.postback) && isObject(c.expected), c.name);
    assert.ok(typeof c.source === 'string' || (c.synthetic === true && typeof c.derived_from === 'string'), c.name);
    assert.equal(signedString(c.postback), c.signed_string, `signed_string: ${c.name}`);
    assert.ok(JSON.stringify(c.postback).length <= 4096, `4 KB həddi: ${c.name}`);
    if (c.source) {
      apple += 1;
      assert.equal(verifies(c.postback), true, `Apple nümunəsi imzalanmış açarla yoxlanmalıdır: ${c.name}`);
      assert.equal(c.expected.signature_valid, true, c.name);
    }
    if (c.expected.signature_valid === true || c.expected.signature_valid === false) assert.equal(verifies(c.postback), c.expected.signature_valid, c.name);
    if (c.expected.signature_valid === null) assert.equal(data.signed_fields[c.postback.version], undefined, `null yalnız naməlum versiya üçün: ${c.name}`);
    if (c.expected.stored === false) assert.ok(c.postback.version === '1.0' || !('transaction-id' in c.postback) || !('app-id' in c.postback) || !('ad-network-id' in c.postback), c.name);
  }
  assert.ok(apple >= 5, 'Apple-ın beş sənədləşmiş nümunəsi');
});

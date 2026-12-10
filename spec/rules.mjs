// Reference implementation of the event rules of PROTOCOL.md 8.1 (SDK 1.2+).
// It is the source of truth for vectors/rules.json: every SDK must produce the same events from the same rules.
// No dependencies; plain ESM. `parseRules` mirrors what an SDK does when it reads the configuration (skips a rule
// it does not fully understand), `applyRules` what it does for one event about to be queued. The props given to
// `applyRules` are the parameters as the SDK will send them (after the cleaning of 6.1); the SDK cleans the result again.

export const RULE_TYPES = ['drop', 'rename', 'set', 'unset', 'move', 'sample', 'emit'];
export const NAME_RE = /^[A-Za-z][A-Za-z0-9_]{0,63}$/;
export const PROP_KEY_RE = /^[A-Za-z0-9_][A-Za-z0-9_.-]{0,63}$/;
export const RULE_ID_RE = /^[A-Za-z0-9_.:-]{1,64}$/;
export const SEMVER_RE = /^\d{1,9}\.\d{1,9}\.\d{1,9}$/;
export const PLATFORMS = ['android', 'ios', 'web'];
export const ORIGINS = ['code', 'auto'];
export const OPERATORS = ['eq', 'in', 'exists', 'gt', 'gte', 'lt', 'lte', 'prefix'];
export const LIMITS = { rules: 200, names: 50, propKeys: 10, inValues: 50, constants: 20, constantChars: 256, emits: 10, ruleChars: 4096, listChars: 131072 };
/** Keys that are never accepted as parameter keys (prototype pollution in JavaScript consumers). */
export const BAD_KEYS = new Set(['__proto__', 'constructor', 'prototype']);
export const isPropKey = (key) => typeof key === 'string' && PROP_KEY_RE.test(key) && !BAD_KEYS.has(key);

const isObject = (v) => v !== null && typeof v === 'object' && !Array.isArray(v);
const isNumber = (v) => typeof v === 'number' && Number.isFinite(v);
const isConstant = (v) => (typeof v === 'string' && v.length <= LIMITS.constantChars) || isNumber(v) || typeof v === 'boolean';
const isScalar = (v) => typeof v === 'string' || isNumber(v) || typeof v === 'boolean';
/** A parameter counts as present only with a non-null value (PROTOCOL.md 8.1: a missing parameter or `null` holds only for `exists: false`). */
const has = (props, key) => props !== null && props !== undefined && Object.prototype.hasOwnProperty.call(props, key) && props[key] !== undefined && props[key] !== null;

/** FNV-1a 32 bit over UTF-16 code units, like the key-level `sample` (PROTOCOL.md 8). */
export function fraction(text) {
  let hash = 0x811c9dc5;
  for (let i = 0; i < text.length; i++) {
    hash ^= text.charCodeAt(i);
    hash = Math.imul(hash, 0x01000193) >>> 0;
  }
  return hash / 4294967296;
}

/** `a` is older than `b` (both `x.y.z`). */
export function olderThan(a, b) {
  const pa = a.split('.').map(Number);
  const pb = b.split('.').map(Number);
  for (let i = 0; i < 3; i++) {
    if (pa[i] !== pb[i]) return pa[i] < pb[i];
  }
  return false;
}

function names(value, limit) {
  const list = Array.isArray(value) ? value : [value];
  if (list.length === 0 || list.length > limit) return null;
  if (!list.every((n) => typeof n === 'string' && NAME_RE.test(n))) return null;
  return list;
}

function constants(value, min) {
  if (!isObject(value)) return null;
  const keys = Object.keys(value);
  if (keys.length < min || keys.length > LIMITS.constants) return null;
  for (const key of keys) {
    if (!isPropKey(key) || !isConstant(value[key])) return null;
  }
  return { ...value };
}

function keyList(value) {
  if (!Array.isArray(value) || value.length < 1 || value.length > LIMITS.constants) return null;
  if (!value.every(isPropKey)) return null;
  return [...value];
}

/** The condition of a rule; null when it is not understood. */
function condition(when) {
  if (when === undefined) return {};
  if (!isObject(when)) return null;
  const out = {};
  for (const [member, value] of Object.entries(when)) {
    if (member === 'event') {
      const list = names(value, LIMITS.names);
      if (!list) return null;
      out.event = list;
    } else if (member === 'platform') {
      const list = Array.isArray(value) ? value : [value];
      if (list.length === 0 || !list.every((p) => PLATFORMS.includes(p))) return null;
      out.platform = list;
    } else if (member === 'origin') {
      if (!ORIGINS.includes(value)) return null;
      out.origin = value;
    } else if (member === 'prop') {
      if (!isObject(value)) return null;
      const keys = Object.keys(value);
      if (keys.length === 0 || keys.length > LIMITS.propKeys) return null;
      out.prop = {};
      for (const key of keys) {
        const test = value[key];
        if (!isPropKey(key) || !isObject(test)) return null;
        const ops = Object.keys(test);
        if (ops.length !== 1 || !OPERATORS.includes(ops[0])) return null;
        const op = ops[0];
        const arg = test[op];
        if (op === 'eq' && !isScalar(arg)) return null;
        if (op === 'in' && !(Array.isArray(arg) && arg.length >= 1 && arg.length <= LIMITS.inValues && arg.every(isScalar))) return null;
        if (op === 'exists' && typeof arg !== 'boolean') return null;
        if (['gt', 'gte', 'lt', 'lte'].includes(op) && !isNumber(arg)) return null;
        if (op === 'prefix' && typeof arg !== 'string') return null;
        out.prop[key] = { op, arg };
      }
    } else {
      return null;
    }
  }
  return out;
}

/**
 * One raw rule → a normalised rule, or null when an SDK must skip it (PROTOCOL.md 8.1 "Validation").
 * `sdk` / `platform`: the SDK's own version and platform (the `min_sdk` filter and nothing else; `when.platform`
 * is evaluated at apply time so that the same parsed list can be tested on every platform).
 */
export function parseRule(raw, sdk) {
  if (!isObject(raw)) return null;
  if (JSON.stringify(raw).length > LIMITS.ruleChars) return null;
  let id;
  if (typeof raw.id === 'string' && RULE_ID_RE.test(raw.id)) id = raw.id;
  else if (Number.isSafeInteger(raw.id)) id = String(raw.id);
  else return null;
  if (!RULE_TYPES.includes(raw.type)) return null;
  if (raw.min_sdk !== undefined) {
    if (typeof raw.min_sdk !== 'string' || !SEMVER_RE.test(raw.min_sdk)) return null;
    if (sdk && olderThan(sdk, raw.min_sdk)) return null;
  }
  const when = condition(raw.when);
  if (when === null) return null;
  const rule = { id, type: raw.type, when };
  switch (raw.type) {
    case 'drop':
      break;
    case 'rename':
      if (typeof raw.to !== 'string' || !NAME_RE.test(raw.to)) return null;
      rule.to = raw.to;
      break;
    case 'set': {
      const props = constants(raw.props, 1);
      if (!props) return null;
      if (raw.keep !== undefined && typeof raw.keep !== 'boolean') return null;
      rule.props = props;
      rule.keep = raw.keep === true;
      break;
    }
    case 'unset': {
      const keys = keyList(raw.props);
      if (!keys) return null;
      rule.props = keys;
      break;
    }
    case 'move':
      if (!isPropKey(raw.from) || !isPropKey(raw.to)) return null;
      rule.from = raw.from;
      rule.to = raw.to;
      break;
    case 'sample':
      if (!isNumber(raw.rate) || raw.rate < 0 || raw.rate > 1) return null;
      rule.rate = raw.rate;
      break;
    case 'emit': {
      if (typeof raw.name !== 'string' || !NAME_RE.test(raw.name)) return null;
      if (raw.props !== undefined) {
        const props = constants(raw.props, 0);
        if (!props) return null;
        rule.props = props;
      } else rule.props = {};
      if (raw.copy_props !== undefined && typeof raw.copy_props !== 'boolean') return null;
      rule.name = raw.name;
      rule.copyProps = raw.copy_props === true;
      break;
    }
    default:
      return null;
  }
  return rule;
}

/** The list as an SDK keeps it: rules it understands, in order, at most LIMITS.rules; duplicates of an id keep the first. */
export function parseRules(raw, sdk) {
  if (!Array.isArray(raw)) return [];
  const out = [];
  const seen = new Set();
  for (const item of raw.slice(0, LIMITS.rules)) {
    const rule = parseRule(item, sdk);
    if (!rule || seen.has(rule.id)) continue;
    seen.add(rule.id);
    out.push(rule);
  }
  return out;
}

function holds(test, present, value) {
  switch (test.op) {
    case 'exists':
      return present === test.arg;
    case 'eq':
      return present && equal(value, test.arg);
    case 'in':
      return present && test.arg.some((v) => equal(value, v));
    case 'gt':
      return present && isNumber(value) && value > test.arg;
    case 'gte':
      return present && isNumber(value) && value >= test.arg;
    case 'lt':
      return present && isNumber(value) && value < test.arg;
    case 'lte':
      return present && isNumber(value) && value <= test.arg;
    case 'prefix':
      return present && typeof value === 'string' && value.startsWith(test.arg);
    default:
      return false;
  }
}

/** `eq`: strings and booleans exactly, numbers numerically; a number never equals a string. */
function equal(value, expected) {
  if (isNumber(value) && isNumber(expected)) return value === expected;
  if (typeof value !== typeof expected) return false;
  return value === expected;
}

function matches(rule, event, platform) {
  const w = rule.when;
  if (w.event && !w.event.includes(event.name)) return false;
  if (w.platform && !w.platform.includes(platform)) return false;
  if (w.origin && w.origin !== event.origin) return false;
  if (w.prop) {
    const props = event.props || {};
    for (const [key, test] of Object.entries(w.prop)) {
      const present = has(props, key);
      if (!holds(test, present, props[key])) return false;
    }
  }
  return true;
}

/**
 * Runs the parsed rules over one event about to be queued.
 * @param rules parsed list (`parseRules`)
 * @param event `{ name, props (object | null), origin ('code' | 'auto') }` — props before the cleaning of 6.1
 * @param ctx `{ platform, anonId }`
 * @returns `{ events: [...] }` in queue order: the event itself first unless dropped, then the emitted ones
 *   (`{ name, props, origin, rule_id }`), at most LIMITS.emits of them.
 */
export function applyRules(rules, event, ctx) {
  let name = event.name;
  let props = event.props ? { ...event.props } : null;
  const origin = event.origin || 'code';
  const emitted = [];
  let dropped = false;
  for (const rule of rules) {
    if (!matches(rule, { name, props, origin }, ctx.platform)) continue;
    switch (rule.type) {
      case 'drop':
        dropped = true;
        break;
      case 'rename':
        name = rule.to;
        break;
      case 'set':
        props = props || {};
        for (const [key, value] of Object.entries(rule.props)) {
          if (rule.keep && has(props, key)) continue;
          props[key] = value;
        }
        break;
      case 'unset':
        if (props) for (const key of rule.props) delete props[key];
        break;
      case 'move':
        // Same key: nothing to move (the value stays).
        if (rule.from !== rule.to && has(props, rule.from)) {
          props[rule.to] = props[rule.from];
          delete props[rule.from];
        }
        break;
      case 'sample':
        if (!(fraction(`${ctx.anonId}|${rule.id}`) < rule.rate)) dropped = true;
        break;
      case 'emit': {
        if (emitted.length >= LIMITS.emits) break;
        const out = rule.copyProps && props ? { ...props } : {};
        for (const [key, value] of Object.entries(rule.props)) out[key] = value;
        emitted.push({ name: rule.name, props: Object.keys(out).length ? out : null, origin: 'rule', rule_id: rule.id });
        break;
      }
      default:
        break;
    }
    if (dropped) break;
  }
  const events = [];
  if (!dropped) events.push({ name, props: props && Object.keys(props).length ? props : null, origin });
  return { events: events.concat(emitted) };
}

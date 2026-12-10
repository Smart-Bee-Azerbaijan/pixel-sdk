'use strict';

// The React Native API of SmartBee Pixel. It holds no logic of its own: every call is forwarded to the native SDK.
// Written as CommonJS on purpose, so that Metro, Jest and CommonJS TypeScript consumers load it without a build step.

/** The project key format (spec/PROTOCOL.md, section 2). */
const KEY_RE = /^[a-z0-9]{8,16}$/;

/** The native event that carries the deferred deep link as `{ deepLink, method }` (the same name in both native bridges). */
const DEFERRED_DEEP_LINK_EVENT = 'SmartBeeDeferredDeepLink';

/** Returns a plain JSON object that can cross the bridge, or null when the value cannot be converted. */
function jsonObject(value) {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return null;
  try {
    // Functions, undefined and infinite / NaN numbers are dropped, a Date becomes an ISO string,
    // a circular reference or a BigInt throws (the whole object is then dropped).
    const copy = JSON.parse(JSON.stringify(value, (_key, item) => (typeof item === 'number' && !Number.isFinite(item) ? undefined : item)));
    return copy && typeof copy === 'object' && !Array.isArray(copy) ? copy : null;
  } catch (_error) {
    return null;
  }
}

/**
 * Creates the API object. The dependencies are injected so that the logic can be tested without React Native.
 *
 * @param {object|null|undefined} native the native module (`NativeModules.SmartBeePixel`)
 * @param {object} [deps]
 * @param {(message: string) => void} [deps.warn] receives warnings (normally `console.warn`)
 * @param {boolean} [deps.dev] development build (`__DEV__`): argument mistakes and swallowed errors are reported through `warn`
 * @param {string} [deps.version] the wrapper version
 * @param {string} [deps.platform] `Platform.OS`
 * @param {{ getInitialURL(): Promise<string|null>, addEventListener(type: string, handler: (event: { url: string }) => void): unknown }} [deps.linking]
 * @param {() => ({ addListener(type: string, handler: (body: unknown) => void): { remove(): void } } | null)} [deps.emitter]
 *   creates the event emitter of the native module (`new NativeEventEmitter(NativeModules.SmartBeePixel)`); called on the
 *   first `onDeferredDeepLink(fn)` at the earliest
 */
function createSmartBee(native, deps) {
  const d = deps && typeof deps === 'object' ? deps : {};
  const warn = typeof d.warn === 'function' ? d.warn : () => {};
  const dev = d.dev === true;
  const version = typeof d.version === 'string' ? d.version : '';
  const platform = typeof d.platform === 'string' ? d.platform : '';
  const linking = d.linking || null;
  const makeEmitter = typeof d.emitter === 'function' ? d.emitter : null;

  let missingWarned = false;
  let initCalled = false;
  let linksWatched = false;

  // The deferred deep link of a tracking-link install (spec/PROTOCOL.md, section 10.5). The native bridge registers with
  // the native SDK as soon as it exists and keeps a link that arrives before JavaScript listens; on the first
  // onDeferredDeepLink(fn) this side subscribes to the native event and asks for that stored link once. A link that
  // reaches JavaScript while no listener is set waits here for the next one.
  let linkListener = null;
  let linkSubscription = null;
  let bufferedLink = null;

  /** Native methods that the linked native module lacks and that were already reported (see `outdated`). */
  const outdatedWarned = new Set();

  /** A warning that must never break the app, even when the logger itself throws. */
  function say(message) {
    try {
      warn('[SmartBee] ' + message);
    } catch (_error) {
      // Nothing else can be done.
    }
  }

  /** Integration mistakes and swallowed errors: reported in development builds only. */
  function debug(message) {
    if (dev) say(message);
  }

  function available(method) {
    if (native && typeof native[method] === 'function') return true;
    if (!missingWarned) {
      missingWarned = true;
      say(
        'the native module is not linked, so every call is a no-op. This is expected in Expo Go, on the web and in Jest; ' +
          'in an app, rebuild it after installing the package (run "pod install" for iOS).'
      );
    }
    return false;
  }

  /**
   * `true` when the native module is linked but predates `method` (the JavaScript package was updated without
   * rebuilding the app): one specific warning per method instead of the generic "not linked" one.
   */
  function outdated(method, what) {
    if (!native || typeof native.start !== 'function' || typeof native[method] === 'function') return false;
    if (!outdatedWarned.has(method)) {
      outdatedWarned.add(method);
      say(what + ' needs the native module of this package version; rebuild the app (run "pod install" for iOS).');
    }
    return true;
  }

  // A missing native module or a throwing native call never breaks the app.
  function call(method, ...args) {
    try {
      if (!available(method)) return undefined;
      return native[method](...args);
    } catch (error) {
      debug(method + ' failed: ' + (error && error.message ? error.message : String(error)));
      return undefined;
    }
  }

  /** A non-empty string, or null (with a development warning) for anything else. */
  function name(value, what) {
    if (typeof value === 'string' && value !== '') return value;
    debug(what + ' must be a non-empty string; the call is ignored');
    return null;
  }

  /** Optional properties: an object is cleaned, null / undefined is fine, anything else is dropped with a warning. */
  function props(value, what) {
    if (value === null || value === undefined) return null;
    const cleaned = jsonObject(value);
    if (cleaned === null) debug(what + ' must be a plain JSON-serializable object; it is dropped');
    return cleaned;
  }

  /**
   * Consent fails closed: a purpose that is not an explicit boolean is treated as `false`.
   * Returns null when `value` is not an object at all.
   */
  function closedConsent(value, where) {
    if (!value || typeof value !== 'object' || Array.isArray(value)) return null;
    const analytics = typeof value.analytics === 'boolean';
    const ads = typeof value.ads === 'boolean';
    if (!analytics || !ads) {
      say(where + ': consent needs boolean "analytics" and "ads"; the missing one is treated as false');
    }
    return { analytics: analytics ? value.analytics : false, ads: ads ? value.ads : false };
  }

  // In a wrapper the native SDK does not observe links itself (on iOS it cannot, on Android JavaScript starts after
  // the launch intent was delivered): on both platforms they are forwarded from React Native's Linking module.
  function watchLinks() {
    if (linksWatched || (platform !== 'ios' && platform !== 'android') || !linking || !native || typeof native.handleDeepLink !== 'function') return;
    linksWatched = true;
    // Linking.getInitialURL() keeps returning the launch link for as long as the process lives, also after a
    // JavaScript reload. The native side remembers which launch link was already reported and skips the repeat.
    const initial = typeof native.handleInitialLink === 'function' ? 'handleInitialLink' : 'handleDeepLink';
    try {
      Promise.resolve(linking.getInitialURL()).then(
        (url) => {
          if (typeof url === 'string' && url) call(initial, url);
        },
        () => {}
      );
      linking.addEventListener('url', (event) => {
        const url = event && event.url;
        if (typeof url === 'string' && url) call('handleDeepLink', url);
      });
    } catch (_error) {
      // Without Linking, links are simply not observed; handleDeepLink() still works.
    }
  }

  /** `{ deepLink, method }` with two non-empty strings, or null. */
  function linkOf(value) {
    if (!value || typeof value !== 'object') return null;
    const { deepLink, method } = value;
    if (typeof deepLink !== 'string' || deepLink === '' || typeof method !== 'string' || method === '') return null;
    return { deepLink, method };
  }

  /** Hands a link to the listener, or keeps it for the next one. */
  function deliverLink(value) {
    const link = linkOf(value);
    if (link === null) return;
    const listener = linkListener;
    if (listener === null) {
      bufferedLink = link;
      return;
    }
    bufferedLink = null;
    try {
      listener(link.deepLink, link.method);
    } catch (error) {
      debug('onDeferredDeepLink: the listener threw: ' + (error && error.message ? error.message : String(error)));
    }
  }

  function unwatchLink() {
    const subscription = linkSubscription;
    linkSubscription = null;
    if (subscription === null) return;
    try {
      subscription.remove();
    } catch (_error) {
      // The bridge then still counts a listener: a link comes as the event and waits here instead of in the bridge.
    }
  }

  /** Subscribes to the native event (once per registration) and fetches a link that arrived earlier. */
  function watchLink() {
    if (linkSubscription !== null) return;
    if (outdated('getPendingDeferredDeepLink', 'onDeferredDeepLink') || !available('getPendingDeferredDeepLink')) return;
    let subscription = null;
    try {
      const emitter = makeEmitter === null ? null : makeEmitter();
      if (emitter && typeof emitter.addListener === 'function') subscription = emitter.addListener(DEFERRED_DEEP_LINK_EVENT, deliverLink);
    } catch (error) {
      debug('onDeferredDeepLink: the event emitter is not available: ' + (error && error.message ? error.message : String(error)));
    }
    // Without the emitter only a link that arrived before this call can be fetched; `remove` keeps the bookkeeping uniform.
    linkSubscription = subscription && typeof subscription.remove === 'function' ? subscription : { remove() {} };
    // The bridge sees the subscription (addListener above) before this request: a link it received earlier is answered
    // here exactly once, a link it receives from now on comes as the event.
    Promise.resolve(call('getPendingDeferredDeepLink')).then(deliverLink, () => {});
  }

  return {
    /** The SDK version (the wrapper and the native cores it contains are released together). */
    sdkVersion: version,

    /**
     * Starts the SDK. Resolves to `true` when the call was handed to the native SDK, `false` otherwise; never rejects.
     * A repeated call is passed on to the native SDK, which only applies its more restrictive options.
     */
    init(key, options) {
      try {
        if (!available('start')) return Promise.resolve(false);
        if (typeof key !== 'string' || !KEY_RE.test(key)) {
          say('init: the key must match ^[a-z0-9]{8,16}$; the SDK is not started');
          return Promise.resolve(false);
        }
        if (options !== undefined && options !== null && (typeof options !== 'object' || Array.isArray(options))) {
          debug('init: options must be an object; defaults are used');
        }
        const o = options && typeof options === 'object' && !Array.isArray(options) ? options : {};
        let consent = null;
        if (o.consent !== undefined && o.consent !== null) {
          consent = closedConsent(o.consent, 'init');
          if (consent === null) {
            say('init: consent must be an object { analytics, ads }; both purposes are treated as false');
            consent = { analytics: false, ads: false };
          }
        }
        if (initCalled) {
          say(
            'init was already called. Initialise in one place: the key and options of the first call stay in effect, ' +
              'only stricter consent and collectAdvertisingId=false from this call are applied.'
          );
        }
        native.start(key, {
          debug: o.debug === true,
          autoEvents: o.autoEvents !== false,
          endpoint: typeof o.endpoint === 'string' && o.endpoint ? o.endpoint : null,
          consent,
          // Only an explicit `false` turns it off; anything else (absent, not a boolean) means the default `true`.
          collectAdvertisingId: o.collectAdvertisingId !== false,
          wrapperVersion: version,
        });
        initCalled = true;
        if (o.autoEvents !== false) watchLinks();
        return Promise.resolve(true);
      } catch (error) {
        debug('init failed: ' + (error && error.message ? error.message : String(error)));
        return Promise.resolve(false);
      }
    },

    /**
     * Records an event. `options.eventId` is your own id for de-duplication with server-side events; a finite number
     * (an order number) is sent as its decimal string, any other non-string value is dropped with a development warning.
     */
    track(eventName, eventProps, options) {
      const checked = name(eventName, 'track: the event name');
      if (checked === null) return;
      const raw = options && typeof options === 'object' ? options.eventId : undefined;
      let eventId = null;
      if (typeof raw === 'string') eventId = raw;
      else if (typeof raw === 'number' && Number.isFinite(raw)) eventId = String(raw);
      else if (raw !== undefined && raw !== null) debug('track: eventId must be a string or a finite number; it is dropped');
      call('track', checked, props(eventProps, 'track: props'), eventId);
    },

    /** Identifies the user. `email` and `phone` traits are hashed with SHA-256 on the device. */
    identify(userId, traits) {
      // A numeric id is accepted for convenience and sent as its decimal string.
      const id = typeof userId === 'number' && Number.isFinite(userId) ? String(userId) : userId;
      const checked = name(id, 'identify: the user id');
      if (checked === null) return;
      call('identify', checked, props(traits, 'identify: traits'));
    },

    /** Records a screen view. */
    screen(screenName, screenProps) {
      const checked = name(screenName, 'screen: the screen name');
      if (checked === null) return;
      call('screen', checked, props(screenProps, 'screen: props'));
    },

    /**
     * Changes and stores consent. A purpose that is not an explicit boolean is treated as `false` (with a warning);
     * a call without an object is ignored.
     */
    setConsent(consent) {
      const closed = closedConsent(consent, 'setConsent');
      if (closed === null) {
        say('setConsent: expected an object { analytics, ads }; the call is ignored');
        return;
      }
      call('setConsent', closed.analytics, closed.ads);
    },

    /** Sign-out: the user is cleared and a new anonymous id is generated. */
    reset() {
      call('reset');
    },

    /** Sends the queue now. */
    flush() {
      call('flush');
    },

    /**
     * Reports a deep link that opened the app. Links from React Native's `Linking` module are forwarded automatically
     * (unless `autoEvents` is `false`); use this for links that reach the app another way.
     */
    handleDeepLink(url) {
      const checked = name(url, 'handleDeepLink: the url');
      if (checked === null) return;
      call('handleDeepLink', checked);
    },

    /**
     * Registers the listener for the deferred deep link of an install that came from a tracking link (spec 10.5):
     * `listener(deepLink, method)`, called at most once per install, also when it is registered after the link arrived
     * (then right after registration, asynchronously). `null` removes it. The SDK does not open the link.
     */
    onDeferredDeepLink(listener) {
      try {
        if (listener === null || listener === undefined) {
          linkListener = null;
          unwatchLink();
          return;
        }
        if (typeof listener !== 'function') {
          debug('onDeferredDeepLink: expected a function or null; the call is ignored');
          return;
        }
        linkListener = listener;
        if (bufferedLink !== null) deliverLink(bufferedLink);
        watchLink();
      } catch (error) {
        debug('onDeferredDeepLink failed: ' + (error && error.message ? error.message : String(error)));
      }
    },

    /**
     * Sets the SKAdNetwork conversion value of this install (spec 11.3): `fine` 0–63, `coarse` 'low' | 'medium' | 'high'
     * or null, `lockWindow` false by default. iOS only: the values are forwarded to the native SDK as they are and judged
     * there (this side only requires `fine` to be a finite number, so that it can cross the bridge); on Android the
     * native method exists and does nothing. Resolves at once; never rejects.
     */
    updateConversionValue(fine, coarse, lockWindow) {
      try {
        if (typeof fine !== 'number' || !Number.isFinite(fine)) {
          debug('updateConversionValue: fine must be a finite number; the call is ignored');
          return Promise.resolve();
        }
        if (coarse !== undefined && coarse !== null && typeof coarse !== 'string') {
          debug('updateConversionValue: coarse must be a string or null; it is treated as absent');
        }
        if (!outdated('updateConversionValue', 'updateConversionValue')) {
          call('updateConversionValue', fine, typeof coarse === 'string' ? coarse : null, lockWindow === true);
        }
      } catch (error) {
        debug('updateConversionValue failed: ' + (error && error.message ? error.message : String(error)));
      }
      return Promise.resolve();
    },

    /** The current anonymous id; null when the SDK has not started yet or analytics consent is missing. */
    async getAnonymousId() {
      try {
        const value = await call('getAnonymousId');
        return typeof value === 'string' ? value : null;
      } catch (error) {
        debug('getAnonymousId failed: ' + (error && error.message ? error.message : String(error)));
        return null;
      }
    },
  };
}

exports.createSmartBee = createSmartBee;
exports.DEFERRED_DEEP_LINK_EVENT = DEFERRED_DEEP_LINK_EVENT;

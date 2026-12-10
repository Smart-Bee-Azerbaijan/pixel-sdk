/** Consent state for the two purposes the SDK distinguishes. */
export interface SmartBeeConsent {
  /** When `false` nothing is collected, stored or sent, and the queue and all identifiers are erased. */
  analytics: boolean;
  /** When `false` events are still sent, but no advertising / device identifier or click id leaves the device. */
  ads: boolean;
}

export interface SmartBeeOptions {
  /**
   * Consent stated by the app at start. When omitted, a choice stored by an earlier `setConsent` applies, and
   * otherwise the default of the key's remote configuration. When both this value and a stored choice exist, the
   * more restrictive one wins for each purpose.
   *
   * Consent fails closed: if the object is incomplete, the missing purpose is treated as `false`.
   */
  consent?: SmartBeeConsent;
  /** Verbose native logging (Logcat tag `SmartBee`, Xcode console prefix `[SmartBee]`). */
  debug?: boolean;
  /** `false` turns every automatic event off and stops the automatic forwarding of deep links. */
  autoEvents?: boolean;
  /** Base URL of the collection server; only for tests or a first-party proxy. */
  endpoint?: string;
  /**
   * Advertising identifier (Android: GAID; iOS: IDFA, together with the vendor identifier and the tracking
   * permission status). Default `true`: read only while advertising consent is given and, on iOS, sent only when the
   * user has authorized tracking (ATT). `false`: never read.
   */
  collectAdvertisingId?: boolean;
}

export type SmartBeeProps = Record<string, unknown>;

/**
 * How the server matched an install to the click on a tracking link: `referrer` is deterministic, `probabilistic` is a
 * match by IP address, device and time window that can be wrong.
 */
export type SmartBeeAttributionMethod = 'referrer' | 'probabilistic';

/** Receives the deferred deep link of a tracking-link install (spec/PROTOCOL.md, section 10.5). */
export type SmartBeeDeferredDeepLinkListener = (deepLink: string, method: SmartBeeAttributionMethod) => void;

/** The coarse SKAdNetwork conversion value (SKAdNetwork 4; iOS 16.1+). */
export type SmartBeeCoarseConversionValue = 'low' | 'medium' | 'high';

export interface SmartBeeApi {
  /** The SDK version (the wrapper and the native cores it contains are released together). */
  readonly sdkVersion: string;
  /**
   * Starts the SDK. Call it once, in one place, as early as possible.
   *
   * Resolves to `true` when the wrapper accepted the call and handed it to the native SDK (native module present,
   * key well-formed), and to `false` otherwise; it never rejects. `true` does not mean the SDK has finished starting
   * (start-up is asynchronous, so `getAnonymousId()` may still resolve to `null` right afterwards), nor that it will:
   * in a process of a multi-process Android app that is not the main process the SDK stays disabled.
   *
   * A repeated call does not restart the SDK or change the key; only the more restrictive parts of its options are
   * applied (purposes set to `false` in `consent`, and `collectAdvertisingId: false`), and a warning is logged.
   */
  init(key: string, options?: SmartBeeOptions): Promise<boolean>;
  /**
   * Records an event. A name that is not a non-empty string is ignored (with a warning in development builds).
   * `options.eventId` is your own id for de-duplication with server-side events (for example an order number); a
   * finite number is sent as its decimal string.
   */
  track(name: string, props?: SmartBeeProps | null, options?: { eventId?: string | number }): void;
  /**
   * Identifies the user. `email` and `phone` traits are hashed with SHA-256 on the device. A finite numeric id is
   * sent as its decimal string.
   */
  identify(userId: string | number, traits?: SmartBeeProps | null): void;
  /** Records a screen view. Call it from your navigation library's state-change listener. */
  screen(name: string, props?: SmartBeeProps | null): void;
  /**
   * Changes and stores consent. Fails closed: a purpose that is not an explicit boolean is treated as `false`
   * (with a warning). A call without an object is ignored.
   */
  setConsent(consent: SmartBeeConsent): void;
  /** Sign-out: the user is cleared and a new anonymous id and session are created. */
  reset(): void;
  /** Sends the queue now instead of waiting for the next periodic flush. */
  flush(): void;
  /**
   * Reports a deep link that opened the app. Links delivered by React Native's `Linking` module are forwarded
   * automatically unless `autoEvents` is `false`; call this for links that reach the app another way, or when
   * automatic events are off. Only `http`, `https` and `scheme://…` URLs up to 4096 characters are counted.
   */
  handleDeepLink(url: string): void;
  /**
   * The current anonymous id, or `null` when the SDK has not finished starting, analytics consent is missing or not
   * known yet, or the native module is not linked.
   */
  getAnonymousId(): Promise<string | null>;
  /**
   * Registers the listener for the deferred deep link of an install that came from a tracking link: the link as
   * configured on the tracking link (`/promo/summer`, an `https://` URL or `myapp://…`) and how the install was matched.
   * The native SDK hands the link out at most once per install and deletes it after delivery; the listener is called
   * when the link arrives or, when it is registered after that (also after a JavaScript reload), right after
   * registration, asynchronously. `null` removes the listener; a link that arrives while no listener is set waits for
   * the next one. The SDK does not open the link.
   */
  onDeferredDeepLink(listener: SmartBeeDeferredDeepLinkListener | null): void;
  /**
   * Sets the SKAdNetwork conversion value of this install (SDK 1.2+, spec/PROTOCOL.md 11.3). iOS only: `fine` is an
   * integer 0–63 (any other value: the native SDK does nothing, with a debug log), `coarse` is `'low'`, `'medium'` or
   * `'high'` (any other value counts as absent), `lockWindow` (default `false`) is applied on iOS 16.1+ and only
   * together with a coarse value. The values are forwarded to the native SDK as they are (no clamping; a lower fine
   * value is not refused) and reach the OS only: nothing is sent to the server and no event is created. The first call
   * registers the app with SKAdNetwork. On Android the call does nothing. Resolves at once; it never rejects.
   */
  updateConversionValue(fine: number, coarse?: SmartBeeCoarseConversionValue | null, lockWindow?: boolean): Promise<void>;
}

/** The version of this package. */
export const VERSION: string;
export const SmartBee: SmartBeeApi;
export default SmartBee;

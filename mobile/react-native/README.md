# SmartBee Pixel — React Native SDK

A thin wrapper over the native Android and iOS SDKs. It holds no logic of its own: every call is forwarded to the native core, a copy of which ships inside this package.

## Install

The package is **not on npm**. The only legitimate source is this repository: an `@smartbee/pixel` (or similarly named) package on a registry is not ours unless the README of this repository says it has been published. Build the tarball from a clone and install that:

```sh
git clone https://github.com/Smart-Bee-Azerbaijan/pixel-sdk.git
cd pixel-sdk/mobile/react-native && npm pack        # creates smartbee-pixel-1.0.0.tgz
cd /path/to/your/app && npm install /path/to/pixel-sdk/mobile/react-native/smartbee-pixel-1.0.0.tgz
cd ios && pod install
```

The native code is linked by React Native autolinking (the podspec in the package root, `android/build.gradle` and the `SmartBeePixelPackage` class are found by the React Native CLI); no `react-native.config.js` or manual linking is needed. Do not add the native SDK (`az.smartbee:pixel` or the `SmartBeePixel` Swift package) to the same app: this package already contains it.

## Usage

```ts
import SmartBee from '@smartbee/pixel';

const started = await SmartBee.init('YOUR_KEY');
SmartBee.track('Purchase', { value: 250, currency: 'AZN', order_id: 'A-1001' }, { eventId: 'order:A-1001' });
SmartBee.identify('user-42', { email: 'user@example.com' });   // the e-mail is hashed on the device
SmartBee.screen('Cart');
SmartBee.setConsent({ analytics: true, ads: false });
SmartBee.reset();
```

## API

| Method | Notes |
|---|---|
| `init(key, options?): Promise<boolean>` | Options: `consent`, `debug`, `autoEvents`, `endpoint`, `collectAdvertisingId`. |
| `track(name, props?, { eventId }?)` | `eventId`: a string; a finite number is sent as its decimal string. |
| `identify(userId, traits?)` | `userId`: a non-empty string; a finite number is sent as its decimal string. |
| `screen(name, props?)` | |
| `setConsent({ analytics, ads })` | |
| `reset()` · `flush()` | |
| `handleDeepLink(url)` | |
| `getAnonymousId(): Promise<string \| null>` | |
| `onDeferredDeepLink(listener \| null)` | `listener(deepLink, method)`, `method`: `'referrer'` or `'probabilistic'`; see [Install attribution](#install-attribution). |
| `updateConversionValue(fine, coarse?, lockWindow?): Promise<void>` | SDK 1.2+, iOS only (SKAdNetwork); resolves at once on Android; see [SKAdNetwork conversion values](#skadnetwork-conversion-values-ios-sdk-12). |
| `sdkVersion` · `VERSION` (named export) | The package version; the native cores inside it are released together with it. |

- **Initialise in one place**, once, as early as possible. `init` resolves to `true` when the wrapper accepted the call and handed it to the native SDK (native module present, key well-formed) and to `false` otherwise; it never rejects. `true` is not a statement about the native SDK itself: for example, in a process of a multi-process Android app that is not the main process the call is accepted but the SDK stays disabled there. A repeated `init` does not restart the SDK or change the key: it is passed on to the native SDK, which applies only its more restrictive options (purposes set to `false` in `consent`, `collectAdvertisingId: false`), and a warning is logged.
- **`await init()` does not mean "ready".** The native SDK starts asynchronously (and on a first launch without a stated consent it waits for the remote configuration), so `getAnonymousId()` may still resolve to `null` right after `init`. Calls made in the meantime are queued by the native SDK and are not lost.
- **Consent fails closed.** In `init({ consent })` and in `setConsent`, a purpose that is missing or is not a boolean is treated as `false`, with a warning: `{ analytics: true }` means `{ analytics: true, ads: false }`. `setConsent` without an object is ignored.
- **Nothing throws.** Every method swallows errors; in development builds (`__DEV__`) swallowed errors and argument mistakes (a name that is not a non-empty string, props that are not a plain object) are reported with `console.warn`. A call with an invalid name is ignored.
- **No native module** (Expo Go, web, Jest): one warning is logged and every call is a no-op; `init` resolves to `false`.
- `ScreenView` is not captured automatically: call `SmartBee.screen()` from your navigation library's state-change listener.
- **Deep links** are forwarded automatically on both platforms from React Native's `Linking` module (on iOS this needs the standard `RCTLinkingManager` set-up in `AppDelegate`). The launch link is reported once: a JavaScript reload does not report it again, and on Android neither does an Activity that the system recreates with its old intent (after a rotation, or when it is restored after the process was killed; for the latter a SHA-256 of the last reported launch link is kept on the device while analytics consent is given). With `autoEvents: false` links are not forwarded automatically; `SmartBee.handleDeepLink(url)` works in both modes, for links that reach the app another way. Only `http`, `https` and `scheme://…` URLs up to 4096 characters are counted.

## Testing your app with Jest

The package is plain CommonJS, so Jest loads it without extra `transformIgnorePatterns`. Without the native module it only logs one warning; to assert calls, use the bundled mock:

```js
jest.mock('@smartbee/pixel', () => require('@smartbee/pixel/jest/mock'));

import SmartBee from '@smartbee/pixel';
expect(SmartBee.track).toHaveBeenCalledWith('Purchase', expect.any(Object), { eventId: 'order:A-1001' });
```

## Advertising identifier (GAID / IDFA)

Collected and sent only while advertising consent (`consent.ads`) is given; when consent is withdrawn it is also removed from events that have not been sent yet.

- **Android (GAID):** the SDK does not bring Google's library itself. Add it to the app's `android/app/build.gradle`: `implementation 'com.google.android.gms:play-services-ads-identifier:18.2.0'` (without the library the GAID is simply not collected). The package adds the `com.google.android.gms.permission.AD_ID` permission to the manifest; the collection of the advertising ID must be declared in Google Play's "Data safety" form.
- **iOS (IDFA):** `Info.plist` must contain `NSUserTrackingUsageDescription` and the app must request the ATT permission itself (`ATTrackingManager.requestTrackingAuthorization`); the SDK never shows the permission prompt and sends the IDFA (and the vendor identifier) only when permission was granted.
- **Turning it off:** `SmartBee.init(key, { collectAdvertisingId: false })` — the identifier is never read. To remove the Android permission as well, add this to the app's `AndroidManifest.xml` (`<manifest>` must declare `xmlns:tools="http://schemas.android.com/tools"`):

```xml
<uses-permission android:name="com.google.android.gms.permission.AD_ID" tools:node="remove" />
```

## Install attribution

SDK 1.2+ ([spec/PROTOCOL.md](../../spec/PROTOCOL.md), section 10). A tracking link (`https://c.cdnsb.net/l/{slug}`, created in the admin panel) records the click and sends the visitor to the store. At the first launch the native SDK sends what the store hands over (Android: the Play install referrer, read only when the app adds `implementation 'com.android.installreferrer:installreferrer:2.2'` to `android/app/build.gradle`; iOS: the Apple Search Ads attribution token, nothing to add), the server links the install to the click and answers with the deep link the click carried. Nothing here is required for ordinary event collection; what exactly is sent is described in the READMEs of the [Android](../android/README.md#install-attribution) and [iOS](../ios/README.md#install-attribution) SDKs.

- **`onDeferredDeepLink(listener)`** registers the listener that receives that link: `listener(deepLink, method)`, where `deepLink` is the link as configured on the tracking link (`/promo/summer`, an `https://` URL or `myapp://promo/summer`) and `method` is `'referrer'` (deterministic) or `'probabilistic'` (a match by IP address and device within 24 hours, which can be wrong). The native SDK hands the link out at most once per install and deletes it after delivery; it is not delivered again after a restart, `reset()` or a consent change. The listener is called on the JavaScript thread when the link arrives or, when it is registered after that, right after registration (asynchronously). `null` removes the listener; a link that arrives while no listener is set waits for the next one. The SDK does not open the link: navigate yourself, and pass the URL to `handleDeepLink` if you want a `DeepLinkOpen` event for it.
- **How the wrapper hands it over.** The native bridge registers with the native SDK when the native module is created (at the latest on `init`, before the native SDK starts) and keeps the link until JavaScript takes it. The wrapper owns that registration: do not call the native `SmartBee.onDeferredDeepLink` from your own Kotlin or Swift code, the two would overwrite each other. On the first `onDeferredDeepLink(fn)` the JavaScript side subscribes to the bridge's `SmartBeeDeferredDeepLink` event and asks the bridge once for a link that arrived earlier (`getPendingDeferredDeepLink`); a link that arrives later comes as the event. `onDeferredDeepLink(null)` removes the subscription, and the next registration goes through the same two steps; so does a JavaScript reload, so a link that arrived while no JavaScript listener was subscribed is not lost. The link is held in the bridge's memory while it waits: if the process is killed before any `onDeferredDeepLink(fn)` call, it is gone (the native SDK has already deleted it). In development, a link that arrives in the very moment a JavaScript reload is tearing the old runtime down can be lost the same way.

```ts
SmartBee.onDeferredDeepLink((deepLink, method) => {
  // deepLink: '/promo/summer', 'https://shop.az/promo/summer' or 'myapp://promo/summer'
  // method: 'referrer' (deterministic) or 'probabilistic' (a guess)
  if (method === 'referrer') navigation.navigate(routeFor(deepLink));
});
SmartBee.onDeferredDeepLink(null);   // removes the listener
```

## SKAdNetwork conversion values (iOS, SDK 1.2+)

SKAdNetwork lets the advertised app attach a conversion value to the postback the installing device sends: a **fine** value 0–63 and, from SKAdNetwork 4, a **coarse** value `low` / `medium` / `high` ([spec/PROTOCOL.md](../../spec/PROTOCOL.md), section 11.3). The native iOS SDK sets it in two ways: this method, and the `skan` schema of the key's configuration, which maps events to values in the admin panel without an app update; the method and the schema share the remembered last values, and the schema never goes below them. Android has no SKAdNetwork: there the method exists and does nothing.

- **`updateConversionValue(fine, coarse?, lockWindow?)`** returns a promise of `void`: on iOS it is forwarded to the native SDK as it is, on Android it resolves at once and does nothing; it never rejects. `fine`: an integer 0–63 (any other value: the native SDK does nothing, with a debug log; the wrapper only requires a finite number, so that the value can cross the bridge). `coarse`: `'low'`, `'medium'` or `'high'`, optional (any other string counts as absent). `lockWindow`: default `false`; applied on iOS 16.1+ and only together with a coarse value, otherwise ignored. The values are passed to the OS as given (no clamping, a lower fine value is not refused). The native SDK calls `SKAdNetwork.updatePostbackConversionValue(_:coarseValue:lockWindow:completionHandler:)` on iOS 16.1+ (`updatePostbackConversionValue(_:completionHandler:)` when `coarse` is absent), `updatePostbackConversionValue(_:completionHandler:)` on 15.4–16.0 and `updateConversionValue(_:)` on 14.0–15.3; it does nothing below iOS 14.
- **Registration.** The first call (by this method or by the configuration's `skan` schema) registers the app with SKAdNetwork; without `skan` and without a call the app never registers and the device sends no postback for it. This is the default, and it is what an app that manages SKAdNetwork itself or through another SDK needs.
- **Consent and wire.** The call does not depend on `analytics` or `ads` consent or on the ATT status: it reaches the OS only; nothing is sent to the server, no event is created and the wire format does not change. It runs on the native SDK's queue, never blocks the main thread and returns nothing (the SDK cannot know whether the OS accepted the value); a call before `init` waits like other calls.
- **Receiving the postbacks.** To receive the SKAdNetwork postbacks that installing devices send to the app's developer, the iOS app's `Info.plist` sets `NSAdvertisingAttributionReportEndpoint` to `https://cdnsb.net` — the registrable domain (eTLD+1) of the collector's host, not `c.cdnsb.net`: Apple ignores subdomains and the device posts to `https://cdnsb.net/.well-known/skadnetwork/report-attribution/` ([spec/PROTOCOL.md](../../spec/PROTOCOL.md), section 11.1); the SDK has no part in that.

```ts
await SmartBee.updateConversionValue(20, 'high', true);   // resolves at once on Android
await SmartBee.updateConversionValue(5);                  // fine only; coarse absent, lockWindow false
```

## Supported versions

| | Supported | How it is verified in CI |
|---|---|---|
| React Native | 0.76 and newer (`peerDependencies`) | the Android bridge is compiled against React Native 0.76.9 |
| Android | `minSdk` 21 as a fallback; the app's `rootProject.ext` values (`minSdkVersion`, `compileSdkVersion`) win, and React Native itself requires a higher `minSdk` | as above |
| iOS | 13.0 in the podspec (React Native itself requires a newer iOS) | the Swift bridge is type-checked against a minimal stub of the React module |
| JavaScript | CommonJS, no build step | Node unit tests |

## Status

- The bridge is a classic native module (`RCTBridgeModule` / `ReactContextBaseJavaModule`). There is **no TurboModule spec or codegen configuration yet**. On the New Architecture the module is expected to load through React Native's interop layer for legacy modules; this has not been verified in CI.
- The iOS bridge is only type-checked against stubs; no example app is built for iOS in CI, and `pod lib lint` is not run.
- Not yet verified on physical devices.

## Development

- `android/src/main/java/az/smartbee/pixel/*.kt` and `ios/Core/*.swift` are copies of the native core; do not edit them, run `node mobile/sync-native.mjs` instead.
- Tests: `node --test`. Building the Android bridge: `./gradlew :rn-bridge:assembleDebug` in `mobile/android`.

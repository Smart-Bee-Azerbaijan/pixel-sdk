# SmartBee Pixel — Flutter SDK

A thin wrapper over the native Android and iOS SDKs. It holds no logic of its own: every call is forwarded to the native core, a copy of which ships inside this plugin.

## Install

The package is **not on pub.dev**. The only legitimate source is this repository: a `smartbee_pixel` package on a registry is not ours unless the README of this repository says it has been published. Use a git dependency pinned to a commit:

```yaml
dependencies:
  smartbee_pixel:
    git:
      url: https://github.com/Smart-Bee-Azerbaijan/pixel-sdk.git
      path: mobile/flutter
      ref: <full commit SHA>
```

Do not add the native SDK (`az.smartbee:pixel` or the `SmartBeePixel` Swift package) to the same app: this plugin already contains it.

## Usage

```dart
import 'package:smartbee_pixel/smartbee_pixel.dart';

final started = await SmartBee.init('YOUR_KEY');
SmartBee.track('Purchase', props: {'value': 250, 'currency': 'AZN', 'order_id': 'A-1001'}, eventId: 'order:A-1001');
SmartBee.identify('user-42', traits: {'email': 'user@example.com'});   // the e-mail is hashed on the device
SmartBee.screen('Cart');
SmartBee.setConsent(analytics: true, ads: false);
SmartBee.reset();
```

## API

| Method | Notes |
|---|---|
| `SmartBee.init(String key, {SmartBeeConsent? consent, bool debug, bool autoEvents, String? endpoint, bool collectAdvertisingId})` | `Future<bool>` |
| `SmartBee.track(String name, {Map<String, Object?>? props, String? eventId})` | |
| `SmartBee.identify(String userId, {Map<String, Object?>? traits})` | |
| `SmartBee.screen(String name, {Map<String, Object?>? props})` | |
| `SmartBee.setConsent({required bool analytics, required bool ads})` · `SmartBee.setConsentValue(SmartBeeConsent)` | |
| `SmartBee.reset()` · `SmartBee.flush()` | |
| `SmartBee.handleDeepLink(String url)` | |
| `SmartBee.getAnonymousId()` | `Future<String?>` |
| `SmartBee.onDeferredDeepLink(SmartBeeDeferredDeepLinkListener? listener)` | `listener(String deepLink, String method)`, `method`: `'referrer'` or `'probabilistic'`; see [Install attribution](#install-attribution). |
| `SmartBee.updateConversionValue(int fine, {String? coarse, bool lockWindow = false})` | `Future<void>`; SDK 1.2+, iOS only (SKAdNetwork), completes at once on Android; see [SKAdNetwork conversion values](#skadnetwork-conversion-values-ios-sdk-12). |
| `SmartBee.sdkVersion` · `SmartBee.version` | The package version; the native cores inside it are released together with it. |

- **Initialise in one place**, once, as early as possible. `init` completes with `true` when the plugin accepted the call and handed it to the native SDK (plugin registered, key well-formed) and with `false` otherwise; it never throws. `true` is not a statement about the native SDK itself: for example, in a process of a multi-process Android app that is not the main process the call is accepted but the SDK stays disabled there. A repeated `init` does not restart the SDK or change the key: it is passed on to the native SDK, which applies only its more restrictive options (purposes set to `false` in `consent`, `collectAdvertisingId: false`), and a warning is logged.
- **`await init()` does not mean "ready".** The native SDK starts asynchronously (and on a first launch without a stated consent it waits for the remote configuration), so `getAnonymousId()` may still complete with `null` right after `init`. Calls made in the meantime are queued by the native SDK and are not lost.
- **Consent fails closed.** `SmartBeeConsent` requires both purposes. For a loosely typed source (for example the answer of a consent platform) use `SmartBeeConsent.fromMap(map)`: a purpose that is missing or is not a `bool` becomes `false`. The native plugins apply the same rule.
- **Nothing throws.** Errors are swallowed; in debug builds they are printed with `debugPrint`. A call with an empty name is ignored. When the native plugin is not registered, one warning is printed and every call is a no-op.
- `ScreenView` is not captured automatically: call `SmartBee.screen()` from a `NavigatorObserver`.
- **Deep links** are not captured automatically on either platform: pass the URL (for example from the `app_links` package, both the launch link and links delivered to the running app) to `SmartBee.handleDeepLink(url)`, once per link. The plugin does not de-duplicate: if your link source hands out the launch link again (after a hot restart, or when Android recreates the Activity after the process was killed), skip the repeat in your app. Only `http`, `https` and `scheme://…` URLs up to 4096 characters are counted.

## Advertising identifier (GAID / IDFA)

Collected and sent only while advertising consent (`consent.ads`) is given; when consent is withdrawn it is also removed from events that have not been sent yet.

- **Android (GAID):** the SDK does not bring Google's library itself. Add it to the app's `android/app/build.gradle`: `implementation 'com.google.android.gms:play-services-ads-identifier:18.2.0'` (without the library the GAID is simply not collected). The plugin adds the `com.google.android.gms.permission.AD_ID` permission to the manifest; the collection of the advertising ID must be declared in Google Play's "Data safety" form.
- **iOS (IDFA):** `Info.plist` must contain `NSUserTrackingUsageDescription` and the app must request the ATT permission itself (`ATTrackingManager.requestTrackingAuthorization`, for example with the `app_tracking_transparency` package); the SDK never shows the permission prompt and sends the IDFA (and the vendor identifier) only when permission was granted.
- **Turning it off:** `SmartBee.init(key, collectAdvertisingId: false)` — the identifier is never read. To remove the Android permission as well, add this to the app's `AndroidManifest.xml` (`<manifest>` must declare `xmlns:tools="http://schemas.android.com/tools"`):

```xml
<uses-permission android:name="com.google.android.gms.permission.AD_ID" tools:node="remove" />
```

## Install attribution

SDK 1.2+ ([spec/PROTOCOL.md](../../spec/PROTOCOL.md), section 10). A tracking link (`https://c.cdnsb.net/l/{slug}`, created in the admin panel) records the click and sends the visitor to the store. At the first launch the native SDK sends what the store hands over (Android: the Play install referrer, read only when the app adds `implementation 'com.android.installreferrer:installreferrer:2.2'` to `android/app/build.gradle`; iOS: the Apple Search Ads attribution token, nothing to add), the server links the install to the click and answers with the deep link the click carried. Nothing here is required for ordinary event collection; what exactly is sent is described in the READMEs of the [Android](../android/README.md#install-attribution) and [iOS](../ios/README.md#install-attribution) SDKs.

- **`SmartBee.onDeferredDeepLink(listener)`** registers the listener that receives that link: `listener(deepLink, method)`, where `deepLink` is the link as configured on the tracking link (`/promo/summer`, an `https://` URL or `myapp://promo/summer`) and `method` is `'referrer'` (deterministic) or `'probabilistic'` (a match by IP address and device within 24 hours, which can be wrong). The native SDK hands the link out at most once per install and deletes it after delivery; it is not delivered again after a restart, `reset()` or a consent change. The listener is called from a platform-channel callback when the link arrives or, when it is registered after that, right after registration (asynchronously). `null` removes the listener; a link that arrives while no listener is set waits for the next one. The SDK does not open the link: navigate yourself, and pass the URL to `handleDeepLink` if you want a `DeepLinkOpen` event for it.
- **How the plugin hands it over.** The native plugin registers with the native SDK when it is attached to the engine and keeps the link until Dart takes it. The plugin owns that registration: do not call the native `SmartBee.onDeferredDeepLink` from your own Kotlin or Swift code, the two would overwrite each other. On the first `onDeferredDeepLink(fn)` the Dart side asks the plugin once for a link that arrived earlier (`getPendingDeferredDeepLink`); from then on the plugin forwards a new link as the `onDeferredDeepLink` method call on the same channel, and keeps it when Dart does not confirm. `onDeferredDeepLink(null)` and a following registration ask again; a hot restart goes through the same path, so a link that arrived in between is not lost. The link is held in the plugin's memory while it waits: if the process is killed before any `onDeferredDeepLink(fn)` call, it is gone (the native SDK has already deleted it).

```dart
SmartBee.onDeferredDeepLink((deepLink, method) {
  // deepLink: '/promo/summer', 'https://shop.az/promo/summer' or 'myapp://promo/summer'
  // method: 'referrer' (deterministic) or 'probabilistic' (a guess)
  if (method == 'referrer') router.go(deepLink);
});
SmartBee.onDeferredDeepLink(null);   // removes the listener
```

## SKAdNetwork conversion values (iOS, SDK 1.2+)

SKAdNetwork lets the advertised app attach a conversion value to the postback the installing device sends: a **fine** value 0–63 and, from SKAdNetwork 4, a **coarse** value `low` / `medium` / `high` ([spec/PROTOCOL.md](../../spec/PROTOCOL.md), section 11.3). The native iOS SDK sets it in two ways: this method, and the `skan` schema of the key's configuration, which maps events to values in the admin panel without an app update; the method and the schema share the remembered last values, and the schema never goes below them. Android has no SKAdNetwork: there the method exists and does nothing.

- **`SmartBee.updateConversionValue(int fine, {String? coarse, bool lockWindow = false})`** returns a `Future<void>`: on iOS it is forwarded to the native SDK as it is, on Android it completes at once and does nothing; it never throws. `fine`: an integer 0–63 (any other value: the native SDK does nothing, with a debug log; the plugin does not check it). `coarse`: `'low'`, `'medium'` or `'high'`, optional (any other string counts as absent). `lockWindow`: default `false`; applied on iOS 16.1+ and only together with a coarse value, otherwise ignored. The values are passed to the OS as given (no clamping, a lower fine value is not refused). The native SDK calls `SKAdNetwork.updatePostbackConversionValue(_:coarseValue:lockWindow:completionHandler:)` on iOS 16.1+ (`updatePostbackConversionValue(_:completionHandler:)` when `coarse` is absent), `updatePostbackConversionValue(_:completionHandler:)` on 15.4–16.0 and `updateConversionValue(_:)` on 14.0–15.3; it does nothing below iOS 14.
- **Registration.** The first call (by this method or by the configuration's `skan` schema) registers the app with SKAdNetwork; without `skan` and without a call the app never registers and the device sends no postback for it. This is the default, and it is what an app that manages SKAdNetwork itself or through another SDK needs.
- **Consent and wire.** The call does not depend on `analytics` or `ads` consent or on the ATT status: it reaches the OS only; nothing is sent to the server, no event is created and the wire format does not change. It runs on the native SDK's queue, never blocks the main thread and returns nothing (the SDK cannot know whether the OS accepted the value); a call before `init` waits like other calls.
- **Receiving the postbacks.** To receive the SKAdNetwork postbacks that installing devices send to the app's developer, the iOS app's `Info.plist` sets `NSAdvertisingAttributionReportEndpoint` to `https://cdnsb.net` — the registrable domain (eTLD+1) of the collector's host, not `c.cdnsb.net`: Apple ignores subdomains and the device posts to `https://cdnsb.net/.well-known/skadnetwork/report-attribution/` ([spec/PROTOCOL.md](../../spec/PROTOCOL.md), section 11.1); the SDK has no part in that.

```dart
await SmartBee.updateConversionValue(20, coarse: 'high', lockWindow: true);   // completes at once on Android
await SmartBee.updateConversionValue(5);                                       // fine only; coarse absent, lockWindow false
```

## Supported versions

| | Supported | How it is verified in CI |
|---|---|---|
| Flutter / Dart | Flutter 3.50 and newer, Dart 3.14 and newer (`environment` in `pubspec.yaml`) | `flutter analyze`, `flutter test` and a debug APK of an app that uses the plugin, on Flutter 3.50.1 |
| Android | `minSdk` 21 (the app's own `minSdkVersion` applies when it is higher) | the APK build above |
| iOS | 13.0 | the Swift plugin is type-checked against a minimal stub of the Flutter module; no iOS app is built |

Older Flutter releases may well work, but they are not built in CI, so they are not claimed.

## Status

- The iOS plugin is only type-checked against stubs; no example app is built for iOS in CI.
- There is no `example/` app in the package yet.
- Not yet verified on physical devices.

## Development

- `android/src/main/kotlin/az/smartbee/pixel/*.kt` and `ios/Classes/Core/*.swift` are copies of the native core; do not edit them, run `node mobile/sync-native.mjs` instead.
- Tests: `flutter analyze && flutter test`.

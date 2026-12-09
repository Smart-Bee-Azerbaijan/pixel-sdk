## Unreleased

- `SmartBee.onDeferredDeepLink(listener)` (spec 10.5): the deferred deep link of an install that came from a tracking link, `listener(deepLink, method)` with `method` `referrer` or `probabilistic`, at most once per install; `null` removes the listener. The native plugins take the link from the native SDK as soon as they are attached and hand it over on the first registration (`getPendingDeferredDeepLink`), later links arrive as the `onDeferredDeepLink` method call.

## 1.1.0

- Context (spec 5.4): `ctx.network` (type, metered, save_data, vpn, carrier, sim_country), `app.installer` / `distribution` / `debuggable` / `installed_at` / `updated_at` / `notifications`, `os.api`, `device.brand` / `emulator`. No runtime permission is requested; the Android SDK manifest declares the normal `ACCESS_NETWORK_STATE` permission (removable with `tools:node="remove"`).
- Android: app identifiers are matched by prefix on the server when the key's list contains `com.example.*`; nothing changes in the SDK API.
- No public API changes; drop-in update for 1.0.0.

## 1.0.0

- First public release.
- `SmartBee.init` completes with a `bool` (whether the native SDK accepted the call).
- `track`, `identify` and `screen` take their optional arguments by name: `track(name, props: …, eventId: …)`.
- `SmartBeeConsent.fromMap` and `SmartBee.setConsentValue`; consent fails closed.

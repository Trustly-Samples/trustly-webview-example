# ios-inappbrowser-app

A minimal **UIKit** example that loads the Trustly **Bank Widget** and **Checkout
Lightbox** using the in-app browser model described in
[Migrate from the JS SDK to the In-App Browser](https://amer.developers.trustly.com/sdks/migrate-js-sdk-to-in-app-browser).

> This is the **new** integration model. Unlike the legacy `ios-app` example (which
> embeds a `WKWebView` and the Trustly JavaScript SDK), this app has **no WebView and
> no JS bridge**. It builds an *establish URL* and opens it directly in a native
> [`ASWebAuthenticationSession`](https://developer.apple.com/documentation/authenticationservices/aswebauthenticationsession).

## How it works

1. A merchant backend builds the establish payload, signs it (HMAC-SHA256
   `requestSignature`) and Base64 URL-safe encodes it into a `token`.
   Here that payload is a **flat, editable Swift dictionary** in
   [`MockBackend.establishData`](ios-inappbrowser-app/MockBackend.swift) (dot-notation keys
   such as `customer.address.country`). `EstablishBuilder` expands the dot keys into nested
   JSON and Base64 URL-safe encodes it into the `token` at runtime.

2. The app builds the establish URL and opens it in `ASWebAuthenticationSession`:

   ```
   https://sandbox.paywithmybank.com/frontend/mobile/establish?widget={true|false}&token={token}
   ```

   - **Open Widget** → `widget=true` → Bank Widget + Checkout Lightbox
   - **Open Lightbox** → `widget=false` → Checkout Lightbox only

3. When the flow finishes, Trustly redirects to the return URL. The app supports two
   return transports, selected by `metadata.deepLinkStrategy` in the establish payload:
   - **`deeplink-url`** (default here) → a **Universal Link**
     (`https://trustly.one/trustly-alpha`). The app claims it via the `associated-domains`
     entitlement. In `SFSafariViewController` the system reopens the app and
     `SceneDelegate.scene(_:continue:)` receives it; in `ASWebAuthenticationSession`
     (iOS 17.4+) the `.https` callback captures it in-session.
   - **`url-scheme`** → the custom scheme `iosinappbrowserapp://` (fallback for
     iOS < 17.4 or when Universal Links are not configured).

   Either way the app parses `status`, `transactionId` and `trustlyContext` from the
   callback and shows them on screen.

## Project layout

| File | Responsibility |
| --- | --- |
| [`MockBackend.swift`](ios-inappbrowser-app/MockBackend.swift) | Editable establish dictionary + `EstablishBuilder` (dot-notation → nested JSON → Base64 URL-safe `token` → establish URL) |
| [`TrustlyInAppBrowser.swift`](ios-inappbrowser-app/TrustlyInAppBrowser.swift) | Config, browser-mode routing, `ASWebAuthenticationSession` / `SFSafariViewController` drivers, callback parsing |
| [`ViewController.swift`](ios-inappbrowser-app/ViewController.swift) | Browser-mode selector + two buttons + result label; presentation anchor |
| [`AppDelegate.swift`](ios-inappbrowser-app/AppDelegate.swift) / [`SceneDelegate.swift`](ios-inappbrowser-app/SceneDelegate.swift) | App/scene lifecycle (programmatic root, no `Main.storyboard`) |
| [`Info.plist`](ios-inappbrowser-app/Info.plist) | Registers the `iosinappbrowserapp` URL scheme |
| [`ios-inappbrowser-app.entitlements`](ios-inappbrowser-app/ios-inappbrowser-app.entitlements) | `associated-domains` for `trustly.one` (Universal Links) |

## Return transports

### Universal Link (default)

- **URL:** `https://trustly.one/trustly-alpha`
- **Bundle id:** `com.trustly.app.trustlyalpha.qa` · **Team:** `935WTYE9VM` (PaywithMyBank Inc)
- **Entitlement** ([`ios-inappbrowser-app.entitlements`](ios-inappbrowser-app/ios-inappbrowser-app.entitlements)):
  - `applinks:trustly.one` — opens the Universal Link into the app (`SFSafariViewController`
    return via `scene(_:continue:)`).
  - `webcredentials:trustly.one` — required by `ASWebAuthenticationSession`'s
    `.https(host:path:)` callback.
- **Server AASA** (`https://trustly.one/.well-known/apple-app-site-association`) already lists
  `935WTYE9VM.com.trustly.app.trustlyalpha.qa` for `/trustly-alpha` under **`applinks`**.

> ⚠️ **ASWebAuthenticationSession `.https` needs `webcredentials` in the AASA.** The live AASA
> currently publishes only an `applinks` section, so the `SFSafariViewController` Universal
> Link path works, but the `ASWebAuthenticationSession` `.https` callback will report
> *"not associated with domain trustly.one … requires … `webcredentials`"* until a
> `webcredentials` section is added server-side. Use `SFSafariViewController` (or the
> custom-scheme fallback) until then.

### Custom scheme (fallback)

The scheme `iosinappbrowserapp` is registered in `Info.plist` (`CFBundleURLTypes`) and used
when `metadata.deepLinkStrategy = "url-scheme"` or on iOS < 17.4. Change it in
[`TrustlyConfig`](ios-inappbrowser-app/TrustlyInAppBrowser.swift), `Info.plist` and
`MockBackend.establishData` together.

## Running

1. Open `ios-inappbrowser-app.xcodeproj` in Xcode (16+).
2. Select an iOS Simulator and Run.
3. Tap **Open Widget** or **Open Lightbox**. iOS shows a one-time consent alert
   (“… wants to use … to Sign In”), then presents the Trustly sandbox flow.

> **Signature note:** `MockBackend.establishData` ships with placeholder values
> (`<ACCESS_ID>`, `<REQUEST_SIGNATURE>`, …), so the Trustly sandbox will reject it before
> rendering. Fill in real values and a valid `requestSignature` from a signing backend to
> see the Widget/Lightbox render. Because the token is assembled on the client here, its
> serialization must match what the backend signed for the signature to validate.
>
> **URL scheme:** `metadata.urlScheme` in `establishData` must match
> `TrustlyConfig.callbackScheme` and the `CFBundleURLTypes` entry in `Info.plist`
> (all `iosinappbrowserapp` by default).

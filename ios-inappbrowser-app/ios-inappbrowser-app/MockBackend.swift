//
//  MockBackend.swift
//  ios-inappbrowser-app
//
//  Copyright © 2026 Trustly, Inc. All rights reserved.
//

import Foundation

/// Simulates the response a merchant backend would return to the mobile app.
///
/// You edit the establish payload here as a **flat Swift dictionary** using dot-notation keys
/// (e.g. `customer.address.country`). `EstablishBuilder` expands the dot keys into nested JSON,
/// Base64 URL-safe encodes it into the `token`, and assembles the establish URL:
///
///     {BASE_URL}?widget={true|false}&token={token}
///
/// The payload is sent to the token **verbatim** — the app does NOT rewrite any field. The only
/// key it strips is `env` (a client-side endpoint selector, not a token field). So the return
/// behaviour is driven ENTIRELY by what you configure here. This is what a merchant must get right.
///
/// ─────────────────────────────────────────────────────────────────────────────────────────
/// HOW TO CONFIGURE THE RETURN — fill these fields according to the browser you will use
/// ─────────────────────────────────────────────────────────────────────────────────────────
///
/// The result (status, transactionId, …) is delivered via `returnUrl` / `cancelUrl`: Trustly
/// redirects there at the end of the flow and appends the result parameters. HOW that redirect
/// reaches the app is decided by `metadata.deepLinkStrategy`:
///
///   (A) ASWebAuthenticationSession  →  custom URL scheme
///         "metadata.deepLinkStrategy": "url-scheme"
///         "metadata.urlScheme":        "iosinappbrowserapp://"    // must match CFBundleURLTypes + TrustlyConfig.callbackScheme
///         "returnUrl":                 "iosinappbrowserapp://return"
///         "cancelUrl":                 "iosinappbrowserapp://cancel"
///       ASWebAuthenticationSession captures the custom-scheme redirect in its completion
///       handler. No Associated Domains / AASA required.
///
///   (B) SFSafariViewController  →  Universal Link
///         "metadata.deepLinkStrategy": "deeplink-url"
///         "metadata.deepLinkUrl":      "https://<your-domain>/<path>"           // app-to-app re-entry target
///         "returnUrl":                 "https://<your-domain>/<path>/return"
///         "cancelUrl":                 "https://<your-domain>/<path>/cancel"
///       SFSafariViewController runs out-of-process and will NOT hand off a programmatic redirect
///       to a custom scheme, so the return MUST be a Universal Link on a domain the app claims via
///       the `applinks:` entitlement (with a matching AASA hosted on that domain). iOS reopens the
///       app and delivers the URL to `SceneDelegate.scene(_:continue:)`.
///       MERCHANT NOTE: use YOUR OWN domain for `returnUrl`/`cancelUrl` (the one in your `applinks:`
///       entitlement + AASA), NOT `trustly.one`.
///
/// Other notes:
///   - `requestSignature` must be produced by a real signing backend (HMAC). `returnUrl`/`cancelUrl`
///     are not part of the signed fields, so they can change without re-signing.
///   - `metadata.integrationContext`: "InAppBrowser" renders the Bank Widget + Checkout Lightbox.
enum MockBackend {

    /// Active establish payload. This example is configured for scenario (A) —
    /// ASWebAuthenticationSession + url-scheme return. To drive the SFSafariViewController flow,
    /// swap the return block below for scenario (B) (see the template that follows).
    static let establishData: [String: String] = [
        "accessId": "<YOUR ACCESS ID>",
        "merchantId": "<YOUR MERCHANT ID>",
        "currency": "USD",
        "amount": "1.00",
        "merchantReference": "<YOUR MERCHANT REFERENCE>",
        "paymentType": "Retrieval",
        "requestSignature": "<YOUR REQUEST SIGNATURE>",
        "customer.name": "John",
        "customer.address.country": "US",
        "description": "Globex Demo",
//        "metadata.integrationContext": "SecureBrowser",
        "metadata.urlScheme": "iosinappbrowserapp://",
        "metadata.deepLinkUrl": "https://trustly.one/trustly-alpha",
        "returnUrl": "iosinappbrowserapp://return",
        "cancelUrl": "iosinappbrowserapp://cancel",
//        "returnUrl": "https://trustly.one/trustly-alpha/return",
//        "cancelUrl": "https://trustly.one/trustly-alpha/cancel",

        // Client-side endpoint selector (stripped before encoding). Only `sandbox` is wired here.
        "env": "sandbox",
    ]

    /// Template for scenario (B): SFSafariViewController + Universal Link return.
    /// Replace the return block above with these fields (using a domain you own and have
    /// registered in the `applinks:` entitlement + AASA):
    ///
    ///     "metadata.deepLinkUrl":      "https://your-domain.example/checkout",
    ///     "returnUrl":                 "https://your-domain.example/checkout/return",
    ///     "cancelUrl":                 "https://your-domain.example/checkout/cancel",
}

/// Converts a flat, dot-notation establish dictionary into the establish URL Trustly expects.
///
/// This mirrors what a backend does: expand the payload into nested JSON, Base64 URL-safe
/// encode it into a `token`, and return `{BASE_URL}?widget={bool}&token={token}`.
///
/// The payload is encoded verbatim: the only key stripped is the client-side `env` selector.
/// `returnUrl`, `cancelUrl`, `metadata.deepLinkStrategy`, `metadata.deepLinkUrl` and
/// `metadata.urlScheme` are taken exactly as configured in `MockBackend.establishData` — see
/// the guidance there for how to fill them for each browser.
enum EstablishBuilder {

    /// Builds the full establish URL from the establish dictionary.
    /// - Parameters:
    ///   - establishData: flat dot-notation payload (see `MockBackend.establishData`).
    ///   - widget: `true` renders the Bank Widget + Checkout Lightbox; `false` the Lightbox only.
    static func establishURL(from establishData: [String: String], widget: Bool) -> URL? {
        var payload = establishData
        // `env` is a client-side endpoint selector, not a token field, so it is the ONLY key
        // removed before encoding. Every other field — `returnUrl`, `cancelUrl`,
        // `metadata.deepLinkStrategy`, `metadata.deepLinkUrl`, `metadata.urlScheme`, … — is sent
        // to the token exactly as configured in `MockBackend.establishData`. The app does not
        // rewrite anything, so the return behaviour is driven entirely by the establish payload.
        let env = payload.removeValue(forKey: "env")

        guard let token = token(from: payload) else { return nil }

        var components = URLComponents(string: baseURL(forEnv: env))
        // The token is already URL-safe except for the `=` padding, which we encode explicitly.
        let encodedToken = token.replacingOccurrences(of: "=", with: "%3D")
        components?.percentEncodedQuery = "widget=\(widget ? "true" : "false")&token=\(encodedToken)"
        return components?.url
    }

    /// Builds the Base64 URL-safe `token` from the (env-stripped) establish payload.
    static func token(from payload: [String: String]) -> String? {
        let nested = nestedPayload(from: payload)
        guard let json = try? JSONSerialization.data(withJSONObject: nested, options: [.sortedKeys]) else {
            return nil
        }
        return json.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
    }

    /// Resolves the establish endpoint for the given `env`. Only sandbox is wired in this example.
    static func baseURL(forEnv env: String?) -> String {
        switch env?.lowercased() {
        case "sandbox", "", nil:
            return TrustlyConfig.establishBaseURL
        default:
            print("[Trustly] ℹ️ env=\(env ?? "nil") is not wired in this example; falling back to sandbox.")
            return TrustlyConfig.establishBaseURL
        }
    }

    // MARK: - Dot-notation expansion

    /// Expands dot-notation keys (`metadata.urlScheme`, `customer.address.country`) into
    /// a nested dictionary ready for JSON serialization.
    private static func nestedPayload(from flat: [String: String]) -> [String: Any] {
        var root: [String: Any] = [:]
        for (key, value) in flat {
            let path = key.split(separator: ".").map(String.init)
            insert(value: value, path: path, into: &root)
        }
        return root
    }

    private static func insert(value: String, path: [String], into dict: inout [String: Any]) {
        guard let head = path.first else { return }
        if path.count == 1 {
            dict[head] = value
        } else {
            var child = dict[head] as? [String: Any] ?? [:]
            insert(value: value, path: Array(path.dropFirst()), into: &child)
            dict[head] = child
        }
    }
}

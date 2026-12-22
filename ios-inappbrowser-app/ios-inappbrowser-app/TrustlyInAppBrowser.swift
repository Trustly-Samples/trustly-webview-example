//
//  TrustlyInAppBrowser.swift
//  ios-inappbrowser-app
//
//  Copyright © 2026 Trustly, Inc. All rights reserved.
//

import Foundation
import UIKit
import SafariServices
import AuthenticationServices

/// Which native in-app browser presents the establish URL.
enum TrustlyBrowserMode {
    /// `ASWebAuthenticationSession` — captures the custom-scheme redirect itself in its
    /// completion handler (shared cookies, one-time system consent prompt).
    case webAuthenticationSession
    /// `SFSafariViewController` — a full Safari view controller presented modally. It does
    /// NOT capture the custom-scheme redirect; the system reopens the app via the deep link,
    /// and `SceneDelegate` forwards that URL back into this driver.
    case safariViewController
}

/// Static configuration for the in-app browser integration.
enum TrustlyConfig {

    /// Sandbox establish endpoint. The production endpoint would be
    /// `https://trustly.one/frontend/mobile/establish`.
    static let establishBaseURL = "https://sandbox.paywithmybank.com/frontend/mobile/establish"

    /// Universal Link the establish token redirects back to (`metadata.deepLinkUrl` with
    /// `metadata.deepLinkStrategy = "deeplink-url"`). The app claims it via the
    /// `applinks:` associated domain in `ios-inappbrowser-app.entitlements`, and the matching
    /// AASA file is hosted on the server.
    static let universalLinkHost = "trustly.one"
    static let universalLinkPath = "/trustly-alpha"
    static let universalLinkURL = "https://trustly.one/trustly-alpha"

    /// Custom URL scheme used as a fallback when Universal Links are not available
    /// (e.g. `ASWebAuthenticationSession` before iOS 17.4, or `metadata.deepLinkStrategy
    /// = "url-scheme"`). Must match the `CFBundleURLTypes` entry in Info.plist.
    static let callbackScheme = "iosinappbrowserapp"
}

/// The result parsed from the redirect URL Trustly returns to the app.
struct TrustlyReturn {
    enum Kind {
        case returned   // e.g. https://trustly.one/trustly-alpha?status=... or iosinappbrowserapp://return
        case canceled   // e.g. https://trustly.one/trustly-alpha?...cancel... or iosinappbrowserapp://cancel
        case unknown
    }

    let kind: Kind
    let status: String?
    let transactionId: String?
    /// Echoed back from `metadata.trustlyContext`. Excluded from backend signature validation.
    let trustlyContext: String?
    let rawURL: URL

    init(url: URL) {
        self.rawURL = url

        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        self.status = value("status")
        self.transactionId = value("transactionId")
        self.trustlyContext = value("trustlyContext")

        // The return/cancel marker may live in the host (custom scheme, e.g. `scheme://cancel`)
        // OR in the path/query (Universal Link, e.g. `https://trustly.one/trustly-alpha?...`),
        // so inspect host + path + query together.
        let marker = [url.host, url.path, url.query]
            .compactMap { $0 }
            .joined(separator: " ")
            .lowercased()
        if marker.contains("cancel") {
            self.kind = .canceled
        } else if marker.contains("return") {
            self.kind = .returned
        } else if status != nil || transactionId != nil {
            // No explicit marker, but the web app sent result params -> treat as a return.
            self.kind = .returned
        } else {
            self.kind = .unknown
        }
    }
}

/// Errors surfaced by the in-app browser flow.
enum TrustlyError: Error {
    case invalidURL
    case userCanceled
    case session(Error)
}

/// Builds the establish URL and drives the native `ASWebAuthenticationSession`.
///
/// Unlike the legacy JS-SDK + `WKWebView` approach, there is no embedded web view and
/// no JavaScript bridge: the whole establish URL (which renders the Bank Widget and/or
/// the Checkout Lightbox) is opened in a native authentication browser session, and the
/// redirect back to the app is captured by the session's completion handler.
final class TrustlyInAppBrowser: NSObject {

    /// Kept alive while the `ASWebAuthenticationSession` runs so it is not deallocated mid-flight.
    private var session: ASWebAuthenticationSession?

    /// Kept alive while the `SFSafariViewController` flow is presented.
    private var safariViewController: SFSafariViewController?

    /// Pending completion for the `SFSafariViewController` flow (resolved when the deep link
    /// arrives or the user dismisses the view controller).
    private var safariCompletion: ((Result<TrustlyReturn, TrustlyError>) -> Void)?

    /// The driver currently awaiting a custom-scheme redirect delivered to the app.
    /// `SFSafariViewController` does not capture the redirect itself, so `SceneDelegate`
    /// forwards the incoming URL to this instance via `handleCallback(url:)`.
    static weak var activeSafariFlow: TrustlyInAppBrowser?

    /// Starts the establish flow from an establish payload dictionary.
    /// - Parameters:
    ///   - establishData: flat dot-notation establish payload (see `MockBackend.establishData`);
    ///     the app expands it into nested JSON and Base64 URL-safe encodes it into the token.
    ///   - widget: `true` renders the Bank Widget + Checkout Lightbox; `false` renders the Lightbox only.
    ///   - mode: which native in-app browser to use (`ASWebAuthenticationSession` or `SFSafariViewController`).
    ///   - presenter: the view controller used to present the browser / supply the session anchor.
    ///   - completion: called with the parsed return, or an error.
    func start(establishData: [String: String],
               widget: Bool,
               mode: TrustlyBrowserMode,
               presenter: UIViewController & ASWebAuthenticationPresentationContextProviding,
               completion: @escaping (Result<TrustlyReturn, TrustlyError>) -> Void) {

        guard let url = EstablishBuilder.establishURL(from: establishData, widget: widget) else {
            print("[Trustly] ❌ Could not build establish URL (widget: \(widget))")
            completion(.failure(.invalidURL))
            return
        }

        switch mode {
        case .webAuthenticationSession:
            startAuthSession(url: url, widget: widget, presenter: presenter, completion: completion)
        case .safariViewController:
            startSafari(url: url, widget: widget, presenter: presenter, completion: completion)
        }
    }

    // MARK: - ASWebAuthenticationSession

    private func startAuthSession(url: URL,
                                  widget: Bool,
                                  presenter: ASWebAuthenticationPresentationContextProviding,
                                  completion: @escaping (Result<TrustlyReturn, TrustlyError>) -> Void) {

        print("[Trustly] ▶️ Opening establish URL in ASWebAuthenticationSession (widget: \(widget)):\n\(url.absoluteString)")

        // Completion handler for the custom-scheme callback (same model as the Trustly Alpha app).
        let handler: ASWebAuthenticationSession.CompletionHandler = { callbackURL, error in
            if let error = error {
                let nsError = error as NSError
                print("[Trustly] ⚠️ Session finished with error: domain=\(nsError.domain) code=\(nsError.code) message=\(error.localizedDescription)")
                if nsError.domain == ASWebAuthenticationSessionError.errorDomain,
                   nsError.code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
                    completion(.failure(.userCanceled))
                } else {
                    completion(.failure(.session(error)))
                }
                return
            }

            guard let callbackURL = callbackURL else {
                print("[Trustly] ⚠️ Session finished with no callback URL and no error")
                completion(.failure(.invalidURL))
                return
            }

            // Raw payload returned by the Trustly web application.
            print("[Trustly] ✅ Callback URL returned by the web app (ASWebAuthenticationSession):\n\(callbackURL.absoluteString)")

            completion(.success(TrustlyReturn(url: callbackURL)))
        }

        // Custom URL scheme callback — the same mechanism used by the Trustly Alpha app.
        // The web flow redirects back to `<scheme>://…` (requires `metadata.deepLinkStrategy = "url-scheme"`
        // in the establish payload) and ASWebAuthenticationSession captures it in its completion handler.
        // This does NOT require Associated Domains / `webcredentials`, unlike the `.https` callback.
        print("[Trustly] 🔗 Using custom-scheme callback '\(TrustlyConfig.callbackScheme)'")
        let session = ASWebAuthenticationSession(
            url: url,
            callbackURLScheme: TrustlyConfig.callbackScheme,
            completionHandler: handler
        )

        session.presentationContextProvider = presenter
        session.prefersEphemeralWebBrowserSession = true

        self.session = session
        session.start()
    }

    // MARK: - SFSafariViewController

    private func startSafari(url: URL,
                             widget: Bool,
                             presenter: UIViewController,
                             completion: @escaping (Result<TrustlyReturn, TrustlyError>) -> Void) {

        print("[Trustly] ▶️ Opening establish URL in SFSafariViewController (widget: \(widget)):\n\(url.absoluteString)")

        let configuration = SFSafariViewController.Configuration()
        let viewController = SFSafariViewController(url: url, configuration: configuration)
        viewController.delegate = self
        viewController.dismissButtonStyle = .cancel

        self.safariViewController = viewController
        self.safariCompletion = completion
        // Register as the active flow so the SceneDelegate can route the custom-scheme redirect here.
        TrustlyInAppBrowser.activeSafariFlow = self

        presenter.present(viewController, animated: true)
    }

    /// Called by `SceneDelegate` when the app receives a redirect (Universal Link or
    /// custom scheme) while an `SFSafariViewController` flow is active.
    /// Returns `true` if the URL belonged to this active flow (whether it was the final
    /// result or an app-to-app re-entry we intentionally kept open).
    @discardableResult
    func handleCallback(url: URL) -> Bool {
        guard let completion = safariCompletion else { return false }

        let result = TrustlyReturn(url: url)

        // The app-to-app re-entry deep link (the bare `metadata.deepLinkUrl` /
        // `metadata.urlScheme`, e.g. `https://trustly.one/trustly-alpha` or `iosinappbrowserapp://`,
        // with no result params and no return/cancel marker -> `.unknown`) only brings the
        // user BACK from the bank app so the web flow can CONTINUE inside SFSafariViewController.
        // It is NOT the final result, so we must keep the Safari view controller open — mirroring
        // the ASWebAuthenticationSession flow, where this same URL reaches SceneDelegate and is
        // ignored while the session stays alive. Dismissing here would close all screens early.
        guard result.kind != .unknown else {
            print("[Trustly] ↩️ App-to-app re-entry (no result params); keeping SFSafariViewController open so the web flow can continue.")
            return true
        }

        // Final result (return/cancel) carried by the custom scheme or a cross-domain Universal Link.
        print("[Trustly] ✅ Callback URL delivered to the app (SFSafariViewController):\n\(url.absoluteString)")

        finishSafari()
        safariViewController?.dismiss(animated: true)
        safariViewController = nil
        completion(.success(result))
        return true
    }

    /// Clears the shared/active references for the Safari flow.
    private func finishSafari() {
        safariCompletion = nil
        if TrustlyInAppBrowser.activeSafariFlow === self {
            TrustlyInAppBrowser.activeSafariFlow = nil
        }
    }
}

// MARK: - SFSafariViewControllerDelegate

extension TrustlyInAppBrowser: SFSafariViewControllerDelegate {

    /// Fired when the user dismisses the Safari view controller with the Cancel/Done button
    /// (never when we dismiss it programmatically after the redirect).
    func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
        print("[Trustly] ⚠️ SFSafariViewController dismissed by the user (no callback received)")
        let completion = safariCompletion
        finishSafari()
        safariViewController = nil
        completion?(.failure(.userCanceled))
    }
}

//
//  SceneDelegate.swift
//  ios-inappbrowser-app
//
//  Copyright © 2026 Trustly, Inc. All rights reserved.
//

import UIKit

class SceneDelegate: UIResponder, UIWindowSceneDelegate {

    var window: UIWindow?

    func scene(_ scene: UIScene,
               willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }

        // Programmatic root view controller (no Main.storyboard).
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = ViewController()
        window.makeKeyAndVisible()
        self.window = window

        // Cold start: the app may have been launched by the return redirect (SFSafariViewController flow).
        // Universal Link (https://trustly.one/trustly-alpha…):
        if let userActivity = connectionOptions.userActivities.first(where: { $0.activityType == NSUserActivityTypeBrowsingWeb }),
           let url = userActivity.webpageURL {
            routeCallback(url)
        }
        // Custom-scheme fallback (iosinappbrowserapp://…):
        if let url = connectionOptions.urlContexts.first?.url {
            routeCallback(url)
        }
    }

    /// Receives the Universal Link return (`https://trustly.one/trustly-alpha?...`) when the
    /// Trustly web app finishes inside `SFSafariViewController`. `SFSafariViewController` does
    /// not capture the redirect, so iOS reopens the app via the associated domain and we forward
    /// the URL to the active flow. (The `ASWebAuthenticationSession` flow captures it internally
    /// and does not reach here.)
    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        guard userActivity.activityType == NSUserActivityTypeBrowsingWeb,
              let url = userActivity.webpageURL else { return }
        routeCallback(url)
    }

    /// Custom-scheme fallback path (`metadata.deepLinkStrategy = "url-scheme"`): iOS delivers the
    /// redirect to the registered scheme here.
    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        guard let url = URLContexts.first?.url else { return }
        routeCallback(url)
    }

    /// Forwards an incoming return URL (Universal Link or custom scheme) to the active flow.
    private func routeCallback(_ url: URL) {
        print("[Trustly] 🔗 Scene received URL: \(url.absoluteString)")
        if TrustlyInAppBrowser.activeSafariFlow?.handleCallback(url: url) != true {
            print("[Trustly] ℹ️ No active SFSafariViewController flow to handle the URL (ignored).")
        }
    }
}

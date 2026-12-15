//
//  AppDelegate.swift
//  ios-inappbrowser-app
//
//  Copyright © 2026 Trustly, Inc. All rights reserved.
//

import UIKit

@main
class AppDelegate: UIResponder, UIApplicationDelegate {

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        return true
    }

    // MARK: UISceneSession Lifecycle

    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        return UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
    }

    func application(_ application: UIApplication,
                     didDiscardSceneSessions sceneSessions: Set<UISceneSession>) {
    }

    // NOTE: No application(_:open:options:) handling is needed. The in-app browser
    // callback (iosinappbrowserapp://trustly_return|trustly_cancel) is captured by
    // ASWebAuthenticationSession's completion handler, not by the app's URL handlers.
}

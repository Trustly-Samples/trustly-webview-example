//
//  ViewController.swift
//  ios-inappbrowser-app
//
//  Copyright © 2026 Trustly, Inc. All rights reserved.
//

import UIKit
import AuthenticationServices

/// Demonstrates the Trustly in-app browser flow.
///
/// Two buttons launch the establish URL in the selected in-app browser:
///   - "Open Widget"   -> widget=true  (Bank Widget + Checkout Lightbox)
///   - "Open Lightbox" -> widget=false (Checkout Lightbox only)
///
/// A segmented control picks the browser used to present the establish URL:
///   - "ASWebAuth" -> ASWebAuthenticationSession (captures the redirect itself)
///   - "SFSafariVC" -> SFSafariViewController (redirect is delivered via the app's URL scheme)
///
/// The result label shows what Trustly returns on the callback URL.
final class ViewController: UIViewController {

    private let trustly = TrustlyInAppBrowser()

    private let titleLabel: UILabel = {
        let label = UILabel()
        label.text = "Trustly In-App Browser"
        label.font = .preferredFont(forTextStyle: .title2)
        label.textAlignment = .center
        label.numberOfLines = 0
        return label
    }()

    private let subtitleLabel: UILabel = {
        let label = UILabel()
        label.text = "Opens the establish URL in ASWebAuthenticationSession (no WebView, no JS SDK)."
        label.font = .preferredFont(forTextStyle: .footnote)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.numberOfLines = 0
        return label
    }()

    private let browserModeLabel: UILabel = {
        let label = UILabel()
        label.text = "Browser"
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        return label
    }()

    /// Picks the native in-app browser used to present the establish URL.
    /// Index 0 -> ASWebAuthenticationSession, index 1 -> SFSafariViewController.
    private let browserModeControl: UISegmentedControl = {
        let control = UISegmentedControl(items: ["ASWebAuth", "SFSafariVC"])
        control.selectedSegmentIndex = 0
        return control
    }()

    private lazy var widgetButton = makeButton(title: "Open Widget", action: #selector(didTapWidget))
    private lazy var lightboxButton = makeButton(title: "Open Lightbox", action: #selector(didTapLightbox))

    private let resultLabel: UILabel = {
        let label = UILabel()
        label.text = "Result will appear here."
        label.font = .preferredFont(forTextStyle: .body)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.numberOfLines = 0
        return label
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        layout()
        maybeAutoStart()
    }

    /// Debug-only helper: when the app is launched with the environment variable
    /// `AUTO_START` set to `widget` or `lightbox`, it starts that flow automatically.
    /// Useful to capture logs in a headless simulator (e.g. `simctl launch --console`).
    private func maybeAutoStart() {
        switch ProcessInfo.processInfo.environment["AUTO_START"]?.lowercased() {
        case "widget":
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.openEstablish(widget: true) }
        case "lightbox":
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.openEstablish(widget: false) }
        default:
            break
        }
    }

    private func layout() {
        let stack = UIStackView(arrangedSubviews: [
            titleLabel,
            subtitleLabel,
            browserModeLabel,
            browserModeControl,
            widgetButton,
            lightboxButton,
            resultLabel,
        ])
        stack.axis = .vertical
        stack.spacing = 20
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.setCustomSpacing(8, after: titleLabel)
        stack.setCustomSpacing(36, after: subtitleLabel)
        stack.setCustomSpacing(8, after: browserModeLabel)
        stack.setCustomSpacing(36, after: browserModeControl)
        view.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
        ])
    }

    private func makeButton(title: String, action: Selector) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        button.backgroundColor = .systemBlue
        button.setTitleColor(.white, for: .normal)
        button.layer.cornerRadius = 12
        button.heightAnchor.constraint(equalToConstant: 52).isActive = true
        button.addTarget(self, action: action, for: .touchUpInside)
        return button
    }

    // MARK: - Actions

    @objc private func didTapWidget() {
        openEstablish(widget: true)
    }

    @objc private func didTapLightbox() {
        openEstablish(widget: false)
    }

    /// Maps the segmented control selection to a `TrustlyBrowserMode`.
    private var selectedBrowserMode: TrustlyBrowserMode {
        browserModeControl.selectedSegmentIndex == 1 ? .safariViewController : .webAuthenticationSession
    }

    private func openEstablish(widget: Bool) {
        let mode = selectedBrowserMode
        let modeName = mode == .safariViewController ? "SFSafariViewController" : "ASWebAuthenticationSession"
        resultLabel.textColor = .secondaryLabel
        resultLabel.text = "Opening \(widget ? "widget" : "lightbox") via \(modeName)…"

        trustly.start(
            establishData: MockBackend.establishData,
            widget: widget,
            mode: mode,
            presenter: self
        ) { [weak self] result in
            DispatchQueue.main.async {
                self?.render(result)
            }
        }
    }

    private func render(_ result: Result<TrustlyReturn, TrustlyError>) {
        switch result {
        case .success(let ret):
            resultLabel.textColor = (ret.kind == .returned) ? .systemGreen : .label
            let outcome: String
            switch ret.kind {
            case .returned: outcome = "Returned"
            case .canceled: outcome = "Canceled"
            case .unknown: outcome = "Unknown callback"
            }
            // Log the parsed values returned by the Trustly web application.
            print("""
            [Trustly] 📥 Parsed return:
              outcome:        \(outcome)
              status:         \(ret.status ?? "-")
              transactionId:  \(ret.transactionId ?? "-")
              trustlyContext: \(ret.trustlyContext ?? "-")
              rawURL:         \(ret.rawURL.absoluteString)
            """)
            resultLabel.text = """
            \(outcome)
            status: \(ret.status ?? "-")
            transactionId: \(ret.transactionId ?? "-")
            trustlyContext: \(ret.trustlyContext ?? "-")
            """

        case .failure(let error):
            resultLabel.textColor = .systemRed
            switch error {
            case .userCanceled:
                print("[Trustly] 📥 Parsed return: user canceled the session.")
                resultLabel.text = "User canceled the session."
            case .invalidURL:
                print("[Trustly] 📥 Parsed return: could not build the establish URL / no callback URL.")
                resultLabel.text = "Could not build the establish URL."
            case .session(let underlying):
                print("[Trustly] 📥 Parsed return: session error: \(underlying.localizedDescription)")
                resultLabel.text = "Session error: \(underlying.localizedDescription)"
            }
        }
    }
}

// MARK: - ASWebAuthenticationPresentationContextProviding

extension ViewController: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        return view.window ?? ASPresentationAnchor()
    }
}

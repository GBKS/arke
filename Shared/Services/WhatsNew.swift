//
//  WhatsNew.swift
//  Arké
//
//  The "What's new" sheet's content and its one decision: whether the
//  current release has been shown on this install. Releases are keyed by a
//  hand-set id, not by the build number (build numbers are not bumped per
//  upload, Release_Process.md), so a release note is written when a build
//  carries something worth telling and never otherwise. The sheet shows
//  once per id, on the first wallet appearance after the update, and never
//  on a fresh install (Docs/Features/Whats_New_Sheet.md).
//

import Foundation

/// One line of a release note.
nonisolated struct WhatsNewItem: Equatable, Sendable {
    let title: String
    let detail: String
}

/// One release note. `id` is hand-set and never reused; `period` is the
/// human label the sheet shows under the title ("December 2026").
nonisolated struct WhatsNewRelease: Identifiable, Equatable, Sendable {
    let id: String
    let period: String
    let items: [WhatsNewItem]
}

/// The release notes, oldest first. `current` is the last entry. Add an
/// entry at a release cut when the build carries something testers or
/// users should hear about (Release_Process.md, cut checklist step 6);
/// a cut without an entry shows no sheet.
nonisolated enum WhatsNewCatalog {
    static var current: WhatsNewRelease? { releases.last }

    static let releases: [WhatsNewRelease] = [
        WhatsNewRelease(
            id: "2026-12",
            period: String(localized: "whats_new_2026_12_period", defaultValue: "December 2026"),
            // Each line was checked against its plan doc or Done-log entry
            // on 2026-12-17 (Whats_New_Sheet.md §3); the range is build 28
            // (f7ffb5c) to this cut.
            items: [
                // Copy in the app voice (handbook tone-and-voice-app.md):
                // subject first, benefits as facts, no hedging. DECIDED
                // 2026-12-18.
                WhatsNewItem(
                    title: String(localized: "whats_new_2026_12_send_title", defaultValue: "Paste it."),
                    detail: String(localized: "whats_new_2026_12_send_detail", defaultValue: "Any address, invoice or payment link lands in the right place. If it can't be paid, the field says why. Names are shown whole, not trimmed.")
                ),
                WhatsNewItem(
                    title: String(localized: "whats_new_2026_12_exit_title", defaultValue: "Know the price of leaving."),
                    detail: String(localized: "whats_new_2026_12_exit_detail", defaultValue: "Moving everything to the chain now shows its cost before you commit. Nothing starts until you have seen the number.")
                ),
                WhatsNewItem(
                    title: String(localized: "whats_new_2026_12_reminder_title", defaultValue: "No notifications? Still a nudge."),
                    detail: String(localized: "whats_new_2026_12_reminder_detail", defaultValue: "If you turned them off, a notice under your balance tells you when part of it needs a refresh to stay spendable.")
                ),
                WhatsNewItem(
                    title: String(localized: "whats_new_2026_12_refresh_title", defaultValue: "Refreshes, handled."),
                    detail: String(localized: "whats_new_2026_12_refresh_detail", defaultValue: "bark now plans and runs them itself. Arké reminds you before one turns urgent, and the Exit screen says when one is due within a day.")
                ),
                WhatsNewItem(
                    title: String(localized: "whats_new_2026_12_rows_title", defaultValue: "Less noise in Activity."),
                    detail: String(localized: "whats_new_2026_12_rows_detail", defaultValue: "Refreshes that cost nothing no longer fill the list. The ones that cost a fee stay, and X-Ray keeps the full record.")
                ),
                WhatsNewItem(
                    title: String(localized: "whats_new_2026_12_taps_title", defaultValue: "Taps go where they point."),
                    detail: String(localized: "whats_new_2026_12_taps_detail", defaultValue: "A payment notification opens the payment. A refresh reminder opens your balance. A check-in opens Exit.")
                )
            ]
        )
    ]
}

/// Whether the current release note is due on this launch.
nonisolated enum WhatsNewPresentation {
    enum Decision: Equatable {
        /// Show the release with this id now.
        case present(String)
        /// Due, but this launch is spoken for (a notification tap, another
        /// sheet): keep it for the next launch, acknowledge nothing.
        case waitForNextLaunch
        /// Already seen, or there is no release note.
        case nothing
    }

    static func decide(
        lastSeen: String?,
        current: String?,
        hasPendingRoute: Bool,
        otherSheetShowing: Bool
    ) -> Decision {
        guard let current, current != lastSeen else { return .nothing }
        if hasPendingRoute || otherSheetShowing { return .waitForNextLaunch }
        return .present(current)
    }
}

/// The device-local marker of the last release note this install showed.
/// Not wallet state: it survives wallet deletion on purpose, so a wallet
/// recreated on the same phone does not replay notes already read.
nonisolated struct WhatsNewStore {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var lastSeenReleaseID: String? {
        defaults.string(forKey: UserDefaults.whatsNewLastSeenReleaseKey)
    }

    /// The release note due on this install, or nil when the current one
    /// was already shown (or there is none).
    func releaseDue(current: WhatsNewRelease? = WhatsNewCatalog.current) -> WhatsNewRelease? {
        guard let current, current.id != lastSeenReleaseID else { return nil }
        return current
    }

    func acknowledge(_ release: WhatsNewRelease) {
        defaults.set(release.id, forKey: UserDefaults.whatsNewLastSeenReleaseKey)
    }

    /// For an install that has no wallet yet (onboarding, the link screen):
    /// nothing is "new" to it, so the current note is marked seen without
    /// being shown. Idempotent.
    func acknowledgeCurrentSilently(current: WhatsNewRelease? = WhatsNewCatalog.current) {
        guard let current else { return }
        acknowledge(current)
    }
}

/// The "Send feedback" mail link under the sheet's primary action.
nonisolated enum WhatsNewFeedback {
    /// Interim address (Christoph, 2026-12-17) until the launch inventory's
    /// support address exists.
    static let address = "knueffelbund@gmail.com"

    /// A mailto URL whose body opens with the app version, build, OS and
    /// device model, so a report can be placed without asking.
    static func mailURL(
        for release: WhatsNewRelease,
        bundle: Bundle = .main,
        osVersion: String = ProcessInfo.processInfo.operatingSystemVersionString,
        deviceModel: String = Self.deviceModel()
    ) -> URL? {
        let info = bundle.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let body = "\n\n—\nArké \(version) (\(build)), \(release.id)\n\(deviceModel), \(osVersion)\n"

        var components = URLComponents()
        components.scheme = "mailto"
        components.path = address
        components.queryItems = [
            URLQueryItem(name: "subject", value: String(localized: "whats_new_feedback_subject", defaultValue: "Arké feedback")),
            URLQueryItem(name: "body", value: body)
        ]
        return components.url
    }

    /// The hardware identifier ("iPhone17,1"), the same for every platform
    /// the app builds for; the simulator reports its host architecture.
    static func deviceModel() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        return withUnsafeBytes(of: &systemInfo.machine) { buffer in
            String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}

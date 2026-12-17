//
//  WhatsNewSheet.swift
//  Arké
//
//  The release note sheet, in the house sheet language (the expiry notice
//  and server sheets): a 40 pt symbol header, the serif title, the period
//  as secondary text, one plain title-and-detail row per item, the
//  glass-prominent gold "Continue", a glass "Send feedback" that opens a
//  mail draft, Done in the toolbar, and a measured height detent so a short
//  note is a short sheet. Shown once per release id on the first wallet
//  appearance after an update, and on demand from Settings › Help &
//  Learning (Docs/Features/Whats_New_Sheet.md).
//
//  Any dismissal counts as read: the note is acknowledged in
//  `onDisappear`, so a swipe is as final as the button. Never nag.
//

import SwiftUI
import ArkeUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

struct WhatsNewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    let release: WhatsNewRelease
    var store = WhatsNewStore()

    @State private var contentHeight: CGFloat = 400
    @State private var actionsHeight: CGFloat = 150
    /// Set when no mail client took the mailto link; the address is then on
    /// the pasteboard and named under the button.
    @State private var addressCopied = false
    /// Sheet top inset plus the navigation bar above the content, as
    /// measured for `ArkServerSelectionSheet` (19 + 52 pt).
    private static let topChrome: CGFloat = 72

    var body: some View {
        NavigationStack {
            // The note scrolls; the actions stay pinned under it, so
            // "Continue" is on screen however long the note is (simulator
            // check 2026-12-17: six items overflowed a 844 pt screen and
            // pushed the button below the fold)
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        // Centred header on the device flows' circular icon
                        // (LinkWalletView, MakeSecondaryView), the list below
                        // left-aligned: the one sheet where the app talks
                        // about itself borrows the occasion register
                        // (DECIDED 2026-12-18)
                        VStack(spacing: 16) {
                            ArkeCircularIcon(icon: Image(systemName: "sparkles"))
                                .accessibilityHidden(true)

                            VStack(spacing: 6) {
                                Text(String(localized: "whats_new_title", defaultValue: "What's new in Arké"))
                                    .font(.system(size: 30, design: .serif))
                                    .foregroundStyle(.primary)
                                    .multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .accessibilityAddTraits(.isHeader)
                                Text(release.period)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8)

                        VStack(alignment: .leading, spacing: 18) {
                            ForEach(Array(release.items.enumerated()), id: \.offset) { _, item in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.title)
                                        .font(.body)
                                        .fontWeight(.semibold)
                                    Text(item.detail)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
                    .padding(.bottom, 8)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.height
                    } action: { height in
                        contentHeight = height
                    }
                }
                .scrollBounceBehavior(.basedOnSize)

                VStack(spacing: 12) {
                    // No symbol: the header above carries the sparkles
                    ArkeGlassButton(String(localized: "button_continue", defaultValue: "Continue")) {
                        dismiss()
                    }

                    ArkeGlassButton(
                        String(localized: "whats_new_send_feedback", defaultValue: "Send feedback"),
                        variant: .secondary
                    ) {
                        sendFeedback()
                    }
                    .accessibilityHint(String(localized: "whats_new_send_feedback_hint", defaultValue: "Opens a new email to the Arké team"))

                    if addressCopied {
                        Text(String(localized: "whats_new_address_copied %@", defaultValue: "No mail app found. Address copied: \(WhatsNewFeedback.address)"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 20)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { height in
                    actionsHeight = height
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.buttonDone) { dismiss() }
                }
            }
        }
        // The measured height for short notes; `.large` lets a long one be
        // pulled up, and takes over when the measured height exceeds it, in
        // which case the note scrolls above the pinned actions
        .presentationDetents([.height(contentHeight + actionsHeight + Self.topChrome), .large])
        .onDisappear {
            store.acknowledge(release)
        }
    }

    private func sendFeedback() {
        guard let url = WhatsNewFeedback.mailURL(for: release) else { return }
        openURL(url) { accepted in
            if !accepted {
                copyAddress()
            }
        }
    }

    private func copyAddress() {
        #if canImport(UIKit)
        UIPasteboard.general.string = WhatsNewFeedback.address
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(WhatsNewFeedback.address, forType: .string)
        #endif
        withAnimation { addressCopied = true }
    }
}

// MARK: - Previews

#Preview("Current release") {
    if let release = WhatsNewCatalog.current {
        WhatsNewSheet(release: release)
    }
}

#Preview("Short note") {
    WhatsNewSheet(release: WhatsNewRelease(
        id: "preview",
        period: "Preview",
        items: [
            WhatsNewItem(title: "One thing", detail: "A single line of detail under it."),
            WhatsNewItem(title: "Another thing", detail: "A second line of detail under that one.")
        ]
    ))
}

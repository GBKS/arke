//
//  ExpiryReminderNoticeView.swift
//  Arke
//
//  The in-app notice that stands in for the refresh reminder when iOS
//  would not take it (notification permission denied). Hosted under the
//  balance card on the Activity tab; renders nothing while there is no
//  blocked reminder or the notice is dismissed. The dismissed state
//  collapses to `ExpiryReminderGlyph` on the balance card
//  (Docs/Features/Expiry_Reminder_Permission_Banner.md §2.3, §2.9).
//

import SwiftUI
import ArkeUI

struct ExpiryReminderNoticeView: View {
    @Environment(WalletManager.self) private var walletManager
    @Environment(\.openURL) private var openURL
    /// The balance card above hides its figures in privacy mode; the notice
    /// must not print the amount under a hidden card (review 2026-12-16, F1).
    @AppStorage(UserDefaults.balancePrivacyKey) private var isBalanceHidden = false

    /// Where the text area leads: the balance screen whose row offers the
    /// refresh.
    var onNavigateToBalance: (() -> Void)?

    var body: some View {
        if let service = walletManager.vtxoRefreshService,
           let notice = ExpiryReminderNotice.resolve(service.blockedReminder),
           !service.noticeDismissals.hides(notice, now: Date()) {
            ExpiryReminderNoticePanel(
                notice: notice,
                hidesAmount: isBalanceHidden,
                onTapText: onNavigateToBalance,
                onDismiss: { service.dismissNotice(notice) },
                onOpenSettings: { ExpiryReminderNoticePanel.openNotificationSettings(openURL) }
            )
            .padding(.horizontal, 20)
            .padding(.top, 12)
        }
    }
}

/// The collapsed state: a bell-slash on the balance card while the notice is
/// dismissed, so the fact keeps a presence where the money is. Tapping it
/// shows the same text in `ExpiryReminderNoticeSheet`, without the dismiss
/// button.
struct ExpiryReminderGlyph: View {
    @Environment(WalletManager.self) private var walletManager
    @AppStorage(UserDefaults.balancePrivacyKey) private var isBalanceHidden = false
    @State private var showingNotice = false

    /// Passed on to the sheet's "Refresh now" (urgent notice only).
    var onNavigateToBalance: (() -> Void)?

    var body: some View {
        if let service = walletManager.vtxoRefreshService,
           let notice = ExpiryReminderNotice.resolve(service.blockedReminder),
           service.noticeDismissals.hides(notice, now: Date()) {
            Button {
                showingNotice = true
            } label: {
                Image(systemName: "bell.slash.fill")
                    .font(.body)
                    .foregroundStyle(notice.isUrgent ? Color.Arke.orange : .white)
                    .frame(width: 28, height: 28)
                    .background(.black.opacity(0.35))
                    .cornerRadius(5)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "expiry_notice_glyph_label", defaultValue: "Notifications are off"))
            .accessibilityHint(String(localized: "expiry_notice_glyph_hint", defaultValue: "Shows why Arké can't remind you to refresh"))
            .sheet(isPresented: $showingNotice) {
                ExpiryReminderNoticeSheet(
                    notice: notice,
                    hidesAmount: isBalanceHidden,
                    onRefreshNow: onNavigateToBalance
                )
            }
        }
    }
}

/// The glyph's sheet, in the house sheet language: the bell-slash as the
/// header, the serif title, the body as secondary text, the glass-prominent
/// gold primary action (Payment Info, faucet and onboarding sheets), a
/// glass secondary "Refresh now" for the urgent notice, Done. Sized to its
/// content with a measured height detent (the server sheet's pattern), so
/// a short sheet is a short sheet.
struct ExpiryReminderNoticeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    let notice: ExpiryReminderNotice
    var hidesAmount: Bool = false
    /// The urgent notice's shortcut to the Balance screen, where the row
    /// offers the refresh; nil hides the button.
    var onRefreshNow: (() -> Void)?

    @State private var contentHeight: CGFloat = 380
    /// Sheet top inset plus the navigation bar above the content, as
    /// measured for `ArkServerSelectionSheet` (19 + 52 pt).
    private static let topChrome: CGFloat = 72

    private var copy: ExpiryReminderNoticeCopy {
        ExpiryReminderNoticeCopy(notice: notice, hidesAmount: hidesAmount)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 16) {
                    Image(systemName: "bell.slash.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(notice.isUrgent ? Color.Arke.orange : Color.secondary)
                        .accessibilityHidden(true)

                    Text(copy.title)
                        .font(.system(size: 30, design: .serif))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                }

                Text(copy.message)
                    .font(.body)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(spacing: 12) {
                    #if os(iOS)
                    Button {
                        ExpiryReminderNoticePanel.openNotificationSettings(openURL)
                    } label: {
                        // No symbol: the header above is already the bell
                        Text(String(localized: "button_open_settings", defaultValue: "Open Settings"))
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(Color.Arke.gold4)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .tint(Color.Arke.gold)
                    .accessibilityHint(String(localized: "expiry_notice_hint_settings", defaultValue: "Opens Arké's notification settings in the Settings app"))
                    #endif

                    if notice.isUrgent, let onRefreshNow {
                        Button {
                            dismiss()
                            onRefreshNow()
                        } label: {
                            Text(L10n.balanceRefreshNow)
                                .font(.system(size: 21, weight: .semibold))
                                .foregroundStyle(.primary)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.large)
                        .tint(Color.Arke.gold)
                        .accessibilityHint(String(localized: "expiry_notice_hint_balance", defaultValue: "Opens the balance screen, where the refresh can be started"))
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 20)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { height in
                contentHeight = height
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.buttonDone) { dismiss() }
                }
            }
        }
        .presentationDetents([.height(contentHeight + Self.topChrome)])
    }
}

/// Title and body for a notice, shared by the panel and the sheet.
struct ExpiryReminderNoticeCopy {
    let notice: ExpiryReminderNotice
    var hidesAmount: Bool = false

    var title: String {
        switch notice {
        case .dueCoins:
            return String(localized: "expiry_notice_due_title", defaultValue: "No reminder: notifications are off")
        case .renewal:
            return String(localized: "expiry_notice_renewal_title", defaultValue: "Notifications are off")
        }
    }

    var message: String {
        switch notice {
        case .dueCoins(let amountSats, let blocksUntilEarliestExpiry):
            let amount = BitcoinFormatter.shared.formatAmount(amountSats)
            if blocksUntilEarliestExpiry > 0 {
                let duration = BlockTimeFormatter.duration(forBlocks: blocksUntilEarliestExpiry)
                if hidesAmount {
                    return String(
                        localized: "expiry_notice_due_body_hidden %@",
                        defaultValue: "Part of your payments balance needs a refresh to stay spendable, within about \(duration). Arké couldn't remind you because notifications are off. Refresh it now, or allow notifications so you hear about the next one."
                    )
                }
                return String(
                    localized: "expiry_notice_due_body %@ %@",
                    defaultValue: "\(amount) needs a refresh to stay spendable, within about \(duration). Arké couldn't remind you because notifications are off. Refresh it now, or allow notifications so you hear about the next one."
                )
            }
            if hidesAmount {
                return String(
                    localized: "expiry_notice_due_body_hidden_now",
                    defaultValue: "Part of your payments balance needs a refresh to stay spendable, now. Arké couldn't remind you because notifications are off. Refresh it now, or allow notifications so you hear about the next one."
                )
            }
            return String(
                localized: "expiry_notice_due_body_now %@",
                defaultValue: "\(amount) needs a refresh to stay spendable, now. Arké couldn't remind you because notifications are off. Refresh it now, or allow notifications so you hear about the next one."
            )
        case .renewal(let blocksUntilReminder):
            let duration = BlockTimeFormatter.duration(forBlocks: max(blocksUntilReminder, 1))
            return String(
                localized: "expiry_notice_renewal_body %@",
                defaultValue: "Arké can't remind you before your payments balance next needs a refresh. Open Arké again within about \(duration), or allow notifications."
            )
        }
    }
}

extension ExpiryReminderNotice {
    /// The due-coins notice is the urgent one; the renewal notice is calm.
    var isUrgent: Bool {
        if case .dueCoins = self { return true }
        return false
    }
}

/// The panel itself, free of the wallet so it can be previewed.
struct ExpiryReminderNoticePanel: View {
    let notice: ExpiryReminderNotice
    /// Privacy mode: say "part of your payments balance" instead of the amount.
    var hidesAmount: Bool = false
    var onTapText: (() -> Void)?
    /// "Got it" (renewal) or "Not now" (due coins); no button when nil.
    var onDismiss: (() -> Void)?
    var onOpenSettings: (() -> Void)?

    /// Deep link to Arké's page in the Settings app's notification list.
    static func openNotificationSettings(_ openURL: OpenURLAction) {
        #if os(iOS)
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
            openURL(url)
        }
        #endif
    }

    private var copy: ExpiryReminderNoticeCopy {
        ExpiryReminderNoticeCopy(notice: notice, hidesAmount: hidesAmount)
    }

    private var dismissLabel: String {
        switch notice {
        case .dueCoins:
            return String(localized: "expiry_notice_not_now", defaultValue: "Not now")
        case .renewal:
            return String(localized: "expiry_notice_got_it", defaultValue: "Got it")
        }
    }

    private var dismissHint: String {
        switch notice {
        case .dueCoins:
            return String(localized: "expiry_notice_not_now_hint", defaultValue: "Hides this notice for a day")
        case .renewal:
            return String(localized: "expiry_notice_got_it_hint", defaultValue: "Hides this notice; a small bell on the balance card keeps the information")
        }
    }

    /// Orange for due coins (attention, not alarm, as the card's own
    /// warning states), muted for the calm renewal notice.
    private var iconColor: Color {
        switch notice {
        case .dueCoins: return .Arke.orange
        case .renewal: return .white.opacity(0.7)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "bell.slash.fill")
                    .font(.body)
                    .foregroundStyle(iconColor)
                    .frame(width: 28, height: 28)
                    .background(.white.opacity(0.15))
                    .cornerRadius(6)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    Text(copy.title)
                        .font(.body)
                        .fontWeight(.semibold)
                        .foregroundStyle(.white)
                    Text(copy.message)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.8))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
            .onTapGesture { onTapText?() }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(onTapText == nil ? [] : .isButton)
            .accessibilityHint(onTapText == nil ? "" : String(localized: "expiry_notice_hint_balance", defaultValue: "Opens the balance screen, where the refresh can be started"))

            HStack(spacing: 10) {
                if let onDismiss {
                    Button(action: onDismiss) {
                        Text(dismissLabel)
                            .font(.body)
                            .fontWeight(.medium)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(.white.opacity(0.6))
                    .accessibilityHint(dismissHint)
                }
                #if os(iOS)
                Button(action: { onOpenSettings?() }) {
                    Text(String(localized: "button_open_settings", defaultValue: "Open Settings"))
                        .font(.body)
                        .fontWeight(.medium)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.white)
                .accessibilityHint(String(localized: "expiry_notice_hint_settings", defaultValue: "Opens Arké's notification settings in the Settings app"))
                #endif
            }
        }
        .padding(.vertical, 15)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Color.black.opacity(0.65)
            }
        )
        .cornerRadius(25)
        .overlay(
            RoundedRectangle(cornerRadius: 25)
                .stroke(Color.white.opacity(0.15), lineWidth: 1)
        )
    }
}

// MARK: - Previews

#Preview("Due coins") {
    VStack(spacing: 12) {
        ExpiryReminderNoticePanel(notice: .dueCoins(amountSats: 48_954, blocksUntilEarliestExpiry: 210), onTapText: {}, onDismiss: {}, onOpenSettings: {})
        ExpiryReminderNoticePanel(notice: .dueCoins(amountSats: 48_954, blocksUntilEarliestExpiry: -2_610), onTapText: {}, onDismiss: {}, onOpenSettings: {})
        ExpiryReminderNoticePanel(notice: .dueCoins(amountSats: 48_954, blocksUntilEarliestExpiry: 210), hidesAmount: true, onTapText: {}, onDismiss: {}, onOpenSettings: {})
    }
    .padding()
    .background(Color.gray)
}

#Preview("Renewal") {
    ExpiryReminderNoticePanel(notice: .renewal(blocksUntilReminder: 3_672), onTapText: {}, onDismiss: {}, onOpenSettings: {})
        .padding()
        .background(Color.gray)
}

#Preview("Glyph sheet, calm") {
    ExpiryReminderNoticeSheet(notice: .renewal(blocksUntilReminder: 3_672))
}

#Preview("Glyph sheet, urgent") {
    ExpiryReminderNoticeSheet(notice: .dueCoins(amountSats: 48_954, blocksUntilEarliestExpiry: -2_610), onRefreshNow: {})
}

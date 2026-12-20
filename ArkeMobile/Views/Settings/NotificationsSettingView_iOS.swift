//
//  NotificationsSettingView_iOS.swift
//  Ark wallet prototype
//
//  Settings sub-page explaining why notifications matter for wallet
//  security, with the toggle that enables them.
//

import SwiftUI
import UserNotifications
import ArkeUI

struct NotificationsSettingView_iOS: View {
    @Environment(WalletManager.self) private var manager
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    @AppStorage(UserDefaults.notificationsEnabledKey)
    private var notificationsEnabled: Bool = false

    @State private var showNotificationError: Bool = false
    @State private var notificationErrorMessage: String = ""
    /// The alert's message is the denied one: offer the Settings deep link
    /// instead of only "OK" (Tier 3 sibling, 2026-12-16 sweep).
    @State private var errorOffersSettings: Bool = false
    /// iOS has the permission denied: the in-app toggle cannot help, and
    /// the expiry notice's information needs a quiet home here once the
    /// notice is dismissed (Expiry_Reminder_Permission_Banner.md §2.9).
    @State private var systemPermissionDenied: Bool = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 25) {
                headerView

                VStack(alignment: .leading, spacing: 20) {
                    Text(String(localized: "settings_notifications", defaultValue: "Notifications"))
                        .font(.system(.title, design: .serif))
                    

                    Toggle(isOn: $notificationsEnabled) {
                        Text(String(localized: "settings_notifications_toggle", defaultValue: "Enable notifications"))
                            .font(.body)
                            .fontWeight(.semibold)
                    }
                    .padding()
                    .background {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(Color.secondary.opacity(0.08))
                    }
                    .onChange(of: notificationsEnabled) { oldValue, newValue in
                        if newValue {
                            Task {
                                await registerForNotifications()
                            }
                        } else {
                            Task {
                                await unregisterFromNotifications()
                            }
                        }
                    }

                    // The system permission is denied: nothing in this app can
                    // deliver a notification until it is allowed in Settings.
                    if systemPermissionDenied {
                        VStack(alignment: .leading, spacing: 12) {
                            Label {
                                Text(String(localized: "settings_notifications_system_denied", defaultValue: "Notifications are off for Arké in iOS Settings, so Arké can't remind you about refreshes, incoming payments or forced moves. Open Arké regularly to keep your payments balance spendable, or allow notifications."))
                                    .font(.footnote)
                                    .foregroundColor(.secondary)
                            } icon: {
                                Image(systemName: "bell.slash.fill")
                                    .foregroundStyle(Color.Arke.orange)
                            }
                            Button {
                                openNotificationSettings()
                            } label: {
                                Text(String(localized: "button_open_settings", defaultValue: "Open Settings"))
                                    .font(.body)
                                    .fontWeight(.medium)
                            }
                            .buttonStyle(.bordered)
                        }
                    }

                    // The relay refused this wallet's Ark server (custom server not
                    // on its allowlist). Local reminders still work; push does not.
                    if manager.pushUnavailableForServer {
                        Label {
                            Text(String(localized: "settings_notifications_server_not_served", defaultValue: "Payment notifications are not available for this server. Reminders scheduled on this device still work."))
                                .font(.footnote)
                                .foregroundColor(.secondary)
                        } icon: {
                            Image(systemName: "antenna.radiowaves.left.and.right.slash")
                                .foregroundStyle(Color.Arke.gold)
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text(String(localized: "settings_notifications_explainer_intro", defaultValue: "There are several time-sensitive activities:"))
                            .font(.body)
                            .lineSpacing(6)
                            .foregroundColor(.secondary)
                        
                        VStack(alignment: .leading, spacing: 8) {
                            bulletRow(String(localized: "settings_notifications_explainer_item_receive", defaultValue: "Receiving payments"))
                            bulletRow(String(localized: "settings_notifications_explainer_item_refresh", defaultValue: "Refreshing your payments balance"))
                            bulletRow(String(localized: "settings_notifications_explainer_item_exit", defaultValue: "Force moving funds to savings"))
                        }
                        
                        Text(String(localized: "settings_notifications_explainer_outro", defaultValue: "Arké can only remind you of these when notifications are enabled."))
                            .font(.body)
                            .lineSpacing(6)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .padding()
        }
        .contentMargins(.top, 0, for: .scrollContent)
        .alert(String(localized: "notification_error_title", defaultValue: "Notification Error"), isPresented: $showNotificationError) {
            if errorOffersSettings {
                Button(String(localized: "button_open_settings", defaultValue: "Open Settings")) {
                    openNotificationSettings()
                }
            }
            Button(L10n.buttonOk, role: .cancel) { }
        } message: {
            Text(notificationErrorMessage)
        }
        .task { await readSystemPermission() }
        // Back from the Settings app: re-read, so the line and the toggle's
        // next attempt reflect the choice just made there
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await readSystemPermission() }
        }
    }

    private func readSystemPermission() async {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        systemPermissionDenied = status == .denied
    }

    private func openNotificationSettings() {
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
            openURL(url)
        }
    }

    private func bulletRow(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("•")
            Text(text)
        }
        .font(.body)
        .lineSpacing(6)
        .foregroundColor(.secondary)
    }

    private var headerView: some View {
        Image("settings-notification-header")
            .resizable()
            .aspectRatio(1.6, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .cornerRadius(25)
    }

    // MARK: - Notification Management

    private func registerForNotifications() async {
        do {
            // Request notification permission
            let center = UNUserNotificationCenter.current()
            let granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])

            if granted {
                await MainActor.run {
                    UIApplication.shared.registerForRemoteNotifications()
                }

                // Wait a moment for token to be received
                try? await Task.sleep(nanoseconds: 1_000_000_000) // 1 second

                // Register with relay
                await manager.registerForPushNotifications()

                // Tell the user once when the relay cannot serve this wallet's
                // server; the toggle stays on for the device-local reminders
                if manager.pushUnavailableForServer {
                    await MainActor.run {
                        notificationErrorMessage = String(localized: "notification_error_server_not_served", defaultValue: "Payment notifications are not available for this server. Reminders scheduled on this device still work.")
                        errorOffersSettings = false
                        showNotificationError = true
                    }
                }
                await readSystemPermission()

                // One global setting: restore exit check-in reminders
                // if a forced move is underway. `isInFlight`, not
                // `isActive`: cancelled exits linger in bark's list and
                // must not arm reminders (contract rules 9 and 13).
                if let exits = try? await manager.getExitVtxos(), exits.contains(where: { $0.isInFlight }) {
                    await ExitProgressionNotifications.shared.scheduleCheckInSequence()
                }

                print("✅ Successfully registered for notifications")
            } else {
                // User denied permission (now, or earlier: iOS returns false
                // without a prompt once denied, so offer the Settings path)
                await MainActor.run {
                    notificationsEnabled = false
                    notificationErrorMessage = String(localized: "notification_error_permission_denied", defaultValue: "Notification permission denied. Please enable in Settings.")
                    errorOffersSettings = true
                    showNotificationError = true
                }
                await readSystemPermission()
            }
        } catch {
            // Error requesting permission
            await MainActor.run {
                notificationsEnabled = false
                notificationErrorMessage = String(localized: "notification_error_registration_failed", defaultValue: "Failed to register: \(error.localizedDescription)")
                errorOffersSettings = false
                showNotificationError = true
            }
        }
    }

    private func unregisterFromNotifications() async {
        await manager.unregisterFromPushNotifications()
        // One global setting: silence exit check-in reminders too
        await ExitProgressionNotifications.shared.cancelAllCheckInReminders()
    }
}

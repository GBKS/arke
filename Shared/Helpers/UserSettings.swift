//
//  UserSettings.swift
//  Arké
//
//  Created by Claude on 2/6/26.
//

import Foundation

/// Centralized UserDefaults keys for user preferences
extension UserDefaults {
    /// Key for storing balance privacy preference (hide/show balance)
    static let balancePrivacyKey = "balancePrivacyEnabled"
    
    /// Key for storing the network configuration ID (mainnet, signet, etc.)
    static let networkConfigKey = "com.arke.wallet.networkConfigId"

    /// Key for the full network configuration as JSON, written beside the id
    /// since 2026-10-29 so custom Ark servers survive restarts and sync across
    /// devices (mirrored to iCloud KVS under the same key).
    static let networkConfigDataKey = "com.arke.wallet.networkConfig"

    /// Key for storing notifications enabled preference
    static let notificationsEnabledKey = "notifications_enabled"
    
    /// Key for storing proximity sharing permission
    static let proximityPermissionKey = "hasGrantedProximityPermission"
    
    /// Key for storing the archived MCPeerID used for proximity exchange.
    /// Persisting one peer ID per device avoids ghost peers and torn sessions.
    static let proximityPeerIDKey = "com.arke.proximity.peerID"
    
    /// Display name the persisted MCPeerID was created with, so we can
    /// regenerate it if the device name later changes.
    static let proximityPeerIDNameKey = "com.arke.proximity.peerIDName"
    
    /// Key for storing address icons display preference
    static let showAddressIconsKey = "showAddressIcons"

    /// Key for storing the selected app theme (AppTheme raw value)
    static let appThemeKey = "appTheme"

    /// Key for the display currency (ISO 4217 code) fiat values are shown
    /// in. Empty means "not chosen" — see FiatCurrencyPreference.resolve.
    /// Never leaves the device; the rates file holds every currency.
    static let fiatCurrencyKey = "fiatCurrency"

    /// Key recording that this install has completed at least one wallet sync
    /// that reached the server. Once set, an empty local transaction cache at
    /// launch is trustworthy, so the transaction list can skip its skeleton.
    static let initialSyncCompletedKey = "com.arke.wallet.initialSyncCompleted"

    /// Refresh inputs the server rejected as unusable, held back for 24 h so
    /// the app stops re-submitting them every launch
    /// (`RefreshRejectionBackoff`, Refresh_Deduplication.md §9). A cache of
    /// server verdicts, device-local; cleared by WalletDataCleanupService.
    static let refreshRejectedInputsKey = "com.arke.refresh.rejectedInputs"

    /// What the user did with the in-app notice that stands in for the
    /// refresh reminder when the notification permission is denied: the
    /// calm notice acknowledged, the urgent one snoozed for a day
    /// (`ExpiryNoticeDismissals`, Expiry_Reminder_Permission_Banner.md §2.9).
    /// About this device's permission, so device-local; reset when the
    /// permission is seen granted and cleared by WalletDataCleanupService.
    static let expiryNoticeDismissalsKey = "com.arke.refresh.expiryNoticeDismissals"

    /// The id of the last release note the "What's new" sheet showed on
    /// this install (`WhatsNewStore`, Whats_New_Sheet.md). About this
    /// install's UI, not the wallet: device-local, never mirrored, and
    /// deliberately left alone by WalletDataCleanupService so a wallet
    /// recreated on the same phone does not replay notes already read.
    nonisolated static let whatsNewLastSeenReleaseKey = "com.arke.whatsNew.lastSeenRelease"

    // MARK: Relay registration (RelayRegistrationService.PersistedRegistration)
    //
    // The mailbox authorization the notification relay holds lives 30 days;
    // these let a cold launch know whether it is past the midpoint and must
    // renew, instead of re-minting on every launch. Cleared on unregister,
    // on a relay 401 and by WalletDataCleanupService.

    // `nonisolated`: read by RelayRegistrationService's nonisolated
    // load/persist helpers (so they're unit-testable off the main actor).

    /// SHA-256 hex of the last authorization sent to the relay (never the token)
    nonisolated static let relayAuthHashKey = "com.arke.relay.lastAuthHash"

    /// Expiry of that authorization, `timeIntervalSince1970`
    nonisolated static let relayAuthExpiresAtKey = "com.arke.relay.authExpiresAt"

    /// When the last successful registration happened, `timeIntervalSince1970`
    nonisolated static let relayRegisteredAtKey = "com.arke.relay.lastRegisteredAt"

    /// APNs device token that registration was made with
    nonisolated static let relayRegisteredDeviceTokenKey = "com.arke.relay.lastRegisteredDeviceToken"

    /// Mailbox id that registration was for
    nonisolated static let relayRegisteredMailboxIdKey = "com.arke.relay.lastRegisteredMailboxId"

    /// All relay registration keys, for wipe paths
    nonisolated static let relayRegistrationKeys: [String] = [
        relayAuthHashKey, relayAuthExpiresAtKey, relayRegisteredAtKey,
        relayRegisteredDeviceTokenKey, relayRegisteredMailboxIdKey
    ]
}

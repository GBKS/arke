//
//  WalletManager+Notifications.swift
//  Arké
//
//  Push notification registration and handling (iOS only)
//  Registers device with relay server for mailbox update notifications via APNs
//

import Foundation
import OSLog
import ArkeUI

#if os(iOS)

/// Outcome of a background relay auth pass, mapped by each wake source to
/// its own completion contract: `setTaskCompleted(success:)` for BGTasks
/// (`nothingToDo` counts as success), `UIBackgroundFetchResult` for the
/// `mailbox_auth_refresh` wake push (`.newData`/`.noData`/`.failed`).
enum RelayAuthRefreshOutcome: Sendable {
    /// A fresh authorization was minted and registered with the relay
    case refreshed
    /// Nothing needed doing: notifications disabled, no wallet, or a wake
    /// for a mailbox this device no longer holds
    case nothingToDo
    /// The pass couldn't register (keychain locked, wallet open or
    /// registration failure) - report failure so the wake chain retries
    case failed
}

extension WalletManager {

    // MARK: - Push Notification Registration

    /// Register device for push notifications with the relay server
    /// Called automatically after wallet initialization and when APNs token is received
    /// Requires valid APNs token and wallet to be initialized
    func registerForPushNotifications(trigger: RelayRegistrationTrigger = .foreground) async {
        // Ensure wallet is initialized before attempting registration
        guard isInitialized else {
            Self.logger.info("Cannot register for push - wallet not yet initialized (normal during app startup; registration will be retried after initialization)")
            return
        }

        // Check if user has enabled notifications in settings
        let notificationsEnabled = UserDefaults.standard.bool(forKey: "notifications_enabled")
        guard notificationsEnabled else {
            Self.logger.warning("Notifications disabled in settings")
            return
        }

        _ = await mintAndRegisterWithRelay(trigger: trigger)
    }

    /// When the current authorization should be renewed (midpoint of its
    /// life), if a registration is active. The one date the BGTask request,
    /// the in-process timer, the launch/foreground check and X-Ray all use.
    var relayAuthRenewalDate: Date? {
        relayRegistrationService?.renewalDate
    }

    /// Read-only registration state for the X-Ray background activity header
    /// (persisted across launches; history lives in the event journal).
    var relayAuthExpiry: Date? {
        relayRegistrationService?.authorizationExpiresAt
    }

    /// Asks the relay what it currently holds for this wallet's mailbox
    /// (X-Ray cross-check row). Returns nil when the wallet or relay service
    /// isn't available; throws on network/decode failure.
    func fetchRelayRegistrations() async throws -> RelayRegistrationsResponse? {
        guard let wallet, let relayService = relayRegistrationService else { return nil }
        let mailboxId = try wallet.mailboxIdentifier()
        return try await relayService.fetchRegistrations(mailboxId: mailboxId)
    }

    /// Background-wake variant of `registerForPushNotifications()`: does the
    /// minimum to keep the relay authorization fresh from a background launch —
    /// opens the wallet database if needed but skips full initialization
    /// (refresh pipeline, service startup, UI state).
    /// - Parameters:
    ///   - expectedMailboxId: For wake pushes, the mailbox the relay sent the
    ///     wake for; a mismatch with the current wallet (wallet was replaced
    ///     on this device) makes the pass a no-op.
    ///   - trigger: What woke us, reported to the relay on registration.
    func refreshRelayAuthInBackground(
        expectedMailboxId: String? = nil,
        trigger: RelayRegistrationTrigger = .backgroundTask
    ) async -> RelayAuthRefreshOutcome {
        guard UserDefaults.standard.bool(forKey: "notifications_enabled") else {
            Self.logger.info("Background relay auth refresh: notifications disabled - nothing to do")
            return .nothingToDo
        }

        // Keychain-unavailable (device between reboot and first unlock) is a
        // normal branch: report failure so the wake chain retries, and never
        // treat it as "no wallet" (same failure mode the startup detection
        // hardening handles - see Docs/Initialization/)
        switch SecurityService.mnemonicKeychainStatus() {
        case .found:
            break
        case .notFound:
            Self.logger.info("Background relay auth refresh: no wallet - nothing to do")
            return .nothingToDo
        case .unavailable(let osStatus):
            Self.logger.warning("Background relay auth refresh: keychain unavailable (OSStatus \(osStatus)) - retrying on a later wake")
            return .failed
        }

        // An install that never linked the account's wallet has nothing to
        // refresh: no registration, no mailbox of its own, and bark must not be
        // opened on its behalf (Device_Linking.md §2.3, contract rule 28). The
        // seed is known present here, so a blank KVS hash does not invalidate
        // the record; the registry is not asked on this path.
        let linkValidity = DeviceLinkStore.validity(
            record: DeviceLinkStore.record(),
            accountHash: securityService.getUbiquitousHash(),
            seedPresent: true,
            ownRow: .unavailable
        )
        guard linkValidity == .valid else {
            Self.logger.notice("Background relay auth refresh: this install has no valid link to the account wallet (\(String(describing: linkValidity), privacy: .public)) - not opening the wallet")
            return .nothingToDo
        }

        // A background launch skips the UI flow that normally calls initialize().
        // Minting a mailbox authorization only needs the wallet database open,
        // not the full refresh pipeline - so open it directly. Reconcile the
        // network first: this is a wallet-open path like any other, and headless
        // is exactly where a wrong-network db would go unnoticed (contract rule 22).
        if !isInitialized, let ffiWallet = wallet as? BarkWalletFFI {
            // Opening bark's database takes a SQLite lock, and this is the one
            // path that does it with no UI in front of it. Suspended mid-open
            // means a 0xdead10cc kill, so hold an assertion across it — the
            // BGTask's own window doesn't cover a wake push, and neither
            // window survives the system deciding to suspend us early.
            enum HeadlessOpen { case opened, demoted, unknown, failed, launchInFlight, launchDecides }
            let outcome = await withBackgroundActivityAssertion("background-wallet-open") { () -> HeadlessOpen in
                // A foreground initialize is mid-flight (its open can take
                // seconds and may be confirming a slot restore): this path is
                // not serialised with it, so neither the stranded put-back
                // nor a second open may run now. The launch registers the
                // relay itself; a later wake retries (adversarial pass
                // 2026-11-17 on the D2 fix, second round, F1).
                if isInitializing || ffiWallet.isWalletOpen {
                    return .launchInFlight
                }
                // Rules 14 and 28: check the access evidence BEFORE opening — a
                // demoted ex-primary with a leftover local db must not open bark
                // from a headless wake (the two-open-wallets hazard step 0a
                // exists to prevent), and neither may an install with no
                // evidence of primary. Inside the assertion because the check's
                // KVS layer can block on first access, same cost as the launch path.
                switch await walletAccessVerdict() {
                case .allow: break
                case .block(let reason):
                    Self.logger.notice("Background relay auth refresh: wallet access blocked (\(String(describing: reason), privacy: .public))")
                    return reason.isSettled ? .demoted : .unknown
                }
                await reconcileNetworkConfigBeforeWalletOpen()
                // Same pre-open guard as the launch path: a database stranded
                // by a kill mid-restore must go back first, or this open would
                // create a fresh wallet beside it (createIfNotExists). The
                // handle is known closed here (checked above, nothing awaited
                // since that could open it except the two calls on this path).
                if !isInitializing, !ffiWallet.isWalletOpen {
                    putBackStrandedDatabaseIfAny(walletDirectory: ffiWallet.walletDir)
                }
                let tenureStart = await ServiceContainer.shared.deviceRegistrationService
                    .currentPrimaryTenureStart(fallbackContainer: Self.headlessModelContainer)
                // Re-checked after the awaits above, with nothing awaited from
                // here to the open: neither a launch or reopen that started
                // meanwhile, nor another wake's open, may be joined
                guard !isInitializing, !ffiWallet.isWalletOpen, !isHeadlessOpenInFlight else { return .launchInFlight }
                // Which database this device uses is a launch's decision. With
                // none here, or one frozen from an earlier tenure, this open
                // would date it as this primary's own and the slot copy would
                // never be restored (contract rules 3 and 29)
                WalletBackupService(walletDirectory: ffiWallet.walletDir).setAsideDatabaseWithoutWallet()
                guard WalletBackupService.hasLocalWalletFile() else { return .launchDecides }
                if case .localPredatesTenure = ffiWallet.slotRestoreDecision(primaryTenureStart: tenureStart) {
                    return .launchDecides
                }
                isHeadlessOpenInFlight = true
                defer { isHeadlessOpenInFlight = false }
                return await ffiWallet.openWalletIfNeeded(createIfMissing: false, onOpened: nil) ? .opened : .failed
            }
            switch outcome {
            case .launchInFlight:
                Self.logger.notice("Background relay auth refresh: a foreground initialize is in flight - not opening the wallet, retrying on a later wake")
                return .failed
            case .demoted:
                // .nothingToDo, not .failed: the new primary owns the mailbox,
                // so retrying this wake chain would never succeed
                Self.logger.notice("Background relay auth refresh: device is not primary - not opening the wallet")
                return .nothingToDo
            case .unknown:
                // The evidence could not be read (device ID locked, registry
                // unavailable with no mirror answer): retry on a later wake
                Self.logger.warning("Background relay auth refresh: primary evidence unreadable - not opening the wallet, retrying on a later wake")
                return .failed
            case .launchDecides:
                Self.logger.notice("Background relay auth refresh: no database of this primary tenure yet - leaving the restore or creation to the next launch")
                return .failed
            case .failed:
                Self.logger.error("Background relay auth refresh: wallet failed to open")
                return .failed
            case .opened:
                break
            }
        }

        // A wake push names the mailbox it was sent for. If the wallet on this
        // device was replaced since that registration, the wake is stale -
        // unregister the orphaned pair instead of minting anything (the
        // current wallet's own refresh chain is unaffected)
        if let expectedMailboxId {
            guard let wallet else {
                Self.logger.warning("Background relay auth refresh: no wallet to compare mailbox id against")
                return .failed
            }
            do {
                let currentMailboxId = try wallet.mailboxIdentifier()
                guard RelayRegistrationService.isWakeForCurrentMailbox(
                    payloadMailboxId: expectedMailboxId,
                    currentMailboxId: currentMailboxId
                ) else {
                    Self.logger.notice("Background relay auth refresh: wake targets mailbox \(expectedMailboxId.prefix(8), privacy: .public)... but current wallet holds \(currentMailboxId.prefix(8), privacy: .public)... - unregistering stale mailbox")
                    return await unregisterStaleMailboxFromWake(staleMailboxId: expectedMailboxId)
                }
            } catch {
                Self.logger.error("Background relay auth refresh: failed to read mailbox id: \(error.localizedDescription)")
                return .failed
            }
        }

        // Mark the registration as forced so it is neither skipped as an
        // unchanged duplicate nor as "not yet due" (mirrors what the
        // in-process timer does before calling onNeedsRefresh); the stored
        // record stays until the mint replaces it
        relayRegistrationService?.forceRefresh()

        return await mintAndRegisterWithRelay(trigger: trigger) ? .refreshed : .failed
    }

    /// Cleans up the orphaned registration a stale wake names: the wallet on
    /// this device was replaced, nothing can renew that mailbox's token any
    /// more, and APNs never reports the device token invalid (the app is
    /// still installed) - so without this DELETE the relay keeps a dead
    /// worker and daily wakes alive forever. Deliberately does NOT mint,
    /// register, or touch the current wallet's registration state.
    /// - Returns: `.nothingToDo` on success or when unregistering is
    ///   impossible (no token/service); `.failed` on a request error, so the
    ///   relay's next scheduled wake retries the cleanup.
    private func unregisterStaleMailboxFromWake(staleMailboxId: String) async -> RelayAuthRefreshOutcome {
        guard let relayService = relayRegistrationService else {
            Self.logger.warning("Stale mailbox cleanup: no relay service available - skipping")
            return .nothingToDo
        }
        guard let deviceToken = UserDefaults.standard.string(forKey: "apns_device_token"),
              !deviceToken.isEmpty else {
            Self.logger.warning("Stale mailbox cleanup: no APNs device token - skipping")
            return .nothingToDo
        }

        do {
            // The relay stores lowercased ids; DELETE matches exactly
            try await relayService.unregisterStaleMailbox(
                mailboxId: staleMailboxId.lowercased(),
                deviceToken: deviceToken
            )
            Self.logger.notice("Stale mailbox cleanup: unregistered \(staleMailboxId.prefix(8), privacy: .public)... from relay")
            BackgroundEventJournal.record(
                .staleMailboxUnregister,
                outcome: "success",
                trigger: RelayRegistrationTrigger.wakePush.rawValue
            )
            return .nothingToDo
        } catch {
            Self.logger.error("Stale mailbox cleanup: failed to unregister \(staleMailboxId.prefix(8), privacy: .public)...: \(error.localizedDescription)")
            BackgroundEventJournal.record(
                .staleMailboxUnregister,
                outcome: "failure",
                trigger: RelayRegistrationTrigger.wakePush.rawValue
            )
            return .failed
        }
    }

    /// Mints mailbox credentials and registers with the relay. Shared core of
    /// the foreground and background registration paths - callers own the
    /// gating (initialization, settings, keychain).
    private func mintAndRegisterWithRelay(trigger: RelayRegistrationTrigger) async -> Bool {
        // The relay told us it does not serve this wallet's Ark server: every
        // later attempt this session would get the same answer. Not journaled,
        // like the renewal skip below - no relay traffic happens.
        if pushUnavailableForServer {
            Self.logger.info("Skipping relay registration (trigger: \(trigger.rawValue, privacy: .public)) - relay does not serve this Ark server")
            return false
        }

        // Proactive-renewal gate: mint only when the persisted registration
        // says so - none known, device token changed, other wallet's mailbox,
        // or the token is past the midpoint of its 30-day life. Otherwise a
        // launch, a foreground return or the APNs token observer (which all
        // fire every launch) would each mint a new token the hash dedupe
        // can't catch. forceRefresh() (timer/BGTask/wake-push paths) marks
        // the registration forced so those always re-register. Skips aren't journaled -
        // the journal records actual relay traffic only.
        let currentToken = UserDefaults.standard.string(forKey: "apns_device_token")
        if let relayService = relayRegistrationService,
           let currentMailboxId = try? wallet?.mailboxIdentifier(),
           !relayService.needsRenewal(currentDeviceToken: currentToken, currentMailboxId: currentMailboxId) {
            Self.logger.info("Skipping relay registration (trigger: \(trigger.rawValue, privacy: .public)) - authorization not yet due for renewal")
            return true
        }

        let success = await mintAndRegisterWithRelayCore(trigger: trigger)
        BackgroundEventJournal.record(
            .relayRegistration,
            outcome: success ? "success" : "failure",
            trigger: trigger.rawValue
        )
        return success
    }

    private func mintAndRegisterWithRelayCore(trigger: RelayRegistrationTrigger) async -> Bool {
        guard let wallet = wallet,
              let relayService = relayRegistrationService else {
            Self.logger.warning("Cannot register for push - wallet or relay service not available")
            return false
        }

        // Get APNs token from UserDefaults (set by AppDelegate)
        guard let deviceToken = UserDefaults.standard.string(forKey: "apns_device_token"),
              !deviceToken.isEmpty else {
            Self.logger.warning("No APNs device token available")
            return false
        }

        let arkAddrForLog = wallet.networkConfig.arkServerBaseURL
        do {
            // Get mailbox credentials from wallet
            let mailboxId = try wallet.mailboxIdentifier()
            let authorizationHex = try wallet.mailboxAuthorization(
                expirySecs: RelayRegistrationService.mailboxAuthorizationExpirySecs
            )

            // Get Ark server URL from config
            let config = try await wallet.getConfig()
            let arkAddr = config.ark
            guard !arkAddr.isEmpty else {
                Self.logger.error("No Ark server URL in config")
                return false
            }

            // Get bundle identifier for APNs topic
            let apnsTopic = Bundle.main.bundleIdentifier ?? "com.arke.wallet"

            // Debug: Log registration parameters (redact sensitive auth)
            Self.logger.debug("Registration params: mailboxId: \(mailboxId.prefix(8))... (len: \(mailboxId.count)), authorizationHex: \(authorizationHex.prefix(8))... (len: \(authorizationHex.count)), arkAddr: \(arkAddr), deviceToken: \(deviceToken.prefix(8))... (len: \(deviceToken.count)), apnsTopic: \(apnsTopic)")

            // Register with relay
            try await relayService.registerDevice(
                mailboxId: mailboxId,
                authorizationHex: authorizationHex,
                arkAddr: arkAddr,
                deviceToken: deviceToken,
                apnsTopic: apnsTopic,
                trigger: trigger
            )

            Self.logger.info("Successfully registered for push notifications")
            return true
        } catch RelayError.arkServerNotServed {
            // Custom server not on the relay's allowlist: expected, final for
            // this session, surfaced in Notifications settings
            pushUnavailableForServer = true
            Self.logger.notice("Relay does not serve this wallet's Ark server (\(arkAddrForLog, privacy: .public)) - push notifications unavailable, not retrying this session")
            return false
        } catch {
            Self.logger.error("Failed to register for push: \(error.localizedDescription)")
            return false
        }
    }
    
    /// Unregister device from push notifications with the relay server
    /// Should be called when user logs out or deletes wallet
    /// - Parameter limit: for a wallet being closed, which must not wait out
    ///   URLSession's 60 s. The request runs on, or a slow relay would keep
    ///   sending this phone the wallet's payment alerts. The local state is
    ///   cleared first and the request touches none of it, so one that lands
    ///   late cannot clear the next wallet's registration.
    func unregisterFromPushNotifications(upTo limit: Duration? = nil) async {
        guard let wallet = wallet,
              let relayService = relayRegistrationService else {
            return
        }
        
        guard let deviceToken = UserDefaults.standard.string(forKey: "apns_device_token"),
              !deviceToken.isEmpty else {
            return
        }
        
        do {
            let mailboxId = try wallet.mailboxIdentifier()
            
            if let limit {
                relayService.forgetRegistration()
                let finished: Void? = await waitAtMost(limit, for: {
                    // Logs its own outcome
                    try? await relayService.unregisterStaleMailbox(mailboxId: mailboxId, deviceToken: deviceToken)
                }, onLate: { _ in })
                if finished == nil {
                    Self.logger.notice("The relay has not answered yet — closing the wallet without waiting for it")
                }
                return
            }

            try await relayService.unregisterDevice(
                mailboxId: mailboxId,
                deviceToken: deviceToken
            )
            
            Self.logger.info("Successfully unregistered from push notifications")
        } catch {
            Self.logger.error("Failed to unregister from push: \(error.localizedDescription)")
        }
    }
    
    /// How long closing the wallet waits for the relay
    static let relayUnregisterLimit: Duration = .seconds(3)

    // MARK: - Notification Observers
    
    /// Set up observer for mailbox update notifications from APNs
    /// Called automatically during WalletManager initialization
    /// Triggers wallet refresh when mailbox updates are received
    func setupMailboxNotificationObserver() {
        Self.logger.debug("Setting up mailbox update observer...")
        NotificationCenter.default.addObserver(
            forName: .mailboxUpdateReceived,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self else { return }
            Task { @MainActor in
                // The whole wake under one assertion: a silent push gives
                // the app ~30 s, and a store write mid-suspension is the
                // 0xdead10cc kill (launch contract rule 25).
                await withBackgroundActivityAssertion("mailbox-push-refresh") {
                    Self.logger.info("Mailbox update notification received, refreshing... (dataVersion: \(self.dataVersion))")
                    await self.refresh()
                    Self.logger.info("Mailbox refresh complete. New dataVersion: \(self.dataVersion)")

                    // A round-completed message usually means a scheduled
                    // refresh the server ran while the app was away produced
                    // a new VTXO. bark scheduled it at the end of the sync
                    // above; reconcile and move the renewal reminder now,
                    // inside this wake, instead of after the 20 s coalescing
                    // delay the foreground event path uses — on a background
                    // wake that delay would outlast the window
                    // (Scheduled_Refresh.md §3.12, Refresh_Pass_Retirement.md §2.2).
                    await self.vtxoRefreshService?.reconcileNowAfterPushWake()
                }
            }
        }
    }
}
#endif

//
//  WalletDataCleanupService.swift
//  Arké
//
//  Created by Assistant on 12/09/24.
//

import Foundation
import SwiftData
import Observation
import os

/// Responsible for comprehensive wallet data cleanup operations
/// Handles deletion of all wallet-related data from local storage, Keychain, and CloudKit
@MainActor
@Observable
class WalletDataCleanupService {

    /// Release-build logging for the outcomes the export must show; the
    /// step-by-step narration below stays DEBUG-only print
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.arke", category: "WalletCleanup")

    // MARK: - Published Properties
    
    /// Current deletion progress (nil when not deleting)
    var deletionProgress: DeletionProgress?
    
    /// Error message for deletion operations
    var error: String?
    
    /// Loading state
    var isDeleting: Bool = false
    
    // MARK: - Dependencies
    
    private var modelContext: ModelContext?
    private let taskManager: TaskDeduplicationManager
    private var deviceRegistrationService: DeviceRegistrationService {
        ServiceContainer.shared.deviceRegistrationService
    }
    
    // MARK: - Constants
    
    private let keychainService = "com.arke.wallet"
    private let mnemonicAccount = "mnemonic"
    private let ubiquitousHashKey = "com.arke.wallet.mnemonicHash"
    
    // MARK: - Initialization
    
    init(taskManager: TaskDeduplicationManager) {
        self.taskManager = taskManager
    }
    
    func setModelContext(_ context: ModelContext) {
        self.modelContext = context
    }
    
    // MARK: - Public API
    
    /// What the device registry was able to tell us about other devices.
    /// `CaseIterable` so the strategy test can assert over *every* case — a new
    /// evidence kind that silently maps to the destructive strategy must fail a test.
    enum OtherDeviceEvidence: Equatable, CaseIterable {
        case othersPresent   // at least one other device is registered for this wallet
        case noneFound       // registry readable and empty — this really is the last device
        case undetermined    // registry unreadable (no context, keychain/fetch error)
    }

    /// Pure strategy decision, extracted for testability.
    ///
    /// `.undetermined` resolves to `.localOnly` on purpose. The two strategies are
    /// not symmetric: guessing "local only" on a genuine last device orphans the
    /// seed and iCloud data (recoverable — delete again once the registry reads),
    /// while guessing "last device" on a live multi-device account deletes the
    /// synchronizable seed account-wide and is unrecoverable without a written
    /// phrase. An unreadable registry is not evidence of being alone.
    nonisolated static func deletionStrategy(for evidence: OtherDeviceEvidence) -> DeletionStrategy {
        switch evidence {
        case .othersPresent, .undetermined:
            return .localOnly
        case .noneFound:
            return .promptForCloudData
        }
    }

    /// The deletion strategy plus the evidence behind it.
    ///
    /// The delete flow needs both: the strategy decides what gets deleted, and
    /// the report is what lets the screen *name* the devices that keep the
    /// deletion local. Copy derived from the strategy alone is how the dialog
    /// came to assert "your other devices keep access" on an account whose
    /// devices list showed one device (2026-09-23).
    ///
    /// `nonisolated`/`Sendable` so it can travel inside the
    /// `fullWipeScopeInvalidated` error payload.
    nonisolated struct DeletionAssessment: Sendable {
        let strategy: DeletionStrategy
        /// The blockers behind `.localOnly`. Nil when the registries could not be
        /// read at all — the `.undetermined` case, where claiming anything about
        /// other devices would be a guess.
        let report: OtherDeviceReport?
    }

    /// Test seam. Nil in production → the real DeviceRegistrationService.
    /// Takes the wallet hash so tests can also pin what hash is passed.
    var otherDeviceReportProvider: ((String?) async throws -> OtherDeviceReport)?

    private func fetchOtherDeviceReport(walletHash: String?) async throws -> OtherDeviceReport {
        if let otherDeviceReportProvider { return try await otherDeviceReportProvider(walletHash) }
        return try await deviceRegistrationService.otherDeviceReport(walletHash: walletHash)
    }

    /// Test seam for Step 1. Nil in production → the real DeviceRegistrationService.
    var deviceUnregistrar: (() async throws -> UnregistrationOutcome)?

    private func unregisterCurrentDevice() async throws -> UnregistrationOutcome {
        if let deviceUnregistrar { return try await deviceUnregistrar() }
        return try await deviceRegistrationService.unregisterCurrentDevice()
    }

    /// Test seam for Step 2's fallible half. Nil in production → the real
    /// CloudKit row deletion.
    var cloudKitDataDeleter: ((ModelContext) async throws -> DeletionSummary)?

    private func runCloudKitDeletion(modelContext: ModelContext) async throws -> DeletionSummary {
        if let cloudKitDataDeleter { return try await cloudKitDataDeleter(modelContext) }
        return try await deleteCloudKitData(modelContext: modelContext)
    }

    /// Maps Step 1's result onto the summary. Pure; pinned by
    /// `DeletionAssessmentOrchestrationTests`. The deletion continues on
    /// every outcome (DECIDED 2026-10-16): Step 1 runs after the CloudKit
    /// step, so stopping here would leave a full wipe half done; the
    /// mirror — the half with no remedy — is cleared before
    /// anything can fail inside `unregisterCurrentDevice`, and a retained row
    /// is a named blocker that ages out after 30 days and that the other
    /// devices can unlink from their Devices list or the delete screen.
    /// Aborting would make the wallet
    /// undeletable from a device whose save keeps failing, and would not
    /// help the other devices either.
    nonisolated static func deviceUnregistrationRecord(
        _ result: Result<UnregistrationOutcome, Swift.Error>
    ) -> DeviceUnregistrationRecord {
        switch result {
        case .success(.complete):
            return .complete
        case .success(.rowRetained(_, let reason)):
            return .rowRetained(reason)
        case .failure(let error):
            return .failed(error.localizedDescription)
        }
    }

    /// Determine the appropriate deletion strategy based on device registry
    func getDeletionStrategy() async -> DeletionStrategy {
        await assessDeletion().strategy
    }

    /// Determine the deletion strategy, keeping the evidence for the UI.
    func assessDeletion() async -> DeletionAssessment {
        do {
            // Scope the question to the account's wallet; a nil hash makes
            // otherDeviceReport answer conservatively on its own
            let report = try await fetchOtherDeviceReport(
                walletHash: getHashFromUbiquitousStore()
            )
            return DeletionAssessment(
                strategy: Self.deletionStrategy(for: report.hasOthers ? .othersPresent : .noneFound),
                report: report
            )
        } catch {
            #if DEBUG
            print("⚠️ [WalletDataCleanupService] Failed to check other devices: \(error.localizedDescription)")
            #endif
            return DeletionAssessment(
                strategy: Self.deletionStrategy(for: .undetermined),
                report: nil
            )
        }
    }
    
    /// Whether a deletion removes account-shared state (the synchronizable seed,
    /// the KVS wallet hash, the network config, backups, CloudKit rows).
    ///
    /// `.localOnly` becoming a full wipe requires `overrideConfirmed` — the
    /// informed "delete everywhere anyway" escape hatch. It exists because the
    /// blocking evidence is unfalsifiable from inside the app: the fast mirror
    /// has no staleness cutoff (its timestamp is "last registered", not "last
    /// seen"), so a mirror entry for a device that is genuinely gone blocks the
    /// full wipe forever and the wallet cannot be removed from the account at all
    /// (2026-09-23). The override must stay the *only* path from `.localOnly` to
    /// a full wipe: no error, no timeout and no retry may reach it, because a
    /// wrong full wipe destroys the seed account-wide and is unrecoverable
    /// without a written phrase.
    nonisolated static func includesCloudData(
        strategy: DeletionStrategy,
        overrideConfirmed: Bool
    ) -> Bool {
        switch strategy {
        case .promptForCloudData:
            return true
        case .localOnly:
            return overrideConfirmed
        }
    }

    /// How long a mirror-only entry must sit without its CloudKit row before
    /// the block it imposes counts as doubtful. The mirror entry proves the
    /// device had iCloud connectivity at registration; on a healthy account
    /// its CloudKit row imports within seconds-to-minutes, and the
    /// pathological-but-benign cases (APNs/CloudKit throttling, Low Power
    /// Mode, background-sync deferral, joined-then-went-offline) resolve
    /// within hours. 48h bounds all of those with margin, while the ghosts
    /// that motivated the override (2026-09-23) are weeks old — a genuine
    /// ghost's override is delayed by at most two days, once.
    nonisolated static let mirrorSettleWindow: TimeInterval = 48 * 60 * 60

    /// A blocker with no other way out. Registry-backed: only when stale (the
    /// mirror is what keeps it blocking). Mirror-only: only once older than
    /// the settle window — a younger entry is most likely a live device whose
    /// CloudKit row is still in flight. A mirror entry with NO readable
    /// timestamp stays doubtful: the write path always stamps, so a stampless
    /// entry is corrupt or ancient, and treating it as healthy would recreate
    /// the undeletable-wallet dead end.
    nonisolated static func isDoubtfulBlocker(_ device: OtherWalletDevice, now: Date) -> Bool {
        switch device.source {
        case .registry:
            return device.isStale
        case .kvsOnly:
            guard let registeredAt = device.registeredAt else { return true }
            return now.timeIntervalSince(registeredAt) >= mirrorSettleWindow
        }
    }

    /// Whether the delete flow should offer the informed "delete from the
    /// account anyway" override.
    ///
    /// Only when EVERY blocker is *doubtful*, meaning there is no other way
    /// out for any of them: a mirror-only blocker older than the settle
    /// window (no registry row, so no name or heartbeat to recognise it by),
    /// a blocker whose registry row is stale and is only still blocking
    /// because the mirror corroborates it, or a registry that couldn't be
    /// read at all (with, at most, doubtful mirror evidence).
    ///
    /// Deliberately **not** offered when any blocker is a fresh, named,
    /// registry-backed device or a young mirror-only entry (a live device in
    /// its normal CloudKit-import window). The wallet is then demonstrably —
    /// or most likely — alive elsewhere, and the honest remedies are to
    /// delete it there or unlink it here first; a single old ghost must not
    /// unlock a wipe that also destroys a healthy device's seed. (All-doubtful
    /// gating decided 2026-09-25; it replaced any-doubtful, and the mixed case
    /// now requires unlinking the healthy blocker before the override appears.)
    /// Since 2026-11-16 the delete screen offers that unlink per blocker ("I
    /// no longer have this device", Device_Linking.md §4.4): the user names
    /// the device, the override stays for blockers nobody can name.
    ///
    /// This predicate is shared verbatim by `fullWipeStillJustified`, so what
    /// is offered and what is executed cannot drift apart.
    ///
    /// - Parameter report: the evidence behind the strategy; `nil` means the
    ///   registries could not be read (`.undetermined`), which must stay
    ///   escapable or an outage makes the wallet undeletable.
    nonisolated static func shouldOfferOverride(
        strategy: DeletionStrategy,
        report: OtherDeviceReport?,
        now: Date = Date()
    ) -> Bool {
        guard strategy == .localOnly else { return false }
        guard let report else { return true }

        if report.registryUnreadable {
            // Mirror evidence only — but a fresh mirror entry still vetoes
            return report.others.allSatisfy { isDoubtfulBlocker($0, now: now) }
        }

        guard !report.others.isEmpty else { return false }
        return report.others.allSatisfy { isDoubtfulBlocker($0, now: now) }
    }

    /// Re-derived at execution time from a fresh assessment. A full wipe may
    /// proceed only when the fresh evidence still supports the scope the user
    /// confirmed: a genuine last device, or an override whose blockers are
    /// all still doubtful. Anything else aborts before the first destructive
    /// step. Shares `shouldOfferOverride` so revalidation can only veto what
    /// offering allowed — never widen it.
    nonisolated static func fullWipeStillJustified(
        assessment: DeletionAssessment,
        overrideConfirmed: Bool,
        now: Date
    ) -> Bool {
        switch assessment.strategy {
        case .promptForCloudData:
            return true
        case .localOnly:
            guard overrideConfirmed else { return false }
            return shouldOfferOverride(strategy: .localOnly, report: assessment.report, now: now)
        }
    }

    /// Delete wallet data for the given strategy and override intent. The
    /// service — not the view — derives whether cloud data is included, and a
    /// full wipe re-derives it from FRESH evidence immediately before the
    /// first destructive step: the screen's assessment may be minutes old,
    /// and a device can register (its KVS mirror lands in seconds) in that
    /// window. If the fresh evidence no longer supports the confirmed scope,
    /// this throws `fullWipeScopeInvalidated` having deleted nothing — never
    /// a silent downgrade, because the user confirmed a different action than
    /// the one that would run.
    /// - Parameter isLoadingWalletData: whether a refresh or the launch load
    ///   is running right now (`WalletManager.isWalletBusy`). The
    ///   delete screen waits on the same signal before it offers the button;
    ///   this re-check covers a refresh that started between the button and
    ///   the slide. A refresh that passes the row deletion re-inserts every
    ///   row (2026-10-14 device log), so the deletion aborts with nothing
    ///   deleted rather than racing it (DECIDED 2026-10-15).
    /// - Returns: Summary of what was deleted
    func deleteWalletData(
        strategy: DeletionStrategy,
        overrideConfirmed: Bool,
        isLoadingWalletData: @escaping @MainActor () -> Bool
    ) async throws -> DeletionSummary {
        return try await taskManager.execute(key: "deleteWalletData") {
            let includeCloudData = Self.includesCloudData(strategy: strategy, overrideConfirmed: overrideConfirmed)

            if includeCloudData {
                let fresh = await self.assessDeletion()
                guard Self.fullWipeStillJustified(assessment: fresh, overrideConfirmed: overrideConfirmed, now: Date()) else {
                    throw WalletCleanupError.fullWipeScopeInvalidated(fresh)
                }
            }

            // Last pre-destructive check; the scope abort above is more
            // informative, so it goes first
            guard !isLoadingWalletData() else {
                throw WalletCleanupError.refreshInProgress
            }

            // One task assertion over the destructive span: the CloudKit row
            // deletes, the registry delete in Step 1 and the keychain and
            // file removals take seconds, and a user who backgrounds the app
            // in that window would have the process killed mid-commit
            // (0xdead10cc; launch contract rule 25,
            // `Features/Background_Execution.md` §4 writer audit, DECIDED
            // 2026-12-19). Best-effort: a refused assertion runs the
            // deletion unprotected, as before.
            return try await withBackgroundActivityAssertion("wallet-deletion") {
                try await self.performDeleteWalletData(includeCloudData: includeCloudData)
            }
        }
    }
    
    // MARK: - Internal Deletion Orchestration
    
    private func performDeleteWalletData(includeCloudData: Bool) async throws -> DeletionSummary {
        isDeleting = true
        defer { 
            isDeleting = false
            deletionProgress = nil
        }
        
        var summary = DeletionSummary(timestamp: Date())
        summary.scope = includeCloudData ? .everywhere : .localOnly

        // Fail before anything is touched: this guard used to sit after four
        // account-level writes (hash, mirror, network config, backups)
        if includeCloudData && modelContext == nil {
            throw WalletCleanupError.noModelContext
        }

        #if DEBUG
        print("🗑️ [WalletDataCleanupService] Starting wallet data deletion (includeCloudData: \(includeCloudData))")
        #endif

        // Step 2: Delete cloud data if requested. The fallible part (the
        // CloudKit row deletion, which can throw on fetch or save) runs
        // FIRST; the KVS and backup writes below it cannot fail. Reordered
        // 2026-10-15: a CloudKit failure used to land after the hash, the
        // mirror, the network config and the backups were already gone, and
        // left partially queued deletes in the context for the next save
        // anywhere to commit. Now it leaves the account untouched, this
        // device's registration included (Step 1 runs after this block).
        if includeCloudData {
            guard let modelContext = modelContext else {
                throw WalletCleanupError.noModelContext
            }

            // This is the container's shared main context, and rollback()
            // below discards *every* unsaved change in it, not just ours.
            // Commit other writers' pending changes first (autosave callers
            // such as the BackupStatus singleton), so a rollback can only
            // undo the deletions queued after this point.
            if modelContext.hasChanges {
                try? modelContext.save()
            }

            do {
                let cloudSummary = try await runCloudKitDeletion(modelContext: modelContext)
                summary.merge(cloudSummary)
            } catch {
                // Drop whatever deleteCloudKitData queued before it threw
                modelContext.rollback()
                #if DEBUG
                print("❌ [WalletDataCleanupService] CloudKit deletion failed, context rolled back: \(error)")
                #endif
                throw error
            }

            #if DEBUG
            print("✅ [WalletDataCleanupService] Cloud data deletion complete")
            #endif

            // Get wallet hash before deleting it (needed for KV store cleanup)
            let walletHash = getHashFromUbiquitousStore()

            // Delete hash from ubiquitous store
            updateProgress(.deletingCloudHash, message: "Removing hash from iCloud...")
            deleteHashFromUbiquitousStore()
            summary.ubiquitousHashDeleted = true

            // Clear device registrations from KV store
            if let hash = walletHash {
                updateProgress(.deletingCloudHash, message: "Clearing device registrations...")
                deviceRegistrationService.clearDeviceRegistrationsFromKVStore(walletHash: hash)
                #if DEBUG
                print("✅ [WalletDataCleanupService] Cleared device registrations from KV store")
                #endif
            }

            // Delete the shared network configuration from iCloud KVS. Full
            // wipe only: on local-only deletion the KVS copy is the remaining
            // devices' network identity — removing it strands them on the
            // default network (2026-08-20 incident; contract rule 21)
            updateProgress(.deletingCloudHash, message: "Removing network configuration from iCloud...")
            NetworkConfigPersistence.clearEverywhere()

            // Delete the wallet database backup from iCloud Drive
            // A leftover backup would resurface via the restore-on-launch path
            // after a new wallet is created
            updateProgress(.deletingCloudHash, message: "Deleting iCloud backup...")
            summary.iCloudBackupDeleted = WalletBackupService.deleteAllBackups()
            #if DEBUG
            print("✅ [WalletDataCleanupService] iCloud backup deletion: \(summary.iCloudBackupDeleted ? "complete" : "skipped or failed")")
            #endif
        } else {
            #if DEBUG
            print("⏭️ [WalletDataCleanupService] Skipping cloud data deletion")
            #endif
        }

        // Step 1: Unregister device — after Step 2, before Step 3 (DECIDED
        // 2026-12-09, Wallet_Deletion_Ghost_Hardening.md §12). Run first, a
        // CloudKit throw returned the user to a working wallet with this
        // device's row and mirror entry gone, and another device was offered
        // the full wipe of a seed this device still spends from. Here every
        // throw above leaves the registration intact; on a full wipe Step 2
        // has already deleted every row, so this finds none and clears the
        // mirror (across hashes, so also when the KVS hash was unreadable);
        // on a local-only delete nothing fallible follows. The keychain throw
        // below is the one abort left after it (contract rule 17 residual).
        // Non-fatal by decision (see deviceUnregistrationRecord); the outcome
        // is the summary's record and, when anything was retained, an
        // error-level line for the export.
        updateProgress(.unregisteringDevice, message: "Unregistering device...")
        let unregisterResult: Result<UnregistrationOutcome, Swift.Error>
        do {
            unregisterResult = .success(try await unregisterCurrentDevice())
        } catch {
            unregisterResult = .failure(error)
        }
        summary.deviceUnregistration = Self.deviceUnregistrationRecord(unregisterResult)
        switch summary.deviceUnregistration {
        case .complete:
            #if DEBUG
            print("✅ [WalletDataCleanupService] Device unregistered")
            #endif
        case .rowRetained(let reason):
            Self.logger.error("Device unregistration left the registry row behind (mirror cleared) — \(reason, privacy: .public); it blocks other devices' full wipe until unlinked or stale (30 d)")
        case .failed(let reason):
            Self.logger.error("Device unregistration failed before the mirror could be cleared — \(reason, privacy: .public); a ghost entry may block other devices' full wipe")
        case .notAttempted:
            break
        }

        // Step 3: Delete keychain data — full wipe only, and deliberately the
        // LAST destructive act (reordered 2026-09-25): the mnemonic is synced
        // via iCloud Keychain, so deleting it propagates account-wide and is
        // the one step no written-phrase-less user can recover from. Every
        // fallible step above now fails with the seed intact, and a retry is
        // idempotent (fetch+delete of gone rows is empty; SecItemDelete
        // accepts errSecItemNotFound). With other active devices the seed is
        // shared property and must survive this device's deletion.
        if includeCloudData {
            updateProgress(.deletingKeychain, message: "Removing mnemonic from Keychain...")
            do {
                try Self.deleteKeychainItem(service: keychainService, account: mnemonicAccount)
                summary.keychainDeleted = true
                #if DEBUG
                print("✅ [WalletDataCleanupService] Keychain data deleted")
                #endif
            } catch {
                #if DEBUG
                print("⚠️ [WalletDataCleanupService] Failed to delete keychain: \(error)")
                #endif
                throw WalletCleanupError.keychainDeletionFailed(error)
            }
        } else {
            #if DEBUG
            print("⏭️ [WalletDataCleanupService] Keeping mnemonic (wallet lives on other devices)")
            #endif
        }

        // Step 4: Clear UserDefaults, and the store files a failed load set
        // aside (plaintext payment metadata of this wallet; review
        // 2026-12-20 F3)
        SwiftDataHelper.removeSetAsideStore()
        updateProgress(.clearingUserDefaults, message: "Clearing user preferences...")
        clearUserDefaults()
        summary.userDefaultsCleared = true

        // Step 5: This install no longer links the account's wallet, whatever
        // the scope (Device_Linking.md §2.1). On a local-only deletion the
        // seed stays in iCloud Keychain (shared property of the other
        // devices), so the next launch finds the account wallet with no link
        // record and shows the link screen's "you removed this wallet" copy,
        // never onboarding. The left breadcrumb carries the date and routes a
        // launch with an unreadable keychain and a blank KVS to that screen's
        // waiting variant instead of onboarding. Set AFTER clearUserDefaults
        // so it can't be wiped by that step. The breadcrumb remembers the
        // wallet this install held — the link record's hash — and falls back
        // to the KVS hash for installs from before the record existed: on the
        // launch-check screen (§4.5) KVS is blank or names another account's
        // wallet, which this install never held.
        let leftWalletHash = DeviceLinkStore.record()?.walletHash ?? getHashFromUbiquitousStore()
        DeviceLinkStore.clearLink()
        if includeCloudData {
            DeviceLinkStore.clearLeft()
        } else if let walletHash = leftWalletHash {
            DeviceLinkStore.recordLeft(walletHash: walletHash)
        } else {
            #if DEBUG
            print("⚠️ [WalletDataCleanupService] No wallet hash readable — no left breadcrumb (next launch falls back to normal detection)")
            #endif
        }

        updateProgress(.finalizingDeletion, message: "Finalizing deletion...")
        
        #if DEBUG
        print("✅ [WalletDataCleanupService] Wallet data deletion complete")
        print("📊 Summary: \(summary.totalItemsDeleted) items deleted")
        #endif
        
        return summary
    }
    
    // MARK: - Keychain Deletion

    /// Deletes a keychain item regardless of its synchronizable attribute.
    /// The mnemonic is saved with kSecAttrSynchronizable: true (iCloud
    /// Keychain), but very old installs may hold a pre-sync local item —
    /// kSecAttrSynchronizableAny matches both. A query without the attribute
    /// matches only non-synchronizable items and silently misses the seed.
    /// Parametrized so tests can run it against a scratch item.
    nonisolated static func deleteKeychainItem(service: String, account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny
        ]

        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw WalletCleanupError.keychainError(status)
        }
    }
    
    // MARK: - Ubiquitous Store Deletion
    
    private func getHashFromUbiquitousStore() -> String? {
        let store = NSUbiquitousKeyValueStore.default
        return store.string(forKey: ubiquitousHashKey)
    }
    
    private func deleteHashFromUbiquitousStore() {
        let store = NSUbiquitousKeyValueStore.default
        store.removeObject(forKey: ubiquitousHashKey)
        store.synchronize()
    }
    
    // MARK: - UserDefaults Cleanup
    
    private func clearUserDefaults() {
        // Reset balance privacy to default (false = visible)
        UserDefaults.standard.removeObject(forKey: UserDefaults.balancePrivacyKey)
        
        // Reset notification preference
        UserDefaults.standard.removeObject(forKey: UserDefaults.notificationsEnabledKey)
        
        // Clear saved network configuration (local cache only — the iCloud
        // copy is handled strategy-aware above, contract rule 21)
        NetworkConfigPersistence.clearLocal()
        
        // Reset address icons preference
        UserDefaults.standard.removeObject(forKey: UserDefaults.showAddressIconsKey)
        
        // Reset nearby device detection
        UserDefaults.standard.removeObject(forKey: UserDefaults.proximityPermissionKey)

        // Reset initial sync completion marker
        UserDefaults.standard.removeObject(forKey: UserDefaults.initialSyncCompletedKey)

        // Reset the fiat currency choice (a preference of this wallet's
        // user); the rates cache file is kept, it is public market data
        // (DECIDED 2026-10-10)
        UserDefaults.standard.removeObject(forKey: UserDefaults.fiatCurrencyKey)

        // Forget this device's demotion breadcrumb: a verdict about a wallet
        // this device no longer has. Left in place it blocks the next create
        // or import on this device as "demoted" at every launch (device run
        // 2026-11-18); registration also clears it when it claims primary
        DeviceRegistrationService.clearDemotionBreadcrumbs(in: UserDefaults.standard)

        // Forget server refresh rejections — verdicts about this wallet's
        // VTXOs, meaningless for the next wallet on this device
        UserDefaults.standard.removeObject(forKey: UserDefaults.refreshRejectedInputsKey)

        // Forget what the user did with the denied-permission expiry notice;
        // the next wallet on this device gets to see it once
        UserDefaults.standard.removeObject(forKey: UserDefaults.expiryNoticeDismissalsKey)

        // Forget the relay registration bookkeeping — a wallet created or
        // imported after this must mint its own mailbox authorization, not
        // read the old wallet's expiry and decide no renewal is needed
        for key in UserDefaults.relayRegistrationKeys {
            UserDefaults.standard.removeObject(forKey: key)
        }

        #if DEBUG
        print("🗑️ [WalletDataCleanupService] Cleared balance privacy, notification settings, network config, and address icons preference")
        #endif
    }
    
    // MARK: - CloudKit Data Deletion
    
    private func deleteCloudKitData(modelContext: ModelContext) async throws -> DeletionSummary {
        var summary = DeletionSummary(timestamp: Date())
        
        // 1. Delete transactions
        updateProgress(.deletingTransactions, message: "Deleting transactions...")
        let (txCount, tagAssignmentCount, contactAssignmentCount) = try await deleteTransactions(modelContext: modelContext)
        summary.transactionsDeleted = txCount
        summary.transactionTagAssignmentsDeleted = tagAssignmentCount
        summary.transactionContactAssignmentsDeleted = contactAssignmentCount
        
        // 1b. Delete exit history — PersistentExitCache is merge-saved and
        // never pruned by refreshes (it preserves exit history past bark's
        // purge), so wallet deletion is the only place it gets cleared;
        // leftovers would show the OLD wallet's completed exits in the
        // X-Ray of a newly created/imported wallet
        updateProgress(.deletingTransactions, message: "Deleting exit history...")
        summary.exitHistoryDeleted = try await deleteExitHistory(modelContext: modelContext)

        // 1c. Delete pending send metadata (PendingPaymentMetadata /
        // PendingTagAssignment) — created by the send flow before a bark txid
        // exists; an old wallet's leftover entries would mis-attach to the next
        // wallet's transactions. Gap found by the wipe-coverage inventory
        // (Wallet_Deletion_And_Rejoin.md)
        updateProgress(.deletingTransactions, message: "Deleting pending send metadata...")
        summary.pendingSendMetadataDeleted = try await deletePendingSendMetadata(modelContext: modelContext)

        // 2. Delete tags
        updateProgress(.deletingTags, message: "Deleting tags...")
        summary.tagsDeleted = try await deleteTags(modelContext: modelContext)
        
        // 3. Delete contacts
        updateProgress(.deletingContacts, message: "Deleting contacts...")
        let (contactCount, addressCount) = try await deleteContacts(modelContext: modelContext)
        summary.contactsDeleted = contactCount
        summary.contactAddressesDeleted = addressCount
        
        // 4. Delete balance cache
        updateProgress(.deletingBalanceCache, message: "Deleting balance cache...")
        summary.balanceCacheDeleted = try await deleteBalanceCache(modelContext: modelContext)
        
        // 5. Delete configuration
        updateProgress(.deletingConfiguration, message: "Deleting wallet configuration...")
        summary.configurationsDeleted = try await deleteConfiguration(modelContext: modelContext)
        
        // 6. Delete device registrations
        updateProgress(.deletingDeviceRegistry, message: "Deleting device registrations...")
        summary.deviceRegistrationsDeleted = try await deleteDeviceRegistrations(modelContext: modelContext)
        
        // 7. Delete backup status (ongoing exits no longer tracked locally)
        updateProgress(.deletingBackupStatus, message: "Deleting backup status...")
        summary.backupStatusDeleted = try await deleteBackupStatus(modelContext: modelContext)
        
        // 8. Delete address history
        updateProgress(.deletingAddressHistory, message: "Deleting address history...")
        summary.addressHistoryDeleted = try await deleteAddressHistory(modelContext: modelContext)
        
        // 9. Delete user profile
        updateProgress(.deletingUserProfile, message: "Deleting user profile...")
        summary.userProfileDeleted = try await deleteUserProfile(modelContext: modelContext)
        
        // Save all deletions
        do {
            #if DEBUG
            // Device check for the Step 1 reorder (Wallet_Deletion_Ghost_Hardening.md
            // §12): launched with -failCloudKitDeletion, a full wipe fails
            // here with every row delete queued, so the caller's rollback runs
            // exactly as it would on a real save failure
            if CommandLine.arguments.contains("-failCloudKitDeletion") {
                Self.logger.notice("🧪 [WalletCleanup] -failCloudKitDeletion is set — failing the CloudKit save")
                throw InjectedCloudKitFailure()
            }
            #endif
            try modelContext.save()
            #if DEBUG
            print("✅ [WalletDataCleanupService] All CloudKit deletions saved")
            #endif
        } catch {
            #if DEBUG
            print("❌ [WalletDataCleanupService] Failed to save deletions: \(error)")
            #endif
            throw WalletCleanupError.saveFailed(error)
        }
        
        return summary
    }
    
    // MARK: - Individual Entity Deletion
    
    private func deleteTransactions(modelContext: ModelContext) async throws -> (transactions: Int, tagAssignments: Int, contactAssignments: Int) {
        let descriptor = FetchDescriptor<PersistentTransaction>()
        let transactions = try modelContext.fetch(descriptor)
        
        // Pre-resolve all faults before deletion to prevent "detached from context" errors
        // This includes accessing properties that may be used by conversion methods or cascading deletes
        // (Cached-array reads are deliberate here — count-only, and this
        // method owns and deletes the rows in the same pass, so the
        // invalidation hazard the live* accessors guard against can't apply.)
        var tagAssignmentCount = 0
        var contactAssignmentCount = 0
        
        for transaction in transactions {
            // Access properties to force SwiftData to resolve faults
            _ = transaction.childTxids
            _ = transaction.parentTxid
            _ = transaction.tagAssignments
            _ = transaction.contactAssignments
            _ = transaction.receivingAddress
            
            // Count relationships
            tagAssignmentCount += transaction.tagAssignments?.count ?? 0
            contactAssignmentCount += transaction.contactAssignments?.count ?? 0
        }
        
        // Now delete all transactions
        for transaction in transactions {
            modelContext.delete(transaction)
        }
        
        #if DEBUG
        print("🗑️ [WalletDataCleanupService] Queued \(transactions.count) transactions for deletion (cascade: \(tagAssignmentCount) tag assignments, \(contactAssignmentCount) contact assignments)")
        #endif
        
        return (transactions.count, tagAssignmentCount, contactAssignmentCount)
    }
    
    private func deleteExitHistory(modelContext: ModelContext) async throws -> Int {
        let descriptor = FetchDescriptor<PersistentExitCache>()
        let entries = try modelContext.fetch(descriptor)

        for entry in entries {
            modelContext.delete(entry)
        }

        #if DEBUG
        print("🗑️ [WalletDataCleanupService] Queued \(entries.count) exit history entries for deletion")
        #endif

        return entries.count
    }

    private func deletePendingSendMetadata(modelContext: ModelContext) async throws -> Int {
        let metadataDescriptor = FetchDescriptor<PendingPaymentMetadata>()
        let metadata = try modelContext.fetch(metadataDescriptor)
        for entry in metadata {
            modelContext.delete(entry)
        }

        let tagDescriptor = FetchDescriptor<PendingTagAssignment>()
        let pendingTags = try modelContext.fetch(tagDescriptor)
        for entry in pendingTags {
            modelContext.delete(entry)
        }

        #if DEBUG
        print("🗑️ [WalletDataCleanupService] Queued \(metadata.count) pending payment metadata and \(pendingTags.count) pending tag assignments for deletion")
        #endif

        return metadata.count + pendingTags.count
    }

    private func deleteTags(modelContext: ModelContext) async throws -> Int {
        let descriptor = FetchDescriptor<PersistentTag>()
        let tags = try modelContext.fetch(descriptor)
        
        for tag in tags {
            modelContext.delete(tag)
        }
        
        #if DEBUG
        print("🗑️ [WalletDataCleanupService] Queued \(tags.count) tags for deletion")
        #endif
        
        return tags.count
    }
    
    private func deleteContacts(modelContext: ModelContext) async throws -> (contacts: Int, addresses: Int) {
        let descriptor = FetchDescriptor<PersistentContact>()
        let contacts = try modelContext.fetch(descriptor)
        
        // Count-only cached-array read; this method owns and deletes the rows
        let addressCount = contacts.reduce(0) { $0 + ($1.addresses?.count ?? 0) }
        
        for contact in contacts {
            modelContext.delete(contact)
        }
        
        #if DEBUG
        print("🗑️ [WalletDataCleanupService] Queued \(contacts.count) contacts for deletion (cascade: \(addressCount) addresses)")
        #endif
        
        return (contacts.count, addressCount)
    }
    
    private func deleteBalanceCache(modelContext: ModelContext) async throws -> Int {
        var count = 0
        
        // Delete Ark balance cache
        let arkBalanceDescriptor = FetchDescriptor<ArkBalanceModel>()
        let arkBalances = try modelContext.fetch(arkBalanceDescriptor)
        for balance in arkBalances {
            modelContext.delete(balance)
            count += 1
        }
        
        // Delete onchain balance cache
        let onchainBalanceDescriptor = FetchDescriptor<OnchainBalanceModel>()
        let onchainBalances = try modelContext.fetch(onchainBalanceDescriptor)
        for balance in onchainBalances {
            modelContext.delete(balance)
            count += 1
        }
        
        #if DEBUG
        print("🗑️ [WalletDataCleanupService] Queued \(count) balance cache records for deletion")
        #endif
        
        return count
    }
    
    private func deleteConfiguration(modelContext: ModelContext) async throws -> Int {
        let descriptor = FetchDescriptor<WalletConfiguration>()
        let configs = try modelContext.fetch(descriptor)
        
        for config in configs {
            modelContext.delete(config)
        }
        
        #if DEBUG
        print("🗑️ [WalletDataCleanupService] Queued \(configs.count) wallet configurations for deletion")
        #endif
        
        return configs.count
    }
    
    private func deleteDeviceRegistrations(modelContext: ModelContext) async throws -> Int {
        let descriptor = FetchDescriptor<DeviceRegistration>()
        let devices = try modelContext.fetch(descriptor)
        
        for device in devices {
            modelContext.delete(device)
        }
        
        #if DEBUG
        print("🗑️ [WalletDataCleanupService] Queued \(devices.count) device registrations for deletion")
        #endif
        
        return devices.count
    }
    
    private func deleteBackupStatus(modelContext: ModelContext) async throws -> Int {
        let descriptor = FetchDescriptor<BackupStatus>()
        let backupStatuses = try modelContext.fetch(descriptor)
        
        for status in backupStatuses {
            modelContext.delete(status)
        }
        
        #if DEBUG
        print("🗑️ [WalletDataCleanupService] Queued \(backupStatuses.count) backup status records for deletion")
        #endif
        
        return backupStatuses.count
    }
    
    private func deleteAddressHistory(modelContext: ModelContext) async throws -> Int {
        let descriptor = FetchDescriptor<PersistentAddress>()
        let addresses = try modelContext.fetch(descriptor)
        
        for address in addresses {
            modelContext.delete(address)
        }
        
        #if DEBUG
        print("🗑️ [WalletDataCleanupService] Queued \(addresses.count) address history records for deletion")
        #endif
        
        return addresses.count
    }
    
    private func deleteUserProfile(modelContext: ModelContext) async throws -> Int {
        let descriptor = FetchDescriptor<UserProfile>()
        let profiles = try modelContext.fetch(descriptor)
        
        for profile in profiles {
            modelContext.delete(profile)
        }
        
        #if DEBUG
        print("🗑️ [WalletDataCleanupService] Queued \(profiles.count) user profile(s) for deletion")
        #endif
        
        return profiles.count
    }
    
    #if DEBUG
    private struct InjectedCloudKitFailure: LocalizedError {
        var errorDescription: String? { "Injected CloudKit failure (-failCloudKitDeletion)" }
    }
    #endif

    // MARK: - Progress Tracking

    private func updateProgress(_ step: DeletionStep, message: String) {
        deletionProgress = DeletionProgress(
            currentStep: step,
            totalSteps: 14, // Total number of deletion steps (including address history, user profile, and user defaults)
            message: message
        )
        
        #if DEBUG
        print("📊 [WalletDataCleanupService] Progress: \(step.displayName) - \(message)")
        #endif
    }
    
    // MARK: - State Management
    
    /// Clear error state
    func clearError() {
        error = nil
    }
}

// MARK: - Supporting Types

/// Progress information for ongoing deletion operation
struct DeletionProgress {
    let currentStep: DeletionStep
    let totalSteps: Int
    let message: String
    
    var progressPercentage: Double {
        Double(currentStep.rawValue) / Double(totalSteps)
    }
}

/// Individual deletion steps. Raw values follow execution order (they feed
/// the progress percentage): the fallible CloudKit row deletions come
/// first, the infallible KVS/backup writes after them (`deletingCloudHash`
/// covers that whole block), then this device's unregister, and the
/// keychain-seed step runs LAST among the destructive steps — see
/// performDeleteWalletData.
enum DeletionStep: Int, CaseIterable {
    case deletingTransactions = 1
    case deletingTags = 2
    case deletingContacts = 3
    case deletingBalanceCache = 4
    case deletingConfiguration = 5
    case deletingDeviceRegistry = 6
    case deletingBackupStatus = 7
    case deletingAddressHistory = 8
    case deletingUserProfile = 9
    case deletingCloudHash = 10
    case unregisteringDevice = 11
    case deletingKeychain = 12
    case clearingUserDefaults = 13
    case finalizingDeletion = 14
    
    var displayName: String {
        switch self {
        case .deletingKeychain:
            return "Deleting Keychain"
        case .unregisteringDevice:
            return "Unregistering Device"
        case .deletingCloudHash:
            return "Deleting Cloud Hash"
        case .deletingTransactions:
            return "Deleting Transactions"
        case .deletingTags:
            return "Deleting Tags"
        case .deletingContacts:
            return "Deleting Contacts"
        case .deletingBalanceCache:
            return "Deleting Balance Cache"
        case .deletingConfiguration:
            return "Deleting Configuration"
        case .deletingDeviceRegistry:
            return "Deleting Device Registry"
        case .deletingBackupStatus:
            return "Deleting Backup Status"
        case .deletingAddressHistory:
            return "Deleting Address History"
        case .deletingUserProfile:
            return "Deleting User Profile"
        case .clearingUserDefaults:
            return "Clearing User Defaults"
        case .finalizingDeletion:
            return "Finalizing"
        }
    }
}

/// The scope a deletion actually ran with. Named on every delete (contract
/// rules 19 and 21) so the policy layer after the cleanup service can act on
/// what happened rather than recompute it: `WalletManager.deleteWallet(scope:)`
/// skips the FFI's final backup only on `.everywhere`.
nonisolated enum DeletionScope: String, Codable, Equatable {
    case localOnly    // this device's copy only; account state stays for the other devices
    case everywhere   // last-device full wipe: account state, seed and the backup slot go too
}

/// What Step 1 of the deletion did to this device's two registry entries.
/// `Codable` with the summary; `nonisolated` so the pure mapping and its
/// tests can build it off the main actor.
nonisolated enum DeviceUnregistrationRecord: Codable, Equatable, Sendable {
    case notAttempted
    /// Mirror entry and registry row both gone (or never there)
    case complete
    /// Mirror cleared; the CloudKit row could not be deleted. Named blocker
    /// that ages out after 30 days and that another device can unlink.
    case rowRetained(String)
    /// `unregisterCurrentDevice` threw before it could clear anything (the
    /// device ID was unreadable). A mirror ghost may remain.
    case failed(String)
}

/// Summary of what was deleted during wallet cleanup
struct DeletionSummary: Codable {
    /// Set by `performDeleteWalletData` from the `includeCloudData` it ran with
    var scope: DeletionScope = .localOnly
    var keychainDeleted: Bool = false
    var deviceUnregistration: DeviceUnregistrationRecord = .notAttempted
    /// Both stores clean. Kept for callers that only need the boolean.
    var deviceUnregistered: Bool { deviceUnregistration == .complete }
    var ubiquitousHashDeleted: Bool = false
    var userDefaultsCleared: Bool = false
    var iCloudBackupDeleted: Bool = false
    
    var transactionsDeleted: Int = 0
    var transactionTagAssignmentsDeleted: Int = 0
    var transactionContactAssignmentsDeleted: Int = 0
    var exitHistoryDeleted: Int = 0
    var pendingSendMetadataDeleted: Int = 0
    var tagsDeleted: Int = 0
    var contactsDeleted: Int = 0
    var contactAddressesDeleted: Int = 0
    var balanceCacheDeleted: Int = 0
    var configurationsDeleted: Int = 0
    var deviceRegistrationsDeleted: Int = 0
    var backupStatusDeleted: Int = 0
    var addressHistoryDeleted: Int = 0
    var userProfileDeleted: Int = 0
    
    let timestamp: Date
    
    var totalItemsDeleted: Int {
        transactionsDeleted +
        transactionTagAssignmentsDeleted +
        transactionContactAssignmentsDeleted +
        exitHistoryDeleted +
        pendingSendMetadataDeleted +
        tagsDeleted +
        contactsDeleted + 
        contactAddressesDeleted + 
        balanceCacheDeleted + 
        configurationsDeleted + 
        deviceRegistrationsDeleted +
        backupStatusDeleted +
        addressHistoryDeleted +
        userProfileDeleted
    }
    
    var cloudDataDeleted: Bool {
        totalItemsDeleted > 0
    }
    
    /// Merge another summary into this one
    mutating func merge(_ other: DeletionSummary) {
        keychainDeleted = keychainDeleted || other.keychainDeleted
        // Step 1 runs once, in the outer summary; a sub-summary never
        // attempted it, so the outer record stands unless it is empty
        if deviceUnregistration == .notAttempted {
            deviceUnregistration = other.deviceUnregistration
        }
        ubiquitousHashDeleted = ubiquitousHashDeleted || other.ubiquitousHashDeleted
        userDefaultsCleared = userDefaultsCleared || other.userDefaultsCleared
        iCloudBackupDeleted = iCloudBackupDeleted || other.iCloudBackupDeleted
        
        transactionsDeleted += other.transactionsDeleted
        transactionTagAssignmentsDeleted += other.transactionTagAssignmentsDeleted
        transactionContactAssignmentsDeleted += other.transactionContactAssignmentsDeleted
        exitHistoryDeleted += other.exitHistoryDeleted
        pendingSendMetadataDeleted += other.pendingSendMetadataDeleted
        tagsDeleted += other.tagsDeleted
        contactsDeleted += other.contactsDeleted
        contactAddressesDeleted += other.contactAddressesDeleted
        balanceCacheDeleted += other.balanceCacheDeleted
        configurationsDeleted += other.configurationsDeleted
        deviceRegistrationsDeleted += other.deviceRegistrationsDeleted
        backupStatusDeleted += other.backupStatusDeleted
        addressHistoryDeleted += other.addressHistoryDeleted
        userProfileDeleted += other.userProfileDeleted
    }
    
    /// Human-readable summary string
    var summaryDescription: String {
        var parts: [String] = []
        
        if transactionsDeleted > 0 {
            parts.append(String(localized: "\(transactionsDeleted) transactions"))
        }
        if tagsDeleted > 0 {
            parts.append(String(localized: "\(tagsDeleted) tags"))
        }
        if contactsDeleted > 0 {
            parts.append(String(localized: "\(contactsDeleted) contacts"))
        }
        if contactAddressesDeleted > 0 {
            parts.append(String(localized: "\(contactAddressesDeleted) addresses"))
        }
        if balanceCacheDeleted > 0 {
            parts.append(String(localized: "\(balanceCacheDeleted) balance cache records"))
        }
        if backupStatusDeleted > 0 {
            parts.append(String(localized: "\(backupStatusDeleted) backup status records"))
        }
        if addressHistoryDeleted > 0 {
            parts.append(String(localized: "\(addressHistoryDeleted) address history records"))
        }
        
        if parts.isEmpty {
            return String(localized: "settings_no_cloud_data_deleted", defaultValue: "No cloud data deleted")
        } else {
            return String(localized: "settings_deleted_summary %@", defaultValue: "Deleted: \(parts.joined(separator: ", "))")
        }
    }
}

/// Deletion-fate inventory for every SwiftData model in the app schema.
/// WalletWipeCoverageTests asserts these three lists exactly cover
/// SwiftDataHelper.appSchemaModels — adding a @Model without deciding its
/// deletion fate fails the test (Wallet_Deletion_And_Rejoin.md).
enum WalletWipeCoverage {
    /// Deleted directly by a delete* step in WalletDataCleanupService
    static let directlyWiped: [any PersistentModel.Type] = [
        PersistentTransaction.self,
        PersistentExitCache.self,
        PendingPaymentMetadata.self,
        PendingTagAssignment.self,
        PersistentTag.self,
        PersistentContact.self,
        ArkBalanceModel.self,
        OnchainBalanceModel.self,
        WalletConfiguration.self,
        DeviceRegistration.self,
        BackupStatus.self,
        PersistentAddress.self,
        UserProfile.self
    ]

    /// Removed via relationship cascade from a directly wiped owner
    static let cascadeWiped: [any PersistentModel.Type] = [
        TransactionTagAssignment.self,      // cascade from PersistentTransaction
        TransactionContactAssignment.self,  // cascade from PersistentTransaction
        PersistentContactAddress.self       // cascade from PersistentContact
    ]

    /// Deliberately NOT wiped — every entry must state its reason
    static let exempt: [any PersistentModel.Type] = []
}

/// Deletion-scope inventory for account-shared state OUTSIDE SwiftData:
/// iCloud Keychain items and iCloud KVS keys. A device-scoped ("local-only")
/// deletion must NEVER destroy a `.fullWipeOnly` entry — these are shared
/// property of the remaining devices. Two incidents define this inventory:
/// the seed deletion (2026-08-19) and the network-config deletion
/// (2026-08-20), both the same fault: a device-scoped action destroying
/// account-scoped state. Consistency is test-asserted
/// (WalletDeletionRejoinTests); completeness is maintained by review — every
/// new shared key gets an entry HERE with a scope.
enum SharedStateWipeCoverage {
    enum Scope {
        case fullWipeOnly   // deleted only on the last-device full wipe
        case deviceLocal    // this device's copy only; account copies untouched
    }

    struct Entry {
        let key: String
        let store: String
        let scope: Scope
    }

    static let entries: [Entry] = [
        Entry(key: "com.arke.wallet / mnemonic",           store: "iCloud Keychain", scope: .fullWipeOnly),
        Entry(key: "com.arke.wallet.mnemonicHash",         store: "iCloud KVS",      scope: .fullWipeOnly),
        Entry(key: "com.arke.wallet.networkConfigId",      store: "iCloud KVS",      scope: .fullWipeOnly),
        // Full config JSON beside the id (custom Ark servers, 2026-10-29); same
        // owner and scope as the id, cleared by the same two calls
        Entry(key: "com.arke.wallet.networkConfig",        store: "iCloud KVS",      scope: .fullWipeOnly),
        // The per-device primary flag. Since 2026-11-13 the device's own
        // unregister and an unlink by another device remove that device's
        // flag with its mirror entries, and the full wipe removes every
        // device's flag (contract rule 28: a stale flag must not stand in as
        // primary evidence). Scope stays fullWipeOnly for *other* devices'
        // flags on a local-only deletion.
        Entry(key: "device_<id>_* (registration mirror)",  store: "iCloud KVS",      scope: .fullWipeOnly),
        // The fast device registry that the deletion decision reads. Listed as
        // fullWipeOnly because that is the only path that clears *other* devices'
        // entries (clearDeviceRegistrationsFromKVStore); this device's own entries
        // are removed by unregisterCurrentDevice on every deletion, local-only
        // included, and before any step that can fail — leaving one behind
        // blocks every remaining device's full wipe forever (2026-09-23;
        // ordering 2026-10-16, Wallet_Deletion_Ghost_Hardening.md).
        Entry(key: "com.arke.device.registered.<hash>.<id>", store: "iCloud KVS",    scope: .fullWipeOnly),
        // The registration entry's identity sibling (name, platform; Device
        // Linking step 3, 2026-11-14). Decoration only: a device is a device
        // by its `registered.` key. Removed together with it by unlink,
        // unregister and the full wipe.
        Entry(key: "com.arke.device.identity.<hash>.<id>",  store: "iCloud KVS",    scope: .fullWipeOnly),
        // The wallet database backup (current slot + timestamped copies).
        // Emptied by deleteAllBackups on the full wipe, and the FFI shutdown
        // that follows must not refill it (WalletManager.deleteWallet(scope:),
        // 2026-10-14). On a local-only deletion the final backup is kept on
        // purpose: it is the newest copy a promoted secondary restores from.
        Entry(key: "Backups/db.sqlite (+ timestamped copies)", store: "iCloud Drive", scope: .fullWipeOnly),
        Entry(key: "com.arke.device / deviceId",           store: "local Keychain",  scope: .deviceLocal),
        // This install's link to the account wallet (DeviceLinkStore, Device
        // Linking step 1, 2026-11-13); cleared on every deletion so the next
        // launch asks again
        Entry(key: "com.arke.link.* (walletHash, linkedAt, accountToken)", store: "UserDefaults",  scope: .deviceLocal),
        // Written by the local-only deletion, cleared by the full wipe and by
        // every link (replaced the UserDefaults tombstone in step 2,
        // 2026-11-14): the link screen's "you removed this wallet" copy and
        // the unreadable-keychain routing
        Entry(key: "com.arke.link.left* (leftWalletHash, leftAt)", store: "UserDefaults", scope: .deviceLocal),
        Entry(key: "com.arke.wallet.hasRunLocally",        store: "UserDefaults",    scope: .deviceLocal),
        // Set by a full wipe until the bark directory is gone, and by the
        // delete views when it could not be removed; consumed by the next
        // create or import, cleared by every successful open (SecurityService)
        Entry(key: "com.arke.wallet.staleWalletDirectory", store: "UserDefaults",    scope: .deviceLocal),
        // Relay registration bookkeeping (RelayRegistrationService.PersistedRegistration);
        // cleared so a new wallet on this device mints its own authorization
        Entry(key: "com.arke.relay.* (5 keys)",            store: "UserDefaults",    scope: .deviceLocal),
        // Server refresh-rejection back-off (RefreshRejectionBackoff); a
        // cache of server verdicts about this wallet's VTXOs
        Entry(key: "com.arke.refresh.rejectedInputs",      store: "UserDefaults",    scope: .deviceLocal),
        // The fiat currency choice: wiped on every deletion, the next wallet
        // chooses again (DECIDED 2026-10-10)
        Entry(key: "fiatCurrency",                         store: "UserDefaults",    scope: .deviceLocal),
        // Deliberately survives deletion: public market data, not wallet
        // state, and re-fetched on its own schedule (DECIDED 2026-10-10)
        Entry(key: "Rates/rates-cache.json",               store: "Application Support", scope: .deviceLocal),
        // Store files a failed SwiftData load moved aside (SwiftDataHelper,
        // 2026-12-20): this wallet's payment metadata, removed on every
        // deletion
        Entry(key: "SwiftDataStore-SetAside/",             store: "Application Support", scope: .deviceLocal),
        // What the user did with the denied-permission expiry notice
        // (ExpiryNoticeDismissals): about this device's permission
        Entry(key: "com.arke.refresh.expiryNoticeDismissals", store: "UserDefaults", scope: .deviceLocal),
        // Deliberately survives deletion: re-registration rewrites it, and
        // clearing it would make the next launch report a routine secondary
        // registration as an unexplained demotion
        Entry(key: "device_<id>_selfWroteIsPrimary",       store: "UserDefaults",    scope: .deviceLocal),
        // Layer 1 of the access verdict. Cleared on every deletion and by any
        // primary claim (`writeOwnPrimaryFlag(true)`); left behind it held a
        // freshly created wallet in read-only mode (device run 2026-11-18)
        Entry(key: "device_<id>_wasDemoted",               store: "UserDefaults",    scope: .deviceLocal)
    ]
}

/// Deletion strategy based on device registry state
/// `nonisolated` so the pure `deletionStrategy(for:)` decision and its tests can
/// compare values outside the main actor
nonisolated enum DeletionStrategy: Equatable {
    case localOnly             // Delete seed + unregister device, keep iCloud data
    case promptForCloudData    // Ask user if they want to delete iCloud data too
    
    var title: String {
        switch self {
        case .localOnly:
            return "Other Devices Detected"
        case .promptForCloudData:
            return "Last Device"
        }
    }
    
    var message: String {
        switch self {
        case .localOnly:
            return "Other devices have this wallet. The wallet will be removed from this device only."
        case .promptForCloudData:
            return "This is the last device with this wallet. Do you want to delete all wallet data from iCloud?"
        }
    }
    
    var recommendedAction: String {
        switch self {
        case .localOnly:
            return "Delete from This Device"
        case .promptForCloudData:
            return String(localized: "button_delete_everything", defaultValue: "Delete Everything")
        }
    }
}

/// Errors that can occur during wallet cleanup
enum WalletCleanupError: LocalizedError {
    case noModelContext
    case keychainError(OSStatus)
    case keychainDeletionFailed(Error)
    case saveFailed(Error)
    /// The pre-wipe recheck found evidence the screen's assessment didn't
    /// have (a device registered while the user was confirming). Nothing was
    /// deleted; the payload carries the fresh assessment so the screen can
    /// resurface the updated blockers.
    case fullWipeScopeInvalidated(WalletDataCleanupService.DeletionAssessment)
    /// A refresh or the launch load was running at the moment of the first
    /// destructive step. Nothing was deleted; the user retries once the
    /// delete screen offers the button again.
    case refreshInProgress

    var errorDescription: String? {
        switch self {
        case .noModelContext:
            return "No model context available for data deletion"
        case .keychainError(let status):
            return "Keychain error: \(status)"
        case .keychainDeletionFailed(let error):
            return "Failed to delete keychain data: \(error.localizedDescription)"
        case .saveFailed(let error):
            return "Failed to save deletion changes: \(error.localizedDescription)"
        case .fullWipeScopeInvalidated:
            return String(localized: "error_delete_scope_changed",
                          defaultValue: "The device list changed while you were confirming. Nothing was deleted — review the updated list and try again.")
        case .refreshInProgress:
            return String(localized: "error_delete_refresh_in_progress",
                          defaultValue: "A refresh started while you were confirming. Nothing was deleted — try again in a moment.")
        }
    }
}

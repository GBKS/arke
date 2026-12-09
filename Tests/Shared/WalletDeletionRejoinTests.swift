//
//  WalletDeletionRejoinTests.swift
//  ArkéTests
//
//  Tests for the one-wallet-per-iCloud-account enforcement introduced in
//  Wallet_Deletion_And_Rejoin.md: the local-deletion tombstone routing, the
//  wallet-creation guard, and the wipe-coverage inventory that keeps
//  WalletDataCleanupService in sync with the app schema.
//

import Testing
import Foundation
import SwiftData

#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

// MARK: - Wallet Creation Guard

@Suite("Account Wallet Signals (creation guard)")
struct AccountWalletSignalsTests {

    @Test("Clean account allows creation")
    func cleanAccount() {
        #expect(!WalletManager.accountHasWalletSignals(
            kvsHashPresent: false, mnemonicStatus: .notFound, leftBreadcrumbPresent: false))
    }

    @Test("KVS hash alone refuses creation")
    func kvsHash() {
        #expect(WalletManager.accountHasWalletSignals(
            kvsHashPresent: true, mnemonicStatus: .notFound, leftBreadcrumbPresent: false))
    }

    @Test("Synced mnemonic alone refuses creation")
    func mnemonicFound() {
        #expect(WalletManager.accountHasWalletSignals(
            kvsHashPresent: false, mnemonicStatus: .found, leftBreadcrumbPresent: false))
    }

    @Test("Left breadcrumb alone refuses creation")
    func leftBreadcrumb() {
        // This install removed a wallet locally; the account still has it
        #expect(WalletManager.accountHasWalletSignals(
            kvsHashPresent: false, mnemonicStatus: .notFound, leftBreadcrumbPresent: true))
    }

    @Test("Unreadable keychain alone does NOT refuse creation")
    func unavailableKeychainIsNoSignal() {
        // A transiently broken keychain on a genuinely fresh install must not
        // brick onboarding; KVS hash and breadcrumb still guard dangerous cases
        #expect(!WalletManager.accountHasWalletSignals(
            kvsHashPresent: false, mnemonicStatus: .unavailable(-25308), leftBreadcrumbPresent: false))
    }
}

// MARK: - Wipe Coverage

@Suite("Wallet Wipe Coverage")
struct WalletWipeCoverageTests {

    private var coveredIdentifiers: Set<ObjectIdentifier> {
        Set(
            (WalletWipeCoverage.directlyWiped
             + WalletWipeCoverage.cascadeWiped
             + WalletWipeCoverage.exempt)
            .map { ObjectIdentifier($0) }
        )
    }

    @Test("Every schema model has a declared deletion fate")
    func schemaFullyCovered() {
        let covered = coveredIdentifiers
        for model in SwiftDataHelper.appSchemaModels {
            #expect(
                covered.contains(ObjectIdentifier(model)),
                "\(model) is in the app schema but has no deletion fate — add it to WalletWipeCoverage (directlyWiped, cascadeWiped, or exempt with a reason)"
            )
        }
    }

    @Test("Coverage lists contain no types outside the schema")
    func noPhantomCoverage() {
        let schema = Set(SwiftDataHelper.appSchemaModels.map { ObjectIdentifier($0) })
        for model in WalletWipeCoverage.directlyWiped + WalletWipeCoverage.cascadeWiped + WalletWipeCoverage.exempt {
            #expect(
                schema.contains(ObjectIdentifier(model)),
                "\(model) is listed in WalletWipeCoverage but absent from SwiftDataHelper.appSchemaModels — stale entry?"
            )
        }
    }

    @Test("No model is listed with two different fates")
    func noDoubleCoverage() {
        let all = (WalletWipeCoverage.directlyWiped
                   + WalletWipeCoverage.cascadeWiped
                   + WalletWipeCoverage.exempt)
            .map { ObjectIdentifier($0) }
        #expect(all.count == Set(all).count, "A model appears in more than one WalletWipeCoverage list")
    }

    @Test("Shared-state inventory is non-empty and has unique keys")
    func sharedStateInventoryConsistent() {
        let entries = SharedStateWipeCoverage.entries
        #expect(!entries.isEmpty)
        let keys = entries.map(\.key)
        #expect(keys.count == Set(keys).count, "Duplicate key in SharedStateWipeCoverage")
    }

    @Test("The seed, wallet hash, and network config are full-wipe-only")
    func criticalSharedStateIsFullWipeOnly() {
        // The two incident keys plus the seed: a device-scoped deletion must
        // never destroy these (2026-08-19 seed, 2026-08-20 network config).
        // The mirror entry is pinned too: it is the blocking evidence the
        // deletion decision reads, and the periodic cleanup that would have
        // pruned other devices' entries was deleted 2026-09-25 — rescoping
        // this entry must fail a test, not a review.
        let fullWipeKeys = SharedStateWipeCoverage.entries
            .filter { if case .fullWipeOnly = $0.scope { return true }; return false }
            .map(\.key)
        #expect(fullWipeKeys.contains("com.arke.wallet / mnemonic"))
        #expect(fullWipeKeys.contains("com.arke.wallet.mnemonicHash"))
        #expect(fullWipeKeys.contains("com.arke.wallet.networkConfigId"))
        // The full-config twin of the id (custom Ark servers, 2026-10-29): a
        // local-only delete that cleared it would strand the other device's
        // custom server exactly like the 2026-08-20 id incident.
        #expect(fullWipeKeys.contains("com.arke.wallet.networkConfig"))
        #expect(fullWipeKeys.contains("com.arke.device.registered.<hash>.<id>"))
        // The iCloud Drive backup slot: a local-only deletion keeps it (the
        // promoted secondary restores from it), the full wipe empties it and
        // nothing after may refill it (2026-10-14).
        #expect(fullWipeKeys.contains("Backups/db.sqlite (+ timestamped copies)"))
    }

    @Test("Merging the CloudKit sub-summary never narrows the deletion scope")
    func summaryScopeSurvivesMerge() {
        // WalletManager.deleteWallet(scope:) reads DeletionSummary.scope to
        // decide whether the FFI shutdown may write a backup. The outer
        // summary is stamped .everywhere, then merged with the CloudKit
        // sub-summary, which carries the default — the merge must not pull
        // the scope back to .localOnly, or the full wipe would back up again.
        #expect(DeletionSummary(timestamp: Date()).scope == .localOnly, "default must be the narrow scope")
        var outer = DeletionSummary(timestamp: Date())
        outer.scope = .everywhere
        outer.merge(DeletionSummary(timestamp: Date()))
        #expect(outer.scope == .everywhere)
    }

    @Test("Merging the CloudKit sub-summary never erases Step 1's record")
    func summaryUnregistrationRecordSurvivesMerge() {
        // Step 1 runs once, in the outer summary (since 2026-12-09 after the
        // CloudKit merge); a sub-summary carries .notAttempted and must never
        // overwrite a retained row, which is the export's only trace of a
        // blocker left behind
        var outer = DeletionSummary(timestamp: Date())
        outer.deviceUnregistration = .rowRetained("save failed")
        outer.merge(DeletionSummary(timestamp: Date()))
        #expect(outer.deviceUnregistration == .rowRetained("save failed"))
        #expect(outer.deviceUnregistered == false)

        var complete = DeletionSummary(timestamp: Date())
        complete.deviceUnregistration = .complete
        #expect(complete.deviceUnregistered)
    }
}

// MARK: - Deletion Strategy

@Suite("Deletion Strategy Evidence")
struct DeletionStrategyTests {

    @Test("Other devices present keeps the deletion local")
    func othersPresentIsLocalOnly() {
        #expect(WalletDataCleanupService.deletionStrategy(for: .othersPresent) == .localOnly)
    }

    @Test("A readable, empty registry unlocks the full wipe")
    func noneFoundPromptsForCloudData() {
        #expect(WalletDataCleanupService.deletionStrategy(for: .noneFound) == .promptForCloudData)
    }

    @Test("An unreadable registry must never offer the full wipe")
    func undeterminedIsConservative() {
        // The asymmetry that makes this the only safe default: a wrong "last
        // device" deletes the synchronizable seed account-wide and is
        // unrecoverable without a written phrase, while a wrong "local only"
        // just leaves data to clean up later
        #expect(WalletDataCleanupService.deletionStrategy(for: .undetermined) == .localOnly)
    }

    @Test("Only a definitively empty registry maps to the destructive strategy")
    func fullWipeHasExactlyOnePrecondition() {
        // Over allCases, not a hand-listed array: a newly added evidence kind
        // that falls through to .promptForCloudData must fail here
        let destructive = WalletDataCleanupService.OtherDeviceEvidence.allCases
            .filter { WalletDataCleanupService.deletionStrategy(for: $0) == .promptForCloudData }
        #expect(destructive == [.noneFound])
    }
}

// MARK: - Fast Device Registry (KVS mirror)

@Suite("KVS Device Registry Scan")
struct KVSDeviceRegistryTests {

    private static let prefix = DeviceRegistrationService.registeredDevicesPrefix
    private static let hash = "Zm9vYmFyaGFzaA=="   // base64, as the real PBKDF2 hash is
    private static let me = "11111111-1111-1111-1111-111111111111"
    private static let other = "22222222-2222-2222-2222-222222222222"

    @Test("A sibling device registration is seen")
    func findsOtherDevice() {
        let keys = [
            "\(Self.prefix)\(Self.hash).\(Self.me)",
            "\(Self.prefix)\(Self.hash).\(Self.other)"
        ]
        let found = DeviceRegistrationService.otherRegisteredDeviceIds(
            kvsKeys: keys, walletHash: Self.hash, currentDeviceId: Self.me)
        #expect(found == [Self.other])
    }

    @Test("This device alone reads as no others — the only case that unlocks a full wipe")
    func excludesSelf() {
        let keys = ["\(Self.prefix)\(Self.hash).\(Self.me)"]
        let found = DeviceRegistrationService.otherRegisteredDeviceIds(
            kvsKeys: keys, walletHash: Self.hash, currentDeviceId: Self.me)
        #expect(found.isEmpty)
    }

    @Test("Registrations for another wallet are ignored")
    func scopedToWalletHash() {
        let keys = ["\(Self.prefix)b3RoZXJoYXNo.\(Self.other)"]
        let found = DeviceRegistrationService.otherRegisteredDeviceIds(
            kvsKeys: keys, walletHash: Self.hash, currentDeviceId: Self.me)
        #expect(found.isEmpty)
    }

    @Test("Unrelated KVS keys are ignored")
    func ignoresForeignKeys() {
        let keys = [
            "com.arke.wallet.mnemonicHash",
            "com.arke.wallet.networkConfigId",
            "device_\(Self.other)_isPrimary",
            "\(Self.prefix)\(Self.hash).\(Self.other)"
        ]
        let found = DeviceRegistrationService.otherRegisteredDeviceIds(
            kvsKeys: keys, walletHash: Self.hash, currentDeviceId: Self.me)
        #expect(found == [Self.other])
    }

    @Test("A prefix with no device ID is not a device")
    func ignoresEmptyDeviceId() {
        let keys = ["\(Self.prefix)\(Self.hash)."]
        let found = DeviceRegistrationService.otherRegisteredDeviceIds(
            kvsKeys: keys, walletHash: Self.hash, currentDeviceId: Self.me)
        #expect(found.isEmpty)
    }

    @Test("A wallet hash that prefixes another wallet's hash doesn't leak")
    func prefixCollisionIsScoped() {
        // "abc" must not match keys belonging to wallet "abcdef"
        let keys = ["\(Self.prefix)abcdef.\(Self.other)"]
        let found = DeviceRegistrationService.otherRegisteredDeviceIds(
            kvsKeys: keys, walletHash: "abc", currentDeviceId: Self.me)
        #expect(found.isEmpty)
    }
}

// MARK: - Informed Override

/// The wallet could not be deleted from the account at all: a mirror entry with
/// no staleness cutoff blocked the full wipe indefinitely and S7's override was
/// never built (2026-09-23). These pin that the override is the only door from
/// `.localOnly` to a full wipe, so no error path can wander into one.
@Suite("Full Wipe Override")
struct FullWipeOverrideTests {

    @Test("The last device wipes everything without needing an override")
    func lastDeviceIncludesCloudData() {
        #expect(WalletDataCleanupService.includesCloudData(strategy: .promptForCloudData, overrideConfirmed: false))
    }

    @Test("Blocked deletion stays local unless overridden")
    func blockedDeletionStaysLocal() {
        #expect(!WalletDataCleanupService.includesCloudData(strategy: .localOnly, overrideConfirmed: false))
    }

    @Test("The override is what turns a blocked deletion into a full wipe")
    func overrideUnlocksFullWipe() {
        #expect(WalletDataCleanupService.includesCloudData(strategy: .localOnly, overrideConfirmed: true))
    }

    @Test("An override is never needed to reach the safe outcome")
    func overrideNeverDowngradesAFullWipe() {
        // Overriding a genuine last-device verdict must not somehow spare data
        #expect(WalletDataCleanupService.includesCloudData(strategy: .promptForCloudData, overrideConfirmed: true))
    }

    @Test("Only an explicit override can wipe shared state under a local-only verdict")
    func fullWipeUnderLocalOnlyHasExactlyOneCause() {
        // Over every strategy: with no override, .promptForCloudData is the sole
        // input that touches the account's seed. An error path that produced a
        // new strategy and defaulted to a wipe would fail here.
        let wipingWithoutOverride = [DeletionStrategy.localOnly, .promptForCloudData]
            .filter { WalletDataCleanupService.includesCloudData(strategy: $0, overrideConfirmed: false) }
        #expect(wipingWithoutOverride == [.promptForCloudData])
    }
}

// MARK: - When the override is offered

/// The override valve shipped gated only on `.localOnly`, so it appeared on a
/// perfectly healthy two-device account — an unrecoverable account-wide wipe
/// offered one tap below copy that correctly said the wallet was on the primary
/// (reported 2026-09-24). It belongs only where there is no other way out.
@Suite("Override Availability")
struct OverrideAvailabilityTests {

    /// Injected everywhere so recency is deterministic under test.
    private static let now = Date(timeIntervalSince1970: 1_700_000_000)

    /// An aged mirror registration — well past the settle window, the ghost
    /// shape that motivated the override.
    private static let agedRegistration = now.addingTimeInterval(-30 * 24 * 60 * 60)

    private static func device(
        _ id: String,
        source: OtherWalletDevice.Source,
        isStale: Bool = false,
        name: String? = "Christoph's iPhone",
        registeredAt: Date? = agedRegistration
    ) -> OtherWalletDevice {
        OtherWalletDevice(
            deviceId: id,
            deviceName: name,
            // Production mirror-only entries have no heartbeat
            lastSeenAt: source == .kvsOnly ? nil : now,
            registeredAt: registeredAt,
            isStale: isStale,
            source: source
        )
    }

    @Test("A healthy named blocker does not get an override")
    func healthyBlockerHasNoOverride() {
        // The regression: delete-on-secondary with a live registered primary.
        // The remedies are to delete it there or unlink it here, not to wipe
        // the account
        let report = OtherDeviceReport(
            others: [Self.device("a", source: .registry)],
            registryUnreadable: false
        )

        #expect(!WalletDataCleanupService.shouldOfferOverride(strategy: .localOnly, report: report, now: Self.now))
    }

    @Test("An aged mirror-only blocker gets an override")
    func mirrorOnlyBlockerGetsOverride() {
        // unlinkDevice throws deviceNotFound with no row to delete, so without
        // the override this is the dead end that made the wallet undeletable
        let report = OtherDeviceReport(
            others: [Self.device("a", source: .kvsOnly, name: nil)],
            registryUnreadable: false
        )

        #expect(WalletDataCleanupService.shouldOfferOverride(strategy: .localOnly, report: report, now: Self.now))
    }

    @Test("A fresh mirror-only blocker gets NO override")
    func freshMirrorOnlyBlockerGetsNoOverride() {
        // The live-joining-partner scenario: a device joined an hour ago and
        // its CloudKit row is still in flight. Offering the override here put
        // an account-wide seed wipe one acknowledgement away from a healthy
        // device (2026-09-24 review finding).
        let report = OtherDeviceReport(
            others: [Self.device("a", source: .kvsOnly, name: nil, registeredAt: Self.now.addingTimeInterval(-3600))],
            registryUnreadable: false
        )

        #expect(!WalletDataCleanupService.shouldOfferOverride(strategy: .localOnly, report: report, now: Self.now))
    }

    @Test("The settle window boundary is exact")
    func settleWindowBoundary() {
        let atWindow = OtherDeviceReport(
            others: [Self.device("a", source: .kvsOnly, name: nil,
                                 registeredAt: Self.now.addingTimeInterval(-WalletDataCleanupService.mirrorSettleWindow))],
            registryUnreadable: false
        )
        #expect(WalletDataCleanupService.shouldOfferOverride(strategy: .localOnly, report: atWindow, now: Self.now))

        let justInside = OtherDeviceReport(
            others: [Self.device("a", source: .kvsOnly, name: nil,
                                 registeredAt: Self.now.addingTimeInterval(-WalletDataCleanupService.mirrorSettleWindow + 1))],
            registryUnreadable: false
        )
        #expect(!WalletDataCleanupService.shouldOfferOverride(strategy: .localOnly, report: justInside, now: Self.now))
    }

    @Test("A mirror entry with no readable timestamp stays doubtful")
    func missingMirrorTimestampStaysDoubtful() {
        // The write path always stamps, so a stampless entry is corrupt or
        // ancient; treating it as healthy would recreate the undeletable-wallet
        // dead end
        let report = OtherDeviceReport(
            others: [Self.device("a", source: .kvsOnly, name: nil, registeredAt: nil)],
            registryUnreadable: false
        )

        #expect(WalletDataCleanupService.shouldOfferOverride(strategy: .localOnly, report: report, now: Self.now))
    }

    @Test("A future registration timestamp reads as healthy")
    func futureRegisteredAtReadsAsHealthy() {
        // Clock skew pins the safe direction: a future-skewed stamp reads as
        // young → likely live → no override
        let report = OtherDeviceReport(
            others: [Self.device("a", source: .kvsOnly, name: nil, registeredAt: Self.now.addingTimeInterval(3600))],
            registryUnreadable: false
        )

        #expect(!WalletDataCleanupService.shouldOfferOverride(strategy: .localOnly, report: report, now: Self.now))
    }

    @Test("A stale blocker kept alive by the mirror gets an override")
    func staleBlockerGetsOverride() {
        // Sourced .registry, so the mirrorOnly check misses it; it only still
        // blocks because the mirror has no staleness cutoff
        let report = OtherDeviceReport(
            others: [Self.device("a", source: .registry, isStale: true)],
            registryUnreadable: false
        )

        #expect(WalletDataCleanupService.shouldOfferOverride(strategy: .localOnly, report: report, now: Self.now))
    }

    @Test("An unreadable registry gets an override — unless the mirror shows a fresh device")
    func unreadableRegistryGetsOverride() {
        // Both stores unreadable: report is nil. An outage must not make the
        // wallet permanently undeletable
        #expect(WalletDataCleanupService.shouldOfferOverride(strategy: .localOnly, report: nil, now: Self.now))

        // Registry unreadable but the mirror had an AGED blocker → escapable
        let partial = OtherDeviceReport(
            others: [Self.device("a", source: .kvsOnly, name: nil)],
            registryUnreadable: true
        )
        #expect(WalletDataCleanupService.shouldOfferOverride(strategy: .localOnly, report: partial, now: Self.now))

        // Registry unreadable but the mirror shows a FRESH device → that is
        // positive evidence of a likely-live device; no override
        let freshPartial = OtherDeviceReport(
            others: [Self.device("a", source: .kvsOnly, name: nil, registeredAt: Self.now.addingTimeInterval(-3600))],
            registryUnreadable: true
        )
        #expect(!WalletDataCleanupService.shouldOfferOverride(strategy: .localOnly, report: freshPartial, now: Self.now))
    }

    @Test("A healthy blocker vetoes the override even beside a ghost")
    func mixedHealthyAndGhostBlockersGetNoOverride() {
        // Decided 2026-09-25 (replaced the any-doubtful rule): one old ghost
        // must not unlock a wipe that also destroys a healthy named device's
        // seed. The remedy in the mixed case is to unlink the healthy device
        // first — then the ghost alone is all-doubtful and the override appears.
        let report = OtherDeviceReport(
            others: [
                Self.device("a", source: .registry),
                Self.device("b", source: .kvsOnly, name: nil)
            ],
            registryUnreadable: false
        )

        #expect(!WalletDataCleanupService.shouldOfferOverride(strategy: .localOnly, report: report, now: Self.now))
    }

    @Test("The last device is never offered an override")
    func lastDeviceHasNoOverride() {
        // .promptForCloudData already wipes everything; a second door is noise
        let empty = OtherDeviceReport(others: [], registryUnreadable: false)

        #expect(!WalletDataCleanupService.shouldOfferOverride(strategy: .promptForCloudData, report: empty, now: Self.now))
        #expect(!WalletDataCleanupService.shouldOfferOverride(strategy: .promptForCloudData, report: nil, now: Self.now))
    }

    @Test("Offering the override never decides the wipe on its own")
    func offeringIsNotConfirming() {
        // The two decisions must stay independent: this one is presentation,
        // includesCloudData is the irreversible one and needs confirmation
        let report = OtherDeviceReport(
            others: [Self.device("a", source: .kvsOnly, name: nil)],
            registryUnreadable: false
        )

        #expect(WalletDataCleanupService.shouldOfferOverride(strategy: .localOnly, report: report, now: Self.now))
        #expect(!WalletDataCleanupService.includesCloudData(strategy: .localOnly, overrideConfirmed: false))
    }
}

// MARK: - Full wipe revalidation (pre-wipe recheck)

/// The screen's assessment can be minutes old by the time the user confirms,
/// and a device can register (its KVS mirror lands in seconds) in that window.
/// `deleteWalletData` re-derives the verdict from fresh evidence immediately
/// before the first destructive step; these pin the decision it uses.
@Suite("Full Wipe Revalidation")
struct FullWipeRevalidationTests {

    private static let now = Date(timeIntervalSince1970: 1_700_000_000)

    private static func assessment(_ strategy: DeletionStrategy, others: [OtherWalletDevice] = [], reportNil: Bool = false) -> WalletDataCleanupService.DeletionAssessment {
        WalletDataCleanupService.DeletionAssessment(
            strategy: strategy,
            report: reportNil ? nil : OtherDeviceReport(others: others, registryUnreadable: false)
        )
    }

    private static func healthyDevice() -> OtherWalletDevice {
        OtherWalletDevice(deviceId: "a", deviceName: "Christoph's iPhone",
                          lastSeenAt: now, registeredAt: now.addingTimeInterval(-3600),
                          isStale: false, source: .registry)
    }

    private static func agedGhost() -> OtherWalletDevice {
        OtherWalletDevice(deviceId: "g", deviceName: nil,
                          lastSeenAt: nil, registeredAt: now.addingTimeInterval(-30 * 24 * 60 * 60),
                          isStale: false, source: .kvsOnly)
    }

    @Test("A genuine last device still proceeds")
    func lastDeviceStillLastProceeds() {
        #expect(WalletDataCleanupService.fullWipeStillJustified(
            assessment: Self.assessment(.promptForCloudData),
            overrideConfirmed: false, now: Self.now))
    }

    @Test("A device that appeared mid-confirmation aborts the wipe")
    func newBlockerAbortsUnconfirmedWipe() {
        // The TOCTOU kill shot: screen said last device, partner joined while
        // the sheet sat open, fresh evidence says .localOnly → abort
        #expect(!WalletDataCleanupService.fullWipeStillJustified(
            assessment: Self.assessment(.localOnly, others: [Self.healthyDevice()]),
            overrideConfirmed: false, now: Self.now))
    }

    @Test("An override survives while the block stays doubtful")
    func overrideSurvivesWhileBlockStaysDoubtful() {
        #expect(WalletDataCleanupService.fullWipeStillJustified(
            assessment: Self.assessment(.localOnly, others: [Self.agedGhost()]),
            overrideConfirmed: true, now: Self.now))
    }

    @Test("An override aborts when a healthy blocker appears")
    func overrideAbortsWhenHealthyBlockerAppears() {
        // The override was confirmed against ghost-only evidence; a live
        // device arriving invalidates that basis
        #expect(!WalletDataCleanupService.fullWipeStillJustified(
            assessment: Self.assessment(.localOnly, others: [Self.healthyDevice(), Self.agedGhost()]),
            overrideConfirmed: true, now: Self.now))
    }

    @Test("A registry outage at confirmation time does not strand the override")
    func registryOutageAtConfirmTimeDoesNotStrandTheOverride() {
        // (.localOnly, nil report) is the .undetermined shape; the override
        // must stay usable through an outage or the wallet is undeletable again
        #expect(WalletDataCleanupService.fullWipeStillJustified(
            assessment: Self.assessment(.localOnly, reportNil: true),
            overrideConfirmed: true, now: Self.now))
    }

    @Test("Revalidation can veto a wipe but never invent one")
    func revalidationNeverInventsAWipe() {
        // For every strategy × override: justified ⇒ includesCloudData.
        // The recheck narrows the confirmed scope; it must never widen it.
        let assessments: [WalletDataCleanupService.DeletionAssessment] = [
            Self.assessment(.promptForCloudData),
            Self.assessment(.localOnly),
            Self.assessment(.localOnly, others: [Self.healthyDevice()]),
            Self.assessment(.localOnly, others: [Self.agedGhost()]),
            Self.assessment(.localOnly, reportNil: true),
            Self.assessment(.promptForCloudData, reportNil: true)
        ]
        for assessment in assessments {
            for overrideConfirmed in [true, false] {
                let justified = WalletDataCleanupService.fullWipeStillJustified(
                    assessment: assessment, overrideConfirmed: overrideConfirmed, now: Self.now)
                if justified {
                    #expect(WalletDataCleanupService.includesCloudData(
                        strategy: assessment.strategy, overrideConfirmed: overrideConfirmed))
                }
            }
        }
    }
}

// MARK: - Deletion assessment orchestration

/// The pure-layer tests above pin the decisions; these pin the WIRING — the
/// mappings inside `assessDeletion` and the recheck inside `deleteWalletData`.
/// A regression there (e.g. an error path mapped to `.noneFound`) would bypass
/// every pinned invariant while all the pure tests stay green.
@MainActor
@Suite("Deletion Assessment Orchestration")
struct DeletionAssessmentOrchestrationTests {

    private struct RegistryUnavailable: Error {}

    private static func makeService() -> WalletDataCleanupService {
        WalletDataCleanupService(taskManager: TaskDeduplicationManager())
    }

    private static func report(others: [OtherWalletDevice]) -> OtherDeviceReport {
        OtherDeviceReport(others: others, registryUnreadable: false)
    }

    private static func healthyDevice() -> OtherWalletDevice {
        OtherWalletDevice(deviceId: "a", deviceName: "Christoph's iPhone",
                          lastSeenAt: Date(), registeredAt: Date().addingTimeInterval(-3600),
                          isStale: false, source: .registry)
    }

    @Test("Blockers map to .localOnly with the report attached")
    func blockersMapToLocalOnlyWithReportAttached() async {
        let service = Self.makeService()
        let expected = Self.report(others: [Self.healthyDevice()])
        service.otherDeviceReportProvider = { _ in expected }

        let assessment = await service.assessDeletion()

        #expect(assessment.strategy == .localOnly)
        #expect(assessment.report == expected)   // the evidence survives to the UI
    }

    @Test("An empty report maps to the full-wipe prompt")
    func emptyReportMapsToFullWipePrompt() async {
        let service = Self.makeService()
        service.otherDeviceReportProvider = { _ in Self.report(others: []) }

        let assessment = await service.assessDeletion()

        #expect(assessment.strategy == .promptForCloudData)
    }

    @Test("A provider throw maps to the conservative strategy with a nil report")
    func providerThrowMapsToConservativeNilReport() async {
        let service = Self.makeService()
        service.otherDeviceReportProvider = { _ in throw RegistryUnavailable() }

        let assessment = await service.assessDeletion()

        // Pins the mapping even if deletionStrategy(for:) is bypassed in a
        // refactor: no error path may reach the destructive strategy
        #expect(assessment.strategy == WalletDataCleanupService.deletionStrategy(for: .undetermined))
        #expect(assessment.report == nil)
    }

    // "Nothing destructive reached" is proven by the first destructive step
    // of each scope never running, as seen by its seam: the CloudKit row deletion (Step 2, the first destructive
    // act of a full wipe) and the unregister (Step 1, the first of a
    // local-only delete since the 2026-12-09 reorder). The service gets a
    // real in-memory context, so the proof no longer rests on a missing
    // context making performDeleteWalletData throw.

    /// Records which destructive steps a deletion reached, in order.
    private final class DestructiveStepProbe {
        var steps: [String] = []
    }

    private struct InjectedCloudKitFailure: Error {}

    /// A service wired so no destructive step can touch a real store before
    /// its seam records it: both seams installed, an in-memory context that
    /// passes the full wipe's context guard. The CloudKit seam always throws,
    /// a tripwire: a full wipe that wrongly gets past the pre-checks stops
    /// there, before the KVS, backup and keychain deletes, which would run
    /// against the test host's real stores (review 2026-12-09, F1).
    private static func makeProbedService() throws -> (WalletDataCleanupService, DestructiveStepProbe, ModelContainer) {
        let service = makeService()
        let probe = DestructiveStepProbe()
        let container = try ModelContainer(
            for: DeviceRegistration.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        service.setModelContext(container.mainContext)
        service.cloudKitDataDeleter = { _ in
            probe.steps.append("cloudKit")
            throw InjectedCloudKitFailure()
        }
        service.deviceUnregistrar = {
            probe.steps.append("unregister")
            return .complete(mirrorEntriesRemoved: 1, rowExisted: true)
        }
        return (service, probe, container)
    }

    @Test("The pre-wipe recheck aborts on fresh evidence, before anything destructive")
    func revalidationRunsOnFreshEvidence() async throws {
        let (service, probe, container) = try Self.makeProbedService()
        // The stale screen verdict said "last device"; the fresh evidence at
        // execution time has a blocker
        service.otherDeviceReportProvider = { _ in Self.report(others: [Self.healthyDevice()]) }

        do {
            _ = try await service.deleteWalletData(strategy: .promptForCloudData, overrideConfirmed: false,
                                                   isLoadingWalletData: { false })
            Issue.record("Expected fullWipeScopeInvalidated")
        } catch let WalletCleanupError.fullWipeScopeInvalidated(fresh) {
            // The abort carries the fresh assessment for the UI
            #expect(fresh.strategy == .localOnly)
            #expect(fresh.report?.others.count == 1)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(probe.steps.isEmpty)
        withExtendedLifetime(container) {}
    }

    // The refresh gate (Wallet_Deletion_Partial_Failure.md §4.1): the delete
    // screen hides its button while wallet data loads, and the service
    // re-checks the same signal at its first step for a refresh that started
    // between the button and the slide.

    @Test("A refresh running at the first step aborts the wipe with nothing deleted")
    func refreshGateAbortsBeforeAnythingDestructive() async throws {
        let (service, probe, container) = try Self.makeProbedService()
        service.otherDeviceReportProvider = { _ in Self.report(others: []) }   // full wipe justified

        do {
            _ = try await service.deleteWalletData(strategy: .promptForCloudData, overrideConfirmed: false,
                                                   isLoadingWalletData: { true })
            Issue.record("Expected refreshInProgress")
        } catch WalletCleanupError.refreshInProgress {
            // expected
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(probe.steps.isEmpty)
        withExtendedLifetime(container) {}
    }

    @Test("The refresh gate also guards the local-only path")
    func refreshGateGuardsLocalOnlyDeletion() async throws {
        let (service, probe, container) = try Self.makeProbedService()
        // No scope recheck on .localOnly, so the gate is the only pre-step

        do {
            _ = try await service.deleteWalletData(strategy: .localOnly, overrideConfirmed: false,
                                                   isLoadingWalletData: { true })
            Issue.record("Expected refreshInProgress")
        } catch WalletCleanupError.refreshInProgress {
            // expected
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(probe.steps.isEmpty)
        withExtendedLifetime(container) {}
    }

    // The abort-after-Step-1 fix (Wallet_Deletion_Ghost_Hardening.md §12,
    // DECIDED 2026-12-09): an unregister ahead of the CloudKit step left a
    // device whose deletion failed running the wallet with no registration,
    // and another device was offered the full wipe of the shared seed.

    @Test("A CloudKit failure on a full wipe leaves this device registered")
    func cloudKitFailureLeavesRegistrationIntact() async throws {
        let (service, probe, container) = try Self.makeProbedService()
        service.otherDeviceReportProvider = { _ in Self.report(others: []) }   // full wipe justified

        do {
            _ = try await service.deleteWalletData(strategy: .promptForCloudData, overrideConfirmed: false,
                                                   isLoadingWalletData: { false })
            Issue.record("Expected the CloudKit failure to abort the deletion")
        } catch is InjectedCloudKitFailure {
            // expected: the error reaches the delete screen's phase-1 catch
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        // The unregister — mirror clear and row delete — never ran
        #expect(probe.steps == ["cloudKit"])
        withExtendedLifetime(container) {}
    }

    @Test("When both pre-checks fail, the scope abort wins (it carries the information the screen needs)")
    func scopeAbortWinsOverRefreshGate() async {
        let service = Self.makeService()
        service.otherDeviceReportProvider = { _ in Self.report(others: [Self.healthyDevice()]) }

        do {
            _ = try await service.deleteWalletData(strategy: .promptForCloudData, overrideConfirmed: false,
                                                   isLoadingWalletData: { true })
            Issue.record("Expected fullWipeScopeInvalidated")
        } catch WalletCleanupError.fullWipeScopeInvalidated {
            // expected
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    // Step 1 (Wallet_Deletion_Ghost_Hardening.md §3.2): the unregister's
    // outcome is recorded, never fatal. On a full wipe Step 1 runs after the
    // CloudKit step, and the mirror — the half with no remedy — is cleared before anything
    // inside unregisterCurrentDevice can fail, so a retained row (a named,
    // unlinkable blocker) must not make the wallet undeletable.

    private struct DeviceIdUnavailable: Error {}

    @Test("Step 1 outcomes map onto the summary record")
    func unregistrationOutcomesMapOntoRecord() {
        typealias S = WalletDataCleanupService
        #expect(S.deviceUnregistrationRecord(.success(.complete(mirrorEntriesRemoved: 1, rowExisted: true))) == .complete)
        #expect(S.deviceUnregistrationRecord(.success(.complete(mirrorEntriesRemoved: 0, rowExisted: false))) == .complete)
        #expect(S.deviceUnregistrationRecord(.success(.rowRetained(mirrorEntriesRemoved: 1, reason: "save failed"))) == .rowRetained("save failed"))
        if case .failed = S.deviceUnregistrationRecord(.failure(DeviceIdUnavailable())) {
            // expected
        } else {
            Issue.record("A throw must map to .failed")
        }
    }

    @Test("A retained registry row does not stop a local-only deletion")
    func retainedRowDoesNotStopDeletion() async throws {
        let service = Self.makeService()
        service.deviceUnregistrar = { .rowRetained(mirrorEntriesRemoved: 1, reason: "save failed") }

        // Local-only with no model context: Steps 2 and 3 are skipped, so the
        // run reaches the summary without touching CloudKit, KVS or the
        // keychain (Steps 4 and 5 still write the host's UserDefaults)
        let summary = try await service.deleteWalletData(strategy: .localOnly, overrideConfirmed: false,
                                                         isLoadingWalletData: { false })

        #expect(summary.scope == .localOnly)
        #expect(summary.deviceUnregistration == .rowRetained("save failed"))
        #expect(summary.deviceUnregistered == false)
    }

    @Test("An unregister throw is recorded as failed and the deletion still completes")
    func unregisterThrowIsRecordedNotFatal() async throws {
        let service = Self.makeService()
        service.deviceUnregistrar = { throw DeviceIdUnavailable() }

        let summary = try await service.deleteWalletData(strategy: .localOnly, overrideConfirmed: false,
                                                         isLoadingWalletData: { false })

        if case .failed = summary.deviceUnregistration {
            // expected
        } else {
            Issue.record("Expected .failed, got \(summary.deviceUnregistration)")
        }
    }
}

// MARK: - Unlink verdict

/// `unlinkDevice` clears the mirror before it looks for the row, so the only
/// error left is "nothing in either store". A row-less ID whose mirror
/// entries were removed is the mirror-only ghost case, and removing it is a
/// successful unlink (Wallet_Deletion_Ghost_Hardening.md §3.4).
@Suite("Unlink Verdict")
struct UnlinkVerdictTests {

    @Test("Row and mirror entries: unlinked")
    func rowAndMirror() throws {
        try DeviceRegistrationService.unlinkVerdict(rowExisted: true, mirrorEntriesRemoved: 1)
    }

    @Test("Row only (mirror never arrived or already cleared): unlinked")
    func rowOnly() throws {
        try DeviceRegistrationService.unlinkVerdict(rowExisted: true, mirrorEntriesRemoved: 0)
    }

    @Test("Mirror-only ghost: unlinked — this is the case the remedy exists for")
    func mirrorOnly() throws {
        try DeviceRegistrationService.unlinkVerdict(rowExisted: false, mirrorEntriesRemoved: 2)
    }

    @Test("Nothing in either store is the only deviceNotFound")
    func nothingAnywhere() {
        #expect(throws: DeviceRegistrationError.self) {
            try DeviceRegistrationService.unlinkVerdict(rowExisted: false, mirrorEntriesRemoved: 0)
        }
    }
}

// MARK: - Stale wallet directory after a failed teardown

/// Route-anyway (DECIDED 2026-10-15): when the account-side deletion is done
/// but the bark directory could not be removed, the directory is marked
/// stale. A marked directory must not count as wallet evidence — the
/// keychain-unreadable detection branch would otherwise send a wiped install
/// back into the wallet UI (Wallet_Deletion_Partial_Failure.md §10, 1b).
@Suite("Stale Wallet Directory", .serialized)
struct StaleWalletDirectoryTests {

    @Test("A marked directory is not local wallet evidence")
    func markedDirectoryIsNotEvidence() {
        SecurityService.clearLocalWalletEvidence()
        SecurityService.recordStaleWalletDirectory()
        defer { SecurityService.clearStaleWalletDirectory() }

        #expect(SecurityService.hasStaleWalletDirectory())
        // Whatever the test host's sandbox holds on disk, the marker wins
        #expect(!SecurityService.hasLocalWalletEvidence())
    }

    @Test("The breadcrumb still counts with a marked directory — it is written by create/import, which clear the marker")
    func breadcrumbStillCounts() {
        SecurityService.recordStaleWalletDirectory()
        SecurityService.recordLocalWalletEvidence()
        defer {
            SecurityService.clearStaleWalletDirectory()
            SecurityService.clearLocalWalletEvidence()
        }

        #expect(SecurityService.hasLocalWalletEvidence())
    }

    @Test("Clearing the marker roundtrips")
    func clearRoundtrip() {
        SecurityService.recordStaleWalletDirectory()
        SecurityService.clearStaleWalletDirectory()

        #expect(!SecurityService.hasStaleWalletDirectory())
    }
}

// MARK: - Retry after a partial full wipe

/// A keychain failure is the one cleanup error that lands after the KVS
/// wallet hash is gone. The retry then assesses with a nil hash, which the
/// device report answers from the unscoped registry — whose rows the first
/// attempt already deleted. This pins that an empty unscoped registry still
/// reads as "last device", so the retry reaches the full wipe instead of
/// silently downgrading to local-only with the seed left behind
/// (Wallet_Deletion_Partial_Failure.md §4.2).
@Suite("Full Wipe Retry After Hash Loss")
struct FullWipeRetryAfterHashLossTests {

    @Test("A nil wallet hash with an empty registry still reads as the last device")
    func nilHashEmptyRegistryIsLastDevice() {
        let report = DeviceRegistrationService.otherDeviceReport(
            kvsEntries: [:],   // what the nil-hash fallback passes (`otherDeviceReport(walletHash:)`)
            walletHash: nil,
            registryDevices: [],
            currentDeviceId: "me",
            registryError: nil,
            now: Date(timeIntervalSince1970: 1_700_000_000)
        )

        #expect(!report.hasOthers)
        #expect(WalletDataCleanupService.deletionStrategy(for: report.hasOthers ? .othersPresent : .noneFound) == .promptForCloudData)
    }
}

// MARK: - Own identity unknown

/// The other-device check used to call `getOrCreateDeviceId()` before reading
/// either registry and throw on any keychain failure. The delete flow then
/// held a nil report, which `shouldOfferOverride` reads as "registries
/// unreadable" and answers with the full-wipe override — on a device whose
/// registries were never consulted (code review 2026-10-21, Tier 0). Since
/// 2026-12-04 an unknown own ID excludes nothing: both stores are read and
/// this device's own evidence counts as a blocker. These pin that decision.
@Suite("Own Identity Unknown")
struct OwnIdentityUnknownTests {

    private static let hash = "Zm9vYmFyaGFzaA=="
    private static let me = "11111111-1111-1111-1111-111111111111"
    private static let other = "22222222-2222-2222-2222-222222222222"
    private static let now = Date(timeIntervalSince1970: 1_700_000_000)

    private static func mirrorKey(_ deviceId: String) -> String {
        "\(DeviceRegistrationService.registeredDevicesPrefix)\(hash).\(deviceId)"
    }

    private static func ownRow(lastSeenAt: Date = now) -> RegistryDeviceSnapshot {
        RegistryDeviceSnapshot(deviceId: me, deviceName: "This iPhone", walletHash: hash,
                               lastSeenAt: lastSeenAt, isActive: true)
    }

    private static func report(
        kvsEntries: [String: Any] = [:],
        registryDevices: [RegistryDeviceSnapshot] = []
    ) -> OtherDeviceReport {
        DeviceRegistrationService.otherDeviceReport(
            kvsEntries: kvsEntries,
            walletHash: hash,
            registryDevices: registryDevices,
            currentDeviceId: nil,
            registryError: nil,
            now: now
        )
    }

    @Test("The KVS scan excludes nothing without an own ID")
    func scanExcludesNothing() {
        let keys = [Self.mirrorKey(Self.me), Self.mirrorKey(Self.other)]
        #expect(DeviceRegistrationService.otherRegisteredDeviceIds(kvsKeys: keys, walletHash: Self.hash, currentDeviceId: nil) == [Self.me, Self.other])
        // The known-ID path is unchanged
        #expect(DeviceRegistrationService.otherRegisteredDeviceIds(kvsKeys: keys, walletHash: Self.hash, currentDeviceId: Self.me) == [Self.other])
    }

    @Test("This device's own fresh row blocks and does not open the override")
    func ownFreshRowBlocksWithoutOverride() {
        let result = Self.report(
            kvsEntries: [Self.mirrorKey(Self.me): Self.now.timeIntervalSince1970],
            registryDevices: [Self.ownRow()]
        )

        #expect(result.hasOthers)
        #expect(result.others.map(\.deviceId) == [Self.me])
        #expect(result.others.first?.source == .registry)
        #expect(!result.registryUnreadable)
        // The screens read this to show no rows: one may be this device,
        // and unlinking oneself is a dead end
        #expect(result.ownIdentityUnknown)

        let strategy = WalletDataCleanupService.deletionStrategy(for: result.hasOthers ? .othersPresent : .noneFound)
        #expect(strategy == .localOnly)
        // The old outcome was `report: nil` → override offered. A fresh,
        // named, registry-backed blocker is the one kind that must veto it.
        #expect(!WalletDataCleanupService.shouldOfferOverride(strategy: strategy, report: result, now: Self.now))
    }

    @Test("This device's own young mirror entry vetoes the override before its row imports")
    func ownYoungMirrorEntryVetoes() {
        let result = Self.report(kvsEntries: [Self.mirrorKey(Self.me): Self.now.addingTimeInterval(-60).timeIntervalSince1970])

        #expect(result.mirrorOnly.map(\.deviceId) == [Self.me])
        #expect(!WalletDataCleanupService.shouldOfferOverride(strategy: .localOnly, report: result, now: Self.now))
    }

    @Test("Empty stores still read as the last device, as with a known ID")
    func emptyStoresAreLastDevice() {
        let result = Self.report()

        #expect(!result.hasOthers)
        #expect(WalletDataCleanupService.deletionStrategy(for: result.hasOthers ? .othersPresent : .noneFound) == .promptForCloudData)
    }

    @Test("A known ID keeps the remedy: the flag is only raised when nothing was excluded")
    func knownIdentityKeepsRemedy() {
        let result = DeviceRegistrationService.otherDeviceReport(
            kvsEntries: [:], walletHash: Self.hash, registryDevices: [Self.ownRow()],
            currentDeviceId: Self.me, registryError: nil, now: Self.now
        )
        #expect(!result.ownIdentityUnknown)
        #expect(!result.hasOthers)
    }
}

// MARK: - Registry error propagation

/// Pure rule behind the other-device check: an unreadable registry with
/// corroborating mirror entries still answers "others exist"; with an empty
/// mirror it is genuine ignorance and must propagate.
@Suite("Registry Error Propagation")
struct RegistryErrorPropagationTests {

    private struct RegistryUnavailable: Error {}

    private static func report(others: [OtherWalletDevice], unreadable: Bool) -> OtherDeviceReport {
        OtherDeviceReport(others: others, registryUnreadable: unreadable)
    }

    private static func mirrorGhost() -> OtherWalletDevice {
        OtherWalletDevice(deviceId: "g", deviceName: nil, lastSeenAt: nil,
                          registeredAt: Date(timeIntervalSince1970: 1_690_000_000),
                          isStale: false, source: .kvsOnly)
    }

    @Test("An error with an empty mirror propagates")
    func errorWithEmptyMirrorPropagates() {
        let error = DeviceRegistrationService.registryErrorToPropagate(
            report: Self.report(others: [], unreadable: true),
            registryError: RegistryUnavailable()
        )
        #expect(error is RegistryUnavailable)
    }

    @Test("An error with mirror blockers is swallowed — the mirror still answers")
    func errorWithMirrorBlockersIsSwallowed() {
        let error = DeviceRegistrationService.registryErrorToPropagate(
            report: Self.report(others: [Self.mirrorGhost()], unreadable: true),
            registryError: RegistryUnavailable()
        )
        #expect(error == nil)
    }

    @Test("No error propagates nothing")
    func noErrorPropagatesNothing() {
        let error = DeviceRegistrationService.registryErrorToPropagate(
            report: Self.report(others: [], unreadable: false),
            registryError: nil
        )
        #expect(error == nil)
    }
}

// MARK: - Mirror key selection (ghost cleanup)

/// `unregisterCurrentDevice` only cleared the mirror when a registry row
/// existed, so a fresh adopt or an already-deduped row left an entry that
/// outlived the device and blocked every remaining device's full wipe forever.
@Suite("Mirror Key Selection")
struct MirrorKeySelectionTests {

    private static let prefix = DeviceRegistrationService.registeredDevicesPrefix
    private static let me = "11111111-1111-1111-1111-111111111111"
    private static let other = "22222222-2222-2222-2222-222222222222"

    @Test("A device's entries are found across every wallet hash")
    func findsEntriesForAllWallets() {
        // Leaving here means leaving: a row's hash and the account's hash can
        // disagree, and clearing only one of them recreates the ghost
        let keys = [
            "\(Self.prefix)Zm9vYmFyaGFzaA==.\(Self.me)",
            "\(Self.prefix)b3RoZXJoYXNo.\(Self.me)",
            "\(Self.prefix)Zm9vYmFyaGFzaA==.\(Self.other)"
        ]
        let found = DeviceRegistrationService.mirrorKeys(forDeviceId: Self.me, in: keys)

        #expect(found.count == 2)
        #expect(found.allSatisfy { $0.hasSuffix(Self.me) })
    }

    @Test("Other devices' entries are never touched")
    func leavesOtherDevicesAlone() {
        // Removing a live device's entry would tell the remaining device it is
        // alone, which unlocks the wipe that destroys the shared seed
        let keys = ["\(Self.prefix)Zm9vYmFyaGFzaA==.\(Self.other)"]
        #expect(DeviceRegistrationService.mirrorKeys(forDeviceId: Self.me, in: keys).isEmpty)
    }

    @Test("Non-registry keys are never removed")
    func ignoresForeignKeys() {
        let keys = [
            "com.arke.wallet.mnemonicHash",
            "device_\(Self.me)_isPrimary",
            "device_\(Self.me)_selfWroteIsPrimary"
        ]
        #expect(DeviceRegistrationService.mirrorKeys(forDeviceId: Self.me, in: keys).isEmpty)
    }

    @Test("An empty device ID matches nothing")
    func emptyDeviceIdMatchesNothing() {
        // Otherwise the suffix check degenerates to "any key ending in a dot"
        let keys = ["\(Self.prefix)Zm9vYmFyaGFzaA==.\(Self.me)", "\(Self.prefix)Zm9vYmFyaGFzaA==."]
        #expect(DeviceRegistrationService.mirrorKeys(forDeviceId: "", in: keys).isEmpty)
    }

    @Test("A device ID that suffixes another is not matched")
    func doesNotMatchBySubstring() {
        // "...-2222" must not match a device whose id ends with those characters
        let keys = ["\(Self.prefix)Zm9vYmFyaGFzaA==.aaaa\(Self.other)"]
        #expect(DeviceRegistrationService.mirrorKeys(forDeviceId: Self.other, in: keys).isEmpty)
    }
}

// MARK: - Layer 2: the KVS primary-flag mirror

/// `shouldBlockWalletAccess` layer 2 reads a flag that only this device ever
/// writes, so a fresh secondary read back its own registration's `false` and
/// logged "🛑 Blocked: iCloud KV store indicates demotion" — right outcome,
/// wrong reason. These pin that the outcome is unchanged while the claim is not.
@Suite("Mirror Primary Verdict")
struct MirrorPrimaryVerdictTests {

    @Test("No flag written means the mirror has no opinion, and must not block")
    func absentFlagIsNotEvidence() {
        // bool(forKey:) collapses absent into false; treating that as "not
        // primary" would put every pre-registration launch into read-only
        let verdict = WalletManager.mirrorPrimaryVerdict(mirrorValue: nil, selfWroteValue: nil)

        #expect(verdict == .noOpinion)
        #expect(!verdict.blocksWalletAccess)
    }

    @Test("A primary flag does not block")
    func primaryDoesNotBlock() {
        let verdict = WalletManager.mirrorPrimaryVerdict(mirrorValue: true, selfWroteValue: true)

        #expect(verdict == .primary)
        #expect(!verdict.blocksWalletAccess)
    }

    @Test("A secondary's own registration write is not a demotion")
    func ownRegistrationWriteIsNotDemotion() {
        // The defect: a fresh adopt registers non-primary, mirrors false, then
        // reads it back one layer later
        let verdict = WalletManager.mirrorPrimaryVerdict(mirrorValue: false, selfWroteValue: false)

        #expect(verdict == .notPrimary(selfWritten: true))
        #expect(verdict.blocksWalletAccess)
    }

    @Test("A false flag this device did not write is reported as such")
    func flagWrittenElsewhereIsDistinguished() {
        let verdict = WalletManager.mirrorPrimaryVerdict(mirrorValue: false, selfWroteValue: true)

        #expect(verdict == .notPrimary(selfWritten: false))
        #expect(verdict.blocksWalletAccess)
    }

    @Test("A missing breadcrumb is not read as a self-write")
    func missingBreadcrumbDoesNotClaimSelfWrite() {
        // Installs predating the breadcrumb have no record; guessing "we wrote
        // it" would relabel a real demotion as routine
        let verdict = WalletManager.mirrorPrimaryVerdict(mirrorValue: false, selfWroteValue: nil)

        #expect(verdict == .notPrimary(selfWritten: false))
        #expect(verdict.blocksWalletAccess)
    }

    @Test("Every not-primary verdict blocks, however it was reached")
    func blockingIsUnchangedByTheReason() {
        // The reason is for the log and the copy; it must never change the gate
        for selfWrote in [true, false, nil] {
            #expect(WalletManager.mirrorPrimaryVerdict(mirrorValue: false, selfWroteValue: selfWrote).blocksWalletAccess)
        }
    }
}

// MARK: - Other-Device Report (the two registries merged)

/// The deletion decision reads two stores that disagree in practice — the KVS
/// mirror converges in seconds, the CloudKit-backed registry in minutes or never
/// — and the 2026-09-23 dead end was the result: the delete dialog said "your
/// other devices keep access" (mirror) while Linked Devices said "1 device"
/// (registry). These pin which store wins each question, and in particular that
/// the *blocking set* is unchanged from the boolean this report replaced.
@Suite("Other Device Report")
struct OtherDeviceReportTests {

    private static let prefix = DeviceRegistrationService.registeredDevicesPrefix
    private static let hash = "Zm9vYmFyaGFzaA=="
    private static let me = "11111111-1111-1111-1111-111111111111"
    private static let other = "22222222-2222-2222-2222-222222222222"
    private static let third = "33333333-3333-3333-3333-333333333333"

    private static let now = Date(timeIntervalSince1970: 1_700_000_000)
    private static let fresh = now.addingTimeInterval(-3600)
    private static let longAgo = now.addingTimeInterval(-40 * 24 * 60 * 60)

    private struct RegistryUnreadable: Error {}

    private static func mirrorKey(_ deviceId: String, walletHash: String = hash) -> String {
        "\(prefix)\(walletHash).\(deviceId)"
    }

    private static func snapshot(
        _ deviceId: String,
        name: String = "Christoph's iPhone",
        walletHash: String = hash,
        lastSeenAt: Date = fresh,
        isActive: Bool = true
    ) -> RegistryDeviceSnapshot {
        RegistryDeviceSnapshot(
            deviceId: deviceId,
            deviceName: name,
            walletHash: walletHash,
            lastSeenAt: lastSeenAt,
            isActive: isActive
        )
    }

    private static func report(
        kvsEntries: [String: Any] = [:],
        walletHash: String? = hash,
        registryDevices: [RegistryDeviceSnapshot] = [],
        registryError: Error? = nil
    ) -> OtherDeviceReport {
        DeviceRegistrationService.otherDeviceReport(
            kvsEntries: kvsEntries,
            walletHash: walletHash,
            registryDevices: registryDevices,
            currentDeviceId: me,
            registryError: registryError,
            now: now
        )
    }

    // MARK: The mirror-only ghost — the case with no remedy in the delete flow

    @Test("A mirror entry with no registry row blocks, unnamed and not unlinkable")
    func mirrorOnlyGhostBlocks() {
        let result = Self.report(kvsEntries: [Self.mirrorKey(Self.other): 1_699_000_000.0])

        #expect(result.hasOthers)
        #expect(result.others.count == 1)
        #expect(result.mirrorOnly.map(\.deviceId) == [Self.other])
        // Nothing can be shown but the ID, and unlinkDevice would throw
        // deviceNotFound — hence the need for an override valve
        #expect(result.unlinkable.isEmpty)
        #expect(result.others.first?.deviceName == nil)
        #expect(result.others.first?.registeredAt == Date(timeIntervalSince1970: 1_699_000_000))
    }

    @Test("A mirror entry with an unreadable timestamp still blocks")
    func mirrorEntryWithoutUsableTimestampStillBlocks() {
        // Never drop a blocker because its bookkeeping value was unexpected
        let result = Self.report(kvsEntries: [Self.mirrorKey(Self.other): "not a timestamp"])

        #expect(result.hasOthers)
        #expect(result.others.first?.registeredAt == nil)
        #expect(result.others.first?.source == .kvsOnly)
    }

    @Test("A mirror-only device is named when any row knows it, without becoming unlinkable")
    func mirrorOnlyGhostBorrowsAName() {
        // An inactive row can't reach this function in production
        // (getOtherDevices filters isActive), but the naming contract shouldn't
        // depend on that: a name we have is better than "Unknown device"
        let result = Self.report(
            kvsEntries: [Self.mirrorKey(Self.other): 1_699_000_000.0],
            registryDevices: [Self.snapshot(Self.other, name: "Old iPhone", isActive: false)]
        )

        #expect(result.others.first?.deviceName == "Old iPhone")
        #expect(result.others.first?.source == .kvsOnly)
        #expect(result.unlinkable.isEmpty)
    }

    // MARK: Blocking set identical to the boolean it replaced

    @Test("A fresh registry row blocks on its own")
    func freshRegistryRowBlocks() {
        let result = Self.report(registryDevices: [Self.snapshot(Self.other)])

        #expect(result.hasOthers)
        #expect(result.others.first?.source == .registry)
        #expect(result.others.first?.deviceName == "Christoph's iPhone")
        #expect(result.others.first?.isStale == false)
        #expect(result.unlinkable.count == 1)
    }

    @Test("A stale registry row alone does not block")
    func staleRegistryRowDoesNotBlock() {
        // Matches the pre-existing `others.contains { !$0.isStale }`: the
        // registry side has always applied the 30-day cutoff
        let result = Self.report(registryDevices: [Self.snapshot(Self.other, lastSeenAt: Self.longAgo)])

        #expect(!result.hasOthers)
    }

    @Test("A stale registry row blocks when the mirror corroborates it, and keeps its name")
    func staleRowWithMirrorEntryBlocks() {
        // The mirror has no staleness cutoff by design, so it wins the blocking
        // question — but the row still wins the naming question
        let result = Self.report(
            kvsEntries: [Self.mirrorKey(Self.other): 1_699_000_000.0],
            registryDevices: [Self.snapshot(Self.other, name: "Sold iPhone", lastSeenAt: Self.longAgo)]
        )

        #expect(result.others.count == 1)
        #expect(result.others.first?.source == .registry)
        #expect(result.others.first?.deviceName == "Sold iPhone")
        #expect(result.others.first?.isStale == true)
        #expect(result.others.first?.lastSeenAt == Self.longAgo)
    }

    @Test("A device in both stores is reported once")
    func noDuplicateAcrossStores() {
        let result = Self.report(
            kvsEntries: [Self.mirrorKey(Self.other): 1_699_000_000.0],
            registryDevices: [Self.snapshot(Self.other)]
        )

        #expect(result.others.count == 1)
        #expect(result.others.first?.source == .registry)
        // Both timestamps survive the merge: heartbeat and registration date
        #expect(result.others.first?.lastSeenAt == Self.fresh)
        #expect(result.others.first?.registeredAt == Date(timeIntervalSince1970: 1_699_000_000))
    }

    // MARK: The only state that may unlock a full wipe

    @Test("This device alone in both stores is the last device")
    func aloneInBothStores() {
        let result = Self.report(
            kvsEntries: [Self.mirrorKey(Self.me): 1_699_000_000.0],
            registryDevices: [Self.snapshot(Self.me)]
        )

        #expect(!result.hasOthers)
        #expect(!result.registryUnreadable)
    }

    @Test("Another wallet's devices are ignored on both sides")
    func scopedToWalletHash() {
        let result = Self.report(
            kvsEntries: [Self.mirrorKey(Self.other, walletHash: "b3RoZXJoYXNo"): 1_699_000_000.0],
            registryDevices: [Self.snapshot(Self.third, walletHash: "b3RoZXJoYXNo")]
        )

        #expect(!result.hasOthers)
    }

    @Test("Unrelated KVS keys are not devices")
    func ignoresForeignKeys() {
        let result = Self.report(kvsEntries: [
            "com.arke.wallet.mnemonicHash": Self.hash,
            "com.arke.wallet.networkConfigId": "signet",
            "device_\(Self.other)_isPrimary": false
        ])

        #expect(!result.hasOthers)
    }

    // MARK: "I don't know" must never read as "I am alone"

    @Test("An unreadable registry still reports the mirror's blockers")
    func unreadableRegistryKeepsMirrorEvidence() {
        // This is why the report tolerates the failure instead of throwing: the
        // mirror's proof that others exist is the one that must not be lost
        let result = Self.report(
            kvsEntries: [Self.mirrorKey(Self.other): 1_699_000_000.0],
            registryError: RegistryUnreadable()
        )

        #expect(result.hasOthers)
        #expect(result.registryUnreadable)
        #expect(result.mirrorOnly.count == 1)
    }

    @Test("An unreadable registry with an empty mirror is ignorance, not solitude")
    func unreadableRegistryWithEmptyMirrorIsNotEvidence() {
        // hasOthers is false here, which is exactly why the caller must rethrow
        // rather than pass this to the strategy as .noneFound — the flag is the
        // only thing distinguishing it from a genuine last device
        let result = Self.report(registryError: RegistryUnreadable())

        #expect(!result.hasOthers)
        #expect(result.registryUnreadable)
    }

    // MARK: Account wallet unknown (iCloud sign-out, S10)

    @Test("Without a wallet hash the mirror is unusable and the registry is read unscoped")
    func nilWalletHashFallsBackToUnscopedRegistry() {
        let result = Self.report(
            kvsEntries: [Self.mirrorKey(Self.other): 1_699_000_000.0],
            walletHash: nil,
            registryDevices: [Self.snapshot(Self.third, walletHash: "b3RoZXJoYXNo")]
        )

        // Mirror keys can't be addressed without the hash; the foreign-wallet
        // row counts, which is the documented pre-2026-09-21 behaviour
        #expect(result.others.map(\.deviceId) == [Self.third])
        #expect(result.others.first?.source == .registry)
    }

    // MARK: Presentation contract

    @Test("Blockers are ordered by how recently they were heard from")
    func orderedByRecency() {
        let result = Self.report(
            kvsEntries: [Self.mirrorKey(Self.third): Self.now.addingTimeInterval(-7200).timeIntervalSince1970],
            registryDevices: [
                Self.snapshot(Self.other, lastSeenAt: Self.now.addingTimeInterval(-60))
            ]
        )

        #expect(result.others.map(\.deviceId) == [Self.other, Self.third])
    }

    @Test("Blockers partition into unlinkable and mirror-only with nothing lost")
    func partitionCoversEveryBlocker() {
        // Phase 3 offers a different remedy per partition, so a blocker in
        // neither bucket would be a blocker with no way out at all
        let result = Self.report(
            kvsEntries: [Self.mirrorKey(Self.third): 1_699_000_000.0],
            registryDevices: [Self.snapshot(Self.other)]
        )

        #expect(result.others.count == 2)
        #expect(result.unlinkable.count + result.mirrorOnly.count == result.others.count)
        #expect(result.unlinkable.map(\.deviceId) == [Self.other])
        #expect(result.mirrorOnly.map(\.deviceId) == [Self.third])
    }
}

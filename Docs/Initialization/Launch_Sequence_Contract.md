# Launch Sequence Contract

Ordering invariants around app startup, wallet open/create/import, first
sync, exit progression, and multi-device detection. Each rule was learned
from an incident — the "or else" column is not hypothetical. This is a
contract, not a narrative: for flow walkthroughs see
`Wallet_First_Initialization.md` (this folder); the older three-flow walkthrough is archived at `../Archive/Implementations/Initialization/INITIALIZATION_FLOWS.md`.

**Maintenance:** when a startup-shaped bug is fixed, add its rule here (same
reflex as updating `Open_Follow_Ups.md`). Any PR that touches launch
ordering must check itself against this list. A rule whose Test column says
*none* is enforced by comments alone — that column doubles as the extraction
backlog for the pure-logic pattern (`ExitProgressionLogic` /
`ExitClaimSequence` style).

## Opening the wallet

**1. One single-step `Wallet.open` performs creation — never `initWallet()` first.**
A prior `initWallet` writes the properties row, turning the open into a
"subsequent" open and permanently disabling bark's seed-recovery scan (gated
on `created_now`), with no error and no re-scan API. We shipped this shape
for months; imports silently never recovered (2026-08-10, feedback §1.7).
Enforced: `BarkWalletFFI+WalletCreation.swift`. Test: none.

**2. Seed-only import: a recovery that never started means wipe-and-reopen, a started one is kept, and `skipRecovery` stays false.**
The recovery from seed starts only on the creating open, so when
`recoveryStatus()` reports `.failed` (or `.notRun`, unreachable there),
stop the daemon, wipe the seconds-old database, redo the creating open
(bounded retries). Since bark 0.9.0 (bindings v0.28.0, 2026-11-20) a
started recovery can park `.inProgress` and is resumed by every
`Wallet.sync()`, i.e. the app's refresh, not by the daemon; it is accepted,
never wiped, and the immediate `recoverVtxos` retry is skipped because it
fails while the recovery is being driven. Fresh-seed *creation* uses
`skipRecovery: true`; import must never. Until 2026-11-20 the rule read
"a nil recovery report means wipe-and-reopen".
Enforced: `BarkWalletFFI+WalletCreation.swift` (`openImportedWallet`,
decision in `ImportRecoveryLogic`). Test: `ImportRecoveryLogicTests`
(decision matrix and retry gate; the wipe-before-reopen mechanics remain
code-only).

**3. Wallet existence is `db.sqlite` OR `bark.sqlite` — never recreate-from-seed on a "missing" database.**
bark 0.11+ creates `db.sqlite`; a `bark.sqlite`-only probe false-detected "no
wallet" and restored a stale backup over a fresh wallet.
Enforced: `WalletBackupService.swift` (`hasLocalWalletFile`, the two-name
probe only). The "never recreate" half is **not enforced** at the launch
open: with no local file and no backup, `restoreWalletIfNeeded` logs "wallet
will start fresh" and `tryOpenExistingWallet` opens with the bindings'
default `createIfNotExists: true`; its own guard tests directory existence,
which `getWalletDirectory()` guarantees from the first init on, so a
missing database on a device that ran once reaches the create (audit
2026-11-12; open item in Tier 1 Data safety, "The regular wallet open
relies on…"). Test: none.

**4. Backup restore runs only when no wallet is open.**
An open wallet is authoritative; restoring over it pairs the keychain
mnemonic with a foreign database (e.g. a stale backup from a previously
deleted wallet, right after creation).
Enforced: `WalletManager.swift` (`restoreWalletIfNeeded`). Test: none.

**5. Network mismatch: seed-only import wipes stale data and retries; backup import surfaces the error and never wipes.**
Leftover data from another network can't be the wallet being seed-imported —
but a user-picked backup file is precious and the mismatch is user error.
Since 2026-11-17 the seed-only wipe is also refused while a link record
exists (`BarkErrorArke.existingWalletOnAnotherNetwork`): with a record the
directory is a linked wallet's database, reached through the launch-check
restore exit, and a wrong network must surface, never wipe. The same path
refuses a phrase whose hash is not the record's
(`BarkErrorArke.phraseNotThisWallets`) before opening anything. The backup
import parks the database it replaces as `db.sqlite.pre-import` and puts it
back on rollback (`WalletBackupService.rollBackUserBackupRestore`), so a
failed import never leaves the device with less than it had. Since fix 4
(2026-11-17) the account-slot restore at launch
(`restoreFromBackup(overwriteExisting: true)`) parks the same way and
writes `db.sqlite.slot-restore-pending` until the open confirms the copy;
a parked database with no live one, or with that marker, was stranded by
a kill and is put back by `WalletManager.putBackStrandedDatabaseIfAny`
before every primary open (launch, headless wake, both imports). The first
backup to the account slot runs in the manager after every check passed,
never inside the FFI import, so a rolled-back import never replaces the
slot. With a record, both import paths re-check the account's hash and
seed before the open and again right before the seed write, and refuse
with `accountChangedSinceLaunchCheck` if the account moved on or detection
closed the handle meanwhile.
Enforced: `WalletManager+Wallet.swift` (`importWallet` vs
`importWalletWithBackup`), `WalletManager.swift` (`restoreWalletIfNeeded`,
`initializePrimaryMode`), `WalletBackupService.swift`,
`BarkWalletFFI+WalletCreation.swift`. Test: `UserBackupRestoreTests`,
`RestoreExitGuardTests`.

**6. The mnemonic keychain item migrates to `afterFirstUnlock` at launch (idempotent).**
Background sync needs the seed after one unlock per boot; `whenUnlocked`
starves background tasks.
Enforced: `SecurityService.swift`. Test: `KeychainAccessibilityMigrationTests`.

## First refresh and sync

**7. Load/reveal addresses before the onchain history and balance reads.**
bark's revealed-SPK sync scans nothing until at least one address is
revealed; on a fresh import the first balance read must come after the
reveal or it reports zero (fixed 2026-08-12, commit `fc9a006`-adjacent).
The rule orders the bark *reveal*, not the display: since 2026-10-27
`AddressService` publishes the saved `PersistentAddress` rows at init (a
local read in `setModelContext`, before the open), so the receive screen no
longer waits behind the refresh; the Step 2c call stays and overwrites those
values when an Ark movement has marked the address used (the onchain sync never
does, corrected 2026-12-22). The Step 2c
reveal is conditional: `getCurrentReceiveAddress` returns a saved unused row
without calling bark, so a device with saved or synced rows does no bark
reveal there (audit 2026-11-12).
Enforced: `WalletManager.swift` (`performRefresh`, addresses-first step),
`AddressService.init` (history-first read). Test: `ReadOnlySyncedDataTests`
(`primaryServiceReadsHistoryAtInit`) for the init read; the reveal ordering
has none.

**7a. `vtxoRefreshService.start()` must come after the first `refresh()`.**
`start()` runs an immediate `checkAndRefreshVTXOs()`, whose Guard C
exclusion reads `WalletManager.transactions` — the unified service's
*stored* merge, populated by `performRefresh()`. Start the service first and
the launch-time check sees an empty transaction list, so Guard C is silently
inert. The launch check is one of four triggers: the hourly timer,
`checkAndRescheduleAfterForeground()` on every foreground return (since
2026-09-27) and `triggerImmediateCheck()` are the others, and all of them
run after the first refresh (corrected 2026-11-12; the text used to call the
launch check the only trigger besides the timer).
The same dependency is why `refreshAfterVTXOChange()` must call
`mergeTransactions()` and not just the Ark-only refetch (2026-09-21,
`Features/Refresh_Deduplication.md` §§1, 3.2).
Enforced: `WalletManager.performInitialization()` (`await refresh()` precedes
the `start()` block). Test: none — ordering is positional.

**7b. No `refresh()` work before bark's database is open.**
The `BarkWalletFFI` object exists from `WalletManager` init, but its handle
is only set once `openWalletIfNeeded()` returns in `initializePrimaryMode()`
(launch; create, import and the background wake set it on their own paths).
Refresh triggers aren't gated on launch progress — the mailbox push observer
is installed at init, pull-to-refresh only checks read-only mode — so a
refresh in that window ran every FFI read against a nil handle and
`TransactionService` showed a `walletNotInitialized` banner for the whole
session (2026-10-01). `performRefresh()` now skips when
`BarkWalletFFI.isWalletOpen` is false; nothing is lost, because launch calls
`refresh()` itself right after the open. Check the handle, not
`wallet != nil` — the object is never nil on a primary device.
Since 2026-12-22 `initialize()` can run again in the same process after a
failed open (`refreshOrReopen()`). Only `walletOpenFailed` allows it, and only
`mayReopen(after:)` sets that; any new screen that must keep bark closed has
to clear it, as `closeOpenWalletOnMismatch` does.
Views that load wallet data on `.task` have the same window and must wait for
`isInitialized` (set after the open, before the launch refresh) and reload
when it flips — `BalanceRefreshStatusViewModel` used to complete with empty
data pre-open and stayed empty until the next VTXO change, since its only
other reload trigger, `transactionVersion`, isn't bumped by the launch refresh.
Enforced: `WalletManager.performRefresh()` (open-handle guard);
`BalanceRefreshStatusViewModel.loadData()` + every view that owns one —
both status containers and `BalanceRefreshTag` (`onChange(of: isInitialized)`).
A new owner of that view model needs the same reload hook, or it sits in the
loading state for the session. `RefreshModalView`, the fourth owner, got the
hook on 2026-12-19 (audit 2026-11-12 A.9); in practice it cannot be opened
before the handle is set, since its only presenter is the compact status
indicator, which has no tap target in its loading state. Test: none.

**7c. Ark sync and the Ark reads come before the onchain BDK sync in every
full refresh.** bark's `Wallet::sync` does not touch the onchain wallet
(tag `bark-0.7.1`, `bark/src/lib.rs:1980`; also true at `bark-0.6.2`,
`lib.rs:1857`; verified 2026-10-14; still true at the deployed
`bark-0.8.0`, `lib.rs:2014`, read 2026-11-12; at `bark-0.9.3` it takes the
onchain wallet's lock only to record a new board's funding transaction, read
2026-12-22), while the onchain
sync is the long pole of a refresh (2.5–11.6 s in field exports). Ordering
it first held every new movement and the Ark balance behind it: field
export 2026-10-14, row shown at 6.0 s and Ark balance at 10.2 s after the
anchor, both readable by 3.5 s. `performRefresh()` therefore runs Step 2a
`syncArk()`, Step 2b an early movements + Ark balance read, Step 2c the
addresses and the only onchain sync (`OnchainTransactionService.syncWallet()`,
since 2026-12-22), then Step 3; the pass reads the onchain balance in Step 3 and
not beside Step 2c, because it overcounts while a fresh import walks its history
(a walk that fails halfway or hits its round limit still leaves such a figure
until the next refresh); and `BalanceService.refreshAllBalances`
publishes each side as it returns instead of awaiting both. The composed
`sync()` keeps onchain-then-Ark for its UI callers (ruling 2026-10-14).
Anything new that reads Ark state in a refresh goes into Step 2b or after
it, never between Step 2c and Step 3. Enforced: `WalletManager.performRefresh()`
(positional), `BalanceService.refreshAllBalances()`. Test: `ServerWaitTests`
(`oneOnchainSyncPerRefresh`) for one sync and the balance after it; pinning
the rest of the order needs the mid-refresh harness rule 7b also lacks; the device
check is the `Step 2b … after launch anchor` line against `Wallet ready`.
Since 2026-12-22 the Activity pull returns once Step 2b has published
(`refreshHasPublishedArkData`), so nothing after Step 2b may assume that
someone is still waiting (`Features/Onchain_Refresh_Time.md`). Since 2026-12-23
Step 2c starts with `revealKnownOnchainAddresses`, before the addresses load: a
database behind the shared address list would hand out one already in it, and
bark's sync would not see payments to those another device handed out
(`Features/Onchain_Scan_After_Handover.md`, `OnchainScanTests`).
Plan: `Features/Launch_Ark_First_Refresh.md`.

## Exit progression and Live Activities (iOS)

**8. Launch order: reattach → first `checkAndProgressExits` → `recreateMissingActivities` → reminder re-arm.**
On a fresh seed import bark replays already-completed exits through the
state machine, so they read as in-flight until the first pass settles them —
recreating earlier spawned a "Move complete 5/5" lock-screen activity for an
exit finished long ago (2026-08-13).
Enforced: `ExitProgressionLogic.swift` (`LaunchSequence.run`, called from
`ExitProgressionService.start`). Test: `ExitProgressTests`
(`LaunchSequenceTests/launchOrderIsPinned`).

**9. Activity recreation filters on `isInFlight`, never `isActive`.**
Claimed and cancelled exits stay in bark's exit list; an `isActive` filter
respawns a "complete" activity on every launch.
Enforced: `ExitProgressionService+LiveActivity.swift`
(`recreateMissingActivities`). Test: none.

**10. `endLiveActivity` recomputes step totals from fresh statuses when the caller has them.**
The last pushed update can predate the transaction chain becoming known
(fresh-import replay), freezing a short step estimate into the final banner
(the 5/5-instead-of-6/6 half of the 2026-08-13 incident).
Enforced: `ExitProgressionService+LiveActivity.swift` (`endLiveActivity`).
Test: none (aggregate math itself: `ExitProgressTests`).

**11. Claim sequence order is load-bearing: `recordClaim` immediately after broadcast; `snapshotStatuses` after `progressExits`.**
bark purges claimed exits from `getExitVtxos()` shortly after the claim —
the drained VTXO ids and the `ClaimInProgress` state carrying the claim txid
exist only in that window; miss it and the fee and claim links are gone
(feedback §1.5).
Enforced: `ExitProgressionLogic.swift` (`ExitClaimSequence.run`).
Test: `ExitProgressTests` (`testSequenceOrder`).

**12. Already-cancelled movements keep their date frozen on upsert.**
bark re-finishes cancelled exits on every sync where the tip advanced,
bumping `completed_at`; only the first transition into cancelled may set the
date (feedback §1.4).
Enforced: `TransactionService+Upsert.swift` (`updateExistingTransaction`).
Test: `TransactionUpsertDateFreezeTests`.

**13. Check-in reminders re-arm on every launch/backgrounding while exits are in flight, and clear when none are — after the first progression pass.**
Reminders used to be scheduled only at exit start and cancelled on launch,
so any relaunch mid-exit permanently disarmed them; re-arming before the
first pass arms them for replayed already-finished exits.
Enforced: `ExitProgressionService+LiveActivity.swift`
(`rescheduleCheckInRemindersIfNeeded`, also the tail of `userCheckedIn`;
`hasActiveExits()` is true for a Live Activity or an in-flight exit in the
manager's cache), `ArkeMobile.swift` (scene phase),
`NotificationsSettingView_iOS` (arms on `isInFlight`). The three gaps the
2026-11-12 audit listed (A.6) closed 2026-12-20. Test: none.

**13a. The exit path depends on the same operator as the Ark server (known limit, DECIDED 2026-10-10).**
Exit progression reads the chain through the configured Esplora, and on
both networks that is Second's (`mempool.second.tech`, `esplora.signet.2nd.dev`)
alongside Second's Ark server (a custom server set up at first use carries
its own Esplora field, prefilled with Second's). There is no second chain
source and no Settings entry, so a Second-wide outage takes the exit path down with the
server; the pre-signed exit protection holds only while the chain source
answers. Accepted for now rather than patched: the fallback chain source
(automatic or a recipe, which third party to trust) is designed as part of
the offline / server-down feature (Tier 1), which must exercise an exit
against an unreachable server before it ships. Until then, anyone reasoning
about "funds are safe because of unilateral exit" must add "while Second's
chain source is up".
Enforced: nothing — this rule records a limit, not a guard. Test: none.

## Multi-device

**14. Check demotion before opening the wallet.**
A demoted device must fall back to read-only mode without touching the seed;
the layered check (UserDefaults → iCloud KV → CloudKit cache) runs as step 0
of initialization. The UserDefaults layer is the breadcrumb
`device_<id>_wasDemoted`; since 2026-11-18 it is cleared wherever the own
mirror flag is written true (`writeOwnPrimaryFlag`, which every primary
claim goes through) and by every deletion that reaches Step 4, because a
breadcrumb that outlives the wallet it judged held a freshly created
wallet in read-only mode. Since 2026-11-13 the layers feed one pure verdict
(`WalletManager.accessVerdict`, rule 28): an unreadable device ID, a
missing row, or an unavailable registry with no positive mirror answer all
block, where they used to pass. Since 2026-09-25 the background wake path honors it too:
its headless open (`refreshRelayAuthInBackground`) checks
`shouldBlockWalletAccess()` before opening and answers `.nothingToDo` — a
demoted ex-primary with a leftover local db must not open bark on every wake,
and the new primary owns the mailbox, so retrying would never succeed.
Enforced: `WalletManager.swift` (`performInitialization`,
`shouldBlockWalletAccess`), `WalletManager+Notifications.swift`
(`refreshRelayAuthInBackground`, headless open). Test:
`MirrorPrimaryVerdictTests` pins layer 2 of `shouldBlockWalletAccess`; the
check-before-open ordering on both paths has none.

**15. Primary status is claimed only by explicit create/import — never inferred by detection paths.**
"First device" inference under sync lag created two primaries; detection
paths pass `allowPrimaryClaim: false`, and duplicates converge via
deterministic self-demoting reconciliation (earliest `becamePrimaryAt`,
falling back to `registeredAt`, deviceId tiebreak). Two other paths make a
device primary: the explicit `promoteThisDeviceToPrimary` (refused while a
primary row is visible) and `dedupeOwnRecords`, which keeps a pre-reinstall
primary row over a fresh secondary one and rewrites the KVS flag to match
(audit 2026-11-12).
Enforced: `DeviceRegistrationService.swift` (`registerCurrentDevice`,
`reconcilePrimaryConflicts`). Test: `PrimaryDeviceReconciliationTests` (the
pure winner rule only; the `allowPrimaryClaim` gate and the self-demotion
side effects have none).

**16. The device ID keychain item is non-synchronizable.**
It distinguishes "this device was wiped" from "the seed arrived on a new
device" — syncing it would collapse that distinction. Its class is
`AfterFirstUnlockThisDeviceOnly` since 2026-11-13 (migrated from
`WhenUnlockedThisDeviceOnly` on first read): still never migrates to another
device, but readable on a locked phone, which the headless gate in rule 28
needs.
Enforced: `DeviceRegistrationService.swift` (`getOrCreateDeviceId`). Test:
`DeviceIdAccessibilityMigrationTests` (the migration; the non-sync property
itself has none).

## Deletion

**17. Deletion order: reset manager state → end Live Activities immediately (sweep all, not just the tracked one) → clear notifications → unregister push → settle → delete files → clear local evidence. On a full wipe the FFI shutdown before the file delete writes no backup.**
State reset first prevents operations mid-deletion; the *immediate* activity
end matters because the standard end shows an hour-long summary advertising
an exit of a wallet that no longer exists, and the sweep catches orphans
from failed reattaches. The backup clause: the cleanup service empties the
iCloud Drive backup slot earlier in the same deletion, and the FFI's
`shutdownWallet()` used to back up unconditionally after its final sync, so
"Delete everything" put the deleted wallet's database straight back into the
account (traced 2026-10-08, fixed 2026-10-14,
`Features/Wallet_Deletion_Backup_Skip.md`). The scope comes from
`DeletionSummary.scope`, i.e. from the deletion that ran; local-only
deletion keeps its final backup, which is what a promoted secondary with no
local file restores.
Enforced: `WalletManager+Wallet.swift` (`deleteWallet(scope:)`),
`BarkWalletFFI+WalletLifecycle.swift` (`shutdownWallet(backingUp:)`),
`ExitProgressionService+LiveActivity.swift` (`endLiveActivityImmediately`).
Test: `WalletWipeCoverageTests` (in the file `WalletDeletionRejoinTests.swift`;
no suite has the file's name, so `-only-testing` needs the suite name) pins
the inventory entry and that merging
sub-summaries cannot narrow the scope; the writer → reader link
(`performDeleteWalletData` → the delete view → `deleteWallet(scope:)`) and
the ordering itself are traced by hand and proven on device, not by a test.
The opportunistic backups (app background hook, manual button) are suspended
for the whole deletion, since the wipe window between emptying the slot and
clearing the handle spans two network calls. "Reset manager state" includes
every service's in-memory list and cache that a later merge could
re-persist: the onchain transaction list survived deletion and Step 2b's
merge wrote the deleted wallet's onchain row into the next wallet created
in the same process (2026-10-14). **Deletion does not start while wallet
data is loading** (`WalletManager.isWalletBusy` = refreshing, initializing, or
a server call the app stopped waiting for, since 2026-12-22): the delete screen hides its button and says so, the cleanup
service re-checks the signal as its last pre-destructive check (after the
full-wipe scope guard, pinned by `scopeAbortWinsOverRefreshGate`) and aborts with
`refreshInProgress` having deleted nothing, and `refresh()` skips while
`isDeletionInProgress` is set, as do the seeding funnels and detection-path
device registration (rule 24 (d)). Chosen over
pausing inside the wipe (DECIDED 2026-10-15,
`Features/Wallet_Deletion_Partial_Failure.md`): the refresh is an
unstructured task with no cancellation point, and a visible wait before
committing is simpler than a pause, a resume and a timeout after. Inside
the cleanup service the fallible CloudKit row deletion runs before the
infallible KVS/backup writes, with a context rollback on failure, so every
failure before the seed step leaves a working wallet, this device's
registration included: `unregisterCurrentDevice` runs after the CloudKit
step and before the keychain step (DECIDED 2026-12-09,
`Features/Wallet_Deletion_Ghost_Hardening.md` §12), so on a full wipe only
a keychain failure follows it and on a local-only delete nothing fallible
does; a failure in the
manager's local teardown after the cleanup returned logs, clears the local
evidence, marks the leftover directory stale (`SecurityService`; the next
create or import removes it, since bark refuses to open a database for a
different phrase and only the FFI create removes a directory on its own)
and still routes (rule 20). Since 2026-12-23 a full wipe sets that marker
*before* it closes the wallet, so an app quit during the close no longer
leaves a folder that fails every import of another phrase; a local-only
deletion does not, because that folder may be opened again. Every successful
`Wallet.open` clears the marker. The close itself has no final sync, stops
the daemon only through `BarkWalletFFI.stopDaemon(of:)` (wake and stop with
nothing in between), and `shutdownWallet` joins a close already running; a
final backup first waits for bark calls in flight
(`Features/Wallet_Close_Silent_Server.md`, `WalletCloseTests`). Known residuals: the notification listener and
the progression timers are stopped only in the reset, after the cleanup, so
a payment landing inside the 5–15 s wipe window can write one row; and a
keychain-delete failure (rare, foreground) leaves the account state and the
local network config gone with the seed present — the retry completes the
wipe, but without it the next cold launch reconciles to `.noUsableConfig`.

**18. `includeCloudData` is strategy-derived; the seed is deleted only on a last-device full wipe.**
A fixed value either orphaned secondaries or destroyed the only seed copy
(fixed 2026-08-12).
Enforced: `WalletDataCleanupService.swift` (`deletionStrategy(for:)`,
`includesCloudData`, `fullWipeStillJustified`; the seed delete sits behind
`includeCloudData`). Test: `DeletionStrategyTests`, `FullWipeOverrideTests`,
`FullWipeRevalidationTests`, `DeletionAssessmentOrchestrationTests`; that the
keychain delete itself is skipped on local-only is not pinned (corrected
2026-11-12).

**19. Only `WalletDataCleanupService` may delete the mnemonic keychain item.**
A second deletion site inside `BarkWalletFFI.deleteWallet()` deleted the
synchronizable seed on *every* deletion — including local-only — propagating
account-wide via iCloud Keychain and defeating rule 18 one call later
(found 2026-08-19). The FFI layer deletes files only; keychain policy is the
cleanup service's alone. Legitimate `SecItemDelete` owners: the cleanup
service, `removeMnemonic()` (import rollback), and the accessibility
migration's delete-and-re-add fallback.
Enforced: `BarkWalletFFI+WalletCreation.swift` (comment),
`BarkWalletProtocol.swift` (contract). Test: none (sweep: grep `SecItemDelete`).

**20. Post-deletion routing re-runs full detection; a local-only deletion routes to the link screen, never onboarding.**
`onWalletDeleted` used to set `hasWallet = false` blindly, exposing
onboarding's Create path — which overwrites the account's synchronizable
seed. Since 2026-11-14 (device linking step 2) no install adopts the
account's wallet without a link record: detection step 0 evaluates
`DeviceLinkStore.launchRoute` and routes an unlinked install to
`.accountWalletAwaitingLink`, whose screen is the only way in. A local-only
deletion clears the record and writes the left breadcrumb
(`com.arke.link.left*`), so the next launch shows the link screen's "you
removed this wallet" copy; the breadcrumb also keeps a launch with an
unreadable keychain and a blank KVS off onboarding. The UserDefaults
tombstone and the rejoin screen are gone. `createWallet` independently
refuses when any account-level wallet signal exists.
Enforced: `SecurityService.swift` (detection step 0), `DeviceLinkStore.swift`
(`launchRoute`), `LinkWalletView.swift`, `MainView_iOS.swift` /
`MainView.swift` (`linkThisDevice`, `onWalletDeleted`),
`WalletDataCleanupService.swift` (Step 5), `WalletManager+Wallet.swift`
(`accountHasWalletSignals` guard).
Test: `LinkLaunchRouteTests`, `AccountWalletSignalsTests` (the pure
decisions; the detection re-run and the breadcrumb write have none).
Since 2026-11-16 (device linking step 5) the breadcrumb remembers the
link record's hash, not the KVS hash, so a removal from the launch-check
screen never remembers another account's wallet; it is kept while CloudKit
reports no iCloud account, because a blank KVS and a seedless keychain are
definitive only with an account present. `createWallet` also refuses while
a link record exists (`walletStillOnDevice`): the install still holds a
wallet whose database may be the only copy of its offchain state.

**21. Account-shared key-value state (KVS network config, KVS wallet hash, keychain seed) is deleted only by WalletDataCleanupService on a full wipe — never by device-scoped deletion paths.**
`WalletManager.deleteWallet()` used to call `NetworkConfigPersistence.clear()`
unconditionally, removing the shared network config from iCloud KVS on every
deletion: a local-only delete on one device stranded the live secondary on
default-mainnet, whose signet db then failed to open with a network mismatch
that looked like total data loss (2026-08-20). Same fault class as rule 19.
`clearLocal()` vs `clearEverywhere()` make the scope explicit; the inventory
of shared keys and their scopes lives in `SharedStateWipeCoverage`. Since
2026-10-29 the network config is two KVS keys, the id and the full config as
JSON (custom Ark servers resolve only through the latter); both have the same
owner and scope and are cleared by the same two calls. Related:
rule 22 reconciles the wallet's network against that shared config before the
first open instead of silently defaulting to mainnet. One exception, the
counterpart of rule 19's `removeMnemonic()`: the import rollback calls
`SecurityService.deleteHashFromUbiquitousStore()` when no hash existed
before the import; the cleanup service uses a private copy of the same
delete rather than that method (audit 2026-11-12).
Enforced: `NetworkConfigPersistence.swift`, `WalletDataCleanupService.swift`
(`SharedStateWipeCoverage`), `WalletManager.swift` (step 0-pre).
Test: `WalletWipeCoverageTests` (inventory consistency).

**22. Every path that opens the wallet reconciles its network against the account first — and no path reconciles after.**
The wallet object is built in `WalletManager.init` from the UserDefaults
cache, which can be absent (reinstall, local deletion + rejoin) or
stale-but-present (a switch that reached iCloud but not this device). Either
way bark opens on the wrong network: a full session against the wrong chain,
then rule 21's mismatch refusal on the next launch. Gating the recovery on
"no local config" is what allowed it — `syncFromiCloud()` writes the very key
the guard read, so MainView's `.task` sync disarmed it seconds before
`initialize()` ran (2026-09-23). The second half of the rule is not optional:
create/import set the network, save it locally, and mirror to iCloud
*asynchronously*, then call `initialize()` with the wallet already open — so
after an open the local value is the newer one, and syncing would overwrite a
just-saved config with a stale iCloud id and re-point a live wallet. Hence the
skip-when-open guard, and hence `reconciliation()` returning `.noUsableConfig`
rather than `load()`'s mainnet fallback for an unresolvable id. Network config
is the *only* class of state where the account's value overwrites this
device's (bark's wallet database is device-authoritative and never overwritten
by the account — transaction *metadata* does sync, see rule 23; the primary
flag uses a deterministic winner rule) — and only in the window before an
open. Two 2026-09-25 hardenings: the `.reapply` branch re-checks
`isWalletOpen` after its awaits (the top guard goes stale across suspension
points, and the background wake path isn't serialized with the "initialize"
funnel), and MainView's unconditional `syncFromiCloud()` was removed on both
platforms — redundant pre-open, and when it lost the race with the open it
flipped the cache under runtime `load()` readers (metadata export/import
network stamping) while the wallet ran on the old network.
Enforced: `WalletManager.swift`
(`reconcileNetworkConfigBeforeWalletOpen`, step 0-pre),
`WalletManager+Notifications.swift` (background wake open),
`NetworkConfigPersistence.swift` (`reconciliation`).
Test: `NetworkConfigReconciliationTests` (the decision; the skip-when-open
guard and the call-before-open ordering are code-only — sweep: grep
`openWalletIfNeeded`, every call site must reconcile first).

**23. Only `WalletDataCleanupService` deletes CloudKit-mirrored rows; every service-level reset is in-memory.**
`WalletManager.deleteWallet()` took no strategy parameter (it is
`deleteWallet(scope:)` today), so its
`resetManagerState()` ran identically for a local-only delete and a full wipe
— and it called `TransactionService.clearTransactionModels()` plus
`BalanceService.resetBalancesAndDeletePersisted()`. Those models are in
`appSchemaModels` with `cloudKitDatabase: .private`, so the deletes replicated
account-wide: deleting the wallet on a secondary blanked the primary's activity
list, and because `PersistentTransaction` cascades to
`TransactionTagAssignment` and `TransactionContactAssignment`, it destroyed
every tag and contact assignment in the account (2026-09-23). The transactions
returned on the primary's next refresh — re-upserted from bark movements — but
the assignments are unrecoverable, since bark knows nothing about them. Same
fault class as rules 19 and 21: a device-scoped action destroying
account-scoped state, one call after the strategy-aware service did the right
thing. Both dangerous methods were deleted rather than gated —
`resetBalancesInMemory()` already existed for this and had never been wired up.
Note the limit of the existing coverage test: it asserts that
`WalletWipeCoverage` accounts for every schema model, which says nothing about
strays in other files.
Enforced: `WalletManager+Wallet.swift` (`resetManagerState`),
`TransactionService+Utilities.swift` (comment in place of the method),
`BalanceService.swift` (`resetBalancesInMemory` is the only reset).
Test: `TransactionDeletionBlastRadiusTests` (the cascade, not the call site —
sweep: `grep "modelContext.delete"`, every hit outside
`WalletDataCleanupService` must be a single-row delete, a dedup
(`TransactionService+Upsert`, `SwiftDataHelper`, `BackupStatus`), or a
user-initiated bulk action. The sweep as of 2026-09-23 has two of the last
kind, both currently unwired: `TagService.deleteAllTags()` and
`ContactService.deleteAllContacts()`. Account-wide is *correct* for those —
the user is asking to delete their tags everywhere — but neither may ever be
called from a deletion, reset, or migration path. The 2026-11-12 sweep adds
hits the list above does not name: the dedups `dedupeOwnRecords`,
`buildExistingTransactionDictionary` (duplicate-txid transactions, every
upsert) and `BackupStatus.getSingleton`; `cleanupOldPendingMetadata`
(age-based multi-row delete of a mirrored model); the replace-all-assignments
loops for one transaction; and the dead
`OnchainTransactionService.clearPersistedTransactions` and
`SwiftDataHelper.cleanupDuplicateBackupStatus`; filed in Tier 4.)

**24. Evidence that blocks an irreversible action must be nameable on screen and overridable by the user.**
The counterpart to rule 23's lesson: rule 23 keeps a device-scoped action from
destroying account-scoped state, and this one keeps the *guard* against that
from becoming a cage. `otherDeviceReport(walletHash:)` lets fast iCloud KVS
mirror evidence stand on its own, ahead of the CloudKit registry (precedence,
not read order; `hasOtherActiveDevices` is now an uncalled wrapper over it)
— correct and load-bearing, since a
joining secondary reading the slower store would be told it was the last device
and would wipe the account's shared seed. But the mirror has no staleness cutoff
(its timestamp is written at registration and heartbeats never refresh it), so a
mirror entry for a device that is genuinely gone blocked the full wipe forever,
and S7's informed override had never been built. Result: **the wallet could not
be deleted from the account at all**, and every reinstall re-adopted it
(2026-09-23). Worse, the two surfaces disagreed — Linked Devices read the
registry and said "1 device" while the delete dialog read the mirror and said
others kept access — so the state was undiagnosable from inside the app.
Three obligations follow. (a) One source: anything the UI says about other
devices comes from `otherDeviceReport(walletHash:)`, which merges both stores
and marks mirror-only entries, never from one store per screen. (b) Name the
blockers, including "unrecognized device" when only the mirror knows one — an
unnameable blocker is the case the override exists for. (c) `.localOnly` reaches
a full wipe only through an explicit, acknowledged override
(`includesCloudData(strategy:overrideConfirmed:)`); no error, timeout or retry
may reach one — and that override is *offered* only where the block is doubtful
(`shouldOfferOverride(strategy:report:)`: every blocker must be doubtful — a
mirror-only entry older than the 48 h `mirrorSettleWindow`, a stale row the
mirror keeps alive — or the registry unreadable with no fresh mirror entry;
one healthy blocker removes the offer). Gating it on `.localOnly` alone
shipped it onto healthy two-device accounts, which inverts the rule: an
escape hatch presented as a routine option is its own hazard. Also fixed here: `unregisterCurrentDevice()` cleared the mirror
only inside `if let registration`, so a device whose row hadn't imported (fresh
adopt) or had already been deduped left a permanent ghost that each reinstall
re-wrote. (d) **This device's mirror entry is cleared before any step that
can fail** inside `unregisterCurrentDevice` and `unlinkDevice`; the deletion
itself unregisters only after its fallible CloudKit step (rule 17), so an
aborted wipe leaves this device's evidence in place. Both functions remove the KVS
entries first and only then touch the row (one gap: in
`unregisterCurrentDevice` the device-ID read can still throw ahead of the
clear, audit 2026-11-12); a retained row is reported as a
typed outcome (`UnregistrationOutcome` → `DeletionSummary.deviceUnregistration`,
error-level log) and never stops the deletion, because a row is a named
blocker that ages out after 30 days and that the other devices can unlink
(button on desktop, touch-and-hold on iPhone). A mirror-only entry can be
unlinked on iPhone since `unlinkVerdict` (2026-10-16); desktop has no
unlink for it (corrected 2026-11-12). The
2026-09-24 "unconditional" clear still sat behind a nil-context guard, the
device-ID read and the row's `save()`, and the cleanup service swallowed the
throw (2026-10-16, `Features/Wallet_Deletion_Ghost_Hardening.md`). Detection-path
device registration skips while `isDeletionInProgress` (the same switch as
the refresh and seeding skips in rule 17), checked inside the dedup task in
the same turn as its writes, so no registration can land after the
unregister and re-create the entry.
Enforced: `DeviceRegistrationService.swift`
(`otherDeviceReport`, `mirrorKeys(forDeviceId:in:)`, `unregisterCurrentDevice`,
`unlinkDevice`, `unlinkVerdict`, `registrationSuspended`),
`WalletDataCleanupService.swift` (`assessDeletion`, `includesCloudData`,
`deviceUnregistrationRecord`), `WalletManager+Wallet.swift`
(`setWalletDeletionInProgress`),
`DeleteWalletSettingView.swift` / `DeletePermanentlyConfirmationView.swift`
(named blockers, acknowledged override), `LinkedDevicesView*.swift`
(mirror-only rows, wallet-hash scoping; the registry-backed row list is
still built by the views themselves, without the 30-day filter).
Test: `OtherDeviceReportTests`, `FullWipeOverrideTests`,
`OverrideAvailabilityTests`, `MirrorKeySelectionTests`, `UnlinkVerdictTests`,
`DeletionAssessmentOrchestrationTests` (Step 1 record, non-fatal; a CloudKit throw never reaches Step 1). The
clear-first ordering and the in-task skip are traced by hand, not tested.

**25. Store and file writes on background-reachable paths hold a task assertion; `App.init()` does no filesystem probing.**
A process suspended while holding a SQLite or file lock is killed outright —
`RUNNINGBOARD 0xdead10cc` — and two of the three TestFlight crash signatures on
build 23 were exactly that, on background runs: a SwiftData save in
`registerCurrentDevice`, and `BarkWalletFFI.getWalletDirectory()`'s `.test`
writability probe 1.8s into a background launch while CloudKit's metadata
migrator held a connection on another thread (2026-09-24, found in Organizer,
never in our own logs). The kill is invisible from inside the app: the journal
records the wake and no completion, which reads as "iOS never granted us time"
rather than "we were killed mid-write". Two halves: take the assertion
*before* starting the write (`withBackgroundActivityAssertion`, per Apple's
guidance), and don't do avoidable filesystem work in the App's initializer,
which a background launch runs in full before anything knows the launch is
headless. The assertion is best-effort — a refused one runs the work
unprotected — so it lowers the odds rather than closing the hole; the real fix
for the launch half is lazy wallet construction. That half landed 2026-11-25
(`Features/Launch_Init_Deferral.md`): `Arke_mobile.init` no longer builds
the model container, the `WalletManager` or the `BarkWalletFFI` object;
`AppRuntime.obtain(reason:)` builds them once per process, on the first
demand from the window's root view (only while the app is not in the
background state) or from a BGTask or wake-push handler (under an
assertion). A launch that reaches neither — prewarm, a CloudKit silent
push — builds nothing. Verified on the simulator 2026-11-25: a silent push
to a terminated app launched it, the root view's `onAppear` fired in the
background state, and the guard built nothing.
Enforced: `BackgroundActivityAssertion.swift`,
`DeviceRegistrationService.swift` (`registerCurrentDevice`),
`WalletManager+Notifications.swift` (background wallet open, mailbox push
refresh), `BarkWalletFFI.swift` (`getWalletDirectory`), `AppRuntime.obtain`,
`AppRootView_iOS.buildRuntimeIfForeground`,
`BackgroundTaskCoordinator.walletManager(for:)`, and since 2026-12-19
(`Features/Background_Execution.md` §4 writer audit) the writers that run
outside a wake span: `WalletNotificationService.handleNotification`
(bark's event stream, `wallet-event`), `WalletManager.performRefresh`
(`wallet-refresh`), `WalletManager.refreshAfterVTXOChange`
(`vtxo-change-refresh`) and `WalletDataCleanupService.deleteWalletData`
(`wallet-deletion`). Wider than the title since then: the event stream and
the foreground refresh are not wake paths, but they are the writers a
backgrounding suspends mid-commit. `getWalletDirectory` still creates the
directory and runs the `.test` probe when the directory is missing — on
first demand, not in `App.init`.
Test: `AppRuntimeOwnershipTests` (one runtime per process, whichever
trigger asks first); the kill itself is only observable in Organizer.

**26. Default data is seeded only after the first CloudKit import pass completes, or when provably nothing can import — device role alone is not the guard.**
The seeding condition is "no local rows", which is briefly true on ANY fresh
install of an existing account: the store is empty until the first import
lands. The first guard (2026-09-23) was role-based and only covered
secondaries — a reinstalled primary (delete app → reinstall → import seed)
still seeded 9 fresh-UUID tags plus the faucet contact seconds before the
account's originals imported, and the duplicates synced account-wide
(2026-09-24 review finding). The decision is now
`defaultDataSeedingDecision(isReadOnlyMode:origin:firstImportCompleted:)`:
read-only never seeds; `.created` seeds immediately (creation refuses when any
account wallet signal exists, so a created wallet provably has nothing to
import); everything else waits for `CloudKitFirstImportGate` — a finished,
successful `NSPersistentCloudKitContainer` import event, which fires on fresh
accounts too (the import completes having found nothing) — with a 90 s timeout
so an iCloud-signed-out import doesn't starve. The timeout residual is capped
by insert-time dedup against the STORE: tags always fetched per name;
contacts fetch for an existing faucet row since 2026-09-25 (the in-memory
`contactCount` check can be stale against a just-landed import). The TagsView
"add default tags" button stays ungated — explicit user intent.
Enforced: `WalletManager.swift` (`defaultDataSeedingDecision`,
`seedDefaultDataIfAppropriate`), `CloudKitObserver.swift`
(`CloudKitFirstImportGate`), `ContactService+DefaultContacts.swift`
(insert-time dedup), `TagService.swift` (per-name fetch, pre-existing).
Test: `DefaultDataSeedingDecisionTests` (decision matrix + gate filter truth
table). On-device gate: reinstalled primary must end at exactly 9 tags +
1 faucet contact + customs.

**27. Relay push registration at launch and foreground is gated by the persisted authorization state — it mints only when renewal is due, never unconditionally.**
The mailbox authorization the relay holds lives 30 days (bark-ffi 0.25,
`RelayRegistrationService.mailboxAuthorizationExpirySecs`) and cannot be
revoked early, so re-minting on every launch is pure churn. The launch
`.task`, the `.active` scenePhase return and the APNs token observer all
route through `mintAndRegisterWithRelay`, which consults
`RelayRegistrationService.needsRenewal` against state persisted in
UserDefaults (`com.arke.relay.*`): renew only when no registration is
known, the device token changed, the registration was for another wallet's
mailbox, or the token is past the midpoint of its actual life. The
solicited paths (BGTask and wake push `forceRefresh()` first; the timer
resets the registration directly, to the same effect) are
exempt — they run because something asked for a refresh. Wallet deletion
and unregister clear the persisted state so a new wallet cannot inherit
"not due". Added 2026-09-26 (`Migrations/Bark-0.24.0-to-0.25.0/`).
Enforced: `WalletManager+Notifications.swift` (`mintAndRegisterWithRelay`),
`RelayRegistrationService.swift` (`needsRenewal`, `PersistedRegistration`),
`WalletDataCleanupService.swift` (`clearUserDefaults`). Tests:
`RelayRegistrationRenewalTests`, `RelayRegistrationPersistenceTests`.

**28. No path opens bark without positive evidence that this device is primary; "unknown" is read-only.**
Primary is claimed by explicit actions that write this device's row and
mirror flag first (create, import, promote; rule 15), so the gate before
every open asks for that evidence and treats its absence as read-only: an
unreadable device-ID item, a registry row that says secondary or does not
exist, or a registry that cannot be asked while the KV mirror has no
`primary` answer. The launch path turns every block into read-only
initialisation; the headless background open maps settled blocks
(demoted, secondary) to `.nothingToDo` and unknown ones to `.failed` so the
wake chain retries after the phone unlocks. Before 2026-11-13 the gate
returned "pass" on an unreadable ID and on a missing row, and
`checkReadOnlyMode` assumed primary on a nil row; the device run of that day
showed only a race and a UI flash rather than a spend window, and the rule
removes the race. The evidence is what this device has received: a
device that was offline when another device unlinked or wiped it still
holds its old row and flag until a sync arrives, and its first foreground
launch settles it. To keep that window to sync lag, unlink, unregister
and the full wipe remove the affected device's KVS primary flag, and the
headless launch reads the row through `WalletManager.headlessModelContainer`
rather than trusting the flag alone. The row is evidence only for the
wallet it was registered under (since 2026-11-16, range review G1): the
gate and detection ask `ownRowEvidence(fallbackContainer:walletHash:)`
about the linked wallet (the record's hash, else the account's) and a row
for another wallet reads as `.otherWallet`, which every reader treats as
no row, so a primary row left by a wallet that was wiped and replaced
elsewhere never opens the replacement; with no wallet to ask about a
found row is `.unavailable`, not a role. Detection takes the hash of the
seed in hand as the account hash whenever KVS is blank, so a record for
another wallet is a mismatch (the launch check), never a missing row the
link button would re-point. For the same reason
the pre-record self-heal in `launchRoute` yields to a left breadcrumb: an
install that deleted locally while its unregister retained the row shows
"you removed this wallet", it is not silently re-linked and restored. Companion state: the per-install link
record (`DeviceLinkStore`, `com.arke.link.*`), written by every successful
registration and cleared by the deletion's Step 4 (after the fallible
CloudKit and keychain steps, like the tombstone, so a deletion that throws
earlier leaves a working, still-linked wallet); the headless path refuses
to open bark for an install whose record is missing or names another
wallet (`Features/Device_Linking.md` §2, §11). The rule also holds for a
running session: a primary whose own registry row disappears (another
device's unlink or wipe, or a store reset) closes bark at once, without a
final backup, via `DeviceRegistrationService.liveDemotionVerdict` →
`.deviceUnlinkedWhileRunning` → `closeWalletForMigration(backingUp: false)`
(§11.6 there); and `initializePrimaryMode` re-checks the mode after the
FFI open so a demotion landing mid-open does not leave the daemon running.
Enforced: `WalletManager.swift` (`accessVerdict`, `walletAccessVerdict`,
`checkReadOnlyMode`, `performInitialization`, `initializePrimaryMode`,
`closeWalletForMigration`), `DeviceRegistrationService.swift`
(`loadRegisteredDevices`, `liveDemotionVerdict`),
`WalletManager+Notifications.swift` (`refreshRelayAuthInBackground`),
`DeviceRegistrationService.swift` (`registerCurrentDevice` writes the
record), `WalletDataCleanupService.swift` (clears it). Test:
`WalletAccessVerdictTests`, `DeviceLinkValidityTests`, `OwnRowEvidenceTests`,
`LiveUnlinkDemotionTests`; the wiring of the verdict into the two open paths
and of the live unlink into the shutdown is traced by hand.
Since 2026-11-16 (step 5) the record also carries the iCloud account
identity (`com.arke.link.accountToken`, the archived
`ubiquityIdentityToken`, backfilled on every healthy launch). A record
that names a wallet the account no longer has, or a different one, routes
to the launch-check screen (`LaunchCheckView`), which opens nothing and
registers nothing: deleted elsewhere (identity matches), different account
(identity differs or hash differs), signed out (CloudKit reports no
account), or undetermined — the screen never says "deleted" without the
identity match. Detection re-runs on the KVS account-change reason, on
`CKAccountChanged` and on foreground return, guarded so a healthy linked
wallet is not re-initialised; a mismatch reached while a wallet is open or
opening closes bark without a backup, so its database is never written to
another account's iCloud Drive (`closeOpenWalletOnMismatch` in both main
views). Test: `LaunchCheckCaseTests`.

**29. A local database written during this device's current primary tenure is never replaced by the backup slot; the date rule decides only for a database frozen from an earlier tenure.**
The slot's modification date is the writing device's clock at the end of
a backup pass (stamped on every pass since 2026-11-14), so it orders
backup *passes*, not wallet *content*. Two field-reachable shapes make an
older copy read newer: a lost primary that is still alive and backs up on
backgrounding after a takeover, and a device whose clock was ahead when a
backup was stamped. bark opens a same-wallet older copy without complaint
and the D2 discard then drops this device's newer database, with the
offchain state written since the backup (spends, a joined round, exit
progress). The principle: while a device is primary it is the wallet's
only writer, so a database it wrote as primary cannot be behind anything;
only a database frozen when the device stopped being primary (demoted,
unlinked, conflict-lost) can be superseded, by the device that was
primary in between. Since 2026-12-10 the restore compares the local file's
modification date (bark's last write; right after a slot restore it is the
other device's backup stamp carried over by `copyItem`, which reads as
predating the tenure and resolves to the slot's own bytes) with this
device's own row's `becamePrimaryAt` (set fresh by every primary claim:
create/import, promote, takeover; `registeredAt` for a primary row older
than the field, as in rule 15): written after the tenure start keeps the
local file with a notice-level line; written before falls through to the
date rule and the identical-bytes guard; an unreadable date or an
unreadable registry is "undetermined" and falls through too, so a
registry hiccup can never regress the handover. No inter-device skew
enters the comparison. The clock shape is covered only when the tenure
start itself was stamped by a sane clock: a clock ahead at the primary
claim and corrected later leaves a window equal to the skew in which
writes read as predating the tenure (review 2026-12-10, finding 3,
accepted). A promotion whose slot restore fails or is skipped lets bark
open the frozen database, after which it counts as this tenure's; that is
the same lock-in the date rule produced (the first write makes the local
file newer than the slot's stamp) and the guided flow's download gates
exist for it (finding 2, filed Tier 4). The export step applies the same
gate before its newer-file rule. Ordering by content (the SQLite change counter) was built
and withdrawn the same day: it orders one lineage, and every target
scenario is a fork, so it compared write volume and would have refused the
hand-back to a relinked ex-primary (`Features/Backup_Restore.md` §2.15).
Not covered, by ruling (§2.14): the no-local-file restore (the only copy
is restored), a foreign wallet in the slot (bark refuses it on open),
divergence surfacing and the hash sidecar (deferred).
Enforced: `WalletManager.swift` (`restoreWalletIfNeeded`),
`WalletBackupService.swift` (`slotRestoreDecision`,
`getShareableWalletFileURL(primaryTenureStart:)`),
`DeviceRegistrationService.swift` (`currentPrimaryTenureStart`),
`SlotRestoreDecision.swift`, `DeleteExportStepView.swift`.
The file's date is only evidence if a failed open cannot change it (since
2026-12-22): every `Wallet.open` goes through `openLeavingNoTraces`, a
database that never became a wallet is moved aside before any decision
(`setAsideDatabaseWithoutWallet`), and the headless open neither creates a
wallet nor opens a frozen one (`Backup_Restore.md` §2.16). A new open site
must use the same wrapper. Tests: `FailedOpenTracesTests`,
`SlotRestoreDecisionTests` (the decision), `WalletFileExportTests`
(`tenureBeatsSlotDate`, through the backup-directory seam). The
call-before-date ordering inside `restoreWalletIfNeeded` and the freshness
of `becamePrimaryAt` on promotion are traced by hand and proven on device,
not by a test.

## Test gaps

Rules with no pinning test, roughly by risk: 1, 3, 4, 14 (layer 2 covered,
ordering not), 17 (inventory and pre-destructive gates covered, ordering
not), 22 (decision
covered, ordering not), 23 (blast radius covered, call sites not), 25 (not
testable in-process — a system kill), 26 (decision covered; the gate's wiring
to real import events is on-device only). Covered since
2026-08-14: rule 8 (`LaunchSequence`, `ExitProgressionLogic.swift`) and
rule 2's decision matrix (`ImportRecoveryLogic`,
`BarkWalletFFI+WalletCreation.swift`) — the pattern to follow for the rest.
Also "Test: none" in their own rule and missing from this list until
2026-11-12: 5, 7a, 7b, 7c, 9, 10, 13, 16, 19.
Next candidate: wallet-detection decisions (rules 3/4/14, overlaps the
optional startup-detection Phase 5 refactor).

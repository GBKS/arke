# Background Execution

Plan for running time-sensitive wallet work while the app is backgrounded or
terminated: accepting incoming Lightning payments, starting delegated
refreshes, and progressing unilateral exits.

Status: **PHASE 1 DONE** (2026-07-27, device-verified) — keychain
migration, OSLog groundwork, `BackgroundTaskCoordinator`, and the relay
auth BGTask pass are all shipped; see the status notes inside Phase 1
below. **2026-09-17:** the grant-frequency question is answered (not
often enough — see Open questions) and the relay-initiated
`mailbox_auth_refresh` wake push is implemented client-side (Decision 2
amendment; on-device verify pending, see Open_Follow_Ups.md). Phases 2–5
remain planning; Phase 6 is narrowed to app-computable deadlines.
Companion doc: [RELAY_AUTH_BACKGROUND_REFRESH_PLAN.md](../Archive/Implementations/RELAY_AUTH_BACKGROUND_REFRESH_PLAN.md)
(the relay auth token refresh is Phase 1 of this plan and has its own
detailed work items there).

## Decisions (2026-07-23)

1. **Keychain**: migrate the mnemonic to
   `kSecAttrAccessibleAfterFirstUnlock` so background wakes on a locked
   device can open the wallet. (Verify iCloud Keychain sync still works —
   that was the reason for the current class.)
2. **The relay never acts on its own initiative** — *amended 2026-09-17
   with exactly one exception: auth-expiry wake-ups.* The relay sends a
   silent `mailbox_auth_refresh` push when the mailbox authorization it
   holds is about to lapse (or has), derived from nothing but the expiry
   inside the token the app gave it (see
   [SWIFT_AUTH_WAKE_SPEC.md](../Archive/Implementations/SWIFT_AUTH_WAKE_SPEC.md); prompted by
   relay-side field data — 124 of 151 registered mailboxes held expired
   tokens, so BGTasks alone weren't keeping the push channel alive).
   Everything else stands: it forwards mailbox messages, may later fire
   wake-up pushes the app explicitly requested ("wake me at time T"),
   and does no chain watching, learns nothing of user transactions, and
   makes no other relay-side scheduling decisions.
3. **Layering**: scheduled `BGTask`s are the primary self-wake mechanism;
   the app-requested relay wake-up push is the fallback if field data
   shows iOS doesn't grant enough BGTask time; visible "open the app"
   notifications are the floor.
4. **Accepted limit**: a user who force-quits the app or ignores
   notifications gets no background progress. Visible notifications are
   the last line; we don't engineer past that.

## Goal

Today, all wallet maintenance stops the moment iOS suspends the app. A user
who backgrounds or closes Arké can miss incoming Lightning payments, skip
free refresh windows, and stall a unilateral exit for days. We want the
right work to happen at the right time without requiring the app to be
open — and a graceful, user-visible fallback when iOS won't give us
background time.

## What exists today

### Foreground-only maintenance loops

All four services share the same shape: a repeating `Timer` plus a
single-pass `checkAndX()` method. The single-pass methods are exactly what
any background primitive wants to call — the refactor is "detach the pass
from the timer," not "rewrite the logic."

| Service | Interval | Single pass does |
|---|---|---|
| `LightningClaimService` | 30s | `wallet.sync()`, then claim pending Lightning receives |
| `ExitProgressionService` | 5min | `progressExits`, auto-claim claimable exits, `syncExits`, update Live Activities |
| `VTXORefreshService` | 1h | free-window refreshes — already uses `refreshVtxosDelegated` |
| `RoundProgressionService` | 60s | round state polling |
| `RelayRegistrationService` | `Task.sleep` to the token's mid-life (~15d since bark-ffi 0.25; was ~23h) | re-mint the 30-day mailbox auth token via `onNeedsRefresh` |

### An existing background wake channel

- `Info.plist` declares `UIBackgroundModes: [remote-notification]`.
- The relay (`relay.arke.cash`) subscribes to the Ark mailbox for
  registered wallets. The mailbox protocol
  (`arke-apns-relay-node/protos/mailbox_server.proto`) carries five
  message types, and the relay (`src/apns-sender.js`) forwards each as a
  distinctly-typed APNs push — but in **two different modes**:
  - **Silent background pushes** (`pushType: background`, priority 5,
    `contentAvailable: 1`, no alert):
    `mailbox_round_participation_completed`, `mailbox_recovery_vtxo_ids`.
  - **Visible alert pushes** (sound + banner, **no `content-available`**):
    `mailbox_arkoor` ("Received ₿X"),
    `mailbox_incoming_lightning_payment` ("Receiving ₿X — Open Arké to
    accept it."), `mailbox_lightning_send_finished`.
- This split matters: iOS only calls
  `didReceiveRemoteNotification(fetchCompletionHandler:)` in the
  background for `content-available` pushes. A pure alert push runs **no
  app code** until the user taps it (or the app is foreground, via
  `willPresent`). So today's *actual* background wake channel is only the
  two silent types. For incoming payments (arkoor and Lightning), the
  user gets a banner but the wallet does nothing until tap.
- When app code *does* see a mailbox push (foreground, tap, or the silent
  types), `AppDelegate_iOS` matches `type.contains("mailbox")` and posts
  `.mailboxUpdateReceived`, which
  `WalletManager+Notifications.setupMailboxNotificationObserver()` routes
  to `WalletManager.refresh()`.
- **Since 2026-09-17** the relay also sends one push type of its own (not
  forwarded from the mailbox): the silent `mailbox_auth_refresh` wake
  (see "Auth wake push" under Architecture; Decision 2 amendment). `AppDelegate_iOS`
  routes it *before* the generic `contains("mailbox")` match, into
  `BackgroundTaskCoordinator.handleAuthWakePush` → the relay auth pass —
  it re-registers and never triggers a full `refresh()`.
- Everything above depends on relay registration, which is gated on the
  app's own `notifications_enabled` setting
  (`WalletManager+Notifications.registerForPushNotifications()` returns
  early when it's off). Users who disable notifications have **no push
  layer at all** — BGTasks are their only automated background path.

So for incoming Lightning payments the message plumbing (mailbox → relay
→ APNs → handler) already exists end to end, but it arrives as an alert
push, not a wake — turning it into one is a **small relay payload change**
(APNs allows `alert` + `content-available: 1` on the same push). The whole
channel also lives only as long as the relay holds a non-expired mailbox
authorization (24h TTL at the time of writing; 30 days since bark-ffi 0.25,
renewed at mid-life — `Migrations/Bark-0.24.0-to-0.25.0/`), which is the gap
the relay auth plan closes. And
even a delivered wake currently only refreshes; it doesn't claim or run
the other maintenance passes.

### Human-as-scheduler fallbacks

- Exit check-in local notifications (`ExitProgressionNotifications`):
  "open the app to progress your exit." Tapping routes to `ExitView_iOS`
  and posts `.exitCheckInReceived` once the wallet is initialized
  (`Features/Notification_Tap_Routing.md`, 2026-11-23; before that the
  delegate posted it directly and a cold-start tap was dropped).
- VTXO refresh reminder notification (`VTXORefreshService`).
- Exit progress Live Activity (`ArkeWidgets`), updated **locally only** —
  it goes stale as soon as the app is suspended.

### What does NOT exist

- ~~No `BGTaskScheduler` usage anywhere.~~ **Since Phase 1 (2026-07-27):**
  both background modes and identifiers are declared, and
  `BackgroundTaskCoordinator` runs the relay auth pass from
  `cash.arke.refresh`. Still true: no `cash.arke.maintenance` handler,
  and no maintenance-pass steps beyond relay auth.
- No client-side differentiation of mailbox push types — every
  `mailbox_*` push funnels into the same `refresh()`, which does not
  claim Lightning receives or progress exits.
- No relay-side awareness of exit state (the mailbox doesn't carry exit
  checkpoints).
- No ActivityKit push token plumbing.

## Hard constraints (design around these first)

### 1. Keychain accessibility gates everything

The mnemonic was stored with `kSecAttrAccessibleWhenUnlocked`
(`SecurityService.swift`, chosen to allow iCloud Keychain sync). Most
background wakes fire while the device is **locked** — and in that state
the wallet cannot be opened at all.

**Decided (see Decisions above): migrate to
`kSecAttrAccessibleAfterFirstUnlock`** in Phase 1. This is standard for
wallets doing background work; it slightly weakens at-rest protection
(readable after first unlock post-boot, even while re-locked).

**Status 2026-07-27: implemented and verified on device.** `saveMnemonic`
now writes `AfterFirstUnlock`, and
`SecurityService.migrateMnemonicAccessibilityIfNeeded()` migrates existing
items in place (atomic `SecItemUpdate` carrying the data, verified
delete+re-add fallback, read-back verification), called from the `.found`
branch of wallet state detection — the one spot where the keychain is
provably readable. Unit-tested in
`Tests/Shared/KeychainAccessibilityMigrationTests.swift`. iCloud Keychain
sync verified with a two-device clean-room test (2026-07-27): fresh wallet
on the old build synced to the second device; after migrating the primary,
the second device kept the seed, and on update it logged "item already
kSecAttrAccessibleAfterFirstUnlock" — i.e. the accessibility change itself
propagated via iCloud Keychain sync.

Even after the migration, the background entry point must treat "keychain
unavailable" as a normal branch — it still happens between reboot and
first unlock, and the startup wallet detection hardening
(`Docs/Initialization/`) already deals with the same failure mode
at cold launch/prewarming. Keep the two consistent; never treat it as
"no wallet".

### 2. Nothing iOS gives us is guaranteed

- `BGAppRefreshTask`: ~30s, opportunistic; cadence decided by iOS from
  usage patterns. Rarely-opened apps get very little.
- `BGProcessingTask`: minutes of runtime, but typically overnight/charging.
- Silent push (`content-available: 1`): budget-limited (a few per hour);
  **delivery to the app stops entirely if the user force-quits** via the
  app switcher.
- `BGContinuedProcessingTask` (new API — see DocumentationSearch): lets
  user-initiated work continue after backgrounding with system-visible
  progress; cancelled if the user swipes the app away.
- Visible alert pushes are always delivered/displayed, but only run app
  code when tapped.

Therefore the architecture is **layered** (Decision 3):

1. Event-driven mailbox pushes (already ship) for things the server
   genuinely knows first — incoming payments.
2. Scheduled `BGTask`s as the primary self-wake mechanism for
   deadline-driven work (exits, refreshes, auth).
3. App-requested relay wake-up pushes ("wake me at time T") as the
   fallback, if Phase 1 field data shows BGTasks don't fire often enough.
4. Local notifications as the floor: guaranteed delivery (even after
   force-quit), scheduled at deadline + grace so they only surface when
   the layers above failed, and cancelled/pushed forward by every
   successful pass (see "Local notifications" under Architecture). Past
   an ignored notification we accept there is no further recourse
   (Decision 4).

Note: layers 1 and 3 (and the visible-push parts of layer 4's remote
cousins) only exist for users with the app's `notifications_enabled`
setting on — it gates relay registration entirely. For opted-out users,
layer 2 (BGTasks) is the whole system.

### 3. The 30s window includes cold launch

A `BGAppRefreshTask` or silent-push wake of a terminated app pays for
process launch + `WalletManager` init + bark wallet open + (usually) an
Esplora-backed `sync()` before doing any useful work. We have no timing
data for this. Measure it early (Phase 1 logging) — it decides whether
app-refresh tasks are viable at all or whether everything heavy needs
`BGProcessingTask`.

### 4. A background run that holds a store lock gets killed, not suspended

Added 2026-09-24 from TestFlight crash data (build 23), because it invalidates
the mental model above: the constraint isn't only "will iOS grant us time" —
it's that **being suspended mid-write is fatal**. A process holding a SQLite or
file lock when the system suspends it is killed with
`Termination Reason: RUNNINGBOARD 0xdead10cc`. Two of build 23's three crash
signatures were that kill, on background runs: a SwiftData save in
`registerCurrentDevice`, and a wallet-directory probe write 1.8s into a
background launch while CloudKit's metadata migrator held a connection.

Consequences for everything below:

- Any store or file write on a wake path takes an assertion first
  (`withBackgroundActivityAssertion`). Apple's rule is to take it *before*
  starting the work — requesting one as you're already being suspended can
  lose the race.
- A kill is **invisible from inside the app**. The journal gets a wake row and
  no completion row, which looks identical to "the pass was cancelled" or
  "iOS never granted the window". So the BGTask-grant numbers this doc's
  Phase 1 was built to measure are a *lower* bound: some of those missing
  completions were kills, not refusals. Organizer is the only place the
  difference shows.
- The 30s-window budget in constraint 3 is not the binding limit if we're
  killed at second 2.

See rule 25 in `Initialization/Launch_Sequence_Contract.md` and the
Background Execution section of `Open_Follow_Ups.md` for the remaining items
(notably: a background launch still constructs the whole app in `App.init()`).

**Evidence 2026-11-02** (triggered by a tester's "Arké crashed" TestFlight
prompt and a "quit unexpectedly" dialog on Christoph's Mac, both for an app
nobody had opened):

| Report | Build | Age at kill | Who held the store |
|---|---|---|---|
| TestFlight 2026-08-14, iPhone15,2 | 21 | 10 h | main thread idle in the background; holder not on thread 0 |
| TestFlight 2026-08-20, iPhone18,3 | 21 | 0.8 s | `SwiftDataHelper.createModelContainer` loading the store, inside `Arke_mobile.init` |
| TestFlight 2026-10-24, iPhone16,1 | 25 | 1.2 s | thread 0 in `BarkWalletFFI.init` (Rust logger attach) inside `Arke_mobile.init`; thread 1 in CoreData's `PFCloudKitMetadataModelMigrator` reading the WAL |
| TestFlight 2026-10-26, iPhone16,1 | 25 | 2.2 s | `BalanceService.updateArkBalanceFromResponse` → `ModelContext.save()` on the main thread; a bark Rust thread alive |
| Christoph's iPhone 17, 2026-10-27 | 26 (debug) | 6.5 min | CloudKit `NSCloudKitMirroringDelegate _performExportWithRequest` committing on the store's SQL queue; main thread idle |
| TestFlight 2026-10-28, iPhone19,2 | 26 | 8.5 h | main thread idle; symbolication garbage ("QRCode…") |

**Evidence 2026-11-21/23** (crash feed re-pulled via `GetTopCrashIssues`,
`is_beta: true`; one sample log per signature, so a signature's device count
is the only hint of further reports under it):

| Report | Build | Age at kill | Who held the store |
|---|---|---|---|
| TestFlight 2026-11-07, iPhone16,2 | 27 | 11 h | main thread idle in `mach_msg2_trap`; signature "SwiftUI withMemoryRebound" |
| TestFlight 2026-11-09, iPhone18,1 | 27 | 1.7 s | thread 0 in `BarkWalletFFI.init` → `WalletBackupService.migrateLegacyDatabaseFileIfNeeded` inside `Arke_mobile.init`; thread 2 in CoreData's `PFCloudKitMetadataModelMigrator` recovering a WAL snapshot |
| TestFlight 2026-11-18, iPhone17,3 | 27 | 11 h | `sqlite3BtreeCommitPhaseOne` inside CoreData `_commitTransactionForSaveRequest`; main thread idle otherwise |
| TestFlight 2026-11-20, iPhone18,3 (iOS 27.3 beta) | 27 | 1.0 s | thread 0 in SwiftUI `App.main` scene build; thread 1 in CoreData's CloudKit migrator running `createTablesForEntities` |
| TestFlight 2026-11-21, iPhone15,4 | 27 | 1.0 s | `SwiftDataHelper.createModelContainer` loading the store inside `Arke_mobile.init`, SQLite recovering the WAL index; signature "CoreData `_hasTableWithName:`", **4 devices** |

Reading: every Arké crash on record is this kill; none is a fault in app
code. The Organizer signature names ("BarkLogger", "QRCode", "SwiftUI
withMemoryRebound") are whatever thread 0 happened to be doing. Six of the
eleven kills arrive 0.8–2.2 s after a launch with `Role: unknown`, i.e. a
system-initiated start (prewarm, CloudKit silent push or BGTask) that is
suspended again at once; the `_hasTableWithName:` signature alone covers
four devices, so this is the shape testers see most. A SwiftUI `App`
initializer runs before `UIApplicationMain` (the 2026-11-20 stack shows
`Arke_mobile.init` called straight from `App.main`, before `runApp`), so by
then `Arke_mobile.init` has built the CloudKit `ModelContainer`,
`WalletManager` and `BarkWalletFFI`, and CoreData's CloudKit setup is
touching the store on a second thread. That ordering also means no
`UIApplication` exists yet to take a background task assertion from, which
rules out the "hold an assertion across the init" direction and leaves
deferral (construct the container and `WalletManager` at first scene
activation). **Built 2026-11-25** as `AppRuntime.obtain`
(`Features/Launch_Init_Deferral.md`; that plan's §1.1 records that Apple's
launch article denies prewarm runs app code while the journal's
`prewarmed` dwell rows prove `App.init` did). The other five are the
ordinary backgrounded app being suspended while a write (app or CloudKit's
own export) is mid-commit.
Apple's text ties the code to files in shared containers; our store sits in
the app's own container and is killed anyway, so the reports win over the
doc.

Users notice because TestFlight shows its crash-feedback prompt for these
reports, long after a background kill nobody saw. Debug builds show nothing,
which is why Christoph's phone carries the same kill and no prompt.

The Mac "desktop crash" of the same week was not ArkeDesktop. The Mac's
unified log shows the iPhone build, installed by Xcode as a
Designed-for-iPhone wrapper, push-launched about 25 times between
2026-10-25 and 10-27 for CloudKit `content-available` pushes
(`_LSOpenExtractBackgroundLaunchReasonFromAppleEvent => com.apple.remote-notification`,
host `usernoted` → `dasd` → Launch Services, role Background, 30 s
assertion). ArkeDesktop has no background launch path (no background modes,
no push handler, no login item). The wrapper is gone and the launches
stopped on 2026-10-27; the Mac's own crash report was not retained. Running
the mobile scheme on "My Mac (Designed for iPhone)" re-arms this (the
"iPad8,6" entry in Tier 3 is the same install).

How to pull the evidence again: `GetTopCrashIssues` / `GetCrashIssueLogs`
return nothing for `GBKS.Arke` unless `is_beta` is true; a paired phone's
reports come from `xcrun devicectl device info files --domain-type
systemCrashLogs` and `device copy from` (the Wi‑Fi link resets, retry); the
Mac push-launch trail is `log show --predicate 'eventMessage CONTAINS
"pushLaunch.GBKS.Arke"'` plus `runningboardd` lines containing
`LS launch GBKS.Arke`.

**Writer audit 2026-12-19** (reading only; nothing executed, no crash feed
re-pulled). The three writers the Tier 0 entry listed as unaudited, plus
the heartbeat save the November contract audit flagged (A.12). The four
assertion spans in the code today are `background-wallet-open`,
`mailbox-push-refresh`, `app-runtime-build` and `device-registration`.

| Writer | Store write | Reached from | Assertion | Verdict |
|---|---|---|---|---|
| `DeviceRegistrationService.unregisterCurrentDevice` | `delete` + `save()` of the own registry row | `WalletDataCleanupService` Step 1 of `deleteAllWalletData` only (two call sites, one a wrapper) | none anywhere in the deletion flow | not on a wake path; killable only if the user backgrounds the app mid-deletion, which the flow's CloudKit deletes and backup removal stretch to a window of seconds |
| `TransactionService.refreshTransactionsAfterWrite` → `performRefreshTransactions` → `upsertTransactionsFromServerData` (two `save()` calls in `TransactionService+Upsert`) | every movement row | `WalletManager.performRefresh` Step 2b; `refreshAfterVTXOChange` (round, exit and refresh-service completions, the FFI's VTXO-change hook) | covered only when the pass runs under `mailbox-push-refresh` (`setupMailboxNotificationObserver` wraps `refresh()`); every foreground refresh and every `refreshAfterVTXOChange` runs bare | the foreground case is the "ordinary backgrounded app mid-commit" shape of five of the eleven kills |
| `TransactionService.processSingleMovement` → the same upsert and saves | one movement row | `WalletNotificationService.handleMovementCreated` / `handleMovementUpdated`, fed by bark's event stream on the listener `Task` the service starts | never: the listener loop is its own task, so a movement event the sync inside a push wake emits is written after `refresh()` returns and the `mailbox-push-refresh` span has ended | CONFIRMED by reading as an unwrapped writer on a background wake path; the same handler then runs `refreshBalances()`, which is the crash-proven `updateArkBalanceFromResponse` save |
| `DeviceRegistrationService.updateHeartbeat` | `save()` of the own row | `MainView_iOS` on appear and on foreground return, at most once per 24 h | none | foreground only, small, early in the return; low |

Remedies, by coverage per line changed (PROPOSED 2026-12-19, DECIDED and
built the same day; Tier 0 process applies: adversarial pass done, phone
soak owed before any of it is recorded as done):

1. `WalletNotificationService.handleNotification` runs under
   `withBackgroundActivityAssertion("wallet-event")`: covers both movement
   writers and the balance persist they trigger, on every path including
   the push wake.
2. `WalletManager.performRefresh` takes `"wallet-refresh"` for the whole
   pass (the steps moved to `performRefreshSteps`); nested inside
   `mailbox-push-refresh` on a wake, so a foreground refresh the user walks
   away from is covered as well.
3. `WalletDataCleanupService.deleteWalletData` wraps
   `performDeleteWalletData` in `"wallet-deletion"`; it protects the
   registry delete and the CloudKit row deletes alike. The two aborts
   before the destructive span (scope invalidated, refresh in progress)
   throw before any assertion begins.
4. Added from the adversarial pass (F3 below):
   `WalletManager.refreshAfterVTXOChange` runs under
   `"vtxo-change-refresh"`, covering the same upsert and balance saves
   when a round, a VTXO refresh, an exit step or the FFI post-transaction
   hook completes.

Claims the build rests on:

| Claim | Label |
|---|---|
| `withBackgroundActivityAssertion` is `@MainActor`, non-escaping, `rethrows`, best-effort (`.invalid` runs the work bare), no-op off iOS | verified (read `BackgroundActivityAssertion.swift`) |
| All four wrapped types are `@MainActor` (`WalletNotificationService`, `WalletManager`, `WalletDataCleanupService`) | verified (read the declarations) |
| Independent `beginBackgroundTask` pairs may overlap; each call returns its own identifier | derived from the UIKit API contract; not executed |
| The dedup manager's stored task type and joiners are unchanged by wrapping inside `performRefresh` | verified by the reviewer (`TaskDeduplicationManager.execute`, `Task<Void, Never>`) |
| The expiration handler's `end()` cannot race the closure's `defer { end() }` | verified by reading: handler is main-actor, `end()` idempotent, no suspension point between `beginBackgroundTask` and the identifier assignment |
| bark emits movement events after `refresh()` has returned on a push wake, so the handler ran outside `mailbox-push-refresh` | derived (listener is its own Task); the timing half needs a device log with both span names |
| Nested assertions extend the window on a phone and the kill rate moves | assumed; only Organizer shows it |

Adversarial pass 2026-12-19 (`fault-class-reviewer`, uncommitted diff;
build green on the test simulator): F1 PLAUSIBLE, the `wallet-refresh`
span lengthens the overlap between a running bark sync and the
`backupWallet()` copy `ArkeMobile` starts on the same background
transition; pre-existing hazard, filed under Tier 1 Data safety. F2
CONFIRMED, class 5: the `performRefresh` comment attributed "five of the
eleven kills" to the foreground walk-away shape, which the evidence tables
above do not support (six are launch kills, two are CloudKit's own
commits, three have an idle main thread and an unidentified holder);
comment rewritten, ledger line added. F3 PLAUSIBLE, class 2: the
`refreshAfterVTXOChange` callers the audit table lists as bare stayed
bare under remedies 1–3; remedy 4 added. Classes 1, 3 and 4 clean (scope
unchanged, no cancellation or ordering change, no Sendable gap, `UIApplication.shared`
never compiles into the widget). Still bare after remedy 4 and filed with
F1: `BalanceService.refreshArkBalance` / `refreshAfterTransaction` called
directly from UI flows, and the exit-cache `save()` reached from the
launch path and `invalidateExitCache()`.

First device session on the spans (Christoph's mainnet phone, export
2026-12-19, build 29 header): two foreground launch refreshes of about
30 s under `wallet-refresh`, a wallet deletion under `wallet-deletion`
and a backup-file import in the same process, all in the foreground; no
"not granted" or "expired" assertion line, which is the only trace a span
leaves, and no bark movement event, so `wallet-event` never ran. The
assertion class logs nothing on the normal path, so an export cannot show
a span was held; the soak is read from Organizer kill stacks, not logs.

Not covered by any of these: CloudKit's own mirroring export commits (two
of the kills), which only the launch deferral reduces. Launch contract rule
25's list now names the event stream, the refresh pass, the VTXO-change
refresh and the deletion span.

## Use cases → primitives

### Incoming Lightning payments (hardest: latency is seconds)

Claiming requires the wallet keys — no server can do it for us. Two
distinct scenarios:

1. **User is showing an invoice and backgrounds the app.** The payer is
   watching a spinner; the claim loop must survive a few more seconds.
   Options: `beginBackgroundTask(withName:expirationHandler:)` for the
   ~30s grace period, or `BGContinuedProcessingTask` for a longer,
   user-visible "waiting for payment" continuation. This is client-only
   work and can ship independently of any relay change.
2. **Payment arrives out of the blue** (reusable offers). The signal
   plumbing **already exists**: the Ark mailbox carries an
   `IncomingLightningPaymentMessage` and the relay forwards it as a
   `mailbox_incoming_lightning_payment` push — but as a **visible alert
   without `content-available`** ("Receiving ₿X — Open Arké to accept
   it."), so today it wakes the *user*, not the app. Two gaps, both
   small:
   - Relay: add `content-available: 1` to that push (alert + wake on the
     same notification is legal APNs).
   - Client: route the wake into a pass that runs
     `LightningClaimService.checkAndClaimReceives()` instead of just
     `refresh()` (Phase 2). After a successful background claim, the
     already-delivered "open to accept" banner is stale — remove it via
     `removeDeliveredNotifications` and post a corrected "Received ₿X".
   The existing visible banner doubles as the fallback for when the wake
   is throttled or the device is locked — it already ships. Still to
   determine: how long the Ark server holds the HTLC — that defines the
   real deadline — and whether the mailbox message fires at HTLC arrival
   (pre-claim) with enough time left to act.

### Delegated refreshes (easiest win)

The delegation model (`refreshVtxosDelegated`, `maintenanceDelegated` in
the bark bindings) means the app needs only seconds of runtime: sign the
delegation, hand the round to the server, done — the server completes it
offline. `getNextRequiredRefreshBlockheight()` gives a concrete deadline
to derive `earliestBeginDate` from. The foreground logic already exists in
`VTXORefreshService`; the background version is "call the same pass from a
`BGAppRefreshTask`."

### Unilateral exits (days-long, cadence over latency)

Progression needs periodic CPFP bumps and a final claim — multiple network
calls and broadcasts, more than a 30s window wants. Best fit:
`BGProcessingTask` (require network; consider not requiring power).

Exits are the most cadence-tolerant use case: once started (foreground,
user-initiated), a late bump or claim only costs latency, never funds. So
best-effort scheduling is acceptable — and it should be **adaptive, not
fixed-interval**: each run reads the exit's block heights, which bark
already exposes (`allExitsClaimableAtHeight()`,
`ExitProgress.waitForUnlock(claimableHeight:)`,
`getLatestBlockHeight()`), and requests the next wake at the next
interesting moment — capped at ~1.5h during Processing (bump cadence),
one wake near the claimable height during AwaitingDelta rather than
pointless hourly ones. Asking only for wakes we use also improves how
often iOS's scheduler grants them. (Note: today's check-in reminders are
*not* height-derived — `ExitProgressionNotifications` schedules a fixed
90-minute × 5 sequence from "now"; the adaptive model replaces that.)

- If BGTasks prove too unreliable in the field, the same computed
  deadline feeds the app-requested relay wake-up (see relay section) —
  the app decides *when*, the relay just delivers the nudge.
- Live Activities update **locally on each wake** (background runs can
  update them). Relay-pushed Live Activity content is ruled out by
  Decision 2 — it would require the relay to know exit state. Staleness
  between wakes is accepted; multi-day exits outlive the ~8h activity
  lifetime anyway.
- Existing check-in notifications stay as the backstop, and are the
  accepted limit for force-quit users.

### Relay auth refresh (the enabler — do first)

If the mailbox token lapses, the push channel dies, and push is the wake
source everything else leans on. The full design is in
[RELAY_AUTH_BACKGROUND_REFRESH_PLAN.md](../Archive/Implementations/RELAY_AUTH_BACKGROUND_REFRESH_PLAN.md).
One amendment from this plan: build its scheduling/registration plumbing
as the shared coordinator below, not as a relay-auth-only one-off.

## Architecture

### One coordinator, one maintenance pass

A single `BackgroundTaskCoordinator` (iOS-only, likely
`ArkeMobile/` or `Shared/Services/` with `#if os(iOS)`), owning:

- Two BGTask identifiers, registered in `AppDelegate_iOS` at launch:
  - `cash.arke.refresh` (`BGAppRefreshTask`) — short passes: relay auth,
    delegated refresh kickoff, lightning claim check.
  - `cash.arke.maintenance` (`BGProcessingTask`) — heavy passes: exit
    progression/claim, full sync.
- The silent-push entry point (called from
  `didReceiveRemoteNotification`), wrapped in `beginBackgroundTask`
  protection.

All wake sources funnel into one shared **maintenance pass**:

1. Bail out cleanly if the keychain/wallet is unavailable (locked device,
   no wallet) — optionally escalating to a visible notification if
   something urgent is pending.
2. Refresh relay auth if due.
3. `wallet.sync()`.
4. Claim pending Lightning receives.
5. Progress/claim exits (skip in the app-refresh variant if time is short;
   the `expirationHandler` must cancel cleanly mid-step).
6. Start delegated refreshes if free/needed.
7. Post escalation local notifications for anything the pass discovered
   but could not fix — fee-blocked exit, failed claim, keychain locked
   with urgent work pending (see "Local notifications" below).
8. Compute the **soonest upcoming deadline** — auth expiry, next required
   refresh blockheight, next exit checkpoint — and reschedule **all wake
   layers** against it: submit the next BGTask request(s) at T, and
   cancel + reschedule the local reminder notifications to T + grace.
   Always reschedule, success or failure. (Once the relay wake-up API
   exists, POST the same deadline there too; whichever wake fires first
   runs the pass and reschedules everything.)

Foreground timers keep calling the same per-service passes they call
today; over time they can collapse into calls to the shared pass. Services
stop owning "when," and keep owning "what."

### The relay stays dumb: mailbox forwarder + alarm clock

The relay is the only component we control that never sleeps, but per
Decision 2 it acts on its own initiative only for the auth-expiry wake-up
(the one amendment — see Decisions). It already forwards all
five mailbox message types (including incoming Lightning payments), and
since 2026-09-17 sends `mailbox_auth_refresh` wake pushes from the token
expiry it already holds. Its remaining planned addition is an
**app-requested wake-up API** — a dumb alarm clock:

- Client: `POST /v1/wakeups { device_token, fire_at }` (replace
  semantics — one pending wake per device — plus a cancel). Sent from the
  maintenance pass alongside the BGTask request, for the same deadline.
- Relay: persist the timestamp, send a silent push (`contentAvailable:
  1`) at `fire_at`, delete. It learns nothing but "this device wants a
  nudge at time T"; wake times can be rounded/jittered if even that
  timing pattern is a concern.
- ~~This subsumes the relay auth plan's open question about a
  relay-decided "auth about to expire" push: the app requests a wake at
  expiry-minus-buffer instead, keeping the relay's behavior uniform.~~
  *Superseded 2026-09-17:* the auth case is now handled by the relay's
  own `mailbox_auth_refresh` push (see "Auth wake push" below) — field data
  showed waiting for a uniform mechanism was costing the push channel.
  The alarm-clock API remains scoped to deadlines only the app can
  compute (exit checkpoints, refresh blockheights).

Silent pushes arrive when the server sends them — a far stronger timing
property than BGTask's advisory `earliestBeginDate` — but they still have
an iOS budget, can be deferred somewhat, and never launch a force-quit
app. Hence fallback, not foundation (Decision 3): build it only if
Phase 1 field data shows BGTasks alone don't fire often enough.

### Auth wake push (`mailbox_auth_refresh`) — shipped 2026-09-17/21

The one case where the relay acts on its own (Decision 2 amendment). It
reads the expiry out of the mailbox authorization the app gave it and sends
a silent wake when the token is about to lapse or has lapsed. Merged here
2026-09-27 from the archived spec
(`../Archive/Implementations/SWIFT_AUTH_WAKE_SPEC.md`); all five work items
shipped (routing + mint/register 2026-09-17, stale-mailbox unregister
2026-09-21, `trigger` field, real-expiry scheduling, mid-life BGTask date).
bark-ffi 0.25 (2026-09-26) then made the token lifetime a parameter — the
app mints 30-day tokens (`RelayRegistrationService.mailboxAuthorizationExpirySecs`)
renewed at mid-life on launch/foreground/BGTask, so these wakes should
rarely come due; the schedule stays as the safety net.

**Payload** (`apns-push-type: background`, priority 5, no alert, no sound,
`apns-collapse-id` per mailbox):

```json
{ "aps": { "content-available": 1 },
  "type": "mailbox_auth_refresh",
  "mailbox_id": "<MAILBOX_ID_HEX>",
  "authorization_expires_at": 1789735092 }
```

`authorization_expires_at` is UNIX seconds and may be in the past. Relay
schedule per token: 2h before expiry, 1h before if no re-registration
arrived, then 1h after and once a day after that, 7 sends in total; any
successful `POST /v1/register` with a new token resets it. Only devices
registered for that mailbox receive it — users with notifications
disabled are never registered.

**App-side rules** (`AppDelegate_iOS` → `BackgroundTaskCoordinator.handleAuthWakePush`):

- Route `type == "mailbox_auth_refresh"` *before* the generic
  `contains("mailbox")` branch, which would otherwise run a full
  `WalletManager.refresh()` that syncs but never re-registers.
- Run the same core as the BGTask: `WalletManager.refreshRelayAuthInBackground(expectedMailboxId:trigger:)`
  (settings/keychain gating, minimal `openWalletIfNeeded` on a cold
  background launch, mint + `/v1/register`). It returns
  `RelayAuthRefreshOutcome` (refreshed / nothingToDo / failed).
- Call the fetch completion handler exactly once: `.newData` on a
  successful re-registration, `.noData` when there was nothing to do,
  `.failed` on error — iOS budgets future background time from this, so
  never report `.newData` on failure. Stay inside the ~30 s window (25 s
  timeout task).
- **Wake for a different mailbox** (`mailbox_id` ≠ current wallet's: the
  wallet was replaced on this device): the registration is an orphan
  nothing else can renew — APNs never invalidates the token while the app
  is installed. Send `DELETE /v1/register` for the payload's mailbox id +
  current device token via `RelayRegistrationService.unregisterStaleMailbox`
  (idempotent, `removed: 0` is success; touches none of the current
  wallet's registration state), journal `.staleMailboxUnregister`, complete
  `.noData` (`.failed` on request error so the next daily wake retries).
  Match rule: `RelayRegistrationService.isWakeForCurrentMailbox`.
- Every `POST /v1/register` carries a `trigger` (lowercase + underscores,
  ≤ 32 chars; anything else is recorded as `unspecified`), so BGTask grant
  frequency is measured server-side per wake path:

  | Value | When |
  |---|---|
  | `foreground` | app launch / foreground refresh |
  | `timer` | in-process expiry timer (`onNeedsRefresh`) |
  | `background_task` | `BGAppRefreshTask` handler |
  | `wake_push` | handling `mailbox_auth_refresh` |
  | `token_change` | APNs device token changed |

- The `201` response's `authorization_expires_at` drives `authExpiresAt`
  (fallback: local TTL); the BGTask request date is the midpoint of the
  token's remaining life, the foreground timer keeps a tight buffer — both
  derive from the same expiry so they cannot drift.

**Acceptance (verified 2026-09-17/21, journal + relay insights):** a wake
while backgrounded yields exactly one `POST /v1/register` with
`trigger: "wake_push"`; same from a terminated (not force-quit) state;
notifications disabled → no relay call, `.noData`; keychain unavailable →
`.failed`, no crash, no "no wallet" state written; a wake never triggers
a full `refresh()`; the other mailbox push types are unchanged. Known
limits (Decision 4): iOS throttles silent pushes, delays them in Low Power
Mode, never launches a force-quit app.

**Simulating the wake:** write the payload above (with the current
wallet's mailbox id, `authorization_expires_at: 0`) to `wake.apns` and run
`xcrun simctl push booted <bundle-id> wake.apns`.

### Local notifications: the guaranteed layer

Local notifications are the only layer iOS never withholds: they fire on
time with no APNs budget, no scheduler discretion, no network — and they
survive force-quit, which nothing else does. The trade-off is absolute:
they run zero code. They display, and on tap they launch the app. Their
executor is the human. Existing users of this layer:
`ExitProgressionNotifications` (exit check-in reminders, tap →
`ExitView_iOS` + `.exitCheckInReceived`) and `VTXORefreshService` (refresh
reminder, tap → Balance). Tap routing: `Features/Notification_Tap_Routing.md`.

Three roles in this architecture:

1. **Deadline backstop, offset behind automation.** The reminders are
   driven by the same deadline computation as the BGTask/relay wakes,
   but scheduled at **T + grace** rather than T — they exist to fire
   only when the automated layers at T presumably failed. (Today the two
   users schedule independently and differently: exits as a fixed
   90-minute × 5 sequence from "now", VTXO refresh at its computed
   deadline. The coordinator unifies both onto deadline + grace. Both
   already gate on `notifications_enabled` and UN authorization — keep
   that.)
2. **Self-cancelling nag.** Every successful maintenance pass — from any
   wake source — cancels pending reminders and reschedules them past the
   next deadline plus grace (step 8). Consequence: **if background
   execution works, the user never sees a reminder.** A check-in
   notification appearing means "automation failed for this deadline";
   silence is the success signal. `ExitProgressionService.start()`
   already does a version of this (`cancelAllCheckInReminders()` on
   foreground start).
3. **The voice of a silent wake.** A background pass can *post* local
   notifications (step 7), which is how it talks to the user when it
   woke but couldn't finish: fee-blocked exit (surface immediately
   instead of at the next app open — the exit-blocked-state work already
   computes this), claim pending but keychain locked pre-first-unlock,
   broadcast failure.

Don't conflate the two visible-banner kinds: the relay's visible
*remote* pushes ("payment received") announce external events; *local*
notifications are deadline reminders and failure escalations from
inside. Same UI surface, different jobs — and only the local ones are
part of the wake-layer scheduling above.

**Known gap (2026-07-29, observed on device during a live exit):** the
current exit check-in reminders do not survive an app relaunch, so the
"guaranteed floor" is broken for exactly the multi-day case it exists
for. The sequence is only scheduled at exit start
(`startExitMonitoring`, from the exit flow) and on check-in
(`userCheckedIn`), while `ExitProgressionService.start()` cancels all
pending reminders on every launch with **no** matching reschedule when
the app backgrounds — cancel-on-start is one-way, not the
self-cancelling-nag model above. Two compounding holes: the Live
Activity relaunch path (`recreateMissingActivities()`) calls
`startLiveActivity` directly, recreating the activity but not the
reminders; and the background→active revival (`userCheckedIn` from
scenePhase) is gated on the in-memory activity reference, so it never
runs on a fresh launch. Net effect: any relaunch mid-exit permanently
disarms the reminder layer (verified: relaunch with an `AwaitingDelta`
exit in flight logged "No notifications to cancel"). Phase 4's
deadline + grace / reschedule-every-pass model fixes this structurally.

*Interim fix shipped 2026-07-29:*
`ExitProgressionService.rescheduleCheckInRemindersIfNeeded()` checks for
in-flight exits (`getExitVtxos().filter { $0.isInFlight }`) and either
schedules a fresh sequence or clears leftovers. Called from two places:
`start()` (replacing the unconditional cancel — launch now re-arms
instead of disarming, which also covers the `recreateMissingActivities`
and crash/jetsam cases) and scenePhase → background in `ArkeMobile.swift`
(so the 90-min clock restarts from the moment the user leaves, keeping
reminders behind active use). Net behavior: while an exit is in flight
the sequence is always pending, reset by every launch and every
backgrounding; the first banner fires 90 minutes after the user last
had the app open. Still fixed-interval and capped at 7.5h of coverage —
Phase 4 replaces it with height-derived deadlines.

### Concurrency and safety notes

- A background wake can race a foreground launch or another wake. The
  wallet-open path must be reentrant-safe; `TaskDeduplicationManager` and
  the maintenance pass should guard against overlapping passes (the
  services' existing `isClaiming`/`isChecking` flags do this per-service).
- bark's sqlite is same-process here — no app-group/extension access.
  **Do not** attempt wallet work from a Notification Service Extension;
  that would mean cross-process sqlite access.
- Background broadcasts (exit claims) spend real money on mainnet. The
  pass reuses the exact same code paths as foreground (fee caps,
  `exitFeeRateOverride`), so no new policy — but log every background
  broadcast loudly.

## Phases

### Phase 1 — Relay auth background refresh + coordinator skeleton

Implement RELAY_AUTH_BACKGROUND_REFRESH_PLAN.md, but house the BGTask
registration/scheduling in the `BackgroundTaskCoordinator` so later phases
plug in. Add OSLog throughout (several services still `print`), including
timing of cold launch → wallet ready → pass complete, and a per-wake-source
log line — this is the field data that tells us how much background time
iOS actually grants and whether the 30s budget is workable.

*OSLog groundwork done 2026-07-27:* `RelayRegistrationService`,
`LightningClaimService`, `ExitProgressionService` (+LiveActivity
extension), and `RoundProgressionService` converted from `print` to
`Logger` (categories match the old bracket prefixes; per-tick chatter at
debug, actions at info, money-moving/summary lines at notice with
`privacy: .public` so they persist for TestFlight field data).
`LaunchTiming` (Shared/Services/) anchors at both apps' `init()` and logs
cold launch → wallet ready (notice) from the end of
`WalletManager.initialize()`. Still to come with the coordinator
(steps 3–4): pass-complete timing and the per-BGTask-wake-source lines;
remote-push wake logging already existed in `AppDelegate_iOS`.

*Coordinator skeleton done 2026-07-27:*
`Shared/Services/BackgroundTaskCoordinator.swift` (`#if os(iOS)`), with
both identifiers + `fetch`/`processing` modes declared in
`ArkeMobile/Info.plist`. The `cash.arke.refresh` handler is registered
from `application(_:didFinishLaunchingWithOptions:)` and currently logs
its wake (notice), reschedules first, honors `expirationHandler`, and
completes — no wallet work yet. A safety-net `scheduleRefresh()` fires
on scenePhase → background. Verified on simulator (registration at
launch, no crash, submit hits the expected `unavailable` branch) and
**on device** (2026-07-27): `_simulateLaunchForTaskWithIdentifier` fires
the handler — wake logged, rescheduled, completed.

*Relay auth wired into the handler 2026-07-27 (step 4), device-verified
same day:* see the status note at the top of
RELAY_AUTH_BACKGROUND_REFRESH_PLAN.md. A simulated BGTask wake
re-registered with the relay and rescheduled at the fresh token's
deadline. Phase 1 is done except the telemetry soak (step 5): watch the
notice-level lines (⏰ wake / ⏱️ wallet ready / ✅ pass complete) over
days of normal use to answer the cold-launch-budget and
BGTask-grant-frequency open questions.

Also in Phase 1: **migrate the mnemonic keychain item to
`AfterFirstUnlock`** (decided) — in-place re-add with the new
accessibility attribute, plus verification that iCloud Keychain sync
still works. Without this, every locked-device wake in later phases is a
no-op. *Done and device-verified 2026-07-27 (see the keychain constraint
section above) — iCloud Keychain sync confirmed working with the new
class, including propagation of the attribute change itself.*

### Phase 2 — Widen the mailbox push wake into a full pass

Two halves, both small:

- **Relay**: add `content-available: 1` to the alert push types
  (`mailbox_arkoor`, `mailbox_incoming_lightning_payment`) so they wake
  the app instead of only showing a banner. Today only
  `round_participation_completed` and `recovery_vtxo_ids` are silent
  wakes.
- **Client**: route mailbox wakes into the maintenance pass (sync +
  Lightning claim at minimum, replacing the bare `refresh()`) with
  `beginBackgroundTask` protection. On successful background claim,
  replace the stale "open to accept" banner
  (`removeDeliveredNotifications` + corrected local notification).

Verify on-device that the wake actually fires and the claim completes
within the window. **This phase, not Phase 5, is what makes
out-of-the-blue Lightning receives work in the background** — the
message plumbing already exists; it just doesn't wake anything yet.

### Phase 3 — Delegated refresh from `BGAppRefreshTask`

Schedule against `getNextRequiredRefreshBlockheight()`. Reuse
`VTXORefreshService`'s existing pass. Small, high value.

**Moot since bark 0.9.1 (2026-12-12, `Features/Refresh_Pass_Retirement.md`
§2.4):** bark plans and submits every scheduled refresh at the end of
every `sync`, so a background `sync` is the pass; `VTXORefreshService` no
longer schedules anything, and Phase 2's refresh half is covered by the
same fact (the mailbox wake already runs `refresh()`, whose Step 2a is the
sync).

### Phase 4 — Exit progression via `BGProcessingTask`

Progress + claim from the processing task, adaptively rescheduled against
the exit's block heights (see the exit use-case section). Update the Live
Activity locally on each run. Move the check-in reminders to the
T + grace / self-cancelling model in the same phase — this is also when
"reminders only appear when automation failed" becomes true for exits,
and what closes the known gap above (reminders currently don't survive
an app relaunch).

### Phase 5 — Lightning receive polish

- 5a (client-only): keep the claim loop alive when the user backgrounds
  the app while showing an invoice (`beginBackgroundTask` or
  `BGContinuedProcessingTask`) — belt-and-suspenders alongside the
  Phase 2 push wake, and the only path that works when silent pushes are
  throttled.
- 5b: tune the visible-push fallback for the locked-device / throttled
  cases. The "Receiving ₿X — Open Arké to accept it." banner **already
  ships** (it's the current alert push); what remains is the interplay
  with Phase 2's auto-claim (stale-banner replacement) and any copy/timing
  refinement informed by the HTLC hold-window answer below.

### Phase 6 (contingent) — Relay wake-up API

The app-requested alarm-clock endpoint described in the relay section.

*Update 2026-09-17:* the "do BGTasks fire often enough?" trigger question
is answered for the auth case — relay-side field data (124 of 151
registered mailboxes with expired tokens) showed they don't, and rather
than building this API for it, the relay now sends auth-expiry wake-ups
on its own initiative (`mailbox_auth_refresh`, see "Auth wake push" under Architecture —
the one sanctioned exception to Decision 2, since the relay already holds
the token expiry). The client handles the wake via
`BackgroundTaskCoordinator.handleAuthWakePush`, reuses the BGTask's relay
auth pass, and reports a `trigger` field on every registration so the
relay can count which refresh paths actually run. A wake naming a mailbox
this device no longer holds (wallet replaced) unregisters the orphaned
pair from the relay (`unregisterStaleMailbox` — same DELETE, but none of
the current registration's state) instead of ignoring it; that wake is
the only place such orphans can ever be cleaned up, since APNs keeps the
device token valid while the app is installed.

What stays contingent here is the alarm clock for deadlines only the app
can compute — exit checkpoints and refresh blockheights. Build it only if
Phase 3/4 field data shows BGTasks miss those deadlines too; the client
side is small because the maintenance pass already computes the deadline
it would send.

## Open questions

- ~~**iCloud Keychain sync with `AfterFirstUnlock`**~~: RESOLVED
  2026-07-27 — verified on device with a two-device clean-room test; sync
  works, and the migrated accessibility attribute propagates to other
  devices on its own (secondary logged "already migrated" without having
  run the migration locally first).
- **HTLC hold window**: how long does the Ark server hold an incoming
  HTLC before it fails, and does the `IncomingLightningPaymentMessage`
  fire early enough in that window to claim from a background wake?
  (The message plumbing is confirmed — mailbox → relay →
  `mailbox_incoming_lightning_payment` push already ships — but as an
  alert-only push; the wake itself needs Phase 2's `content-available`
  addition.)
- **Cold-launch timing budget**: how long from background launch to
  "wallet ready"? Decides app-refresh vs. processing task placement for
  each pass step. Answered by Phase 1 logging.
- **How often does iOS actually grant `BGAppRefreshTask`/
  `BGProcessingTask` time** for our usage patterns? *Partially answered
  2026-09-17, from the relay side rather than the device-log soak:* not
  often enough to hit a 1h window before a 24h expiry (124 of 151
  registered mailboxes held expired tokens). Responses: the relay now
  sends `mailbox_auth_refresh` wake pushes (see "Auth wake push" under Architecture), the
  BGTask request date widened to the token's mid-life, and every
  registration now carries a `trigger` field so grant frequency is
  measured server-side per wake path from here on. Still open for the
  Phase 3/4 deadlines (exits, refresh blockheights) — that data decides
  the remaining scope of Phase 6.

Resolved by the 2026-07-23 decisions: keychain accessibility (migrate to
`AfterFirstUnlock`), relay autonomy (never — dumb app-requested alarms
only), force-quit semantics (accepted limit; visible notifications are
the last line, no in-app "background updates are off" plumbing for now).

## References

- [RELAY_AUTH_BACKGROUND_REFRESH_PLAN.md](../Archive/Implementations/RELAY_AUTH_BACKGROUND_REFRESH_PLAN.md) — Phase 1 detail
- [Background_Activity_Journal.md](Background_Activity_Journal.md) —
  planned on-device event journal + X-Ray screen making this plan's wake
  layers user-visible (OSLogStore can't read past sessions in-app)
- [Relay_Registration_API.md](../API/Relay_Registration_API.md) — relay registration contract (`/v1/register`)
- [SWIFT_AUTH_WAKE_SPEC.md](../Archive/Implementations/SWIFT_AUTH_WAKE_SPEC.md) — original auth-wake spec (archived; merged into "Auth wake push" above)
- `Shared/Services/LightningClaimService.swift`, `ExitProgressionService.swift`,
  `VTXORefreshService.swift`, `RelayRegistrationService.swift` — the passes
- `Shared/Services/ExitProgressionNotifications.swift` — check-in
  reminders (currently fixed 90-min × 5 sequence)
- `Shared/Data/ExitStatus/` — `ExitProgress`, `BlockRef`: the block
  heights adaptive exit scheduling reads
- `ArkeMobile/AppDelegate_iOS.swift` — push entry points
- `Shared/Data/WalletManager/WalletManager+Notifications.swift` — relay registration + mailbox observer
- `~/workspace/arke/services/relay` — relay source; `src/apns-sender.js`
  (push types per mailbox message), `protos/mailbox_server.proto`
  (mailbox message types)
- `Docs/Initialization/` — startup wallet detection hardening (same
  keychain-unavailable failure mode)
- Apple: BackgroundTasks framework (`BGAppRefreshTask`, `BGProcessingTask`,
  `BGContinuedProcessingTask`), ActivityKit push updates

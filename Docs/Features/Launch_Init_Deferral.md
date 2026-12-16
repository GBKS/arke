# Launch Init Deferral: build the store, CloudKit and bark on first demand, not in `App.init`

**Status:** DECIDED 2026-11-25 (Christoph: "OK, do it"; Tier 0 queue item
2). Plan-stage claims audit the same day, ten findings folded in (§10).
**BUILT 2026-11-25** (§11): step 0 showed the assumed SwiftUI claim false
and the application-state guard built in for that case held; ownership
suite green; adversarial pass in §12. Device checks: 1 passed on the phone
2026-11-25, 2 passed on the phone 2026-12-10, 3 run on the simulator
2026-12-10 (reading 3a; §13 — Xcode 26 has no background-fetch launch
option, so the phone cold background launch is a soak item with check 4).
**DONE 2026-12-10** (DECIDED, Christoph: "do it"); backlog entries moved
to the Done log; the phone's cold background launch rides with check 4.

The widest 0xdead10cc signature on record is `Arke_mobile.init` building
the CloudKit `ModelContainer`, `WalletManager` and `BarkWalletFFI` on a
system-initiated launch that is suspended again within about a second
(`Background_Execution.md` §4, six of eleven kills, four devices under the
`_hasTableWithName:` signature alone). This plan moves that construction
out of the initializer and behind one on-demand gate that the foreground
scene and the two headless wake paths all go through, so a launch nobody
asked for builds nothing, and a launch that does build does so inside the
window iOS granted for it.

Claim labels follow `Development/Change_Review_Playbook.md`: **verified**
(executed, traced to the symbol, or read in the source), **derived**,
**assumed**.

## 1. What runs today before anything knows why the process exists

All **verified** by reading `ArkeMobile/ArkeMobile.swift`,
`Shared/Data/WalletManager/WalletManager.swift`,
`Shared/Data/BarkWalletFFI/BarkWalletFFI.swift` and
`Shared/Data/SwiftDataHelper.swift` on 2026-11-25.

| Step in `Arke_mobile.init` (or a stored-property initializer) | What it touches |
|---|---|
| `LaunchTiming.anchor()` | nothing on disk |
| `SecurityService.mnemonicKeychainStatus()` | one keychain read, treated as a hint |
| `modelContainer` stored property: `SwiftDataHelper.createAppModelContainer(cloudKitEnabled: true, cloudKitContainerIdentifier: "iCloud.gbks.sigma")` | opens the SQLite store, enables persistent history tracking, starts CoreData's CloudKit mirroring, which runs its metadata migrator on a second thread (the thread the crash reports show holding the store) |
| `WalletManager()` | `NetworkConfigPersistence.load()` (UserDefaults only; the file never touches KVS synchronously at launch, audit F5); `BarkWalletFFI(...)`, whose initializer attaches the Rust logger, calls `getWalletDirectory()` (creates the directory and runs the `.test` write probe when missing) and `WalletBackupService.migrateLegacyDatabaseFileIfNeeded()` (filesystem rename probe); then every wallet-scoped service, the relay registration service and the mailbox observer |
| `BackgroundTaskCoordinator.walletManager = manager` and `WalletManager.headlessModelContainer = modelContainer` | the two statics the headless paths read |
| `serviceContainer.setActive(hasWallet)` | a flag |

The `App` body is also evaluated on a background launch (the 2026-11-20
report has thread 0 in SwiftUI's scene build at 1.0 s, **verified** from
the report as transcribed in `Background_Execution.md` §4), so a stored
property computed in the body is no better than one computed in `init`.

### 1.1 Why the launch happens at all: a conflict to record

`Background_Execution.md` §4 attributes the six early kills to "prewarm or
push". Apple's "About the app launch sequence" article, read through
`DocumentationSearch` on 2026-11-25, says prewarming "creates your process
and loads the libraries your app links against, then suspends your process
without allowing any application code to run". Against that, the app's own
field data shows `ActivePrewarm=1` processes running app code: the journal
carries `coldLaunch` rows with `detail: "prewarmed"` and the wallet-ready
log line carries the flag (`Background_Activity_Journal.md`, first field
findings 2026-09-18; `LaunchTiming.isPrewarmed`, **verified** in
`Shared/Services/LaunchTiming.swift`). So on the devices we have data from,
app code does run under prewarm, whatever the article says. The other
candidates are real background launches: CloudKit `content-available`
pushes (the Mac trail in §4 shows about 25 of them in three days), relay
pushes and BGTask wakes; `UIBackgroundModes` lists `fetch`, `processing`
and `remote-notification` (**verified**, `ArkeMobile/Info.plist`).

The journal rows are stronger evidence than they look: `LaunchTiming.processStart`
is a `Date()` taken in `App.init` (**verified**), so a prewarmed row reading
"App launched · 4.3h" means `App.init` ran 4.3 hours before the user opened
the app, i.e. at prewarm time. One reading reconciles the two sources
(claims audit 2026-11-25, PLAUSIBLE): a SwiftUI `App` initializer runs
inside `main()` before `UIApplicationMain`, and Apple's sentence may mean
no *delegate* code runs; under that reading prewarm stops before any scene
exists, which is exactly where this plan moves the work.

The plan does not depend on which it is. Deferral removes the construction
from every launch that never reaches a scene or a wake handler, and the
new log line in §3.1 records the launch kind so the next Organizer pull
can settle the attribution.

## 2. Design

### 2.1 One gate, three callers

A new `AppRuntime` (Shared, `Shared/Services/AppRuntime.swift`, usable by
both app targets, adopted on iOS only in this change) owns what the
initializer owns today:

```swift
@MainActor
final class AppRuntime {
    let modelContainer: ModelContainer
    let walletManager: WalletManager

    enum Reason: String { case scene, backgroundTask, wakePush }

    private(set) static var current: AppRuntime?

    /// Builds the runtime on the first call, returns the same instance on
    /// every later one, whichever caller came first.
    static func obtain(reason: Reason) -> AppRuntime

    /// Test seam: the builder `obtain` calls on a miss, and a reset of
    /// `current`. Internal, used only by `AppRuntimeOwnershipTests` (§6).
    static var builder: (Reason) -> AppRuntime
    static func resetForTesting()
}
```

`obtain` is synchronous on the main actor with no suspension point inside,
so two callers cannot interleave: the second sees `current` set. It builds
the container exactly as `createAppModelContainer` is called today, then
`WalletManager()`, then sets `WalletManager.headlessModelContainer` (kept,
read by `walletAccessVerdict` on both platforms) and logs the §3.1 line.
The `UIApplication.shared.applicationState` read for that line sits in an
`#if canImport(UIKit) && os(iOS)` island so the file keeps compiling into
ArkeDesktop. `LaunchTiming.isPrewarmed` is `private` today and is widened
to internal for the same line. `BackgroundTaskCoordinator.walletManager`
goes away; its three reads (two guards and the `relayAuthRenewalDate`
read in `handleRefreshTask`'s completion block) call `obtain` or read
`AppRuntime.current` instead (§2.3).

### 2.2 The foreground trigger

`Arke_mobile` keeps `LaunchTiming.anchor()`, the keychain hint,
`initialWalletDetected` and `serviceContainer.setActive`. It loses the
`modelContainer` property, the `@State walletManager`, the two static
assignments and the scene-level `.modelContainer(...)`. Its `WindowGroup`
content becomes a small root view (`AppRootView_iOS`, in
`ArkeMobile/Views/`) that holds `@State private var runtime: AppRuntime?`:

- while `runtime` is nil it shows `LoadingView_iOS` (already the
  pre-detection placeholder, blank for its first 300 ms) and calls
  `AppRuntime.obtain(reason: .scene)` from `onAppear` **only while
  `UIApplication.shared.applicationState` is not `.background`**; a second
  trigger on `scenePhase` becoming `.active` covers a process that was
  launched in the background and later brought forward. Added at build
  time so the design does not rest on C9 (which step 0 then showed to be
  false, §11);
- once set it renders `MainView_iOS()` with exactly the modifiers the App
  body applies today (`.environment(walletManager)`,
  `.environment(NotificationTapRouter.shared)`,
  `.environment(\.initialWalletDetected, …)`, `.withServiceContainer`,
  `.modelContainer(runtime.modelContainer)` as a view modifier, the
  `isInitialized` → `NotificationTapRouter.clear()` hook, the `onAppear`
  CloudKit-sync start, the `.task` remote-notification and relay
  registration, the `onDisappear` cleanup, the APNs-token observer).

The scene-level `.onChange(of: scenePhase)` handlers stay on the
`WindowGroup` and read `AppRuntime.current?.walletManager`; with no
runtime they do what they do today when the manager has nothing to offer
(`scheduleRefresh(earliestBeginDate: nil)`, no backup, no reminder
re-arm).

Why `onAppear` and not the root view's initializer or a `.task`: the view
value is constructed whenever the App body is evaluated, which §1 shows
happens on background launches; `onAppear` requires the view to be in a
window. A `.task` would also work but moves the build one hop later than
necessary; `onAppear` builds in the first layout pass, so the launch
screen stays up for the construction time it covers today. The build now
starts after `UIApplicationMain`, the delegate callbacks and scene
connection rather than before them, so the `⏱️ Wallet ready` number moves
by that span (tens to low hundreds of milliseconds, not "a few"; the
anchor stays in `init`, so device check 1 reads the new number as the new
baseline rather than against `Launch_Performance.md`). **Assumed**
(SwiftUI): `onAppear` on the WindowGroup's root content does not fire on
a launch with no connected `UIWindowScene`. Build step 0 in §5 verifies
it before any other code is written.

The second trigger is not free. Building on `scenePhase == .active` runs
after the first frame, so for a process that was launched in the
background and later opened, the user watches the placeholder for the
container and FFI build instead of the launch screen. The placeholder is
therefore `Color.clear`, not `LoadingView_iOS`, whose blank-then-"Hi"
reveal would flash once here and once again in `MainView_iOS`'s own
loading state (built that way after step 0 and review F2/F3). The
ordinary cold foreground launch builds in `onAppear` with the launch
screen still up and never shows it.

### 2.3 The headless triggers

`BackgroundTaskCoordinator.handleRefreshTask` and `handleAuthWakePush`
both run a `Task { @MainActor in guard let manager = Self.walletManager … }`
(**verified**). Each becomes:

```swift
let manager = await withBackgroundActivityAssertion("app-runtime-build") {
    AppRuntime.obtain(reason: .backgroundTask).walletManager
}
return await manager.refreshRelayAuthInBackground(…)
```

The assertion is the same best-effort wrapper `refreshRelayAuthInBackground`
already holds across the headless open (contract rule 25). The BGTask's
own window covers the build on that path; the wake push has no window,
which is exactly why the open already takes one. Everything downstream is
unchanged: `refreshRelayAuthInBackground` still checks notifications
enabled, keychain, link validity, `walletAccessVerdict` (which reads
`headlessModelContainer`, now set by `obtain`), reconciles the network and
opens bark headlessly.

Nothing else builds the runtime. In particular the CloudKit
`content-available` branch of `didReceiveRemoteNotification` and the
`mailbox_*` branch keep calling their completion handlers without one
(§4.2 lists what that changes).

### 2.4 Same instance either way

A BGTask launch that builds the runtime and later becomes a foreground
session (the user opens the app into the same process) hands the root view
the instance the wake built, including its headless-opened handle, and
`MainView_iOS`'s launch task runs `initialize()` against it, as it does
today when the wake path opened first. The reverse order (foreground first,
wake later) is today's steady state. `obtain` never rebuilds, so
`WalletManager`'s single-instance assumption (the comment on the old
`@State` property) holds.

## 3. Claims the design rests on

| # | Claim | Label | How |
|---|---|---|---|
| C1 | `Arke_mobile.init` builds the container, the manager and the FFI object synchronously | verified | `ArkeMobile.swift` `modelContainer` initializer and `init()`; `WalletManager.init` → `setupWallet` → `BarkWalletFFI(networkConfig:securityService:)` |
| C2 | `BarkWalletFFI.init` does filesystem work: `getWalletDirectory()` (create + `.test` probe when missing) and `migrateLegacyDatabaseFileIfNeeded()` | verified | `BarkWalletFFI.swift` init; contract rule 25's "narrower than the title" note |
| C3 | The App initializer runs before `UIApplicationMain`, so no `UIApplication` exists to take an assertion from | verified | 2026-11-20 report stack as transcribed in `Background_Execution.md` §4; Apple's launch sequence article lists `main()` → `UIApplicationMain` → delegate callbacks |
| C4 | `BackgroundTaskCoordinator.walletManager` is read in three places, all inside the coordinator: the two handler guards and the `relayAuthRenewalDate` read in `handleRefreshTask`'s completion block; the only reader of `WalletManager.headlessModelContainer` is `walletAccessVerdict` (via `ownRowEvidence(fallbackContainer:)`; other callers pass nil or a test container) | verified | grep over `Shared`, `ArkeMobile`, `ArkeWidgets`, `Tests` 2026-11-25; the first draft said "two" and the claims audit corrected it (§10 F1) |
| C5 | `ArkeWidgets` creates no `ModelContainer`; `ArkeDesktop` builds its own container and manager in its App initializer and has no background launch path | verified | grep (no hits in `ArkeWidgets`); `ArkeDesktop.swift` lines 30–59; `Background_Execution.md` §4 (no background modes, no push handler) |
| C6 | A mailbox push on a launch with no open handle triggers nothing today: the observer calls `refresh()`, and `performRefresh` skips while `BarkWalletFFI.isWalletOpen` is false | verified | `setupMailboxNotificationObserver` in `WalletManager+Notifications.swift`; contract rule 7b |
| C7 | `App.init` runs under `ActivePrewarm=1` on field devices, hours before the user opens the app, contrary to Apple's current article | verified (field) | journal rows with `detail: "prewarmed"` and "App launched · 4.3h" (`Background_Activity_Journal.md`); `LaunchTiming.processStart` is a `Date()` first touched by `anchor()` in `App.init`, so the dwell measures from `init` |
| C8 | The App body (scene build) is evaluated on a background launch | verified | 2026-11-20 report, thread 0 in SwiftUI scene build, as transcribed in §4 |
| C9 | `onAppear` on the WindowGroup's root content does not fire on a launch with no connected window scene | **verified false** (simulator, 2026-11-25, §11) | It fires, with the app in the `.background` state. The build no longer rests on it: the root view checks the application state before building and has the `scenePhase == .active` second trigger |
| C10 | `withBackgroundActivityAssertion` is best-effort, main-actor, and safe to call from a BGTask handler's main-actor task | verified | `BackgroundActivityAssertion.swift` |
| C11 | `View.modelContainer(_:)` provides the same `modelContext` environment to the subtree as the scene modifier does | derived | SwiftData offers both; `MainView_iOS.activateLateDetectedWalletServices` already reads `modelContext.container`; confirmed by the compile and the foreground device check |
| C12 | No test constructed `WalletManager` or the App type before this change | verified | grep over `Tests` (no `WalletManager(` hits, no `Arke_mobile` hits). `AppRuntimeOwnershipTests` now constructs `WalletManager(useMock: true)` inside the isolation seam, the sixth suite to use the mock |

No claim about bark, CloudKit or the keychain is assumed. C9 is a SwiftUI
claim and gates step 1 of the build, not the plan.

### 3.1 The fingerprint log line

`obtain` logs once, at notice level with `privacy: .public` fields:

```
🏗️ App runtime built (reason: scene|backgroundTask|wakePush, prewarmed: Bool, appState: active|inactive|background, 0.42s after launch anchor)
```

`appState` is `UIApplication.shared.applicationState` on iOS (available
by the time any trigger fires; `obtain` is never called from `init`). This
is the line a future crash report is correlated against via the device's
unified log, and the line that answers §1.1 over a soak.

## 4. Sweep: what touches the moved objects

### 4.1 Sites (covered / exempt-because / missed)

| Site | Verdict |
|---|---|
| `Arke_mobile.modelContainer` stored property | covered: removed, built in `obtain` |
| `Arke_mobile.init` `WalletManager()` + `@State walletManager` | covered: removed |
| `BackgroundTaskCoordinator.walletManager = manager` | covered: static removed |
| `WalletManager.headlessModelContainer = modelContainer` | covered: set in `obtain` |
| App body `.environment(walletManager)`, `onChange(of: isInitialized)`, `onAppear startCloudKitSync(modelContainer:)`, `.task` registrations, `onDisappear cleanup`, `setupPushNotificationObservers` | covered: move to `AppRootView_iOS` under `if let runtime` |
| Scene-level `.modelContainer(modelContainer)` | covered: becomes a view modifier on `MainView_iOS` |
| Scene-level `onChange(of: scenePhase)` (four manager reads) | covered: `AppRuntime.current?.walletManager` |
| `BackgroundTaskCoordinator.handleRefreshTask` guard | covered: `obtain(reason: .backgroundTask)` under an assertion |
| `BackgroundTaskCoordinator.handleAuthWakePush` guard | covered: `obtain(reason: .wakePush)` under an assertion |
| `BackgroundTaskCoordinator.handleRefreshTask` completion block, `Self.walletManager?.relayAuthRenewalDate` | covered: `AppRuntime.current?.walletManager.relayAuthRenewalDate` (missed in the first draft; audit F1) |
| Doc comments that name the old site: `WalletManager.headlessModelContainer` ("Set once in `App.init`…"), the layer-3 comment in `walletAccessVerdict`, `BarkWalletFFI.getWalletDirectory` ("inside the App's own init"), the coordinator's static doc, contract rule 25's Enforced column | covered: build step 5 rewrites each to name `AppRuntime.obtain` (audit F8) |
| `Arke_mobile.setupPushNotificationObserversEarly()` (dead: logs one debug line) | covered: deleted with the slimmed initializer |
| `LaunchCheckView` and `LinkWalletView` previews constructing `WalletManager()` | exempt: previews build their own manager and never touch `AppRuntime` |
| `TransactionModel.walletManager` (view-set weak static), the five `scenePhase` readers under `MainView_iOS`, `LaunchTiming.secondsSinceAnchor` in `performRefresh` | exempt: all live under the root view or read a static the change does not move (audit sweep) |
| `WalletManager.walletAccessVerdict` reading `headlessModelContainer` | covered: unchanged reader, writer moved |
| `MainView_iOS` launch `.task` (`setModelContext`, `configureServices`, detection) | exempt: runs under the root view, same container, same manager |
| `MainView_iOS.activateLateDetectedWalletServices` (`modelContext.container`) | exempt: same container through the environment |
| `AppDelegate_iOS.didFinishLaunchingWithOptions` (`registerTasks`) | exempt: must stay at launch (BGTask API rule) and builds nothing |
| `AppDelegate_iOS` CloudKit and mailbox push branches | exempt by design (§2.3); consequence in §4.2 |
| `AppDelegate_iOS.didReceive` (`NotificationTapRouter.park`) | exempt: parks state, needs no runtime; the consumer is `WalletView_iOS`, which exists only under the runtime |
| `ArkeDesktop.swift` | exempt: parked, no background launch path (C5); adopting `AppRuntime` there is a later parity item |
| `ArkeWidgets` | exempt: no container (C5) |
| `LaunchTiming.anchor()` and `logWalletReady` | exempt: anchor stays first in `init`; the wallet-ready line moves later by the deferred construction time, which is the same work in the same process |

### 4.2 Consumers whose behaviour changes

- **CloudKit `content-available` launches** build nothing. Today they build
  the container, which starts a CloudKit import that the suspension then
  kills (this is the hazard). After the change the import of what CloudKit
  carries (transaction metadata, tags, contacts, the device registry;
  contract rules 22 and 23) starts at the next foreground launch or within
  a running session via `.cloudKitDataDidChange`. bark's wallet database is
  device-authoritative and never travels this way (rule 22), so no payment
  waits on a background import. The first draft cited
  `Architecture/Multi_Device_Design.md` for a "device-local" sentence that
  document does not contain (audit F4); the contract rules are the source.
  If field use shows a secondary opening on stale data more often than
  today, the follow-up is to let that branch call `obtain(reason:)` under
  an assertion, which re-admits the build into a window iOS granted.
- **Rule 28 evidence freshness widens by the same step** (audit F3,
  PLAUSIBLE, accepted). Layer 3 of `walletAccessVerdict` reads this
  device's own registry row. A demotion or unlink written by another
  device while this phone is terminated reached it today through the
  CloudKit push launch, when that launch survived; after the change it
  arrives with the first foreground import, so the gate can read the old
  "primary" row, open bark, and have `liveDemotionVerdict` close it seconds
  later. Rule 28 already tolerates sync lag, and the unlink and wipe paths
  remove the KVS primary flag through an independent channel that the
  gate's layer 2 reads before layer 3, so this widens an admitted window
  rather than opening a new one. Named here so the device-linking plan's
  §11 reader finds it.
- **Mailbox pushes on a cold launch** no longer reach an observer; they
  reached one that skipped (C6). No change in effect.
- **BGTask and wake-push launches** build the runtime inside their window
  instead of before it, and under an assertion. The pass itself is
  unchanged.
- **Prewarmed launches** build nothing until the user opens the app, at
  which point `onAppear` builds in the foreground. The journal's
  `prewarmed` rows keep their meaning.

### 4.3 Fault classes, pre-answered for the reviewer

- **Scope (1):** no store is written or deleted by this change; the
  container and the manager are the same objects, constructed later.
- **Path asymmetry (2):** three entry points reach the runtime and all go
  through `obtain`; §4.1 lists every former reader of the two statics.
- **Ownership (3):** `AppRuntime.current` is the single owner;
  `WalletManager` was owned by `@State` on the App, now by the runtime,
  strong in both cases. `obtain` has no suspension point. The
  `onChange(of: isInitialized)` → router clear hook moves with the view
  that owns the manager.
- **Boundary assumptions (4):** C9 is the only one, gated by build step 0.
- **Trusted claims (5):** the "prewarm" attribution in §4 of the
  background doc is contradicted by Apple's article and supported by the
  journal; §1.1 records both rather than choosing.

## 5. Build steps

0. **Verify C9 before writing code.** Build the current tree, run on the
   `Arke Tests` simulator with the scheme option "Launch due to a
   background fetch event", and read `log show --info --debug` for the
   info-level `BarkWalletFFI initialized - Network:` line (the
   `Creating WalletManager (init)` line is debug-level and not reliably
   persisted; audit F6): it appears today (that is the bug). Then add a
   temporary **notice**-level `onAppear` log line to `MainView_iOS`, repeat,
   and confirm it does **not** appear on the background-fetch launch and
   does appear on a normal launch. If it appears on both, switch the
   trigger to the scene-level `scenePhase == .active`, apply the §2.2
   fallback placeholder, and record that here.
1. `Shared/Services/AppRuntime.swift` per §2.1, with the §3.1 log line.
2. `ArkeMobile/Views/AppRootView_iOS.swift` per §2.2; slim
   `Arke_mobile` down to the anchor, the hint, the flag and the scene-level
   phase handlers.
3. `BackgroundTaskCoordinator`: remove the static, call `obtain` under an
   assertion in both handlers.
4. Tests (§6).
5. Docs and comments: contract rule 25 gains its "launch half landed"
   sentence and the Enforced column names `AppRuntime.obtain`; the four
   code comments listed in §4.1 stop naming `App.init`;
   `Background_Execution.md` §4 gets a pointer here and the §1.1 conflict;
   the Tier 0 entry and the Tier 4 "A background launch still builds the
   whole app" entry move to the Done log together on close; `README.md`
   Background line links here.

## 6. Tests

One Swift Testing suite, `AppRuntimeOwnershipTests` (pure logic, runs on
the `Arke Tests` simulator):

- `obtain` with the `builder` seam replaced by a counting stub builds once
  and returns the same instance for `.scene` then `.backgroundTask` and
  for the reverse order (pins §2.4; the stub needs no `ModelContainer` or
  `WalletManager`, C12).
- `current` is nil before the first `obtain` after `resetForTesting()`
  (the suite resets in a `defer`; the seam exists for this suite only and
  says so at the declaration).

Not tested, by the playbook's "device answers" rule: that a background
launch builds nothing (step 0 and the device check), and that the
assertion is held (a system kill is only visible in Organizer).

## 7. Device check (Christoph, the phone)

1. **Cold foreground launch** with the existing wallet: the wallet opens
   as before; the log shows `🏗️ App runtime built (reason: scene,
   prewarmed: false, appState: inactive, build …s, …s after launch anchor)`
   and the `⏱️ Wallet ready` line. `appState` must read `inactive` (review
   F4: `background` there would mean every cold launch builds after the
   first frame). The wallet-ready number is the new baseline for
   `Initialization/Launch_Performance.md` (the build now starts after
   scene connection, §2.2); a shift of more than about half a second
   against the old numbers is the thing to look at. The `build` field is
   the phone's cost of the container plus the bark object.
2. **Simulated BGTask** from a running foreground session (Xcode: pause,
   `e -l objc -- (void)[[BGTaskScheduler sharedScheduler] _simulateLaunchForTaskWithIdentifier:@"cash.arke.refresh"]`,
   as done 2026-07-27): the runtime already exists, so no new runtime line;
   the relay auth pass completes. The cold-start variant (terminated app,
   then a real BGTask wake) cannot be forced; its runtime line would read
   `reason: backgroundTask` and is a soak item.
3. **Background-fetch launch** on the phone via the scheme option
   ("Launch due to a background fetch event"), two readings
   (**wrong premise, found 2026-12-10:** Xcode 26's Run → Options tab no
   longer has that option although `fetch` is declared in
   `UIBackgroundModes`; run on the simulator instead, §13):
   3a. no runtime line, and the `App root onAppear while in the background
   state` line instead; then bring the app to the foreground: the
   `reason: scene` line with `appState: active`, the `build …s` field (F3:
   this build is visible on the placeholder, so its duration is the
   flash), and a working wallet in the same process.
   3b. if the fetch launch instead ran a BGTask handler and built the
   runtime (`reason: backgroundTask`), foregrounding logs no second line;
   the wallet works in the same process. Either reading passes; which one
   it is tells us whether a fetch launch connects a scene.
4. **Soak:** the next Organizer pull (`is_beta:true`) shows no new report
   with `Arke_mobile.init`, `createModelContainer` or `BarkWalletFFI.init`
   on thread 0 at under three seconds. The other five signatures (idle
   process, CloudKit export mid-commit, balance persist) are not this
   change's and stay in the Tier 0 entry.

Not seed-touching: no keychain item, KVS hash, deletion or registration
path changes. One phone is enough.

## 8. Definition of done (Tier 0)

Plan approved; build steps 0–5; `AppRuntimeOwnershipTests` green; the
`fault-class-reviewer` pass on the diff with every finding fixed or filed
and confirmed ones in `Rework_Ledger.md`; full mobile suite via
`xcodebuild` after the review; device checks 1–3 the same day, 4 at the
next cut; Done-log entry; the two backlog entries moved together.

## 9. Calls Christoph owns

1. **Build it as planned** ("do it"), or hold. Preceded by a plan-stage
   claims audit in a fresh context (DECIDED 2026-11-25: "go with your
   recommendations"); its findings are recorded in §10.
2. **CloudKit pushes stay runtime-free** (§4.2 first bullet). DECIDED
   2026-11-25: the default stands. The alternative, letting that branch
   build the runtime under an assertion so background imports keep
   happening on secondaries, lowers the kill rate but does not remove it,
   because iOS can refuse the assertion; the secondary re-reads on
   foreground anyway. The rule 28 consequence in §4.2 is part of what was
   accepted.

## 11. Build record (2026-11-25)

Files: `Shared/Services/AppRuntime.swift` (new), `ArkeMobile/Views/AppRootView_iOS.swift`
(new), `ArkeMobile/ArkeMobile.swift` (slimmed), `Shared/Services/BackgroundTaskCoordinator.swift`
(static removed, `walletManager(for:)` builds under an assertion),
`Shared/Services/LaunchTiming.swift` (`isPrewarmed` internal), comment
fixes in `WalletManager.swift` and `BarkWalletFFI.swift`, contract rule 25,
`Background_Execution.md` §4, `Tests/Shared/AppRuntimeOwnershipTests.swift`
(new, three tests, green on the `Arke Tests` simulator via `xcodebuild`).

**Step 0, run on the `Arke Tests` simulator with the built change rather
than before it**, because the application-state guard made the design
independent of C9 and the check could then confirm instead of gate:

| Launch | What the log showed |
|---|---|
| `simctl launch` of the terminated app (foreground) | `🏗️ App runtime built (reason: scene, prewarmed: false, appState: inactive, build 0.08s, 0.16s after launch anchor)` |
| `simctl push` of `{"aps":{"content-available":1},"ck":{…}}` to the terminated app | `simctl` printed "Notification has no user visible content" and launched the app anyway (new pid). The log shows the keychain hint, then `App root onAppear while in the background state - not building the runtime`. No `BarkWalletFFI initialized`, no runtime line. **C9 is false; the guard held.** |
| `simctl launch` of that still-running background process | `🏗️ App runtime built (reason: scene, prewarmed: false, appState: active, build 0.08s, 29.94s after launch anchor)`, from the `scenePhase.active` trigger, same pid |

The simulator has no wallet, so the 0.08 s build is the container and an
empty bark object; the phone number is device check 1. A prewarm cannot be
simulated; the push case is the nearest stand-in and exercises the same
"scene connected, app in background state" shape the 2026-11-20 report
showed.

A consequence of C9 being false, for the record: in the background-then-
foreground case the build runs on `scenePhase.active`, after the first
frame, so the user may see `LoadingView_iOS` (blank for 300 ms) for the
build instead of the launch screen. With a build under 300 ms that is a
blank frame; on a slow build it is the "Hi" wallpaper. The ordinary cold
foreground launch is unaffected: its build runs in `onAppear` with the
launch screen still up.

**Signet wallet simulator (iPhone 17e), same day, after the review fixes:**
the build installed over the existing signet wallet and launched. Log:
`Wallet detected`, `🏗️ App runtime built (reason: scene, prewarmed: false,
appState: inactive, build 0.06s, 0.13s after launch anchor)`, launch
verdict `route=wallet` at 1.24 s, `Existing wallet opened successfully`,
the launch refresh through Step 2b with 273 movements read and rows saved.
That is C11 exercised with a real wallet: `MainView_iOS`'s launch task and
the transaction store ran against the view-modifier container. Nothing
seed-touching ran; the phone check in §7 stands.

**Phone, device check 1 (2026-11-25, Christoph, cold launch from Xcode
with the debugger attached, mainnet wallet):**

| Point | Reading |
|---|---|
| Runtime line | `reason: scene, prewarmed: false, appState: inactive, build 0.02s, 2.26s after launch anchor` |
| `appState` | `inactive`, so review F4 is settled: a cold foreground launch builds under the launch screen, not after the first frame |
| Build cost on the phone | 0.02 s for the container plus the bark object (the store was already migrated) |
| App init → root `onAppear` | 2.26 s attached to the debugger (0.13–0.16 s on the simulators); the unattached number is still to be read off a field launch's notice line |
| Detection | 2.93 s; `initialize()` called 8 s after the anchor |
| `initialize()` called → executed | 31 s. This is the known debugger artefact (`Initialization/Launch_Performance.md`: attached 20 s gap, unattached 61 ms), not this change; the device registration line reports the same 31 s because it waits on the same window |
| Open → wallet ready | 27 s (16:06:12 → 16:06:39), the same profile as the 2026-10-12 measurement (two onchain syncs) |
| `⏱️ Wallet ready` | 66.11 s attached; subtracting the 31 s artefact gives about 35 s against the earlier 27.7 s unattached run, within what the debugger and the mainnet syncs account for. An unattached launch is the real baseline (check 1 remains open for that one number only) |

Nothing new failed: no `❌` line, no `App root … background state` line (none expected
on a foreground launch), and the one `⚠️` at container creation ("Could
not access persistent store descriptions") is the pre-existing
`SwiftDataHelper.enablePersistentHistoryTracking` message. Checks 2 and 3
are still owed.

## 12. Adversarial pass (2026-11-25, `fault-class-reviewer`, uncommitted diff)

Five findings. F1 is the one confirmed code defect and has a
`Rework_Ledger.md` line (class 3).

| # | Verdict | Finding | Action |
|---|---|---|---|
| F1 | CONFIRMED | Both headless handlers obtained the runtime inside the cancellable work task; a cancelled Swift `Task` keeps running its body, so a BGTask that expired (or a wake push that timed out) before the main-actor hop would still have opened the store and built bark with no window, only the best-effort assertion. | `walletManager(for:)` returns the existing runtime if there is one, otherwise refuses to build when `Task.isCancelled` and the pass reports `.failed`. Ledger line. |
| F2 | CONFIRMED | The plan doc and backlog still read "nothing built" while the contract already said "landed"; C9 was marked assumed after the run had shown it false; the placeholder was still `LoadingView_iOS` though §2.2 promised a plain background if C9 failed; C12 is now false by this change's own test; device check 3 expected a `reason: scene` line that a BGTask-built process can never log. | Status, C9, C12 and §11 rewritten; placeholder is now `Color.clear`; §7 check 3 split into the two cases below. |
| F3 | PLAUSIBLE | A process launched by a CloudKit silent push and later opened by the user builds on the scene-phase trigger after its first frame, so the build is visible on the placeholder rather than under the launch screen; on a multi-device account this is a common foreground entry. | Accepted. Plain placeholder removes the wallpaper flash; the build was 0.06–0.08 s on two simulators; §7 check 3a times it on the phone. |
| F4 | PLAUSIBLE | If a phone reports `applicationState == .background` at the root view's first `onAppear` on a foreground launch, every cold launch would fall through to the scene-phase trigger (F3's shape on every launch). Both simulators read `inactive`. | §7 check 1 now names `appState: inactive` as the expected field. |
| F5 | PLAUSIBLE | The test seam replaced the builder for the rest of the host process and nulled the host's own runtime pointer and headless container, so a later suite driving the access gate would have taken the KV-mirror fallback silently. | Seam replaced by `withIsolatedStateForTesting(builder:_:)`, which saves and restores all three; a fourth test pins the restore. |

Confirmed sound by the pass: class 1 (no store write or delete moved);
rule 28 ordering (`current` then `headlessModelContainer`, no suspension
between); rule 7b (the one observer that installs later had only
AppDelegate's pre-open mailbox post ahead of it, which was skipped before
and is dropped now); rule 27 (registration triggers unchanged, observer
still installed before the first `registerForRemoteNotifications`); rules
14 and 22 (`refreshRelayAuthInBackground` unchanged after the manager is
obtained); concurrent entry (all three callers on the main actor, no
suspension in `obtain`). Sibling sweep: twenty sites, all covered or
exempt; the only one the plan had not listed is the example file
`Arke.xcodeproj/AppWithCloudKitExample.swift`, outside the synchronized
folders.

The pass did not verify: a foreground open of a real wallet through the
new root (run afterwards on the 17e simulator, §11); the `appState` value
and the build duration on a phone; whether a BGTask launch connects a
scene; the end-to-end BGTask simulation from a terminated state; the rule
28 two-device consequence; the ArkeDesktop compile of `AppRuntime.swift`
(desktop is parked; the file's UIKit read is inside an `os(iOS)` island).

## 10. Plan-stage claims audit (2026-11-25, fresh-context general-purpose agent, plan doc only)

Ten findings; every one folded into the sections above. CONFIRMED means
the reviewer read the code.

| # | Verdict | Finding | Where it landed |
|---|---|---|---|
| F1 | CONFIRMED | A third reader of `BackgroundTaskCoordinator.walletManager`: the `relayAuthRenewalDate` read in `handleRefreshTask`'s completion block. The sweep said two. | C4, §2.1, §4.1 |
| F2 | PLAUSIBLE | The C9 fallback (`scenePhase == .active`) builds after the first frame and shows the loading view for the whole build; the plan called it "the same gate one hop later". Also offered the `App.init`-before-`UIApplicationMain` reading of the Apple conflict. | §2.2, §1.1 |
| F3 | PLAUSIBLE | Dropping the CloudKit push launch widens rule 28's evidence window: a demotion written elsewhere now arrives at the first foreground import, not a background one. | §4.2, §9.2 |
| F4 | CONFIRMED | `Architecture/Multi_Device_Design.md` does not contain the "payment data is device-local" sentence the plan cited; the source is contract rule 22. | §4.2 |
| F5 | CONFIRMED | §1 said `NetworkConfigPersistence.load()` touches UserDefaults and KVS; it reads UserDefaults only (the file header rules out synchronous KVS at launch). | §1 table |
| F6 | PLAUSIBLE | Step 0 relied on a debug-level log line that `log show` may not have. | §5 step 0 |
| F7 | PLAUSIBLE | §2.1's sketch had no seam for the §6 test; `LaunchTiming.isPrewarmed` is private. | §2.1, §6 |
| F8 | PLAUSIBLE | Five comments and one contract column still name `App.init` as the site. | §4.1, §5 step 5 |
| F9 | PLAUSIBLE | "A few milliseconds later" understated the wallet-ready baseline shift. | §2.2, §7 |
| F10 | CONFIRMED (no action) | Desktop keeps compiling as long as the `UIApplication` read sits in an `os(iOS)` island. | §2.1 |

Confirmed by the audit without change: C1, C2, C5, C6, C10, C12, the
§2.2 modifier list, the §2.3 handler shape, the ordering under contract
rules 7b, 14, 22 and 27 (rule 25 strengthened), the test host's use of
suite-scoped defaults, and that every `WalletManager.init` observer whose
installation moves later has its posters downstream of the runtime.

The audit did not verify: C3, C8 and the crash-report transcriptions; C9
(step 0); C11 for presented sheets; that `onAppear` blocks the first frame
commit; the body of `mnemonicKeychainStatus()`; whether a
`content-available` push launch or Xcode's background-fetch option
connects a scene.

## 13. Device check results (2026-12-10)

**Check 2, phone (Christoph):** passed as written — `⏰ Woke via
BGAppRefreshTask (cash.arke.refresh)`, `✅ BGAppRefreshTask relay auth pass
complete`, no new `🏗️` line.

**Check 3, simulator** (`iPhone 17e` wallet simulator, Debug build of
`03a3e08`'s tree, run by the assistant with Christoph's OK). The phone has
no way to force a cold background launch: Xcode 26 dropped the scheme
option §7 relied on, the relay's wake push is scheduled by authorization
expiry and its admin API is read-only, and the BGTask simulation needs a
running process. `xcrun simctl push` with the wake payload from
`SWIFT_AUTH_WAKE_SPEC.md` gives the cold launch itself:

1. Foreground launch first, as a control: `🏗️ App runtime built (reason:
   scene, prewarmed: false, appState: inactive, build 0.09s, 0.24s after
   launch anchor)`, `⏱️ Wallet ready … 6.10s after launch anchor`.
2. `simctl terminate`, then the push. `simctl` reports "Notification has no
   user visible content" and launches the app anyway (the build-record
   finding, §11); `didReceiveRemoteNotification` is **not** delivered, so
   the `wakePush` reason cannot be exercised on the simulator. Log of the
   new process (pid 13677): `✅ Registered BGTask handler`, then `App root
   onAppear while in the background state - not building the runtime`, and
   nothing else from the app — **reading 3a**, a launch nobody asked for
   built nothing.
3. `simctl launch` 54 s later (same pid): `🏗️ App runtime built (reason:
   scene, prewarmed: false, appState: active, build 0.05s, 53.93s after
   launch anchor)`, `✅ Wallet opened successfully`, refresh #1 complete,
   `⏱️ Wallet ready (success: true)`; screenshot of the balance card and
   history in `~/workspace/arke/data/sessions/screenshots/2026-12-10/`.

Verified by this run: the background-state guard on a real cold background
launch, and the foreground build in the same process afterwards. **Not
verified:** reading 3b (`reason: backgroundTask` / `wakePush` on a cold
launch) anywhere, and the phone's own cold background launch; both are
what the soak (check 4, next Organizer pull) and the `/insights/v1/summary`
`refreshes_after_wake` counter answer. The unattached phone timing baseline
is still owed; the simulator numbers above are not it.

**Close-out DECIDED 2026-12-10** (Christoph: "do it"): the item is done on
checks 1–3 as run; the phone cold background launch is folded into check
4; the Tier 0 and Tier 4 entries moved to the Done log together. The
alternative, "Wait for the executable to be launched" on the phone until
iOS launches Arké in the background on its own, was not taken.

### 13.1 Unattached phone readings (2026-12-10, Christoph, Console.app)

**A, iPhone 17, primary, launched from the icon** — the timing baseline,
recorded in `Initialization/Launch_Performance.md` §3:

```
🏗️ App runtime built (reason: scene, prewarmed: false, appState: inactive, build 0.02s, 0.12s after launch anchor)
⏱️ Wallet ready (success: true, prewarmed: false) 7.27s after launch anchor
```

**B, iPhone 11 Pro, secondary** — not the launch Christoph made:

```
🏗️ App runtime built (reason: backgroundTask, prewarmed: false, appState: background, build 0.19s, 1.25s after launch anchor)
⏱️ Wallet ready (success: true, prewarmed: false) 27.88s after launch anchor
```

Completed from B's log archive (`log collect`, read the same afternoon;
device logs redact private fields, every line below is public):

| Time | pid | Event |
|---|---|---|
| 13:45:22 | 1032 | old build terminated by `installcoordinationd` (the Xcode install) |
| 13:45:42 | 1299 | Xcode run: `reason: scene`, `inactive`, build 0.07 s; wallet ready 18.3 s; ended 13:48:59 (Xcode stop) |
| 13:49:12.30 | — | `SpringBoard: OpenApplication(sceneID:GBKS.Arke-…) ForRequester(dasd.87)`, `Scene activated` 13:49:12.32 |
| 13:49:15.03 | 1305 | `⏰ Woke via BGAppRefreshTask (cash.arke.refresh)` |
| 13:49:15.09 | 1305 | `App root onAppear while in the background state - not building the runtime` |
| 13:49:15.31 | 1305 | `🏗️ App runtime built (reason: backgroundTask, … appState: background, build 0.19s, 1.25s after launch anchor)` |
| 13:49:15.35 | 1305 | `✅ BGAppRefreshTask relay auth pass complete (outcome: nothingToDo, 0.27s)` |
| 13:49:41.39 | 1305 | FrontBoard: visibility Foreground (Christoph's tap) |
| 13:49:41.93 | 1305 | launch verdict `walletActiveElsewhere` → read-only; `⏱️ Wallet ready … 27.88s after launch anchor`; **no second `🏗️` line** |
| 13:54:43 | 1305 | backgrounded; the app's own background tasks begin and end within ms; last app line 13:54:45 |
| 13:55:11 | 1305 | RunningBoard: assertions expire soon; iOS defers CoreData's CloudKit export ("aborted because it was deferred by the system") |
| 13:55:18.18 | 1305 | CoreData re-submits: assertion `com.apple.coredata.cloudkit.activity.import.…` plus "Shared Background Assertion 8" taken in the same instant |
| 13:55:20.30 | 1305 | both assertions "did invalidate due to timeout" |
| 13:55:20.48 | 1305 | **killed**: `Timed-out waiting for process … to invalidate assertion … 'Shared Background Assertion 8'` (and the import one), `reportType:None` |
| 13:58:02 | 1319 | fresh scene launch, `inactive`, build 0.07 s, wallet ready 0.80 s |

What this settles:
- **Reading 3b on a phone, verified.** iOS launched Arké cold for the
  BGTask (requester `dasd`), the root view appeared in the background and
  built nothing, the handler built the runtime inside its window in 0.19 s
  on an iPhone 11 Pro, the pass completed, and the same process served the
  foreground tap 26 s later without a second build.
- **A BGTask launch connects a scene** (`Scene activated` precedes the
  app's first line) — the question the plan-stage audit (§10) left open;
  the background-state guard is what keeps that scene from building.
- **The kill at 13:55:20 is not this item's signature.** It came six
  minutes later, after a foreground session, 37 s into a backgrounding,
  from CoreData+CloudKit mirroring work re-submitted after the window had
  closed (**derived**: task names are redacted; nothing of the app's was
  active and the two assertions appeared together with the import). It is
  the parent Tier 0 entry's "CloudKit mid-commit" shape, and it carries
  `reportType:None`: **no crash report is written for it, so the Organizer
  feed never sees this kind of kill.** The soak (check 4) therefore needs a
  second source — the relay's `/insights/v1/summary` counters and device
  log archives like this one — and the parent entry's "eleven reports" is
  a floor. Recorded on the parent entry 2026-12-10.
- `build 0.19s` on the slowest hardware in use: the placeholder flash after
  a background-launched process is foregrounded stays under a fifth of a
  second. The 27.88 s `Wallet ready` is the read-only startup on the tap,
  0.5 s after foregrounding; the rest is the interval before the tap.

**Not verified:** the `wakePush` reason on a cold launch (no on-demand
push exists; the relay counter is the source); the unredacted name behind
"Shared Background Assertion 8" (a Debug run attached to Xcode at the
moment of a late CloudKit re-submission would show it).


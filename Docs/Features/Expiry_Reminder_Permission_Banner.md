# Expiry reminder: an in-app notice when the system permission is denied

**Status:** DONE 2026-12-17. Built 2026-12-16, reviewed (adversarial
pass, F1–F3 fixed, §8), full suite green, simulator check passed on the
17e signet wallet (§8). Dismissal layer added 2026-12-17 (§2.9, DECIDED
after Christoph's look at the first build: "a bit too invasive";
reviewed, §8 second pass); the glyph's sheet rebuilt twice the same day
on his phone looks (§2.9). **Phone check passed 2026-12-17** (§6.2,
"Everything worked great"); the backlog entry moved to the Done log.
Deferral of the urgent notice during a round added the same day (§2.10,
reviewed, §8 third pass). DECIDED 2026-12-16 (Christoph: "Yes, do it" on
the recommendation to build A and B together and file the prompt-timing
item, §7 and §9). Tier 0 (funds at risk: the reminder is the
floor under bark's scheduled refreshes, and a denied system permission
removes the floor without telling anyone). The assessment that led to
A + B and to §9 is in §7's preamble.

Backlog entry: `Open_Follow_Ups.md`, Tier 0, "Expiry-critical reminders
are swallowed by a denied system permission". Parent: the reminder as
rebuilt on 2026-12-12, `Features/Refresh_Pass_Retirement.md` §2.2 (row
`scheduleNextRefreshNotification`) and §0 item 5. Safety-net ruling this
is the precondition for: `Open_Follow_Ups_Done.md` → "DECIDED 2026-10-10 —
VTXO expiry safety net: direction (a) pre-commit + (c) escalating
reminders" (option (c): "a reminder a denied permission swallows is no
backstop").

## 0. The simple outline

1. `VTXORefreshService.scheduleNextRefreshNotification()` computes the
   reminder (what to say, how far out), then asks iOS for the permission.
   When the status is `.denied` it logs one warning and returns. The
   reminder is not armed, nothing in the app changes, and the user who
   declined the prompt months ago never learns that the floor is gone.
2. Fix: keep the computed reminder when the permission stops it from
   being armed, as observable state on the service (`blockedReminder`).
   One pure decision turns that state into a banner model or nothing.
3. A banner on the Activity tab, under the balance card, when the
   permission is denied **and** the blocked reminder is for coins bark
   calls due that nothing has in flight (the reminder's source 1). It
   names the amount and how long the earliest of those coins has left,
   and offers "Open Settings" (the notification settings deep link).
4. It hides on the next reminder recomputation that either arms the
   reminder (permission granted in Settings, foreground return) or finds
   nothing to remind (the coins were refreshed or taken in flight).
5. The in-app notifications toggle is not read on this path today and
   stays unread: the toggle controls push registration and exit
   check-ins; it never gated this reminder, so no toggle exemption can
   help (backlog correction 2026-10-09, re-verified §1 V2).

## 1. Claims

Read 2026-12-16 at the working tree (HEAD `fefcc52`), bindings
v0.29.0 / bark `712053a` as pinned since 2026-12-12.

| # | Claim | Label | Where |
|---|---|---|---|
| V1 | After the reminder is computed and logged, the service reads `notificationSettings().authorizationStatus`; if `.notDetermined` it calls `requestAuthorization` and re-reads; then `guard authStatus == .authorized \|\| authStatus == .provisional` else a warning log ("Notifications not authorized (status: N) — reminder not scheduled") and `return`. Nothing else observes the outcome. | verified | `VTXORefreshService.scheduleNextRefreshNotification`, the block after the "Scheduling refresh reminder for …" log line |
| V2 | `UserDefaults.notificationsEnabledKey` is not read anywhere in `VTXORefreshService`. Its readers are `ExitProgressionNotifications.scheduleCheckInSequence`, `WalletDataCleanupService` (removal), and the three iOS views `NotificationsSettingView_iOS`, `ExitView_iOS`, `LightningInvoiceSheet_iOS`. | verified | grep `notificationsEnabledKey` |
| V3 | The reminder has two sources. Source 1: the actionable set (`selection.candidates`) when its sum is at or above `RefreshExclusion.minimumRefreshAmountSats`; lead `max(RefreshSchedule.reminderHeight(expiry, threshold) − tip, 0) + reminderGraceBlocks (144)`, the minimum over the coins. Source 2: for every `delegatedPending` round with a height, `max(height + lifetime − threshold − 144, height + 1) − tip`. Whichever is earlier; `(nil, nil)` means no reminder and the pending request is removed. | verified | same function, the two `blocksUntil…Reminder` lets and the `switch` |
| V4 | The actionable set is bark's own due set (`getVtxosToRefresh`) after Guard B (exiting), Guard C (in flight) and the 24 h back-off. bark's due set is the must set (`tip ≥ expiry − threshold`) plus, once that is non-empty, the should set (within `threshold + 28` of expiry, dust, uneconomical to exit, half max exit depth), minus the inputs of frozen participations. | verified: app side read today (`selectCandidates`); bark side R2/R9 read 2026-12-12 at `712053a`, bindings unchanged since (`Refresh_Pass_Retirement.md` §1) | `selectCandidates`; R2 `bark/src/vtxo/selection/mod.rs:399-460`, R9 `bark/src/lib.rs:2674-2679` |
| V5 | The threshold is read live from the wallet config (`getConfig().vtxoRefreshThresholdBlocks`: 216 mainnet, 36 signet), the mainnet constant only when the read fails. | verified | `liveExpiryThresholdBlocks` |
| V6 | The balance card's `.refreshNow(amountSats:)` state resolves from the same inputs as source 1: candidates non-empty, first reconcile done, sum at or above the floor. The card's view model rebuilds the candidate set itself from the same reads. | verified | `BalanceRefreshCardState.resolve`; `BalanceRefreshStatusViewModel.loadData` |
| V7 | `VTXORefreshService` is `@MainActor @Observable`; `WalletManager.vtxoRefreshService` is a stored `var` on the `@Observable` manager; the card's view model already reads service state through it (`checkHasRun` → `lastCheckTime`). | verified | `VTXORefreshService` header; `WalletManager.vtxoRefreshService`; `BalanceRefreshStatusViewModel.checkHasRun` |
| V8 | `scheduleNextRefreshNotification` runs after: `start()` (one reconcile at launch), `reconcileAfterForeground()`, `reconcileAfterWalletEvent()` (20 s coalesced), `reconcileNowAfterPushWake()`, and `WalletManager.refreshAfterVTXOChange` (`WalletManager+Refresh.swift`). | verified | grep `scheduleNextRefreshNotification` |
| V9 | Foreground return (`scenePhase == .active`) calls `reconcileAfterForeground()` in `ArkeMobile.swift`, so a permission changed in iOS Settings is re-read on the way back into the app. | verified | `ArkeMobile.swift`, the `.active` branch |
| V10 | `cancelScheduledNotification()` is called on wallet close and in the deletion cleanup (`clearLocalNotificationsAndLiveActivities`); `resetManagerState` sets `vtxoRefreshService = nil`. | verified | `WalletManager+Wallet.swift`; `WalletManager.swift` |
| V11 | `UIApplication.openNotificationSettingsURLString` deep-links to the app's notification settings; the app already uses it in `LightningInvoiceSheet_iOS.enableNotifications` for the denied case. Deployment target is iOS 26.2. | verified | DocumentationSearch (UIKit); grep; `project.pbxproj` `IPHONEOS_DEPLOYMENT_TARGET` (read only) |
| V12 | `UNAuthorizationStatus` has `notDetermined`, `denied`, `authorized`, `provisional`, `ephemeral` (App Clips). With `denied` "the system ignores any attempts to schedule local notifications". `requestAuthorization` prompts only the first time; later calls return the stored answer without a prompt. | verified | DocumentationSearch (UserNotifications: `UNAuthorizationStatus`, `authorizationStatus`, `requestAuthorization`) |
| V13 | On iOS only the compact refresh row (`BalanceRefreshStatusContainerCompact` inside the Payments card on `BalanceView_iOS`) is live; the full `BalanceRefreshStatusContainer` is commented out there. The compact row is one line (icon, status, right-hand pair) and its tap always opens `RefreshModalView`. | verified | `BalanceView_iOS` body; `BalanceRefreshStatusCompact.body` |
| V14 | The Activity tab is the first tab; `ActivityView_iOS.scrollContent` hosts `BalanceCard` (with the "Refresh now" pill, `BalanceRefreshTag`) at the top of a `ScrollView`, then the optional filter chip, then the transaction list. Tapping the card calls `onNavigate?(.balance)`, which pushes `BalanceView_iOS`. | verified | `WalletView_iOS.body`; `ActivityView_iOS.scrollContent` |
| V15 | The 2026-10-09 mainnet field log exists at `~/Downloads/arke-debug-20261009-125219.log` (694 lines). Its six `[VTXORefresh]` lines are the then auto-refresh ("Found 3 VTXO(s) eligible for free refresh", "Scheduling automatic delegated refresh", the issued-round rejections); there is no "Scheduling refresh reminder" line and no "Notifications not authorized" line. The reminder path left no trace in that export, so the log cannot say which gate that user hit. | verified | grep of the file for `reminder`, `authoriz`, `notification`, `VTXORefresh` |
| V16 | `BlockTimeFormatter.duration(forBlocks:)` is the one block-to-time formatter (ten-minute blocks on every network); `BitcoinFormatter.shared.formatAmount(Int)` the one amount formatter. | verified | `BalanceRefreshStatusViewModel.formatBlocks`; the notification body in V1's function |
| D1 | Under bark 0.9.1 source 1 is non-empty only when bark's own flush failed to place a due coin (a rejected or failing participation, the §5.2 residue of the retirement plan) or in the window before the daemon's next maintain pulls a must coin forward (R9 note). The 2026-12-12 simulator session logged `0 actionable` in every reconcile. The banner is therefore rare by construction, exactly as rare as the source 1 reminder it replaces. | derived from V3, V4, the §8 record | — |
| D2 | A wallet with the permission denied that is never reopened cannot be reached by any in-app surface. What an in-app surface *can* do is tell the user, at each open, that no reminder will come, so that they either allow notifications or come back in time. That is the renewal case (source 2), and it is what §7 call 2 is about. | derived from V3, V12 | — |
| D3 | A view that reads `walletManager.vtxoRefreshService?.blockedReminder` in its body re-renders when the service sets it: both objects are `@Observable` and Observation tracks each property access in the body. No `refreshStatusVersion` bump is needed for the banner itself. | derived from V7 and Observation semantics; the simulator check's hide step exercises it | — |
| D4 | The in-app banner's "amount at risk" is source 1's `unscheduledSats`: the same number the "Time to Refresh" notification body names and the compact row shows as "Refresh now". For the renewal reminder no amount is nameable: `RoundState` carries no inputs (R8). | derived from V3, V6, R8 | — |

No assumed claim about bark, CloudKit or the keychain. The one claim
that is neither executed nor traced is D3, which is about SwiftUI; the
simulator check (§6, step 4) is its verification.

## 2. Design

### 2.1 The signal: the service keeps the reminder it could not arm

New value type, `Shared/Services/BlockedExpiryReminder.swift`,
`nonisolated`:

```swift
struct BlockedExpiryReminder: Equatable {
    enum Reminder: Equatable {
        /// Source 1: coins bark calls due that nothing has in flight, at or
        /// above the floor. `blocksUntilEarliestExpiry` may be ≤ 0 for a
        /// coin already past its expiry height.
        case unscheduledCoins(amountSats: Int, blocksUntilEarliestExpiry: Int)
        /// Source 2: the output of a server-run refresh that bark has not
        /// seen yet; nothing to name.
        case renewal(blocksUntilReminder: Int)
    }
    let reminder: Reminder
    /// The status the service saw when it stopped. Recorded so the
    /// decision below is a pure function of this value.
    let authorization: UNAuthorizationStatus
}
```

In `VTXORefreshService`:

- `private(set) var blockedReminder: BlockedExpiryReminder?`, observable
  like `lastCheckTime`.
- In `scheduleNextRefreshNotification`, after the `switch` has fixed
  `blocksUntilReminder`, `renewalIsFirst` and `amountSats`, build the
  `Reminder` value: `unscheduledCoins` whenever `unscheduled` is
  non-empty (amount `unscheduledSats`, earliest expiry
  `unscheduled.map { Int($0.expiryHeight) − tip }.min()`), else
  `renewal(blocksUntilReminder)`. The notice prefers the due coins even
  when the renewal reminder would have fired first: the amount is the
  actionable fact, and the renewal is covered the moment the coins are
  refreshed and the next recomputation runs.
- Replace the `guard authStatus == .authorized || .provisional … return`
  with: on authorized or provisional, `blockedReminder = nil` and arm as
  today; otherwise `blockedReminder = BlockedExpiryReminder(reminder:,
  authorization: authStatus)` and one log line at notice level,
  distinctive for exports: `Refresh reminder not armed: notification
  permission <status> — <kind>; the in-app notice takes over`
  (kind spelled as "₿ X due, earliest expiry in N blocks" or "renewal
  after a scheduled refresh, N blocks out"). Then return, as today.
- The `(nil, nil)` "no reminder needed" branch also sets
  `blockedReminder = nil`: nothing to warn about.
- The three exits that keep the previous reminder ("missing data",
  "round list unreadable", and the `catch`, which is the offline exit
  since the due-set read needs the server) leave `blockedReminder` as it
  is, for the same reason the armed reminder is kept there (review F4,
  F12). One exception, added after review F2: the pass re-reads the
  permission first and clears the notice when it is now granted, before
  any server read, so a notice saying "notifications are off" cannot
  survive the user allowing them and returning offline.
- The pass also guards on `isRunning` after its reads (review F3): a
  wallet closed or deleted during the await gets neither a re-armed
  reminder nor a notice, the same guard `persistRejectionBackoff` uses.
- `cancelScheduledNotification()` sets `blockedReminder = nil` (wallet
  close and deletion, V10). `resetManagerState` nils the service anyway.

No new reader of bark, no second computation: the banner shows what the
reminder would have said, from the one place that computes it (class 2,
path asymmetry, is the reason for this shape rather than a view-model
read of `authorizationStatus`).

### 2.2 The decision, pure

`Shared/Services/BlockedExpiryReminder.swift`, same file:

```swift
nonisolated enum ExpiryReminderNotice: Equatable {
    /// Due coins nothing has in flight: the urgent notice, names the amount.
    case dueCoins(amountSats: Int, blocksUntilEarliestExpiry: Int)
    /// Only the renewal reminder was blocked: the calm notice, names the
    /// time within which the app must be opened again.
    case renewal(blocksUntilReminder: Int)
    /// A notice only for a denied permission. `notDetermined` is the
    /// system prompt's to resolve (§2.5).
    static func resolve(_ blocked: BlockedExpiryReminder?) -> ExpiryReminderNotice?
}
```

Decision table, which is also the test (§5). A + B DECIDED 2026-12-16:

| `authorization` | `reminder` | Result |
|---|---|---|
| `.denied` | `.unscheduledCoins(a, b)` | `.dueCoins(a, b)` |
| `.denied` | `.renewal(n)` | `.renewal(n)` (B) |
| `.notDetermined` | anything | nil (the prompt owns it, §2.5) |
| `.authorized` / `.provisional` / `.ephemeral` | anything | nil (never recorded; defensive) |
| — | nil | nil |

### 2.3 Host view, show and hide

New view `Shared/Views/Balance/ExpiryReminderNoticeView.swift` (one Shared
view, the Settings button inside `#if os(iOS)`; nothing hosts it on the
parked desktop). It reads `walletManager.vtxoRefreshService?.blockedReminder`,
resolves through §2.2, and renders nothing when the notice is nil.
Hosted in `ActivityView_iOS.scrollContent` directly under `BalanceCard`,
above the filter chip (V14): the landing tab, so a user who opens the
app to check a payment sees it without visiting the Balance tab. Hidden
in read-only mode: the service object exists there (built in
`initializeServices` before the mode is known) but is never started, so
`blockedReminder` stays nil and §2.2 yields nothing (corrected
2026-12-17, review F5; the first text said "no service").

Look: the attention-not-alarm shape the card already uses (orange icon
on a translucent grey panel, the same material and corner treatment as
the Payments card on the Balance tab), with the bell: `bell.slash.fill`.
Title line, one body line, the "Open Settings" button; tapping the text
area calls `onNavigate(.balance)` like the card above it, which lands on
the row that offers the refresh. The `.dueCoins` variant has the orange
icon; the `.renewal` variant the same layout with a secondary-coloured
icon, so the two read as urgent and calm. Previews for both in the file.

Shows when §2.2 returns a notice. Hides when the next
`scheduleNextRefreshNotification` run (V8: foreground return after
Settings, a wallet event 20 s after the refresh, the push wake, the
post-change refresh) sets `blockedReminder` to nil, which happens when
the permission is now authorized (the reminder arms) or when no reminder
is needed (nothing due and no scheduled refresh to renew after; in
practice an empty payments balance). The `.renewal` notice is therefore
present on every open of a funded wallet while the permission is denied;
that is B's point (D2). The first build had no dismiss button ("the
state is either true or not, and a dismissed notice over a real due coin
would recreate the swallowed reminder in a new place"); Christoph's look
at it found the always-on panel too invasive for the user who refuses
notifications on principle, and §2.9 (2026-12-17) adds the dismissal
that keeps the due-coin case covered.

### 2.4 "Approaching expiry", in blocks

No new constant. A coin is approaching expiry for this banner when it is
in bark's own due set, which is bark's threshold (`expiry − threshold`,
216 blocks on mainnet, 36 on signet, V5) for the must set and
`threshold + 28` for the should set that rides along once a must coin
exists (V4); the app keeps only those nothing has in flight and the sum
at or above the 330-sat floor (V3). That is the same set the compact
row shows as "Refresh now" (V6) and the same set the swallowed reminder
would have named. The banner's time figure is the earliest `expiry −
tip` across those coins, formatted with `BlockTimeFormatter.duration`;
at or below zero it says "now".

Not used, and why: the reminder's lead (`+144` grace) is when the
notification would have fired, a day after the must height, which is
later than when the user should hear it in-app; and "within threshold +
grace of expiry" would be a new window with a new number. The due set
is the existing threshold, verbatim.

### 2.5 `notDetermined` versus `denied`

Unchanged for `notDetermined`: the service prompts (V1) the first time
it has a reminder to arm, which is the first launch with funds; the
answer settles it to `authorized` or `denied` in the same call and the
code continues with the re-read status. The banner never shows for
`notDetermined` (table in §2.2), because a prompt is on screen or has
just been answered. `denied` gets the banner and no prompt: iOS would
not show one (V12), so the only path is Settings. `provisional` is
treated as authorized, as today. `ephemeral` cannot occur outside App
Clips; it falls into the blocked branch and logs, with no banner, since
the decision only acts on `.denied`.

### 2.6 Path to iOS Settings

Yes: an "Open Settings" button (`L10n`-free, the existing key
`button_open_settings` → "Open Settings" in `Shared/Localizable.xcstrings`,
reused verbatim) that opens `UIApplication.openNotificationSettingsURLString`
(V11), inside `#if os(iOS)`. On return the foreground path re-reads the
status (V9) and the banner hides by itself when the user allowed
notifications. Not in scope: flipping the in-app toggle or registering
for push when they do; the Lightning sheet and the settings screen own
that, and the reminder never depended on the toggle (V2).

### 2.7 Copy (built as proposed; Christoph's look owed, call 3)

Shared catalog, `defaultValue:` at the call site:

- `.dueCoins` title: "No reminder: notifications are off"
- `.dueCoins` body: "₿ 48,954 needs a refresh to stay spendable, within
  about 1d 12h. Arké couldn't remind you because notifications are off.
  Refresh it now, or allow notifications so you hear about the next one."
  (The amount and the duration are arguments; "to stay spendable" is
  the notification body's own phrase, so the three surfaces agree. At
  or below zero blocks a second key: "… needs a refresh to stay
  spendable, now. …")
- `.renewal` title: "Notifications are off"
- `.renewal` body: "Arké can't remind you before your payments balance
  next needs a refresh. Open Arké again within about 25 days, or allow
  notifications." (duration from `blocksUntilReminder`, the reminder's
  own lead, which is a day before the new coin's must window).
- Button: "Open Settings" (existing key `button_open_settings`).
- Accessibility: the notice text is one element, the button separate.

### 2.8 Out of scope, on purpose

- No change to the compact row, the card states or `RefreshModalView`:
  they already say "Refresh now" with the amount; the banner adds the
  permission fact and the path. (A detail line in the modal is cheap if
  wanted; call 5.)
- No re-prompt, no toggle change, no push registration.
- No banner for `ExitProgressionNotifications` check-ins or the
  device-linked notice (§4).
- Nothing for the parked desktop beyond compiling.

### 2.9 Dismissal (DECIDED 2026-12-17)

The question (Christoph, after the 2026-12-16 build): some users refuse
every notification and will not change their minds; should the panel
stay on every open, or can they accept the risk and live with it, with
a "Not now" button or a collapse to an icon? The recommendation, agreed
("I agree with your recommendations"), and what was built:

- **The two notices are different promises and get different buttons.**
  The calm `.renewal` notice says "nothing is due; this app cannot wake
  you". Once read, it is read: **"Got it"** records the acceptance on
  this device and the panel stays away for good. The urgent `.dueCoins`
  notice says "this amount is due now"; accepting that is not a one-time
  act, so **"Not now"** snoozes it for **a day**, the reminder's own
  grace unit, after which it returns while the coin is still due.
- **The fact keeps a presence where the money is.** While a notice is
  dismissed, `ExpiryReminderGlyph` shows a `bell.slash.fill` on the
  balance card, next to the refresh tag, in both the normal and the
  privacy layout (orange for the urgent notice, white for the calm one).
  Tapping it opens `ExpiryReminderNoticeSheet` in the house sheet
  language: the bell-slash as a 40 pt header (orange urgent, secondary
  calm), the serif 30 pt title, the body as secondary text, the
  glass-prominent gold "Open Settings" with a 21 pt semibold dark-gold
  label and no symbol (the header is already the bell; Christoph,
  2026-12-17), the Payment Info, faucet and onboarding button; for the urgent
  notice a glass "Refresh now", also text-only, that dismisses and navigates to the
  Balance screen (the panel's text-tap shortcut, otherwise lost once the
  panel is collapsed), Done; no dismiss button. Sized to its content with
  a measured height detent, the server sheet's pattern. Two earlier
  builds the same day were sent back by Christoph's phone looks: the dark
  panel dropped onto the sheet ("just plopped in there"), then a plain
  bordered-prominent button on a medium detent ("doesn't look quite
  right", and not consistent with the other sheets: white 17 pt on pale
  gold, no header, forty percent blank). Title and body come from
  `ExpiryReminderNoticeCopy`, shared with the panel. `BalanceCard` gained
  an optional `onNavigateToBalance` for the glyph; the desktop sidebar
  leaves it nil and the sheet then has no "Refresh now". The glyph shows exactly when the
  panel is hidden by a dismissal and a notice exists; never both, never
  neither (F3 of the second review tightened the invalidation, below).
- **A quiet home in Settings.** `NotificationsSettingView_iOS` shows a
  bell-slash line ("Notifications are off for Arké in iOS Settings, so
  Arké can't remind you about refreshes, incoming payments or forced
  moves. …") with "Open Settings" whenever the system status is
  `.denied`, re-read on `.task` and on each return to the foreground.
  The denied alert behind the toggle gained the same "Open Settings"
  button (the Tier 3 sibling from §4, built here rather than filed, and
  closed to the Done log).
- **A granted permission resets both dismissals.** The service calls
  `permissionGranted()` whenever it sees the status authorized or
  provisional (the top-of-pass recheck and the armed path), so a user
  who allows notifications and later turns them off again is told again:
  the second denial is a revisited choice, not the accepted one.
- **Device-local.** `ExpiryNoticeDismissals` (in
  `BlockedExpiryReminder.swift`) is JSON under
  `UserDefaults.expiryNoticeDismissalsKey`, removed when at default;
  loaded in the service's init, written by `dismissNotice`, pruned at
  the top of every reminder pass. The permission is per device, so the
  acceptance is too; a second device shows its own notice. Row in
  `SharedStateWipeCoverage` (`.deviceLocal`), removed by
  `clearUserDefaults`. Writes are gated by `mayPersist`: not after
  `stop()` and not while `isDeletionInProgress` is raised (the delete
  view raises it before the cleanup wipes the key; `stop()` comes only
  afterwards, review F2).
- **The calm acknowledgement never hides the urgent notice.** The two
  fields are separate; pinned by `ExpiryNoticeDismissalsTests`.

Rejected on the way: a single "Dismiss" for both (the urgent notice
would be gone over a live due coin, the fault the first text named); a
permanent "Don't show again" for the urgent notice (same); a snooze
shorter than a day (the panel would be back on most opens, which is the
complaint); account-wide dismissal (the permission is per device).

### 2.10 Deferred while a round is running (DECIDED 2026-12-17)

Seen on the simulator the same morning (§8, second pass): with a round
in flight the balance card's state is wallet-wide `.refreshing`, its tag
and the Balance row offer nothing, while the urgent notice named the due
coin and its sheet offered "Refresh now", a dead end for the length of
the round. Christoph took the recommendation to defer ("I go with your
recommendation").

- In the blocked branch of `scheduleNextRefreshNotification`, when
  `RefreshSchedule.hasRefreshInFlight(selection.pendingRounds,
  currentHeight:)` is true, due coins produce the calm `.renewal` notice
  instead of `.dueCoins`, with the due coin's own lead
  (`blocksUntilUnscheduledReminder`, the grace day) rather than the
  armed reminder's lead, which on signet is clamped to one block and
  would have read "within about 10m" (review F2). The log line carries
  "(due coins deferred: a round is in flight)".
- The rule deliberately stops short of the card's: the card also reads
  "Refreshing" from `walletManager.hasActiveRefresh` (any pending refresh
  movement) when no round state exists. That is the stale case Guard C's
  valve re-admits (a movement orphaned by a failed delegation, the crash
  window between bark's two writes), where the urgent notice is the
  right one and no round would ever settle; and the wallet-event pass
  reads a transaction merge that path never republishes (review F3, F4).
  The round list is re-read from bark on every pass, so the deferral
  lifts with the round. In the orphan case the card says "Refreshing"
  and the notice says due: the notice is right, and the card's state in
  that case is the pre-existing item.
- Accepted windows (review F5): a `.dueCoins` notice armed before a
  future round's height arrives outlives the card's flip by up to one
  progression tick plus the height cache; the card's `.scheduling`
  state before the first reconcile can briefly sit under an urgent
  notice at launch. Both bounded, neither a dead end once the user
  navigates (the Balance container reloads on appear).
- Not unit-tested: the branch lives in the service, which has no test
  harness (§5). The log line is the fingerprint; the state cannot be
  produced on demand on the simulator and was not exercised (§8).

## 3. The field-log step

The entry asked to re-read the 2026-10-09 field log to see which gate
that user hit. The log is available (V15) and does not answer it: at
build 24 the reminder path either never reached the authorization check
in that session or logged below the export's level, and the warning line
from V1 is absent. The two gates (system permission, in-app toggle) were
told apart by code reading on 2026-10-09 and again today (V1, V2), not
by the log. Proceeding on the code reading; the log line this change
adds is what the next export will show.

## 4. Sibling sweep

Every reader of `authorizationStatus` or caller of `requestAuthorization`
for user notifications, and every site that drops the reminder:

| Site | Verdict |
|---|---|
| `VTXORefreshService.scheduleNextRefreshNotification` | **covered** (the change) |
| `VTXORefreshService.cancelScheduledNotification` | **covered** (clears `blockedReminder`) |
| `WalletManager+Wallet.swift` close and deletion cleanup → `cancelScheduledNotification` | covered through the above |
| `WalletManager.resetManagerState` → `vtxoRefreshService = nil` | covered (reader sees nil) |
| `ExitProgressionNotifications.scheduleCheckInSequence`, `isAuthorized`, `requestPermissionIfNeeded` | exempt-because: exit check-ins have their own prompt at commitment (`ExitView_iOS.startExit`) and a Live Activity as the in-app surface; a denied-state notice on the exit screen is a separate item (call 6 files it) |
| `DeviceLinkNotifications.notifyDeviceLinked` | exempt-because: security notice; the Devices screen is the in-app surface (`Architecture/Multi_Device_Design.md`) |
| `ContactDetailViewModel.checkNotificationStatus` | exempt-because: already maps `.denied` → `.openSettings` |
| `LightningInvoiceSheet_iOS.enableNotifications` | exempt-because: already opens `openNotificationSettingsURLString` on `.denied` (the pattern reused here) |
| `LightningInvoiceSheet_iOS.checkAndPromptForNotifications` | exempt-because: prompts only on `.notDetermined` |
| `ExitView_iOS.startExit` | exempt-because: prompt at commitment, status read only to decide the toggle flip |
| `NotificationsSettingView_iOS.registerForNotifications` | exempt-because: calls `requestAuthorization` blind; on `.denied` it gets `false` with no prompt (V12) and shows "Notification permission denied. Please enable in Settings." without a deep link. Works; a Tier 3 polish (deep link) if call 6 says so |
| `NativeContactService`, `ContactImportSheet`, `QRScannerView_iOS` | exempt-because: Contacts and camera permissions, not notifications |
| `BalanceRefreshStatusViewModel.loadData` (duplicate candidate computation for the card) | exempt-because: the banner reads the service's value, adding no third computation; the card and the banner can disagree only in the window between a card reload and the next reminder recomputation, both driven by the same `transactionVersion` bumps |
| Privacy-mode readers of `UserDefaults.balancePrivacyKey` (`ActivityView_iOS`, `BalanceCard`) | **missed in the first sweep, found by the review (F1)**: the notice sat under a hidden card and printed the amount. Now covered: the view reads the same key and uses amount-free copy when hidden; the glyph's sheet passes the same flag |
| `NotificationsSettingView_iOS.registerForNotifications` denied alert | **covered 2026-12-17** (§2.9): "Open Settings" on the alert, the status line on the page |

Dismissal layer (2026-12-17), the stores and hosts it touches:

| Site | Verdict |
|---|---|
| Writers of `expiryNoticeDismissalsKey` | covered: `VTXORefreshService.persistNoticeDismissals` is the only one, behind `mayPersist` |
| `WalletDataCleanupService.clearUserDefaults`, `SharedStateWipeCoverage` | covered: key removed, `.deviceLocal` row; the wipe runs before `stop()`, hence the deletion flag in `mayPersist` (review F2) |
| `WalletManager.resetManagerStateForMigration`, `closeWallet` | exempt-because: `stop()` without a key wipe; the dismissal is about this device's permission and survives a wallet close or a promotion by design |
| `BalanceCard` hosts: `ActivityView_iOS`, `ArkeDesktop/Views/WalletSidebar` | covered: both already inject `WalletManager`; no preview constructs the card. (The card is not on the Balance tab; the glyph lives on the Activity tab and the desktop sidebar) |
| Every entry into `scheduleNextRefreshNotification` (`start`, foreground, push wake, wallet event, `WalletManager+Refresh`) | covered: all pass the top-of-pass prune (review F3) |
| Other `openNotificationSettingsURLString` sites (`LightningInvoiceSheet_iOS`) | covered: same deep link; `button_open_settings` now used in three files, still without an `L10n` accessor (style) |

Missed in the first sweep: the privacy store (above). The sweep had
covered permission readers only. The sweep used `grep -rn "authorizationStatus\|notificationSettings()\|requestAuthorization"` over `Shared`, `ArkeMobile`, `ArkeUI`, `ArkeWidgets` and `cancelScheduledNotification` over the tree.

## 5. Tests and definition of done

Tier 0: unit test pinning the decision plus the on-device check
(`Release_Process.md`, "Definition of done by tier"). Not seed-touching;
one device.

- New `Tests/Shared/ExpiryReminderNoticeTests.swift` (Swift Testing):
  the §2.2 table. Decisions pinned: denied over due coins shows and
  carries the amount and the earliest expiry; denied over a renewal-only
  reminder shows the calm notice with its lead; `notDetermined` never
  shows; an authorized status never shows; nil never shows.
- New `Tests/Shared/ExpiryNoticeDismissalsTests.swift` (2026-12-17): the
  §2.9 rules. Decisions pinned: "Got it" is for good and only for the calm
  notice; "Not now" is a day and only for the urgent one; a grant resets
  both; prune drops only an expired snooze; defaults round trip, the
  default value removes the key, garbage reads as nothing dismissed.
- `RefreshScheduleTests` unchanged: the height rule is not touched.
- No test for the service's write path (the service has no test
  harness; `MockBarkWallet` is not to be grown for it). The write path
  is three assignments in one function and is what the adversarial
  pass and the simulator log lines check.
- Fast loop: `XcodeRefreshCodeIssuesInFile` per edited file, one
  `BuildProject`, scoped suites `ExpiryReminderNoticeTests`,
  `BalanceRefreshCardStateTests`, `RefreshScheduleTests`; then the
  `fault-class-reviewer` on the diff; then the full mobile suite once.
- Strings: new keys through `defaultValue:`; re-read the catalog after
  the build before touching it; translations ride later.
- Backlog: the Tier 0 entry gets its stale `file:line` replaced by the
  symbol and a pointer here; it closes to the Done log only after the
  phone check.

## 6. Simulator and device checks

### 6.1 Simulator (assistant, `iPhone 17e` signet wallet)

Setup: the wallet simulator, notifications denied for Arké in the
simulator's Settings app (Settings → Arké → Notifications → Allow
Notifications off; `simctl privacy` has no notifications service, so it
is the Settings UI). Expectation for the show path: as of 2026-12-12
that wallet held the expired 48,954-sat coin `8f2f…:0`, due per bark,
held back only by the app's 24 h back-off, which has since aged out
(`RefreshRejectionBackoff.prune`); with no app-side tap since, the coin
should come back as actionable (D1's residue case), the compact row
should read "Refresh now", and the banner should name ₿ 48,954, "now".
If bark's daemon has it in flight at that moment the row reads
"Refreshing" and the banner stays hidden; then the check falls back to
the log lines and the preview.

1. Launch; `log show --info --debug` for `Refresh reminder not armed:
   notification permission denied — …` right after the "Scheduling
   refresh reminder for …" line.
2. Activity tab: the banner under the balance card, amount and time as
   in the log line; screenshot.
3. Tap "Open Settings": lands on Arké's notification settings. Allow
   notifications. Return to the app.
4. Log: "Foreground return — reconciling …", "Scheduling refresh
   reminder for …", "Successfully scheduled notification for …"; the
   banner is gone without any other interaction (D3).
5. Deny again in Settings, return: the banner is back (the same
   foreground path).
6. Screenshot rows in `~/workspace/arke/data/sessions/screenshots/2026-12-16/index.md`
   with notes.

Dismissal layer (2026-12-17), same wallet, permission denied, the
urgent notice up (this wallet's due coin):

7. "Not now": the panel goes, the orange bell-slash appears on the card
   beside the refresh tag; log `In-app expiry notice dismissed (due
   coins, snoozed a day)`. Tap the bell: the sheet with the same text,
   "Open Settings", Done; no "Not now" in the sheet. Done closes it.
8. Long-press the card into privacy mode: the bell stays, bottom-left
   beside the tag; the sheet's text is the amount-free one.
9. Settings › Notifications in Arké: the bell-slash line and "Open
   Settings" under the toggle. Flip the toggle on: the alert with "Open
   Settings" and OK; OK. (The calm notice's "Got it" cannot be produced on
   this wallet; the phone covers it, §6.2.)
10. Allow in iOS Settings, return: the bell goes (notice cleared), log
    shows the grant line. Deny again, return: the **panel** is back, not
    the bell (the grant reset the snooze).
11. Screenshot rows in `…/screenshots/2026-12-17/index.md` with notes.

Nothing seed-touching; the backup screen stays closed.

### 6.2 Phone (Christoph)

(a) Setup: the phone wallet as it is; iOS Settings → Arké →
Notifications → Allow Notifications off.
(b) Steps: open Arké, wait for the launch reconcile; then allow
notifications again in Settings and return to Arké; export the log.
(c) Pass: the export holds `Refresh reminder not armed: notification
permission denied — renewal after a scheduled refresh, N blocks out`;
the Activity tab shows the calm "Notifications are off" notice under the
balance card with "within about N days" matching the log line's blocks
(a healthy wallet has no due coin, D1); after the return,
`Scheduling refresh reminder for …` followed by `Successfully scheduled
notification`, and the notice is gone without a tap. If the wallet
happens to have a due coin, the urgent notice with the amount instead,
and it disappears on the return.
(d) If it fails: the export and a screenshot of the Activity tab.
(e) Dismissal (2026-12-17), while still denied: tap "Got it" on the calm
notice; the panel goes and the white bell-slash sits on the card beside
the refresh tag; kill and relaunch Arké: still the bell, no panel (the
acknowledgement persisted); the bell's sheet shows the calm text. Then
allow notifications, return, deny again, return: the **panel** is back
(the grant reset the acknowledgement). Settings › Notifications shows the
bell-slash line while denied and not once allowed.

**Result (2026-12-17, Christoph's phone, signet):** passed, including
(e); "Everything worked great". No log export was asked for after the
pass. One observation from it: after allowing notifications in iOS
Settings, Arké's own "Enable notifications" toggle stayed off. That is
a separate switch (`notificationsEnabledKey`, the app's opt-in that
gates relay push registration and the exit check-ins), filed as a Tier
3 item under Settings with a pointer to §9.

The banner's amount path is thus checked on the simulator (6.1) and the
phone check covers the log lines and the hide path; the plan names this
split, as the Tier 0 definition of done allows when the scenario cannot
be produced on demand (the same split the 0.9.1 bump used).

## 7. Calls and rulings (2026-12-16)

The assessment Christoph asked for before ruling ("So is this a great
solution?"), recorded because it changed the scope: variant A alone is a
correct, cheap fix for the entry as written but prevents no loss that
today's code allows, since the user it reaches is already in the app
with the "Refresh now" pill showing and bark's daemon about to act. The
loss case behind the Tier 0 label is the denied user who closes the app
for longer than a coin's lifetime; no in-app surface reaches them, and
B's calm line on every open is the only nudge that exists. The denied
population itself is created by how the app asks: the system prompt
fires cold from inside the reminder scheduler at the first launch with
funds, with nothing on screen explaining why, and iOS never asks again.
Hence §9. Christoph: "Yes, do it."

1. **Host.** Activity tab under the balance card. Taken at the
   recommended option (the landing screen, V14); not separately ruled.
2. **Scope.** **DECIDED: A + B.** Both notices, shared plumbing, the
   table in §2.2.
3. **Copy.** Built as in §2.7; Christoph's look on the phone is the
   ruling. "To stay spendable" is the notification body's phrase.
4. **Dismissal.** First taken as "none" at the recommended option;
   **re-ruled DECIDED 2026-12-17** after Christoph's look at the build
   ("a bit too invasive"; "I agree with your recommendations"): "Got it"
   for good on the calm notice, "Not now" for a day on the urgent one,
   the bell-slash glyph on the card, the Settings-page line, reset on a
   grant, device-local. §2.9.
5. **Modal line.** Not built. Taken at the recommended option.
6. **Siblings from the sweep.** The Tier 3 deep link in
   `NotificationsSettingView_iOS`'s denied alert was filed 2026-12-16 and
   **built 2026-12-17** with §2.9 (closed to the Done log). The exit
   check-ins under a denied permission stay filed (Tier 2 → Exits and
   refresh).
7. **Device split.** As §6: amount path on the simulator, calm notice
   and hide path on the phone, the urgent notice on the phone owed to
   the first time that wallet shows "Refresh now" with notifications
   denied.

## 8. Build and review record (2026-12-16)

Built green on the first `BuildProject`; the three scoped suites
(`ExpiryReminderNoticeTests` 6, `BalanceRefreshCardStateTests` 10,
`RefreshScheduleTests` 3) passed on `Arke Tests` via `xcodebuild`. The
catalog picked up the new keys with their values on that build.

Adversarial pass (`fault-class-reviewer`, handed the five paths; another
session's signet-faucet edits in the tree were excluded):

| # | Finding | Disposition |
|---|---|---|
| F1 | CONFIRMED, class 2: the notice printed the due amount under a balance card in privacy mode; the host and `BalanceCard` read `balancePrivacyKey`, the new view did not, and the sweep had covered permission readers only. | **Fixed:** the view reads the same key; `ExpiryReminderNoticePanel(hidesAmount:)` uses "Part of your payments balance …" copy when hidden (two more keys). Ledger row. |
| F2 | CONFIRMED, class 2, low: the `catch` is the offline exit (the due-set read needs the server) and keeps `blockedReminder`, so a notice saying "notifications are off" survived the user allowing them in Settings and returning offline. The plan had named only the two `return`s. | **Fixed:** the pass re-reads the permission first and clears the notice when granted, before any server read; §2.1 lists the `catch`. Ledger row. |
| F3 | PLAUSIBLE, class 3: no gate on overlapping `scheduleNextRefreshNotification` runs (last writer wins; a manual refresh's post-write pass racing a foreground pass could put the urgent notice back for up to the 20 s wallet-event pass), and a run already past its reads after `stop()` wrote state and re-armed a reminder for a closed wallet (pre-existing). | Overlap accepted (pre-existing for the armed reminder, self-corrects within 20 s). The post-stop write **fixed**: `guard isRunning` after the reads, the `persistRejectionBackoff` pattern. |
| F4 | PLAUSIBLE, class 4: `openURL` (SwiftUI) rather than `UIApplication.shared.open` for the `app-settings:` scheme. | Settled by §6.1 step 3 (see the simulator record below). |
| F5 | Class 5: the `blockedReminder` doc comment said "nil once a reminder is armed", false on the `center.add` throw path (pre-existing silent drop). | Comment corrected. |

Design note from the pass, accepted: the urgent notice has no grace,
unlike the reminder's 144 blocks, so a denied user can see it in the
window before the daemon's next maintain pulls a must coin forward. The
compact row shows "Refresh now" in the same window; the surfaces agree
(§2.4).

Reviewer's not-verified list carried: no build or test run by the
reviewer; D3 (re-render through the optional chain) and the hide path;
`openURL` landing on the notification page; whether toggling Allow
Notifications off in Settings yields `.denied` on iOS 26.2; F3's actual
interleaving; the desktop compile of the new view; the catalog values.

### Full suite (2026-12-16, `Arke Tests` simulator, after the review fixes)

`xcodebuild test`, scheme "Arke mobile", `Test-Arke mobile-2026.12.16_22-10-03-+0900.xcresult`:
872 tests, 867 passed, 5 skipped, 0 failed (the 2026-12-12 run had 854;
the difference is this change's 6 and the other session's faucet tests
in the same tree).

### Signet simulator (2026-12-16 22:11 to 22:17 local, `iPhone 17e`)

Setup as predicted in §6.1: the wallet's launch reconcile read `5
spendable VTXO(s), 3 pending round state(s), 1 due per bark, 0 of those
in flight or exiting, 1 actionable (48954 sats), 0 held back, tip
335441, threshold 36`: the expired `8f2f…:0` coin is out of the 24 h
back-off and actionable again. Permission was allowed at launch; the
reminder armed as "renewal after a scheduled refresh, 53 blocks from
now" (the renewal lead beats the due coin's 144-block grace, so the
notification is the renewal one while the notice names the coin, §2.1).
Interaction by a device-interaction subagent; screenshots `221225.png`
to `221635.png` with notes in `data/sessions/screenshots/2026-12-16/index.md`.

1. **Deny** in Settings › Apps › Arké › Notifications, return (22:13:32):
   log `Refresh reminder not armed: notification permission denied —
   48954 sats due, earliest expiry in -3176 blocks; the in-app notice
   takes over`. Activity tab: the panel under the balance card, bell-slash
   in orange, "No reminder: notifications are off" / "₿ 48,954 needs a
   refresh to stay spendable, now. Arké couldn't remind you because
   notifications are off. Refresh it now, or allow notifications so you
   hear about the next one." / "Open Settings". No scroll needed, nothing
   truncated or overlapping (`221335.png`).
2. **Tap the text**: Balance screen, status row "Refresh now" after a
   two-second "Loading…" (`221350.png`, `221403.png`); back, notice still
   there.
3. **Privacy mode** (long-press the card): body became "Part of your
   payments balance needs a refresh to stay spendable, now. …", no
   amount (`221428.png`); second long-press restored the amount text.
4. **Open Settings**: landed on Settings › Arké › Notifications with the
   "◀ Arké" back link (`221458.png`); allowed; return (22:15:24): log
   `Foreground return — …`, `Notification permission granted since the
   last pass — clearing the in-app notice`, `Scheduling refresh reminder
   …`, `Successfully scheduled notification …`; the panel gone with no
   tap in Arké (`221528.png`). D3 verified; F4 settled (`openURL` opens
   the notification page).
5. **Deny again**, return: the notice back with the identical text
   (`221605.png`). **Allow again**, return: gone (`221635.png`); the
   simulator left with notifications allowed.

Seen in the log, accepted: each foreground return produced two to three
`Scheduling refresh reminder` runs within seconds (the foreground
reconcile plus `refreshAfterVTXOChange` from the refresh it triggers),
F3's overlap in its harmless form; all runs agreed. Not exercised: a
cold launch with the permission already denied (the process stayed
alive throughout); the `.renewal` notice (this wallet always had the due
coin; the phone check covers it, §6.2); provisional or ephemeral status.

### Second pass, the dismissal layer (2026-12-17)

Built green on the first `BuildProject`; `ExpiryNoticeDismissalsTests`
(6), `ExpiryReminderNoticeTests` (6) and `WalletWipeCoverageTests` (7)
passed on `Arke Tests` via `xcodebuild`; the catalog had the eight new
keys with their values after the build.

Adversarial pass (`fault-class-reviewer`, handed the whole working-tree
diff with the first layer marked as already reviewed):

| # | Finding | Disposition |
|---|---|---|
| F1 | CONFIRMED, class 5: the code cited a §2.9 that did not exist yet, §2.3 and §7 still said "no dismissal", and the backlog filed the deep link as open while the diff built it. | **Fixed:** this section, §2.3, §2.9, §4, §5, §6, §7; the Tier 3 item closed to the Done log. (The docs were written after the code in this pass; the reviewer ran in between.) |
| F2 | CONFIRMED, class 5 / 3: the new persist guard copied `persistRejectionBackoff`'s comment "deletion runs `stop()` before `clearUserDefaults()`", which is backwards: `DeleteWalletSettingView` runs `cleanupService.deleteWalletData` (step 4 wipes the key) and only then `walletManager.deleteWallet(scope:)`, whose first step is `resetManagerState` → `stop()`. A wallet-event or push-wake pass during the cleanup's network steps could write a dismissal, or a back-off verdict, back after the wipe. | **Fixed:** `VTXORefreshService.mayPersist` = `isRunning && walletManager?.isDeletionInProgress != true`; the delete view raises that flag before the cleanup starts. Both persist paths use it; the comment states the real order. Ledger row. Pre-existing for the back-off key, inherited by the new one. |
| F3 | PLAUSIBLE, class 2: the panel (closure input, re-rendered on every host pass) and the glyph (no inputs, re-rendered only on observed changes) both read `Date()` in their bodies, and `prune` ran only on the blocked branch. After a snooze expired during an offline stretch, the foreground return re-rendered the panel but not the glyph: both visible until the next readable pass. | **Fixed:** `prune` runs at the top of every pass, before the reads can fail; its mutation of `noticeDismissals` is what both views observe. Ledger row. Not observed on a device; a reading argument. |
| F4 | PLAUSIBLE, class 3, low: the `isRunning` guard sits before two more awaits (`notificationSettings()`, the system prompt), so a `stop()` inside them still lets the pass write `blockedReminder` or re-arm for a closed wallet; `closeWallet` drops neither the object nor `blockedReminder`. | Accepted: the settings read is milliseconds, the prompt is modal so deletion cannot start under it, and nothing renders the Activity tab with the wallet closed. Residual of the first pass's F3. |
| F5 | Class 5: §2.3 said read-only mode "has no service"; the service object exists, only `start()` is primary-only. | §2.3 corrected. |

Also from the pass, accepted: a 0.5 s press on the 28 pt glyph is the
card's long-press and toggles privacy mode (the glyph rebuilds in the
other layout; not a fault). A promoted ex-secondary keeps its
`renewalAcknowledged` across `resetManagerStateForMigration`: by design,
the key is about this device's permission.

Reviewer's not-verified list carried: no build, test or simulator run by
the reviewer; F3's re-render asymmetry (a SwiftUI diffing argument);
the desktop compile of the sheet code; the glyph's tap versus the card's
gestures and VoiceOver reachability inside the card's
`.accessibilityElement(children: .contain)`; whether F2's window is
reachable in practice; `openURL` to `app-settings:` from a medium sheet;
the translated values.

Full suite after the fixes (`Arke Tests`, `xcodebuild`,
`Test-Arke mobile-2026.12.17_09-14-45-+0900.xcresult`): 878 tests, 873
passed, 5 skipped, 0 failed (872 the day before; the six new dismissal
tests).

Signet simulator (2026-12-17 09:26 to 09:32 local, `iPhone 17e`, driven
by a device-interaction subagent; screenshots `092642.png` to
`093201.png` with notes in `data/sessions/screenshots/2026-12-17/index.md`).
Same wallet state as the day before: the expired 48,954-sat coin
actionable, `Refresh reminder not armed: notification permission denied —
48954 sats due, earliest expiry in -3256 blocks`. §6.1 steps 7 to 11, all
as specified:

1. Deny, return: the urgent panel with "Not now" and "Open Settings".
2. **"Not now"**: panel gone, orange bell-slash on the card at the tag's
   place, amount and fiat line untouched; log `In-app expiry notice
   dismissed (due coins, snoozed a day)`.
3. **Bell**: medium sheet, same title and body, "Open Settings", Done,
   no "Not now"; Done closes it, the bell stays.
4. **Privacy mode** (long-press): the bell stays bottom-left; its sheet
   reads "Part of your payments balance …"; long-press back, bell stays.
5. **Settings › Notifications**: the bell-slash line and "Open Settings"
   under the toggle; toggling on produced the "Notification Error" alert
   with OK and "Open Settings" (SwiftUI puts the cancel role first); OK
   returned the toggle to off.
6. **Allow**, return: bell gone, Settings line gone; log `Notification
   permission granted since the last pass — clearing the in-app notice`,
   then the armed reminder.
7. **Deny again**, return: the **full panel** back, not the bell (the
   grant reset the snooze). **Allow** once more: clean; left allowed.

Seen on the way, filed (Tier 2 → Exits and refresh): the card's
"Refresh now" tag was invisible throughout (`hasVtxosToRefresh=false` in
the tag's log line) while the notice said "needs a refresh … now". The
card's state is wallet-wide: a round in flight (two pending round
states, spendable count 5 → 2 during the session) puts it in
`.refreshing`, whereas the notice names one coin that no refresh holds
("0 of those in flight"). The day before, with three future scheduled
refreshes and no round running, the tag and the notice agreed (`221335.png`).
Not a fault of the glyph: the tag keeps its frame at opacity 0, so the
bell sat where it would next to a visible tag. Not exercised: the calm
notice's "Got it" (this wallet always has the due coin; phone, §6.2 (e));
a snooze running out (24 h); a cold launch with a persisted dismissal
(phone, §6.2 (e)).

Third look (2026-12-17 10:34 to 10:37, after Christoph's phone
screenshot of the glyph's sheet): the sheet rebuilt in the house layout
(§2.9), view-only change, diagnostics clean, installed through the
device session. Deny, "Not now", bell: serif title on two lines, grey
body, filled gold "Open Settings", Done top-right, nothing clipped
(`103534.png`); privacy mode shows the amount-free body (`103632.png`);
allow, return: clean (`103737.png`). This time the card's "Refresh now"
tag was visible beside the bell (no round in flight), which confirms the
Tier 2 observation above is confined to a running round.

Fourth look (2026-12-17 10:52 to 10:55, after Christoph's second phone
screenshot and "Do it as you recommend"): the sheet as now described in
§2.9. Deny, "Not now", bell: orange 40 pt bell-slash, two-line serif
title, grey body, gold glass "Open Settings" with the bell symbol and
dark-gold text, glass "Refresh now" below it, Done; the sheet ends
about 54 pt under the last button (sheet frame 509 pt tall on the
844 pt screen), nothing clipped (`105259.png`). "Refresh now" closed the
sheet and landed on the Balance screen with the row at "Refresh now"
(`105319.png`). Privacy mode: the amount-free body, the sheet grew by
one line to fit (`105426.png`). Allow, return: clean (`105548.png`).
Diagnostics clean on the three edited files; view-only change, no test
touched. Both sheet buttons went text-only afterwards on Christoph's
request (the header is the bell).

### Third pass, the deferral (2026-12-17, §2.10)

Adversarial pass (`fault-class-reviewer`, handed the one hunk):

| # | Finding | Disposition |
|---|---|---|
| F1 | CONFIRMED, class 5: the hunk cited §2.10 before it existed and the backlog item was still open. | **Fixed:** this section, §2.10, the item closed to the Done log. (Docs again written after the code; the reviewer ran in between.) |
| F2 | CONFIRMED, class 2: the deferred calm notice used the armed reminder's lead, which on signet (lifetime − threshold ≤ grace) is clamped to one block: "Open Arké again within about 10m" in exactly the targeted state. | **Fixed:** the deferred notice carries the due coin's lead (the grace day). Ledger row. |
| F3 | PLAUSIBLE, class 2: the card's fallback to `hasActiveRefresh` when no round exists would defer the urgent notice for an orphaned pending refresh movement, with nothing to settle. | **Fixed:** only `hasRefreshInFlight` over the rounds defers; deviation from the card documented in §2.10. Ledger row. |
| F4 | PLAUSIBLE, class 2: the wallet-event pass does not republish the transaction merge `hasActiveRefresh` reads, so a completed round could leave the deferral in place. | Moot after F3's fix: the rounds are re-read from bark on every pass. |
| F5 | PLAUSIBLE, low, class 3: bounded staleness windows between the card's 30 s height updater and the service's 60 s cache; the card's `.scheduling` state at launch. | Accepted, listed in §2.10. |
| F6 | Inherited: no reentrancy gate on `scheduleNextRefreshNotification`; last writer wins across overlapping passes. | Pre-existing, noted in the first pass (F3 there). |

Reviewer's not-verified list carried: whether bark drops a completed
round's row promptly at the pinned tag; mainnet `vtxoExpiryDelta`
(whether F2 was signet-only); no device or simulator run of the
deferral, the log line is the fingerprint; two contradictory code
comments about when bark writes the refresh movement (`WalletManager+
Transactions.swift` versus `VTXORefreshService.selectCandidates`),
unresolved here and not needed by the fix.

Full suite after the deferral and the translations (`Arke Tests`,
`Test-Arke mobile-2026.12.17_11-43-45-+0900.xcresult`): 878 tests, 873
passed, 5 skipped, 0 failed.

Translations (2026-12-17): the sixteen new keys received de, ja and
zh-Hant through `Scripts/apply_translations.py` (state `needs_review`),
`translation_lint.py` reports no issue; terminology follows the
catalog's existing "Zahlungen-Guthaben", "erneuern", "erzwungene
Verschiebung", 支払い残高, 更新, 強制移動, 支付餘額, 強制轉移.

## 9. Filed alongside: ask for the permission at a moment that has context (Tier 1)

Not built here; filed 2026-12-16 as a Tier 1 → Exits entry ("Notification
permission: ask with context, and request provisional authorization for
the undecided"), DECIDED as an item to plan by the same "Yes, do it".

The shape, for the plan that item gets:

- Today four sites prompt: the reminder scheduler (cold, first launch
  with funds, V1), `LightningInvoiceSheet_iOS` (first payment request,
  with context), `ExitView_iOS.startExit` (at commitment, with context),
  `NotificationsSettingView_iOS` (the toggle, with context), plus
  `ContactDetailViewModel.registerForNotifications`. The reminder
  scheduler should stop prompting: it is the one site with no screen
  behind it, and the one most likely to collect the denial that this
  plan then has to live with.
- Request `.provisional` authorization at launch (DocumentationSearch,
  "Use provisional authorization to send trial notifications": granted
  without a prompt, delivered quietly to Notification Center, status
  `.provisional` until the user keeps or turns them off). The reminder
  path already treats `.provisional` as authorized (V1), so an undecided
  user would receive the "Time to Refresh" reminder quietly instead of
  not at all. A user who later "turns off" from the quiet notification
  becomes `.denied` and gets this plan's notices.
- An in-app pre-prompt (one screen, once) before the system dialog at
  the contextual sites, so the dialog is never the first thing the user
  reads about notifications.
- Option (c)'s escalating reminders are designed on top of this, not
  before it.

Claims to verify in that plan: whether `.provisional` suppresses the
later explicit prompt (the documentation says a later explicit request
still prompts; needs a device check), how the relay registration gate
(`notificationsEnabledKey`) should treat provisional, and whether the
mailbox push arrives under provisional authorization.

# Offline and Server-Down Experience

**Status:** OPEN (Tier 1 Connectivity). Section 1 is built (2026-10-12, Train
1), rebuilt and closed 2026-12-22; section 2 is the CONFIRMED signal defect, built
2026-12-21 and closed 2026-12-22 (§2.1, device check passed); section 3 is the feature itself. Short related entry
that stays in the backlog: "Open-time server connection fails on a cold start".

Moved verbatim from `Open_Follow_Ups.md` on 2026-11-10 (backlog hygiene pass, relocation only; the open entry is now a stub pointing here).

## 1. Launch icon: "no Ark connection" during the whole launch refresh (built 2026-10-12)

- [x] **The activity screen shows "no Ark connection" for the whole launch
  refresh although the server answered in 1 s** (Christoph's unattached
  log 2026-10-12, icon visible ~19–23 s): `connectionStatus.isConnected`
  is written only in Step 4 of `performRefresh`
  (`refreshProcessStates(isConnected: anyServerCallSucceeded)`), after the
  two onchain syncs above; the Activity view's 4 s grace period expires
  long before that, so the crossed-out antenna is the normal launch state
  on every device. Fix: mark connected right after Step 1 succeeds, leave
  Step 4 unchanged. Small, no device step beyond watching the icon on one
  launch. DECIDED 2026-10-12: pulled into Train 1 (visible on every launch
  for every user). Built 2026-10-12: `refreshServer()` now returns its
  outcome (the old `error != nil` check also misread a stale error from an
  earlier refresh as a Step 1 failure), Step 1 success calls
  `updateConnectionStatus(connected: true)`. Adversarial pass 2026-10-12:
  the early write is sound (single dedup'd `performRefresh`, in-memory
  observable store, all readers live); it refuted the rationale first
  written here for keeping the disconnected side at Step 4 — see the next
  item — and noted that a Step 1 slower than the 4 s grace still shows the
  icon until the server answers, which is the correct reading. No unit
  test: pinning "flag is true before Step 3 ends" needs a mid-refresh
  WalletManager harness that does not exist. Device check owed: one
  launch, icon must not appear.
  **Device check FAILED 2026-12-22** (Christoph, phone, Wi-Fi, two launches
  after a force close): the icon shows for a split second. Derived from the
  code, no launch timed: the 4 s grace in `ActivityView_iOS` starts when
  Activity appears, before the wallet database opens, so it covers the open
  as well as the handshake; when both take a little over 4 s the untouched
  default status reads as disconnected until Step 1 answers.
  `hasLoadedOnce` is not the trigger on a primary device: it flips at the
  end of the pass, after the verdict. DECIDED and BUILT 2026-12-22: the
  icon shows only once a handshake has succeeded or failed
  (`ConnectionStatus.hasConnectionVerdict`, now shared with
  `isArkServerReachable`), or after 15 s without an answer
  (`showsLaunchIndicator(waitExpired:)`). Adversarial pass the same day:
  - **F1 CONFIRMED, recorded.** On a launch with the server unreachable the
    icon shows at 15 s, before 2026-12-22 at 4 s: `openWalletIfNeeded` polls
    `waitForServerConnection` for up to 20 s before Step 1 can fail. Until
    Step 1 fails, the info sheet has no error row. Superseded the same day:
    the poll is gone and Step 1 gives up after about 8 s when dials fail
    fast (`Initialization/Launch_Performance.md` §4). In airplane mode the
    wallet does not open at all, so Step 1 never runs and the icon comes from
    the 15 s fallback (phone log 2026-12-22).
  - **F2 CONFIRMED, fixed.** The verdict outlived a deleted or demoted
    wallet; both manager resets now call `clearConnectionVerdict()`.
  - **F3 CONFIRMED, fixed.** Leaving Activity restarted the wait; it now
    keeps one deadline.
  - **F4 / F5 PLAUSIBLE, recorded.** A healthy launch slower than 15 s, or
    one backgrounded before the handshake, can still show the icon until the
    server answers. Time from Activity appearing to the handshake result has
    not been measured.
  - Also seen, pre-existing: `NoExitView` reads the raw `isConnected`, so it
    hides the cheaper-way advice before the first verdict.
  Device check passed 2026-12-22: two force-closed launches on Wi-Fi, no icon.

## 2. The app can never show "disconnected" once the wallet is open (CONFIRMED)

- [x] **The app can never show "disconnected" once the wallet is open**
  (CONFIRMED by the 2026-10-12 adversarial pass, pre-existing): Step 2's
  `sync()` returns `()` in bark 0.7.1 (`bark/src/lib.rs:1980`, every
  sub-sync is `if let Err … warn!`) and the FFI wrapper returns `Ok(())`
  unconditionally, so the Swift `sync()` can only throw
  `walletNotInitialized`, which `performRefresh` already guards. Hence
  `anyServerCallSucceeded` is true for every refresh that reaches Step 2,
  Step 4 always writes connected / excellent / `lastError = nil`, and with
  the server down the Activity icon hides, the Connection Info sheet says
  "Connected", its red error row is unreachable, `isArkServerReachable`
  stays true so Lightning routing stays enabled, and
  `hasEverSyncedSuccessfully` flips on the same flag. Fix shape: Step 2
  must not count as a server success (only Step 1's handshake does), and
  Step 4 then writes the disconnected verdict with Step 1's error — which
  makes a transient Step 1 failure visible until the next refresh, so
  decide the retry cadence with it. Belongs to the offline / server-down
  feature below; build it first, the rest of that feature assumes the
  signal works.

### 2.1 Build record (2026-12-21, DECIDED: handshake-only signal, the next refresh is the retry)

Ruling (Christoph, 2026-12-21): only Step 1's handshake counts as a server
success; no new timer — the next refresh the app already runs is the retry.

Claims the change rests on:

- **verified** `Wallet::reconnect_server` at `bark-0.9.3`
  (`bark/src/lib.rs:1698`) connects anew and runs `check_server`, whose
  first call is `srv.check_connection().await?`; an unreachable server
  propagates as an error. The FFI wrapper (`BarkWalletFFI+Server.reconnectServer`)
  rethrows as `configurationError`, so `refreshServer()` returns false and
  writes the message into `error`.
- **verified** (code, 2026-12-21) `updateConnectionStatus(connected:)` had
  two writers: Step 1 (connected only) and Step 4 via `refreshAll`. No
  other path writes `isConnected`; `markDisconnected` sets quality
  `.disconnected` and keeps `lastSuccessfulSync`.
- **verified** the service-error pass between Steps 3 and 4 resets `error`
  to nil when no service failed, so the handshake message had to be kept
  aside (`handshakeError`) or Step 4 would write disconnected with no reason.
- **derived** readers that change behaviour on a failed handshake:
  the Activity icon (`ActivityView_iOS.shouldShowConnectionStatus`, after
  its 4 s grace), `ConnectionInfoSheet` (status row "Disconnected", red
  error row), `NoExitView` (`isConnectedToServer`), `attentionSummary`, and
  `isArkServerReachable`, which now goes false after a failed handshake
  and rules Lightning destinations out in `PaymentDestinationSelector`
  until the next refresh. `hasEverSyncedSuccessfully` now flips on the
  handshake only, so a launch whose handshake fails leaves the empty-cache
  trust flag for the next successful one.
- **derived**, corrected by the review: retry occasions, none added:
  launch Step 1, pull-to-refresh on four screens, mailbox push, takeover
  reconcile, the exit view and the pending-rounds view. The foreground
  return is **not** one (F1 below): `ArkeMobile.swift`'s `.active` branch
  wakes the daemon, checks exits, registers for push and reconciles the
  refresh service, and calls no `refresh()`. A handshake that fails on a
  cold start (radio or DNS not ready, "Open-time server connection fails"
  entry) shows the icon until one of those runs; the 2026-12-21 phone log
  shows the app's own Step 1 succeeding 0.9 s after bark's open-time probe
  failed, so this is the rare path.

Change: `performRefresh` keeps `handshakeSucceeded` (Step 1 only) and
`handshakeError`; both verdicts are written at Step 1 and again at Step 4
(`refreshProcessStates(isConnected:connectionError:)`); Step 2a no longer
sets any flag; the pass's success log line requires the handshake. Sweep:
`updateConnectionStatus` writers — Step 1 (covered), `refreshAll` (covered);
`ProcessStateService.refreshAll` signature unchanged; no test target for a
mid-refresh harness exists (as §1 found), so the signal has no unit test.

Definition of done (Tier 1): build, adversarial pass over the diff, full
mobile suite, and one device check (passed 2026-12-22, below): airplane mode on, pull to
refresh, icon and Connection Info sheet must say disconnected with the
handshake message; airplane mode off, pull to refresh, both clear. Add to
the check (F2): with airplane mode off and before pulling, open Send with
a bolt11 and note whether the Lightning row reads "server not connected".

Device check 2026-12-22 (Christoph, phone): every step as expected,
including Lightning refused in Send until the pull (F2). Reported by hand;
no log or timing captured.

Adversarial pass (`fault-class-reviewer`, 2026-12-21, diff only; it
verified `reconnect_server` → `connect_to_server` → `inner_connect`
(eager transport connect, handshake RPC, `ark_info` RPC, all propagated)
at `bark-0.9.3` and the dedup key `refresh` joining in-flight passes, so
two passes never interleave):

- **F1 CONFIRMED (class 5/2), recorded.** "Foreground return" is not a
  retry occasion; nothing on that path calls `refresh()`. A stale
  disconnected verdict survives a background → active cycle until a pull
  or a push. Within the ruling (no new occasion); the Tier 1 "Nothing
  reconnects when the network comes back" item, next in the section,
  owns the foreground-return refresh and now also clears this.
- **F2 PLAUSIBLE (class 2), recorded.** `isArkServerReachable` now goes
  false after one failed handshake and `PaymentDestinationSelector`
  marks Lightning and Payments-funded onchain rows `.serverNotConnected`
  until the next refresh, while bark itself would reconnect lazily on
  the next RPC. The designed consequence of a working signal, but a
  transient cold-start failure now costs a pull-to-refresh before a
  Lightning send. Same owner as F1 (re-probe on foreground); the offline
  feature's "what each state disables" decides the final shape.
- **F3 PLAUSIBLE (class 2/4), fixed.** Disconnected was written only at
  Step 4, after Steps 2–3 had run their network calls to failure, so a
  stale "connected" stayed on screen for that window. Now written at
  Step 1 too.
- **F4 CONFIRMED minor (class 2), fixed.** The pass logged "All wallet
  data refreshed successfully" on a failed handshake; the line now
  requires it.
- Not verified by the pass: bark-ffi's Rust layer at the pinned tag (the
  local `upstream/bark-ffi` is stale), whether `wake_daemon` throws
  offline (it is a server round trip on every foreground return that is
  deliberately not wired to the status), offline and captive-portal
  timeouts, and the device check above.

### 2.2 Getting back online (DECIDED and BUILT 2026-12-22)

Ruling (Christoph, 2026-12-22): fix the pull, add a button to the sheet, and
reconnect automatically, as one change.

- **verified** (phone log; source, call order corrected the same day) opening
  requests the genesis block (`ChainSource::check_network`), first in
  `OnchainWallet.default` and again inside `Wallet::open`, so an offline
  launch has no wallet. The app opened once per launch, and every refresh
  after that skipped on the closed handle (contract rule 7b).
- **verified** `reconnect_server` swaps the connection and does not restart the
  daemon, so a refresh does not replace the foreground wake.

`WalletManager+Reconnect` holds it all. `refreshOrReopen()` is the user's
retry: the pulls on Activity and Balance and the "Try Again" button.
`reconnectIfNeeded(trigger:)` is the automatic one, for a network return
(`NWPathMonitor`, one second to settle) and a foreground return. It wakes the
daemon at once, waits for the passes in flight, then reopens a wallet that
failed to open or refreshes after a failed handshake. A failed open is now a
connection verdict, so the icon shows at once instead of after 15 s.

Review and re-check 2026-12-22. Fixed: a network return during an attempt was
dropped; the wake was skipped after a failed verdict; a reopen could run in
the background, beside a headless relay open, or behind the launch-check
screen; a retry could favour the wrong database after a slot restore
(`mayReopen(after:)`: only a database that outranks every slot copy is
retried without a relaunch). Leftovers are in the backlog. The three fixes
made after the re-check (`mayReopen`, the close check in
`performInitialization`, the headless wait) had no second reviewer.

Checked on the iPhone 17e simulator with a temporary switch that failed the
open: button, pull and foreground return each reopened the wallet once
allowed (`data/sessions/screenshots/2026-12-22/`). Phone checks passed the same
day as reported by Christoph, including the network watcher and a real
airplane-mode launch. Not executed: the background and headless guards.

### 2.3 A server that accepts and never answers (DECIDED and BUILT 2026-12-22)

Closing the wallet on such a server: `Wallet_Close_Silent_Server.md`.

From the §2.2 review, not a field report: no log or report of it is on record.
Ruling (Christoph, 2026-12-22): build the smaller version; the backup import
and the calls outside a refresh stay in the backlog.

Facts, **verified** by running the pinned macOS binary (bark 0.9.3) from a
command-line harness against a local proxy, unless marked:

- bark sets no connect or TLS timeout. An `https` server that accepts and stays
  silent held `reconnectServer()` past 105 s and, with no connection yet,
  `sync()` past 100 s, because it dials too. Limiting Step 1 alone would have
  moved the hang to Step 2a.
- Connected first, then silent: `sync()` ended after 77 s, a dial after 80 s.
- Cancelling the Swift task does nothing. A held attempt ended 20.6 s after its
  start and swapped the connection; the next sync used it and worked.
- A second attempt beside a held one connected in 1.8 s.
- Silent Esplora: 60 s per request, so the onchain sync, the onchain wallet and
  `Wallet.open` end by themselves. **Never put a limit on an open:** an
  abandoned one keeps the datadir lock and bark refuses the next (`already
  using datadir`, seen with a hanging dial).

Built (`WalletManager+ServerWait`): `waitForServer` stops waiting, not the
call. Handshake 10 s; Ark sync 5 s after a failed handshake, 30 s after a good
one (30 s and 10 minutes for a wallet that has never synced). A handshake that lands late
marks the app connected and starts no refresh (that could loop on a slow
network); a late sync publishes its data. Calls still running count in
`runningServerCalls`, and the delete screen waits for them (`isWalletBusy`):
they keep the database open. If such a call never ends, deletion needs a
restart, as before this change; the screen now says so.

Adversarial pass 2026-12-22 (`fault-class-reviewer`). Fixed: a late handshake
could be overwritten by the running pass; an abandoned sync lost its background
assertion; a cut-short first sync could show an import as empty; the delete
screen blamed a refresh; the launch check screen would have refused removal
after closing the wallet (it keeps the old gate). Not applicable: a stuck
`LightningClaimService`, which is commented out. Filed: the sibling calls. The
fixes had no second reviewer.

Executed on the iPhone 17e simulator through the proxy, handshake held: gave up
after 10.0 s, pass finished with local data and the antenna; a foreground return
reconnected without a restart, and the held calls then landed harmlessly; a
handshake landing during the pass cleared the antenna. Not executed: the TLS
form inside the app.

**Phone check 2026-12-22 (Christoph), first round: too slow.** Network Link
Conditioner at 100% loss, one pull: the crossed-out icon and the message came,
but only after a long wait. The log had no `refresh()` line for over a minute:
the Activity pull awaited `progressPendingRounds()` first (two pending rounds).
Behind the verdict, the rest of the pass kept the spinner up through Esplora's
60 s timeouts. Both missed before: a pull had been taken for a plain refresh,
and only the Ark server had been silenced in the simulator. With both silent,
even the "local" Step 2b took 46 s, so limiting step after step was dropped.

Rebuilt the same day: the round progress before a pull waits 3 s at most and is
skipped while disconnected. After a failed handshake the pass runs on as before,
but nobody waits for it (`refreshContinuesOffline`): the pull ends at the
verdict, and a new pull, "Try Again", a network return or a foreground return
dials at once beside it (`reconnectBesideOfflinePass`) and queues one refresh.
Simulator, both silent for 28 s, then back with the old connections still dead:
connected 2.1 s after the return to the app, data 13 s later.

Two more review passes. Fixed: deletion could start during such a dial (calls
now count from their start). Recorded: a handshake that lands late marks the
app connected but loads no data by itself; after an offline launch the live
update services start only when that pass ends, although a retry may already
show connected; with a good handshake and a silent Esplora a pull still waits
for the whole pass.

**Phone re-check passed 2026-12-22** (Christoph, 100% loss): normal launch, pull
during the outage, recovery after it, and the delete screen's Continue button
afterwards. Reported by hand, no log or timing captured. Not seen: the delete
screen's "Waiting for the server" text.

## 3. The feature: offline, server down, connecting

- [ ] **Offline / server-down experience** (one feature, merged from eight
  Reminders items: "stunningly designed no-connection state", server-down
  and no-internet messages with disabled functionality, server-offline tip to
  withdraw funds, disable send when offline, animate the connection icon
  while connecting, track and surface the disconnect reason, and a Settings
  disconnect button?). Corrected 2026-10-09: the last service error *is*
  shown, as a red row in the Connection Info sheet while disconnected
  (`ConnectionInfoSheet.swift:178-182`, fed via
  `refreshProcessStates(isConnected:)` → `markDisconnected(error:)`), but
  nowhere inline, not in read-only mode, and it is the generic last
  refresh-service error, not a classified reason (offline vs server down).
  Design the states (offline vs server down vs connecting), decide what each
  disables (boarding while the server is unreachable belongs on the list —
  Tier 0 "Failed boards"), classify the reason, build. **In scope since the
  2026-10-10 ruling on operator dependence:** the server-down state must
  leave unilateral exit reachable while Second's chain source is down too —
  pick a fallback Esplora per network (a third-party trust call), decide
  automatic fallback vs. a recipe, and whether an Esplora setting appears in
  Settings; exercise the exit path once against an unreachable server
  before shipping. Related dead code: connection quality is binary in
  practice (Tier 4).

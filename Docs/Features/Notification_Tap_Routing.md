# Notification Tap Routing

**Status:** 🔨 BUILT and REVIEWED 2026-11-23, uncommitted. Fault-class
pass F1–F7 fixed the same day (§7); simulator check passed before those
fixes (§8); full mobile suite 785/785. Owed for Tier 1 done: one real
received-payment tap and one cold-start exit tap on the phone.
Backlog: Tier 1 › Exits. Decided 2026-11-23 (Christoph: "Yes" to the
app-side fix on current relay payloads; relay `payment_hash` addition
handled separately by him; Notification Service Extension dropped).

## 1. Problem

Tapping any notification foregrounds Arké on whatever screen was last
open. `AppDelegate_iOS.userNotificationCenter(_:didReceive:)` posts two
broadcast events (`.mailboxUpdateReceived`, `.exitCheckInReceived`) and
nothing else; no destination ever reaches `WalletView_iOS`, the only owner
of `selectedTab` and `activityNavPath`. **Verified** by reading the
delegate and the view.

A second defect sits in the same handler. On a cold start from a tap the
delegate posts `.exitCheckInReceived` during launch, before the wallet
handle is open. The observer does exist by then (`ExitProgressionService`
is built in `WalletManager.init` → `initializeServices` →
`buildWalletScopedServices`, **verified** by the review, §7 F2; the
first draft of this plan claimed it did not and was wrong), so the event
is not dropped: `userCheckedIn()` runs against a closed handle, its
refresh is skipped with `⏭️ [Refresh] Skipped — wallet database not open
yet` and the progress pass fails. **Derived**, not executed. Either way
the tap did nothing useful on a cold start.

## 2. Notification inventory and destinations

| Notification | Source / payload key | Destination |
|---|---|---|
| "Received ₿N / View payment." | relay `type: mailbox_arkoor`, `vtxo_count` | detail of the newest received transaction when `vtxo_count == 1`, else Activity root |
| "Receiving ₿N / Open Arké to accept it." | relay `type: mailbox_incoming_lightning_payment` | detail of the newest fresh received transaction, preferring one with a payment hash; Activity root while the claim is still pending (DECIDED 2026-11-23 after a device tap landed on Activity although the claim had completed before the tap) |
| "Payment sent / failed" | relay `type: mailbox_lightning_send_finished`, `success` | detail of the newest sent or pending transaction with a payment hash, else Activity root |
| "Forced Move Check-In" | local `action: check_exit_progress` (category `EXIT_PROGRESS`) | `ExitView_iOS`, and the check-in event posted once the service exists |
| "Time to Refresh" | local category `VTXO_REFRESH` | `BalanceView_iOS` (hosts the refresh status card) |
| "New device linked" | local category `DEVICE_LINKED` | Settings › Linked Devices (`[.settings, .linkedDevices]` so Back lands on Settings) |

Relay payload fields **verified** in `~/workspace/arke/services/relay/src/apns-sender.js`
(`_buildMailboxNotification`). The payloads carry no txid, VTXO id or
payment hash; matching is therefore by recency after a refresh
(`TransactionService.transactions` is fetched `date` descending,
**verified**). Silent pushes (round completed, recovery ids, auth wake)
have no tap and are not routed.

## 3. Design

- `NotificationRoute` (Shared, pure): parsed from `userInfo` plus the
  request's `categoryIdentifier` in one failable initializer. Unknown
  payloads yield `nil` and the tap keeps today's behaviour.
- `NotificationTapTarget` (Shared, pure): what the view should show.
  `NotificationRoute.resolveTarget(transactions:)` picks the transaction
  for the two payment routes; everything else maps statically.
- `NotificationTapRouter` (Shared, `@MainActor @Observable`): one
  `pendingRoute` slot. The delegate writes it; `WalletView_iOS` consumes
  it. State, not a broadcast, so a cold-start tap survives until the
  wallet is initialized. Consumption is gated on `manager.isInitialized`
  (set in `performInitialization` once the handle is open, **verified**).
- The three payment routes call `await manager.refresh()` before resolving. The
  tap already triggers a refresh through `.mailboxUpdateReceived`;
  `TaskDeduplicationManager.execute` joins an in-flight task for the
  same key (**verified**), so the consumer's call returns when a refresh
  finishes. That refresh may predate the push (§7 F4), so when nothing
  fresh enough turns up the consumer refreshes once more.
- A matched payment must be dated within `paymentFreshnessWindow` (one
  hour) before the notification's delivery date
  (`UNNotification.date`); otherwise the Activity list is shown rather
  than an unrelated old payment. Found by the simulator check: a
  synthetic push opened a two-day-old receive.
- If the user navigates while the refresh runs (path length or tab
  changed since the tap), the tap is abandoned (§7 F5).
- The exit check-in post moves from the delegate into the consumer, so
  it fires once the handle is open. `ExitProgressionService` ignores it
  until `start()` has run, because on a cold start the consumer fires
  when `isInitialized` flips, which is before the service's launch pass;
  that pass does the same progress and reminder work (§7 F1). On a
  read-only device the exit route lands on Activity and posts nothing
  (§7 F3-A).
- The app clears the parked tap when `isInitialized` drops (deletion),
  so a tap for one wallet is never applied to the next (§7 F3-B).
- Leaving the Send tab clears the prefilled recipient, as the tab
  binding's setter does (§7 F6).
- `ActivityDestination` gains `.linkedDevices`; the Settings row keeps
  its `NavigationLink(destination:)`.

## 4. Known limits

- Recency matching can pick the wrong transaction if the tap-triggered
  refresh fails or a newer payment arrived in between; the fallback is the
  Activity list, never a wrong-looking error. Exact matching becomes a
  one-line change once the relay adds `payment_hash` (Christoph, separate)
  or VTXO ids.
- Desktop does not route (no delegate); the Shared types compile there
  unused.
- Read-only (secondary) devices: demotion cancels the VTXO reminder but
  not the exit check-in reminders (§7 F3-A, **verified** by the review:
  `cancelAllCheckInReminders` is called from deletion only), so a demoted
  device can still show one. Its tap lands on Activity. The leftover
  reminders themselves are filed in Tier 3 Exits.
- A tap parked while onboarding or the link screen is showing (wallet
  not initialized, nothing to clear) is applied to the wallet that then
  opens, if that happens within the hour. Residual, accepted.
- A warm tap on the exit check-in while a Live Activity is up triggers
  `userCheckedIn()` twice: once from the route, once from the
  scene-phase `.active` handler in `Arke_mobile`. Pre-existing, unchanged.

## 7. Review (fault-class pass, 2026-11-23)

Run on the uncommitted diff. Findings and what changed:

- **F1 (class 3, ordering CONFIRMED):** the consumer posted the check-in
  as soon as `isInitialized` flipped, before `exitProgressionService.start()`,
  so `userCheckedIn()` overlapped the launch pass. Fixed: the observer
  skips while `!isRunning` (log `👤 Check-in before start — launch pass
  covers it`).
- **F2 (class 5, CONFIRMED):** the plan's premise that the observer did
  not exist on a cold start was false; the service is built in
  `WalletManager.init`. Plan §1, the delegate comment and the ledger line
  corrected. The fix stands for the real reason (closed handle).
- **F3 (class 3, CONFIRMED by reading):** a parked route outlived its
  wallet (A: demoted device with leftover reminders → `ExitView_iOS`
  error on a closed handle; B: tap parked, wallet deleted, new wallet
  consumes it). Fixed: read-only guard, clear on `isInitialized` false.
- **F4 (class 2, PLAUSIBLE):** the joined refresh may predate the push.
  Mitigated: freshness window plus one retry.
- **F5 (class 3, PLAUSIBLE):** late navigation yanked a live flow.
  Fixed: abandon when the user navigated during the wait.
- **F6 (class 2, CONFIRMED minor):** direct `selectedTab` assignment
  skipped the prefill clearing. Fixed.
- **F7 (class 4, PLAUSIBLE):** two-element path append. Observed working
  in the simulator check (Devices → Back → Settings → Back → root).

Not verified by the review: bark under two overlapping progress passes
(now avoided), F3-A on a real demoted device, desktop compile of the
Shared file.

## 8. Simulator check (2026-11-23, iPhone 17e)

`xcrun simctl push` with synthetic payloads, banner tapped by the
device-interaction tool. Received payment → newest receive's detail;
exit check-in → `ExitView_iOS`; device linked → Devices with Back to
Settings; cold-start exit tap → `ExitView_iOS` after the wallet opened,
log order `Notification tap routed` → `Wallet opened successfully` →
`User checked in`. Screenshots indexed under
`~/workspace/arke/data/sessions/screenshots/2026-11-23/`. Run before the
review fixes; the fixes change the cold-start check-in (now skipped in
favour of the launch pass) and add the freshness window, so the
cold-start and received-payment cases are owed a re-run on the device.

## 9. Device checks

- 2026-11-23, incoming Lightning payment (251 sats), app in the
  foreground: first design landed on Activity although the claim had
  completed before the tap (log: claimed twice, then `→ activity`).
  After the §2 change the same scenario opened the receive's detail; the
  route line named movement 478 and its payment hash equalled the one in
  the claim line. The route print was trimmed to the txid afterwards: the
  full model dump had put the invoice and preimage into the exportable
  debug log.
- 2026-11-23, incoming Ark payment: tap opened the payment's detail
  (Christoph on the phone; no log export for this one).
- 2026-12-16, signet forced move: Christoph tapped a check-in
  notification, but the debug export came from a process started after a
  relaunch (`DebugLogExporter` is current-process scoped), so the
  `Notification tap routed` line is not on record. Still owed; export
  before relaunching next time. `Features/Exit_Cost_Estimate.md` §6.
- Owed: cold-start exit check-in tap.

## 5. Sweep

| Site | Status |
|---|---|
| `AppDelegate_iOS.didReceive` | covered (parses route, drops the direct exit post) |
| `AppDelegate_iOS.willPresent` (foreground banner) | exempt: no tap, refresh behaviour unchanged |
| `ExitProgressionNotifications` userInfo | covered (`action` key) |
| `VTXORefreshService` reminder | covered (category) |
| `DeviceLinkNotifications` | covered (category) |
| Relay alert pushes (3) | covered (`type` key) |
| Relay silent pushes (3) | exempt: never displayed |
| `ArkeWidgets` Live Activity tap | exempt: not a `UNNotificationResponse`; the project has no `widgetURL` or `onOpenURL` (**verified** by grep), so it opens the app with no destination today; out of scope |
| `ActivityDestination` switch in `WalletView_iOS` | covered (`.linkedDevices` case added) |

## 6. Verification

- Unit: `NotificationTapRoutingTests` — parser per payload kind, unknown →
  nil, resolver picks newest received / newest Lightning send, falls back
  to Activity, `vtxo_count > 1` → Activity.
- Simulator: `xcrun simctl push <udid> GBKS.Arke <file>.apns` with each
  relay payload, tap the banner, confirm the destination; cold-start
  variant by killing the app first. Log lines: `Notification tap routed:
  <route>` (delegate) and `Consuming notification route` (view).
- Device: one real received payment tapped from the lock screen.

## 10. Backlog entry relocated 2026-12-19 (verbatim)

Moved from `Open_Follow_Ups.md` Tier 1 › Exits because it ran past the fifteen-line cap; the open file keeps a stub with the owed check. Nothing below is rewritten.

- [ ] **Notification taps go nowhere, and a cold-start tap on the exit
  check-in is dropped** (DECIDED 2026-11-23, Christoph: "Yes"; built,
  reviewed and committed the same day): `AppDelegate_iOS.userNotificationCenter(_:didReceive:)`
  only broadcast events, and on a cold launch `.exitCheckInReceived` ran
  `userCheckedIn()` against a closed handle. Fix: `NotificationRoute` +
  `NotificationTapRouter` (state, not a broadcast), consumed by
  `WalletView_iOS` once `isInitialized`; six destinations,
  `ActivityDestination.linkedDevices` added; fault-class pass F1–F7 fixed
  (plan §7); simulator check passed before the review fixes (plan §8).
  Device 2026-11-23: incoming-Lightning tap opened the claimed receive
  (route line → `transaction(movement_478)`, hash matched the claim);
  incoming Ark payment tap opened its detail (Christoph, same day).
  Owed: one cold-start exit check-in tap on the phone (deferred 2026-11-23;
  tapped 2026-12-16 but the export came from a later process, so still
  owed; export before relaunching; the reminder itself was confirmed to
  fire on the phone 2026-12-18). Log evidence:
  `Notification tap routed:` (delegate), `Check-in before start` (cold start). Relay `payment_hash` for exact matching is
  Christoph's, separate. `Features/Notification_Tap_Routing.md`.

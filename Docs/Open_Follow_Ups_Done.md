# Open Follow-Ups — Done Log

Closed items moved out of `Open_Follow_Ups.md` on 2026-10-07 when that file
was restructured into priority tiers. Everything here is verbatim from the
index as it stood that day, grouped under the original section headers, with
the section intros kept for context. Nothing in this file is open work; the
value is the write-ups (root causes, decisions, verification evidence) that
later debugging keeps reaching for. New closures (DECIDED 2026-10-19): check
the item off in `Open_Follow_Ups.md` with the date and move it here in the
same commit, under a matching header or a dated "Moved from the open list"
section; the open file never holds ticked lines.

## Moved from the open list 2026-12-23

- [x] **Delete everywhere at 100% loss, and delete then create at once**
  (2026-12-23): the one-phone checks of `Features/Wallet_Close_Silent_Server.md`
  §7. **Closed 2026-12-23**: both passed, reported by Christoph, no log.
- [x] **Savings funds invisible after a hand-over or iCloud restore** (DECIDED,
  BUILT and REVIEWED 2026-12-23): the backup has no onchain database, so a new
  primary showed 0 sats onchain. Every refresh now reveals the addresses the
  wallet has handed out, and the whole history is scanned once per primary
  tenure. **Closed 2026-12-23**: two-phone checks passed, 353,262 sats and 54
  transactions on both. `Features/Onchain_Scan_After_Handover.md`.
- [x] **Closing the wallet can hang on a silent server** (DECIDED, BUILT and
  REVIEWED 2026-12-23): deletion took 65 to 191 s in the simulator, now 3 to
  4 s; a force-quit during it no longer breaks the next import; the hand-over's
  backup waits for calls in flight. **Closed 2026-12-23**: both required
  two-phone checks passed. `Features/Wallet_Close_Silent_Server.md`.
- [x] **Opening Balance ran an onchain sync of its own** (DECIDED and built
  2026-12-23): it now does nothing while a refresh runs, otherwise runs a normal
  one. **Closed 2026-12-23**: phone export of a launch with Balance open shows a
  single onchain sync. `Features/Onchain_Refresh_Time.md` §5.

## Moved from the open list 2026-12-22

- [x] **One onchain sync per refresh** (DECIDED and built 2026-12-22,
  reviewed): the pass ran two onchain syncs per pull and three per launch, now
  one. Also fixes a new onchain row staying off Activity after a second pull
  within 30 s. **Closed 2026-12-22**: phone check passed, one round each at
  launch and on a pull in the export. `Features/Onchain_Refresh_Time.md` §3, §4.
- [x] **The Activity spinner waits for the onchain sync** (DECIDED and built
  2026-12-22, reviewed): a pull now ends once payments and the
  Ark balance are in. Tier 1 because every pull took 5–10 s.
  **Closed 2026-12-22**: Christoph ran the four phone checks (pull, second pull,
  network cut during the wave, pull after a launch without internet); reported
  by hand, no log or timing captured. `Features/Onchain_Refresh_Time.md` §2, §4.
- [x] **A connection attempt that hangs blocks every refresh that joins it**
  (first item of "Reconnect leftovers", BUILT and REVIEWED 2026-12-22): only a
  restart helped, since bark sets no connect timeout. A refresh now stops
  waiting after 10 s for the handshake and 5 or 30 s for the Ark sync, late
  results are still used, a retry dials beside a pass that runs on without a
  server, and deletion waits for calls left running
  (`WalletManager+ServerWait`, `WalletManager+Reconnect`). Reproduced against the pinned bark binary and
  in the simulator app. The first phone check was too slow (a round call before
  the refresh, Esplora timeouts behind it); rebuilt, re-check passed the same day. Record:
  `Features/Offline_Experience.md` §2.3.
- [x] **A failed first open could make later launches skip a newer backup**
  (DECIDED Tier 0 2026-12-22; BUILT and REVIEWED the same day; device check
  owed). `Wallet.open` creates or migrates `db.sqlite` before it reaches the
  Ark server, so a failed open dated an empty or frozen file into this
  device's tenure and rule 29 preferred it over the iCloud slot; reproduced
  against the real bark open in `FailedOpenTracesTests`. Reach: chain source
  up and Ark server unreachable, on a reinstall or re-promotion; airplane mode
  fails earlier and leaves no trace. A failed phrase import left the same
  file and every retry failed. Owed, two phones on signet: a guided handover
  and back, a phrase import after a reinstall, a backup-file import with a
  wrong file then the right one. Record: `Features/Backup_Restore.md` §2.16.
  **Closed 2026-12-22**: Christoph ran the three checks on two phones on signet
  (handover and back, phrase import after a reinstall, wrong then right backup
  file) and reported them all fine. No log captured; the failing open itself
  has run only in the tests, not on a phone.
- [x] **Getting back online** (BUILT and REVIEWED
  2026-12-22 for two items: a launch without internet left the wallet closed
  until a restart, Christoph's phone log 2026-12-22, and nothing reconnected
  when the network came back, 2026-12-17). A pull, the new "Try Again" button
  in `ConnectionInfoSheet`, the network returning and a foreground return now
  reopen, refresh or wake (`WalletManager+Reconnect`). Simulator with a forced
  failed open: button, pull and foreground return pass; the network watcher
  has not run on anything. Owed on the phone: launch in airplane mode, then
  Wi-Fi on without touching the app; the same with a pull; and airplane mode
  on and off while open. Record: `Features/Offline_Experience.md` §2.2.
  **Closed 2026-12-22**: Christoph ran the four phone checks (airplane-mode
  launch shows the icon; Wi-Fi back reconnects without a touch; "Try Again"
  offline and online; airplane mode on and off while open) and reported them
  all good. No log captured.
- [x] **The activity screen shows "no Ark connection" for the whole launch
  refresh although the server answered in 1 s** (2026-10-12; DECIDED
  2026-10-12 Train 1; built the same day: Step 1 success now calls
  `updateConnectionStatus(connected: true)`, `refreshServer()` returns its
  outcome; adversarial pass found the early write sound, no unit test
  possible without a mid-refresh harness). Device check FAILED 2026-12-22
  (Christoph, phone, Wi-Fi, two force-closed launches): the icon still
  flashed for a split second. Rebuilt and REVIEWED 2026-12-22: the icon waits
  for a handshake result, or 15 s. The 20 s server poll at wallet open is
  gone too (BUILT and REVIEWED 2026-12-22, connection about 0.8 s faster on the simulator, data no faster,
  `Initialization/Launch_Performance.md` §4). Device check owed: two
  force-closed Wi-Fi launches without the icon. Build and review record: `Features/Offline_Experience.md`.
  **Closed 2026-12-22**: Christoph's two force-closed Wi-Fi launches on the new
  build showed no icon; wallet ready 7.2 and 7.0 s, against 8.9 and 8.9 s on
  the build before.
- [x] **The app can never show "disconnected" once the wallet is open**
  (CONFIRMED by the 2026-10-12 adversarial pass, pre-existing; DECIDED
  2026-12-21: handshake-only signal, the next refresh is the retry; BUILT
  and REVIEWED 2026-12-21): `performRefresh` counts only Step 1's
  `reconnectServer` handshake, writes both verdicts at Step 1 and Step 4
  with the handshake's error, and Step 2a's never-failing `sync()` counts
  for nothing. Adversarial pass: F3/F4 fixed, F1/F2 recorded (a foreground
  return runs no refresh; a failed handshake rules Lightning rows out until
  the next one) — both land on the reconnect item above. Device check
  owed: airplane mode on, pull, icon and Connection Info sheet say
  disconnected with the message; off, pull, both clear; and Send with a
  bolt11 in between. Build record: `Features/Offline_Experience.md` §2.1.
  **Closed 2026-12-22**: airplane-mode check done by Christoph on the phone,
  all four steps reported as expected: offline pull shows the icon and the
  sheet's error; online again but before a pull, Send refuses Lightning
  (F2, stays with the open "Nothing reconnects when the network comes back"
  item); the next pull clears it. No log or timing was captured.

## Moved from the open list 2026-12-21

Fourth unattended batch (Christoph, 2026-12-21: "Build batch 3 … Connection rule approved"). Fourteen closes: the four rulings DECIDED 2026-12-21 (refresh copy sites, Send zero keystroke, lost BIP-353 race, send-metadata tidy-ups) and ten Tier 3 items; the Tier 1 connection signal was built and reviewed but stayed open for its airplane-mode device check, closed 2026-12-22 (`Features/Offline_Experience.md` §2.1). Full mobile suite green (946 tests, 5 skipped); five simulator looks on iPhone 17e passed, screenshots in `data/sessions/screenshots/2026-12-21/`. Nothing seed-touching.
- [x] **Two copy sites still describe the pre-scheduling refresh model**
  (UX review 2026-11-30 of `Features/Scheduled_Refresh.md`): the
  delete-wallet forfeit warning for other devices (`DeleteWalletSettingView`,
  "needs a refresh within about N … open the wallet on another device") —
  with server-side scheduled refreshes the coins may refresh without any
  device, so the warning's premise needs a ruling before the words change;
  and the exit cost card's dust row (`ExitCostEstimateCard`, "Refresh while
  it is available") — there is no refresh button in the normal case now.
  Also for the release note: testers will see pending "Refreshing" rows
  gone from Activity (they are in X-Ray's Refresh History).
  DECIDED 2026-12-21 (Christoph): drop the "open the wallet on another device" advice, keep a neutral line that the remaining devices keep the wallet; the dust row says the coin is below the exit threshold and is handled by the scheduled refresh. Buildable unattended.
  **Closed 2026-12-21** (ruling applied): the two other-devices forfeit variants in `DeleteWalletSettingView.forfeitWarningText` now end "Deleting here removes only this device; your other devices keep the wallet"; the dust row help in `ExitCostEstimateCard` and the sibling sentence in `NoExitView` read "Below the exit threshold. The scheduled refresh handles amounts this small." Keys kept (code is the English source; the de/ja/zh-Hant values of the two Shared keys are now outdated and go through the translation scripts). The release-note line about pending "Refreshing" rows is in the Builds row for 29.
- [x] **Bitcoin-field zero keystroke writes "0" and drops Max** —
  `SendViewModel.writeAmount` stores a parsed 0 as `"0"` where the fiat path
  stores nil, and every write clears `isSendingMax`; a leading "0" typed after
  Max flips validation mid-entry. PLAUSIBLE, partly by design, code-review
  2026-10-21: decide whether zero clears the amount like the fiat path.
  DECIDED 2026-12-21 (Christoph): a typed zero leaves the amount empty like the fiat field; Max clears only when the resulting amount is non-zero and differs from the max. Buildable unattended.
  **Closed 2026-12-21** (ruling applied): `SendViewModel.writeAmount` stores a zero as an empty amount (`positive(_:)`), `syncBitcoinTextIfNeeded` compares positives so the back-fill does not wipe a typed "0." mid-entry, and the Max flag clears only when a non-zero amount different from the offered max is written (`maxSurvives(writing:offeredMax:)`, with `sendMaxAmount` remembered by `calculateMaxSendable` and by the form's fallback write). `SendMaxKeystrokeTests`.
- [x] **A lost BIP-353 race is silent** (found 2026-12-02, plan
  `Features/Send_Input_Resolution.md` §1): in `tryParallelResolution` the
  Lightning lookup winning discards the BIP-353 failure, so a
  `resolversDisagree` or `dnssecValidationFailed` on a name that also hosts
  LNURL-pay pays over TLS-only with no word to the user. Seen on the
  simulator with `hello@getalby.com` (DNSSEC message, Lightning won).
  Decide whether a BIP-353 validation failure should block or warn.
  DECIDED 2026-12-21 (Christoph): warn, do not block; the warning names the stronger check that failed. Buildable unattended.
  **Closed 2026-12-21** (ruling applied, warn not block): `tryParallelResolution` sets `SendViewModel.resolutionWarning` when Lightning wins and the BIP-353 half failed on a trust check (`dnssecValidationFailed`, `resolversDisagree`, `resolverFailure`, `multipleBitcoinRecords`; a name with no record warns nothing); when Lightning wins before BIP-353 has reported, `finishBIP353CheckInBackground` lets the DNS check finish and posts the warning late if the same name is still the request on screen. `QuickPaymentView` shows it under the destination card; `clearAll` clears it. Not seen on a device: the simulator has no `hello@getalby.com` run in this batch.
- [x] **Send-metadata tidy-ups**: `SendNoteEditorSheet.maxCharacters = 500`
  declared but never enforced while `PersistentTransaction.notes` says 1000 —
  pick one and enforce it; dead `SendMetadataSection.iconView(systemName:isFilled:)`,
  `SendModalContentView.stateMessage` only referenced from a commented block
  and its `.error` video branch still says "Phase 3b will add…";
  `PendingPaymentMetadata.matchedTxid` comment says "for debugging" but it is
  load-bearing (priority-0 matching) — fix the comment.
  DECIDED 2026-12-21 (Christoph): the note limit is 500, enforced in the editor with a counter. Buildable unattended.
  **Closed 2026-12-21** (ruling applied): `SendNoteEditorSheet.maxCharacters` is public static 500 and enforced in the editor and in `TransactionNotesSection` (both trim on change, both show a "N characters left" counter inside the last 50, inflect plural); the `PersistentTransaction.notes` comment names it. Dead `iconView(systemName:isFilled:)`, the commented message block and `stateMessage` removed; the video-branch comment rewritten; `matchedTxid` documented as load-bearing.
- [x] **Rejection back-off not persisted while the service is stopped** —
  `persistRejectionBackoff` returns on `guard isRunning`, but
  `refreshManually` can record a verdict after demotion's `stop()` with the
  object still alive, so the next launch re-submits the rejected ids.
  PLAUSIBLE, code-review 2026-10-21; gate on "wallet being deleted", not on
  running.
  **Closed 2026-12-21**: `VTXORefreshService.mayPersist` gates on `isDeletionInProgress` only (both deletion paths raise it before the cleanup clears the key; nothing else clears it), so a verdict `refreshManually` records after demotion's `stop()` is kept. The reminder path's own `isRunning` guard (review 2026-12-16, F3) is unchanged; it is about notifications, not the key. `RefreshRejectionTests` green.
- [x] **QR brightness: `boost()` during a restore ramp saves the mid-ramp
  level** — `ScreenBrightnessBooster.boost` reads `screen.brightness` while a
  `restore()` ramp is still stepping (scene phase inactive → active within the
  ramp), so the final restore lands near full. CONFIRMED by reading,
  code-review 2026-10-21; remember the ramp target as the user level.
  **Closed 2026-12-21**: `ScreenBrightnessBooster` keeps `pendingRestoreLevel` while a restore ramp steps; a boost arriving inside it saves that level, not the mid-ramp reading; cleared when the ramp lands or a boost consumes it. Not device-checked (the ramp is timing-only).
- [x] **Lightning request page: every control reads as "Lightning invoice
  form" to VoiceOver** (simulator hierarchy, 2026-10-19): the container
  `.accessibilityLabel` on `lightningModeView` in `ReceiveView_iOS.swift`
  replaces the children's labels — amount, "Add note" and the keypad all
  announce the same string. Drop the container label, or make the container
  an element with its children still exposed.
  **Closed 2026-12-21**: the container `.accessibilityLabel` on `lightningModeView` is gone. Simulator hierarchy 2026-12-21 (iPhone 17e): amount "Amount: ₿ 0", "Add note", keypad digits and Backspace each announce their own label; nothing reads "Lightning invoice form". Observed meanwhile, not in scope: the confirm key's label is "Selected".
- [x] **Four sheets title themselves in the navigation bar (sans-serif)** while
  the app's modals put a serif title in the content (speed sheet, boarding
  and offboarding modals, settings pages): `TagSelectorSheet` ("Choose
  Tags"), `ContactImportSheet`, the assign-contact sheet in
  `SendMetadataSection`, `DeviceAssignmentSheets_iOS`. Found 2026-10-28
  while fixing the "Pay from" sheet; same two-line change each.
  **Closed 2026-12-21 by ruling, no code change** (context over consistency, Christoph after the simulator look at `data/sessions/screenshots/2026-12-21/140027.png` and `135819.png`): the serif in-content title was built and reverted the same day; on these utility selection sheets it left too much space, and a small centred bar title is right for them. DECIDED for "Choose Tags" and "Import Contact"; the assign-contact sheet (`ContactSelectorSheet`, same shape) reverted with them, and follows the same ruling (DECIDED 2026-12-22, Christoph, after checking it in the app). `DeviceAssignmentSheets_iOS` no longer exists (removed with device-linking step 4; `MakePrimaryFlowView_iOS` / `MakeSecondaryView_iOS` use the circular-icon header). The sheet language memory now carries the exception.
- [x] **Boarding form ignores the server's `maxVtxoAmount`** (split
  2026-12-09 from the Tier 0 stranded-boards entry): `BoardingModalFormView`
  does not read `ArkInfo.maxVtxoAmount` (only `ReceiveViewModel` does), so
  an oversized board is left to the server to reject (it has since
  `8fab49706`). Since bark 0.8.0 a rejection no longer strands coins, so this
  is form polish: refuse client-side with the limit shown.
  `Features/Board_And_Offboard.md`.
  **Closed 2026-12-21** together with the board-limits entry below: `BoardAmountLimits(arkInfo:)` takes the tighter of `maxBoardAmount` and `maxVtxoAmount` as the cap, `BoardingModalFormView` shows "₿ N minimum." and, only when the Savings balance can reach it or a typed amount is over it, "₿ M maximum." in orange (Christoph, 2026-12-21: a cap the user cannot reach is noise), and disables Start on `.aboveMaximum`. The two fee lines became one: "Fee: —" until the estimate lands, then "Fee: ~X + network fee.", or "Fee: network fee only." when the Ark-side fee is zero (Christoph, 2026-12-21; the onchain fee itself is not quotable before the board: bark picks the rate when it builds the funding transaction and the FFI `boardAmount` takes none) (`FeeEstimateView(plusNetworkFee:)`). DECIDED 2026-12-22 (Christoph): no app-side guess of that onchain fee; this also closes the "Boarding: calculate and display the network fee" clause of the open list. First simulator look 2026-12-21 showed both limit lines (`135540.png`); the refinement was re-checked the same day. `BoardAmountLimitsTests`.
- [x] **Board pre-check against the server's board limits** (filed
  2026-12-17 with the v0.30.0 review, DECIDED to file not adopt): bark
  0.9.2's `ArkInfo` adds `maxBoardAmountSats` (nil = no limit, zero =
  boards disabled) beside the existing `minBoardAmountSats`; neither
  reaches `BoardingModalFormView`, and only the minimum is on
  `ArkInfoModel`. Map both and refuse client-side with the limit shown,
  together with the `maxVtxoAmount` item above.
  `Bark_Bindings_Unadopted_API.md` "New in v0.30.0".
  **Closed 2026-12-21**: `ArkInfoModel.maxBoardAmount` (optional, key `max_board_amount`, older exports and caches decode with nil, tested) mapped from `ArkInfo.maxBoardAmountSats` (verified in the pinned bindings, 00c5aa7: optional, "zero means boards are disabled"); zero reads as `boardsDisabled`, the form says "The server isn't accepting moves to Payments right now." and keeps Start disabled; X-Ray's Ark Info section gets a "Max Board Amount" row. `Bark_Bindings_Unadopted_API.md` updated.
- [x] **Launch-check screen blames "a different iCloud account" when the
  account's wallet was replaced** (Christoph, 2026-11-16 device run): after
  a wallet was created on A, B's record named the old wallet and
  `DeviceLinkStore.launchCheckCase` returned `.differentAccount` on the
  hash mismatch alone; `LaunchCheckView` titles that "This device is signed
  in to a different iCloud account" though no account changed. Give the
  replaced-wallet state its own copy (the identity token already tells the
  two apart), and make the route log in
  `SecurityService.performWalletStateDetection` print the record hash, the
  KVS hash and the identity verdict; today both routes log the same
  `walletMismatch(differentAccount)` line, which is why the 2026-11-16 run
  could not be read from the log.
  **Closed 2026-12-21**: `LaunchCheckCase.walletReplaced` (record X, hash Y, link-time identity token still matching) with its own icon, title "Your iCloud account now holds a different wallet", message and remove warning (the account no longer has this wallet, so only the phrase restores it); a differing hash with no identity match stays `.differentAccount`. `SecurityService.performWalletStateDetection` now logs a second notice line on every mismatch route with the record hash prefix, the KVS hash prefix, the seed verdict and the identity verdict. `LaunchCheckCaseTests.replacedWallet`; `Device_Linking.md` §4.5 table row added. Not re-run on two devices.
- [x] **Promotion copy says "no backup has reached iCloud" for an
  undownloaded placeholder** (range review 2026-11-16, H7, PLAUSIBLE low):
  branch B/C derives the backup date from a local `fileExists`, false for
  a placeholder that `promote()` then downloads fine. Wrong sentence, right
  outcome. `Features/Device_Linking.md` §17.2.
  **Closed 2026-12-21**: `MakePrimaryFlowView_iOS.load()` falls back to `BackupSlotMonitor().currentSnapshot()?.contentChangeDate` when no local file exists, so an undownloaded placeholder reads as the backup it is, dated by iCloud; "no backup has reached iCloud" is left for a slot with no item at all. Not device-checked.
- [x] **Send error card sits under the tab bar** (simulator 2026-12-02,
  `~/workspace/arke/data/sessions/screenshots/2026-12-02/165352.png`): the
  card's last line and its Copy Error button are covered by the tab bar.
  Since 2026-12-03 resolution failures show under the address field
  instead, so the box carries only NFC and contact-setup messages, but the
  placement is unchanged. `SendView_iOS.inputFormView` error placement.
  **Closed 2026-12-21**: `SendView_iOS.slidingContentView` ignores the top safe area only (as `ReceiveView_iOS` does); the camera keeps its own full-bleed `ignoresSafeArea`, the form's scroll view gets the bottom inset back. Simulator 2026-12-21: the last card ends 170 pt above the tab bar (`135503.png`); the error box itself was not provoked.
- [x] **Options view / `VTXODeveloperActionsView` don't refresh when another
  VTXO is selected** — key the view on the VTXO id.
  **Closed 2026-12-21**: `.id(currentVtxo.id)` on the only presenter, `ArkeDesktop/Views/Data/VTXODetailView`. Desktop is parked, so this compiled nowhere in this batch (unverified by build); the mobile X-Ray has no presenter of this view.

- [x] **Do pending round states restored from a backup file ever clear?**
  (phone export 2026-12-19): the import's first open logged bark's "Round
  failed: server reports round participation not found", then
  `RoundProgressionService` found the same 5 pending round states on every
  60 s check and "progressed" all 5 each time for the rest of the session,
  with 0 pending round input VTXOs. `Features/Refresh_Deduplication.md` F9
  says lingering states have no self-healing. Look: X-Ray's pending rounds
  list on that wallet a day later; if still 5, file the cleanup under Tier 1.
  **Closed 2026-12-21**: they clear. Christoph's X-Ray look on the imported wallet on 2026-12-21 showed no pending rounds, so the five states orphaned by "round participation not found" were gone within two days (bark fails them on a later sync). The same day's mainnet export shows four states, each with a future `scheduledHeight` (X-Ray: "Scheduled for block N", one per coin): those are the server-held scheduled refreshes, not leftovers; `RoundProgressionService` logs "Progressed 4 round(s)" for them while bark reports 0 due. No cleanup needed.

## Moved from the open list 2026-12-20
Third unattended batch (Christoph, 2026-12-20: "If none of the calls affect the next batch, start it"). Twelve closes: six Tier 1 (relay renewal, look-alike names, upsert duplicates, row-keyed lookups, store set-aside, Devices note), one Tier 2, two Tier 3, three Tier 4. Nothing seed-touching; no device or simulator look; the Tier 1 items had the fresh-context adversarial pass on the working-tree diff before the full suite. Left in the shortlist for another day: the backup-copy overlap (needs a device run), the writers outside spans (gated on the soak), the listener start order (needs the replay semantics read at the bindings tag), the notification-permission plan, the dedup cancel (per-key review) and the reinstall CoreData flood (no log evidence).
- [x] **Explicit daemon start is redundant and logs a bark error** (B6
  re-verified at bark 0.8.0, 2026-10-25): `Wallet::open` starts the daemon
  when `WalletOpenArgs.runDaemon` is set, and the Swift default is `true`, so
  `initializePrimaryMode`'s `runDaemon()` logs "already running" at error
  level on every launch while the wrapper claims success. Fix: drop or guard
  the launch call, or open with `runDaemon: false`; check create/import and
  post-`stopDaemonWait` paths. Detail: `Initialization/Launch_Performance.md`.
  **Closed 2026-12-20**: verified at bark-0.9.3 `lib.rs` (`Wallet::open` runs `start_daemon()` when `args.run_daemon`; a second start only warns "already running") and in the bindings (`WalletOpenArgs.runDaemon` defaults to true; all four app `WalletOpenArgs` sites leave it). The launch `runDaemon()` call in `initializePrimaryMode` is removed and a log line notes the daemon came up with the open. `stopDaemonWait` runs only from shutdown and from the import rollback that deletes the database, so no path needs a restart; `wakeDaemonAfterForeground` is unchanged. Confirmed on the 2026-12-21 phone export (mainnet, Debug build): one `Starting daemon for wallet` line from bark, the new "daemon running (started by Wallet.open)" line, and no "already running" error.
- [x] **"Device has been demoted" logged for a routine secondary**: right
  after "🔒 Read-only: this device is registered as a secondary (iCloud KV
  mirror)" the caller logs "⚠️ [WalletManager] Device has been demoted -
  switching to read-only mode" for a device that was never primary
  (`Docs/debug_logs.txt:131-132`, 2026-10-19). The 2026-09-24 fix corrected
  the layer-2 line but not this follow-up line; same shape. Reword to the
  actual verdict.
  **Closed 2026-12-20**: the quoted line no longer exists. `performInitialization` logs "Wallet access blocked (<reason>) - switching to read-only mode" with the verdict's reason, and the layer-2 line says "registered as a secondary". The only remaining "demoted" lines are `MainView`'s, which fire on a KVS change of this device's own primary flag. No code change.
- [x] **Check-in reminders armed on `isActive`, not `isInFlight`**:
  `NotificationsSettingView_iOS` schedules the sequence when any exit
  `isActive` (cancelled ones included), and `userCheckedIn` re-arms without
  an in-flight check; its foreground gate `hasActiveExits()` only tests
  whether a Live Activity exists. Contract rules 9 and 13 require
  `isInFlight`. Cleared by the next launch or backgrounding pass. `Development/Contract_Audit_2026_11.md` A.6.
  **Closed 2026-12-20**: `NotificationsSettingView_iOS` arms on `isInFlight`; `userCheckedIn` ends with `rescheduleCheckInRemindersIfNeeded()` (re-arms only while exits are in flight, cancels otherwise); the foreground gate `hasActiveExits()` is true when a Live Activity is up or the manager's exit cache holds an in-flight exit, so devices with Live Activities off get the check-in too. Contract rule 13's "Not covered" moved to Enforced. Build and scoped suites; no device look (the foreground path needs an exit in flight).
- [x] **Relay renewal timer wipes the stored registration before the mint**
  — `RelayRegistrationService.scheduleAuthRefresh` sets `registration =
  .empty`, then calls `onNeedsRefresh`; an offline mint failure leaves
  `renewalDate` nil until a later foreground mint succeeds, so the BGTask is
  submitted undated and X-Ray shows no expiry. CONFIRMED by reading, not
  reproduced, code-review 2026-10-21; keep the old record until replaced.
  **Closed 2026-12-20**: a `renewalForced` flag replaces `registration = .empty` in the timer and in `forceRefresh()`; `registerDevice` consults it through `shouldSkipRegistration` (pure, two tests in `RelayRegistrationFreshnessTests`) and `needsRenewal` answers true while it is set, so a wake push before the midpoint still mints; the flag clears when a mint succeeds. The stored record, `renewalDate` and the BGTask date stand until replaced; the `.unauthorized` clear stays. Adversarial pass 2026-12-20: sound, no finding. Not reproduced on a device (an offline mint at the timer).
- [x] **Look-alike contact names** (filed 2026-12-09) — the import's name
  skip and `ContactValidation.nameExists` compare trimmed, lowercased names
  only, so Cyrillic letters, punctuation or zero-width characters make a
  second "Alice"; `PaymentInfoReceivedSheet.createContact` names contacts
  from a remote label. Misdirection needs the user to pick the wrong one,
  so Tier 1, DECIDED 2026-12-09 (Christoph). Likely fix: fold compatibility
  forms and strip invisible characters before comparing. Same plan section.
  **Closed 2026-12-20**: `NameComparisonKey.make` (invisible characters dropped, NFKC, case/diacritic/width fold, a Cyrillic/Greek homoglyph table, edge punctuation trimmed, whitespace collapsed) is the comparison in `ContactValidation.nameExists`, `TagValidation.nameExists`, every name site of `MetadataImportPolicy` (`normalizeName`; addresses keep `normalize`) and the tag merge in `apply`; `PaymentInfoReceivedSheet.createContact` names the contact through `uniqueDisplayName` (cleaned label, "(2)" suffix on a collision). `NameComparisonKeyTests` (8 tests). Device-checked 2026-12-21 (Christoph: the editor refuses the look-alike as expected). The import preview still shows new contacts as a count (residuals entry). Adversarial pass 2026-12-20: F1 CONFIRMED (`TagEditor` kept a private exact check beside its unused `TagValidation`; now reads the validation) and F2 CONFIRMED (edge-trimming symbols folded every emoji-only name to the empty key; symbols stay, punctuation-only names keep themselves) fixed before the suite; ledger lines.
- [x] **The transaction upsert deletes duplicate `PersistentTransaction`
  rows itself** (`TransactionService+Upsert.swift`,
  `buildExistingTransactionDictionary`): a repeated txid is deleted and
  saved on both upsert paths; the row is CloudKit-mirrored and cascades to
  tag and contact assignments, against contract rule 23. Sources (a)
  notification/full-list interleave (PLAUSIBLE), (b) two-device merge. Fix
  shape, settling test: `Features/Transaction_Upsert_Duplicates.md`.
  **Closed 2026-12-20**: cause (a) closed by serializing both upsert paths on `TransactionService.upsertTaskKey` (`executeFresh` drains the in-flight pass before running); cause (b) handled by `mergeDuplicate(_:into:)`: the earliest row by date survives, the other row's tag and contact assignments the survivor lacks are re-pointed and its notes fill an empty survivor before the delete. Still a mirrored-row delete inside the upsert (the Tier 4 rule 23 sweep entry says so); only the primary runs the upsert, so no two devices fold the same pair. `TransactionDuplicateRowTests`; plan doc §2 has the fix and the not-verified list. Adversarial pass 2026-12-20: (a) key independence and FIFO chaining confirmed, (b) iteration safe; F5 PLAUSIBLE (an assignment whose tag reads nil mid-import was left to the cascade) → such assignments move too.
- [x] **Tag and contact lookups answer by txid, not by row** —
  `liveTagAssignments` / `liveContactAssignments` fetch
  `transaction?.txid == txid`, so two rows sharing a txid (item above, cause
  (b)) see each other's assignments and `hasTag` / `hasContact` skip
  inserting their own; the dedupe then drops the only copy. PLAUSIBLE,
  code-review 2026-10-21; key the fetch on `persistentModelID`.
  **Closed 2026-12-20**: `liveTagAssignments` / `liveContactAssignments` fetch on `transaction?.persistentModelID == self.persistentModelID`; pinned by the row-keyed test in `TransactionDuplicateRowTests`.
- [x] **`SwiftDataHelper` deletes the store on any load error**
  (`SwiftDataHelper.createModelContainer`): any `SwiftDataError` or Cocoa
  codes 134110/134100/134060 delete every `*.store`, `-shm`, `-wal` in
  Application Support (`deleteExistingStore`) and rebuild. Nuance
  2026-10-09: the store is built with `cloudKitDatabase:` when enabled, so
  tags, contacts and assignments come back from CloudKit;
  what cannot come back is whatever was written but not yet exported, and
  anything in a local-only container. Still a wipe on a transient error.
  Narrow the condition to confirmed migration failures, or back up the store
  files before deleting them.
  **Closed 2026-12-20**: `setAsideExistingStore` moves the `*.store`, `-shm` and `-wal` files into `Application Support/SwiftDataStore-SetAside/` (one generation kept; a file that cannot be moved is deleted so the rebuild still gets a clean directory) before the container is rebuilt; the trigger condition is unchanged. Nothing reads the set-aside copy; it exists for a manual recovery. Adversarial pass 2026-12-20: F3 CONFIRMED (the copy survived wallet deletion) → `removeSetAsideStore` runs in the cleanup service's Step 4 and the folder is in `SharedStateWipeCoverage`; F6 PLAUSIBLE (a failed folder prep left the broken store in place for the rebuild) → the per-file loop now falls back to deleting. Not exercised: no fixture induces the load error.
- [x] **Linked Devices is silently empty while this device's own ID is
  unreadable** (review 2026-12-04, class 2): the registry list filters with
  `getOrCreateDeviceId()` inside a `try`, and the mirror-only rows are hidden
  under `OtherDeviceReport.ownIdentityUnknown` (DECIDED 2026-12-05), so the
  screen shows no devices and no reason, while the delete screen at least
  says the devices "couldn't be checked". Fix: a one-line note on the Devices
  screen under the same flag; desktop likewise.
  `Features/Wallet_Deletion_Ghost_Hardening.md` §11.
  **Closed 2026-12-20**: both Devices screens show "This device's own identity couldn't be read, so your other devices can't be listed right now." (`settings_devices_check_failed`) under `ownIdentityUnknown`. Not seen on a device: nothing induces the fault (§11's ruling).
- [x] **Deletion clears the fiat currency preference, keeps the rates
  cache** (DECIDED 2026-10-10): add `UserDefaults.fiatCurrencyKey` to the
  preference wipe in `WalletDataCleanupService` and both keys to
  `SharedStateWipeCoverage` with their scope (preference wiped, cache kept);
  the coverage test pins it.
  **Closed 2026-12-20**: `fiatCurrencyKey` removed in `clearUserDefaults`; `SharedStateWipeCoverage` lists `fiatCurrency` (wiped) and `Rates/rates-cache.json` (kept, stated in the comment as for `selfWroteIsPrimary`); the inventory test covers it.
- [x] **Two noise sources in log exports** (2026-11-13 deletion + import
  export): the post-wipe link pass logs `Address not found in database` once
  per movement (319 lines; the address history is wiped with the wallet, so
  no link is possible, log once per pass or at debug), and CloudKit's own
  export activity logs `BGSystemTaskSchedulerErrorDomain Code=3` a few times
  per session (system-side, noted so it is not re-investigated).
  **Closed 2026-12-20**: `AddressService.markAddressAsUsed` returns false instead of printing a line per movement; `TransactionService.unlinkedReceiveCount` counts those per upsert pass and logs one info line. The CloudKit `BGSystemTaskSchedulerErrorDomain Code=3` lines are system-side; this note is the record.
- [x] **Onchain receives do not play the received-payment sound** (filed
  2026-11-07): `ReceivePaymentFeedbackModifier` listens to bark's movement
  stream, which carries Ark and Lightning receives only. A payment to the
  onchain address shown on the Receive tab surfaces when a refresh pulls it
  from the BDK wallet, so there is no event to chime on. Needs a
  new-incoming-onchain signal from `OnchainTransactionService`.
  **Closed 2026-12-20**: `OnchainTransactionService` keeps the previous list's txids and, after the session's first load, reports incoming txids first seen (`newIncomingTxids`, `incomingArrivalVersion`); `ReceivePaymentFeedbackModifier` chimes for them while active through `PaymentFeedback.paymentReceived(onchainTxid:)`, once per txid, so the confirmation refresh is silent. `OnchainArrivalTests`. Adversarial pass 2026-12-20 F4 CONFIRMED: the modifier replayed every retained txid and nothing excluded self-transfers → `latestArrivals` holds the latest refresh's arrivals only and `isSelfTransfer` rows are skipped; whether bark flags an exit claim as a self-transfer is not verified, so a claim landing on the Receive tab may still chime. Not verified with a real deposit; the next signet onchain receive on the Receive tab is the check.

## Moved from the open list 2026-12-19 (afternoon batch)
Second unattended batch of the day (Christoph: "continue as you recommend"); one commit per item, left unstaged for review. Eleven Tier 3/4 closes, one of them a test-only item; nothing seed-touching; no device or simulator look.
- [x] **A skipped refresh still ends the loading skeleton** —
  `WalletManager.performRefresh` sets `hasLoadedOnce` in a `defer` placed
  above the "database not open yet" and read-only skips, so a mailbox push
  during launch flips Activity to its empty state before the first real
  sync. CONFIRMED by reading, code-review 2026-10-21; set it after a
  completed pass.
  **Closed 2026-12-19**: `performRefreshSteps` sets `hasLoadedOnce` after the read-only re-read and, for the full pass, in a `defer` placed after the two skips (no wallet, database not open). A mailbox push during launch no longer ends the skeleton. Self-reviewed by tracing the three exit paths; build and full suite green, no simulator look.
- [x] **Empty wallet never shows the over-budget signal** —
  `SendAmountInput.exceedsBalance` is false whenever `maxSpendableAmount ==
  0` and overrides the component's own check, so 5,000 sats typed into a
  zero-balance wallet stays grey. CONFIRMED by reading, code-review
  2026-10-21; distinguish "balance unknown" from "balance zero".
  **Closed 2026-12-19**: `SendAmountInput.exceedsBalance(sats:maxSpendable:balanceKnown:)` flags against any known balance, zero included; `SendViewModel.isSpendableBalanceKnown` tells a read figure from the stand-in zero (nil total or nil source balance). The raw-sats desktop flows keep the old rule. `SendOverBudgetTests` pins the three decisions.
- [x] **`OnchainTransactionEntity` persistence is dead code**: the model
  (`Shared/Models/OnchainTransactionEntity.swift`) is not in the schema
  (`SwiftDataHelper.appSchemaModels` lists `PersistentTransaction` only), so
  `OnchainTransactionService.persistTransactions` / `loadPersistedTransactions`
  / `clearPersistedTransactions` throw into a `print` on every refresh and
  launch. Found 2026-10-14 while fixing the onchain reset (the reset no longer
  calls the clear). Delete the three methods and the model, or register the
  model if the cache across launches is wanted.
  **Closed 2026-12-19**: the model file, the three persistence methods, `setModelContext` and its two callers in `WalletManager` deleted; the entity timestamp test suite went with it. The list stays in-memory with its 30 s cache; `resetTransactions` doc updated.
- [x] **Address history unlocalized strings**: `AddressHistoryView` section
  titles, gap-limit alert, `effectiveTypeDisplayName`,
  `AddressError.errorDescription`.
  **Closed 2026-12-19**: the two section titles and hints, the gap-limit and duplicate messages, the generic failure and "Unknown error" in `AddressHistoryView`, and both `AddressError` descriptions use `defaultValue:` keys. `AddressGenerationStrategy.displayName` only feeds a debug print and stays. Catalog extracted by the build; translations owed through the scripts.
- [x] **bark's "VTXO … is uneconomical to exit, should be refreshed" is
  logged at error level per dust coin per selection** (device log
  2026-11-20): 1001 of the export's 1011 error entries on a wallet with 37
  dust coins, which buries real errors in the X-Ray export summary. Same
  shape 2026-12-19 on Christoph's mainnet phone: 513 of 568 error entries
  were bark's `warn!` "must be refreshed: expiry … at tip …" for 13 expired
  coins (derived: the balance's needs-refresh figure was 31 sats, so dust),
  re-logged on every balance read. Options: downgrade lines from
  `bark::vtxo::selection` matching either text in the logger bridge, or ask
  Second to log them at debug. Tooling only.
  **Closed 2026-12-19**: the Rust side maps bark's `warn!` to error and cannot be filtered per target from Swift, so `DebugLogExporter.exportLevel` files `bark::vtxo::selection` lines containing "must be refreshed" or "should be refreshed" under DEBUG in the export and its header count; other errors from that target and the same words from app categories keep their level. `DebugLogExporterTests`. The lines still reach Console; only the export changed.
- [x] **bark's `fs_perms` warning fires once per wallet create or import**
  (phone export 2026-12-19; premise corrected the same day): `SqliteClient::open`
  at bark-0.9.3 (`persist/sqlite/mod.rs`) warns when the file is looser than
  0600 and says new wallets are hardened at creation, but the BDK database
  under `bdk/db.sqlite` arrived at 644 on the import's first open. Our
  `secureWalletFilePermissions` runs after that open, so later opens are
  quiet. Harmless in the iOS sandbox; nothing app-side runs before bark
  creates the file. Upstream note filed in `Bark_Bindings_Feedback.md` 2.7.
  **Closed 2026-12-19** as not fixable app-side: bark creates the BDK database and warns in the same open; filed upstream as `Bark_Bindings_Feedback.md` 2.14. Premise correction (restore copy, not creation) in the ledger.
- [x] **Demotion keeps the exit check-in reminders**: `makeSecondary` (the
  `isReadOnlyMode = true` path in `WalletManager+Wallet`) cancels the VTXO
  refresh reminder only; `ExitProgressionNotifications.cancelAllCheckInReminders`
  runs from deletion alone, so a demoted phone still shows "Forced Move
  Check-In" for an exit it can no longer drive. Since 2026-11-23 the tap
  lands on Activity instead of an error (`Features/Notification_Tap_Routing.md`
  §7 F3-A); the reminders themselves should be cancelled at demotion.
  Found by the fault-class pass 2026-11-23.
  **Closed 2026-12-19**: `resetManagerStateForMigration` cancels the check-in reminders beside the refresh reminder, on iOS. No simulator look; the cancel call is the one deletion already uses.
- [x] **`RefreshModalView` lacks the `isInitialized` reload hook** (contract
  rule 7b): it owns a `BalanceRefreshStatusViewModel` and loads once in
  `.task`, so opened before the wallet handle is set it stays empty. Low
  exposure, user-opened modal. `Development/Contract_Audit_2026_11.md` A.9.
  **Closed 2026-12-19**: `.onChange(of: manager.isInitialized)` reloads the view model once the handle is set, mirroring the two refresh-status containers. Device look 2026-12-21: the path is unreachable from the UI. The only presenter is the compact status indicator on the balance screen, whose loading-state data carries no `onRefresh`, and it stays in that state until the wallet opens; so the modal can only be opened after `isInitialized`. The hook is defensive and stays.
- [x] **Fee-rate cache survives a network-config switch** (filed
  2026-10-19 from the mainnet-ceiling adversarial pass, F4):
  `feeRateService` is created once in `WalletManager` and never reset, and
  `currentRates(maxAge:)` serves the cache for up to 300 s, so after a
  switch the other network's rates (bounded by *its* cap) can be served
  for up to five minutes — a signet exit override could briefly see up to
  10,000 sat/vB, mainnet can only be tightened (≤ 50). Not a crash. Fix:
  clear `feeRates` / `lastUpdated` in the config-update path (or key the
  cache by Esplora URL). The within-fetch half (URL read before the
  request, cap after) was fixed the same day. Not executed: whether any
  fee fetch can run before the pre-open network reconcile (no caller found).
  **Closed 2026-12-19**: `FeeRateService` remembers the Esplora base URL each fetch came from and `currentRates` treats a different current URL as a miss (`cacheIsFresh`, pinned by three cases in `FeeRateServiceTests`). The within-fetch half was already fixed 2026-10-19. Still not executed: whether a fee fetch can run before the pre-open reconcile.
- [x] **VoiceOver hears nothing about the running launch load** (filed
  2026-10-13 from the load-wave item): the activity screen's balance
  element has a label and value but no "updating" state while
  `isRefreshingWithData` is true. One string appended to
  `balanceAccessibilityValue` in `ActivityView_iOS.swift`; read the flag
  directly, the 1 s arming guard is a flash guard and does not apply to a
  value read on focus.
  **Closed 2026-12-19**: `balanceAccessibilityValue` appends ", updating" (`accessibility_balance_updating`) while `isRefreshingWithData` is true. Not heard on a device yet.
- [x] **Input field type detection – test thoroughly**.
  **Closed 2026-12-19**: `PaymentInputDetectionTests` is the decision table: seventeen input kinds with their network claim, trimming and case, the unreadable-invoice fallback, ten rejected strings, BIP-21 composition (order of alternatives, addressless URI, amount and description taken from the Lightning alternative, scheme case, bad primary), `lightning:` wrapping, and the network filter including a mixed URI. All passed on the first run; nothing in the parsers changed.

## Moved from the open list 2026-12-19
Hygiene batch run unattended on 2026-12-19 (Christoph picked the batch; one commit per item, left unstaged for review). Fifteen Tier 3/4 closes; nothing seed-touching.
- [x] **Inflect markup renders raw wherever it passes through
  `String(localized:)`** (Christoph, 2026-12-19, X-Ray Refresh History
  "^[2 input](inflect: true)"): Foundation leaves `^[…](inflect: true)`
  verbatim in `String(localized:)` and inflects it only in
  `AttributedString(localized:)` and SwiftUI `Text(LocalizedStringKey)`
  (probe 2026-12-19, macOS Foundation). Three sites wrap the markup in
  `String(localized:)`: `RefreshHistorySectionView_iOS` (`data_refresh_row_inputs`),
  `MetadataBackupSectionView` (`metadata_import_rejected_addresses`) and
  the desktop `TransactionLinkedOnchainView_macOS` (`activity_confirmation_count`);
  their catalog values carry the markup too. `TagsView_iOS` has the same
  shape but its key already holds a plural variation, which wins. Fix:
  `Text(AttributedString(localized:defaultValue:))` or a plural variation
  per key, like the VTXO bar fix of the same day. PROPOSAL: amend the
  CLAUDE.md strings rule so hand-built plurals never pass through
  `String(localized:)`.
  **Closed 2026-12-19** (Christoph: go with the recommendations): all four sites, `TagsView_iOS` included for uniformity, now build `Text(AttributedString(localized:defaultValue:))`; the `Label` in `MetadataBackupSectionView` takes a title closure. Catalog values untouched: en keeps the markup, which `AttributedString` inflects at runtime, and de already carried plural variations for two of the keys. CLAUDE.md strings rule amended (DECIDED 2026-12-19). Mobile build green; the probe that proved the cause ran on macOS Foundation. Phone check passed 2026-12-19 (Christoph: X-Ray Refresh History rows read "2 inputs").
- [x] **Mark every network-name log interpolation `privacy: .public`**
  (DECIDED 2026-10-10): ~30 sites, found with `rg` for `networkConfig.name`
  / `network.name` / `networkName` inside `logger.` calls; mechanical, no
  other interpolation on those lines changes. Verify on a device export that
  "Network config loaded" reads the name instead of `<private>`.
  **Closed 2026-12-19**: 23 interpolations across eight files (`NetworkConfigPersistence`, `BarkWalletFFI` with its Transactions and Configuration extensions, `WalletManager`, `WalletManager+Wallet`, both `CreateWalletView`s) pass `privacy: .public`; a grep for an unannotated network-name interpolation inside a `logger.` call returns nothing. Mobile build green. Owed: the device-export look (`Network config loaded` reading the name), listed in the Next up block.
- [x] **Delete the dead fee-schedule arithmetic in ArkéUI** (DECIDED
  2026-10-19 for Train 2's opening hygiene pass, not Train 1 — the package
  compiles into every target and nothing here ships a behaviour).
  `ArkeUI/Sources/ArkéUI/Models/FeeSchedule.swift`: `calculateFee` on all
  five structures, the three `getPpm` copies on offboard / lightning-send
  (the refresh one stays, `isFreeRefresh` calls it), `isFreeBoard`,
  `isFreeLightningReceive`, `feeDescription(for:)`. Grep 2026-10-19: no
  caller outside the file, no test in ArkeMobileTests or ArkeUI/Tests;
  every live fee display already uses bark's `estimate*` FFI calls. Two of
  the formulas are wrong against `lib/src/fees.rs` at `bark-0.7.1`: offboard
  omits the destination script length and uses the chain fee rate where
  bark uses the server's `offboard_feerate` (so it cannot be computed
  client-side at all); board floors the ppm where bark rounds up. Keep the
  data structs (`FeeScheduleView`, `ArkInfoModel`), `isFreeRefresh` and
  `freeRefreshBlocks` (`VTXORefreshService`, `VTXOGraph`). No behaviour
  change; `BuildProject` on Mobile is the whole check.
  **Closed 2026-12-19**: `calculateFee` on all five structures, the offboard and Lightning-send `getPpm`, `isFreeBoard`, `isFreeLightningReceive`, `feeDescription(for:)` and the `FeeOperation` enum deleted after a fresh grep (the only other `calculateFee` is BDK's, in `BDKFeeEstimator`). Structs, `RefreshFeeStructure.getPpm`, `isFreeRefresh` and `freeRefreshBlocks` kept. Mobile build green.
- [x] **`TransactionListModel` has no callers** (`Shared/Views/Activity/
  TransactionListModel.swift`, 2026-10-14 grep: no `TransactionListModel(`
  anywhere in Shared, ArkeMobile or ArkeDesktop). It is the old
  unified-service-backed list model; the iOS list is a SwiftData `@Query`
  and the desktop list has its own path. Delete it, or if the desktop list
  turns out to want it, say so in the file header.
  **Closed 2026-12-19**: file deleted after a fresh grep (no `TransactionListModel(` anywhere; the remaining doc mentions are history). Mobile build green.
- [x] **`arke-qr-background` in `Shared/Media.xcassets` is referenced
  nowhere** — delete the imageset. (The emptied `TransactionModel+OnchainAdapter`
  file was deleted in 34b938a; that half closed 2026-10-09.)
  **Closed 2026-12-19**: imageset deleted after a grep of Swift sources, asset JSON and both catalogs found no reference; `Theme_System.md` updated.
- [x] **Address history dead surface**: `AddressGenerationStrategy.discovered`,
  `AddressError.invalidAddressType`/`.addressNotFound`,
  `PersistentAddress.hasBeenUsed`/`totalReceivedFormatted`,
  `AddressService.getUnusedAddressCount`, `validateGapLimit`.
  **Closed 2026-12-19**: `AddressGenerationStrategy.discovered` (never written; a stored unknown raw value already falls back to `.auto`), `AddressError.invalidAddressType` / `.addressNotFound` with their `AddressHistoryView` handlers, `PersistentAddress.hasBeenUsed` / `totalReceivedFormatted`, `AddressService.getUnusedAddressCount` / `validateGapLimit` deleted; the private `getUnusedAddressCountSync` stays for the gap check. `ContactServiceError.addressNotFound` is a different type and stays. Mobile build green.
- [x] **Stale comments repeat "unlink needs a row / iOS menu hidden"**:
  doc comments on `unregisterCurrentDevice`, `otherDeviceReport`,
  `OtherDeviceReport.mirrorOnly`, `shouldOfferOverride`,
  `deviceUnregistrationRecord`, the `rowRetained` case, and the desktop
  `LinkedDevicesView` mirror-only comment. `Development/Contract_Audit_2026_11.md` A.13.
  **Closed 2026-12-19**: eight comments rewritten against `unlinkDevice` as it is (mirror entries first, a row-less id counts as success; the delete screen offers the unlink per blocker since 2026-11-16; the iOS Devices list unlinks mirror-only rows): the `unregisterCurrentDevice` and `otherDeviceReport` docs, the mirror-only loop comment, `OtherDeviceReport.unlinkable` / `mirrorOnly`, `shouldOfferOverride`, `deviceUnregistrationRecord`, `DeviceUnregistrationRecord.rowRetained`, and the desktop `LinkedDevicesView` comment (desktop still offers no unlink on mirror-only rows; the comment now says that is the parity batch, not a missing row). A.13 in the audit doc marked fixed.
- [x] **X-Ray VTXO bar reads its inflect markup aloud** — `VTXOGraph`
  `accessibilityText` builds the label with `String(localized:)` and a
  `^[… days](inflect: true)` span, which `Text(String)` never inflects; the
  simulator hierarchy showed the raw `^[1 days](inflect: true)` (seen
  2026-10-21, signet import session). Use a plural-variation catalog key.
  **Closed 2026-12-19**: `accessibility_vtxo_graph_bar %@ %lld` carries an English plural variation in the ArkéUI catalog (day / days), written by hand with Xcode's serialisation and intact after the build; the `defaultValue` lost its inflect markup. Simulator hierarchy not re-read yet (owed with the header, Next up).
- [x] **X-Ray header says "1 VTXOs"** — `VTXOListView_iOS` and the Shared
  `VTXOListView` interpolate `"\(vtxos.count) VTXOs • …"` unlocalized, so
  no plural and no translation (seen 2026-10-21). One catalog key with a
  plural variation, both copies.
  **Closed 2026-12-19**: both copies call one key, `vtxo_list_header_summary %lld %@`, whose English plural variation (VTXO / VTXOs) was set through `StringCatalogEdit` after the build and survived a second build. de, ja and zh-Hant go through the next translation batch. Simulator look owed (Next up).
- [x] **Hidden "Refresh now" pill stays in the accessibility tree** (seen
  2026-12-12 in the step 2 simulator run): `BalanceRefreshTag` hides with
  `opacity(0)` only, so VoiceOver can still land on "Refresh now" while the
  card state is `.refused` or `.scheduled`. Add `accessibilityHidden` on
  the same condition. `Features/Refresh_Pass_Retirement.md` §8.
  **Closed 2026-12-19**: `.accessibilityHidden(!shouldShow)` beside the `opacity` in `BalanceRefreshTag`; §8 of the plan updated.
- [x] **Struck-through failed/cancelled amounts are decided in three views**
  (release review 2026-11-04): `isAmountStruckThrough` and the grey colour
  rule are repeated in `TransactionListItem`, `TransactionSwipeCard` and
  `TransactionDetailView_iOS`, and already diverge (only the card carries
  the dark colour-scheme workaround). One property on `TransactionModel`.
  **Closed 2026-12-19**: `TransactionModel.isAmountStruckThrough` in `TransactionModel+DisplayHelpers`; `TransactionListItem`, `TransactionSwipeCard` and `TransactionDetailView_iOS` read it (the card keeps its dark-scheme colour workaround, a colour rule, not the struck-through decision). `TransactionAmountStrikethroughTests` pins failed and cancelled against confirmed and pending, and the cancelled-exit precedence. Green.
- [x] **Faucet error path leftovers** (range `/code-review` for build 29,
  2026-12-18, three nits and two pre-existing): after a 429 the "Try
  again in N minutes" line outlives the cooldown because
  `showingFaucetAlert` outranks the cooldown branch and the message never
  ticks (`ContactDetailView_iOS`); `cooldownDescription(seconds:)` can
  never take its seconds branch and says "0 seconds" at the boundary;
  `SignetFaucetErrorBody.data` typed as `RetryData?` drops the server
  message when `data` is not an object; `FaucetError.errorDescription`
  prefixes are English-only; a 2xx with an undecodable body reads as a
  network error although the sats arrive (`decodeResponse`). Signet,
  developer-facing. `SignetFaucetService`.
  **Closed 2026-12-19**: `SignetFaucetErrorBody` decodes `data` leniently so a non-object keeps the message; `cooldownDescription` takes the seconds branch under a minute and never says zero; the English prefixes are `String(localized:defaultValue:)` keys; a 2xx with an undecodable body is `invalidResponse` with copy saying the coins may still arrive; `ContactDetailView_iOS` hides a rate-limited answer when the cooldown ends and re-renders its own countdown every 30 s (`TimelineView`). Three decision tests added; `SignetFaucetDecisionTests` and `SignetFaucetCooldownTests` green. Not driven on the simulator.
- [x] **`PaymentInfoReceivedSheet` keeps its own BIP-21 parser**
  (`BIP21URIHelper.parseBIP21URI` extension in the sheet file): strips
  every `bitcoin:` occurrence and splits on the last `?`, while
  `AddressValidator` uses the first. The amount trap is gone (shared
  helper); replace the rest with `AddressValidator.parsePaymentRequest`.
  **Closed 2026-12-19**: `ParsedBIP21URI.init(uri:)` reads `AddressValidator.parsePaymentRequest` (onchain destination, `ark` alternative, label, amount, message); the private `extension BIP21URIHelper` is gone. Mobile build green; not exercised between two phones.
- [x] **`BIP21URIHelper.satoshis(fromBTCAmount:)` has no direct unit test**:
  the helper carries the amount parsing for the BIP-21 parsers (fix
  `7338733`). Indirect coverage exists — `AddressValidatorTests.swift:155-181`
  runs `nan`, `inf`, `1e11`, `0x1p-3`, negative, nine fraction digits,
  21M + 1 sat and `0.57` → 57,000,000 through `parsePaymentRequest`. The
  nearby-payment sheet's own BIP-21 parser also calls the shared helper
  (verified 2026-10-09, it is an `extension BIP21URIHelper`), so there is no
  second trap site. Add the direct test when the helper is next touched.
  **Closed 2026-12-19**: `BIP21URIHelperTests` in `Tests/Shared`, seven exact conversions and fourteen rejections, green.
- [x] **BOLT-11 network prefix table is wrong**
  (`LightningInvoiceParser.parseNetwork`): `lnbcrt` (regtest) matches the
  `lnbc` check first and reads as mainnet; the parser tests `lnrt` for
  regtest, which no invoice uses; signet's `lntbs` matches `lntb` and reads
  as testnet; unknown prefixes default to mainnet. Check against wherever
  Lightning network compatibility is enforced before changing — signet is
  the daily network.
  **Closed 2026-12-19**: `LightningInvoiceArke.Network` gained `signet` (`tbs`) and regtest's raw value is `bcrt`; `parseNetwork` matches the longest `ln` + HRP prefix first and throws `unknownNetwork` instead of defaulting to mainnet; `AddressValidator.parseLightningInvoiceRequest` maps signet to `.signet` and simnet to no network (refused everywhere, instead of masquerading as signet). Where compatibility is enforced, `PaymentDestination.isCompatible` already treats testnet, signet and regtest as one family, so a signet invoice on the signet config was never refused; the gain is the correct label and regtest no longer reading as mainnet. `LightningInvoiceParserTests`: nine prefix cases, three unknown prefixes, green. Ledger line (class 4).
- [x] **VTXO kind strings: bark-ffi emits Debug names, the app matches
  kebab-case** (device log 2026-11-20): `Vtxo.kind` is
  `format!("{:?}", policy_type())`, so HTLC coins arrive as
  `ServerHtlcRecv` / `ServerHtlcSend` (and `_v0` variants), while
  `mapFFIKindToVTXOKind` and `VTXOModel+Bark` match `server-htlc-receive`
  / `serverhtlcreceive` and fall back to `.pubkey` with a warning. Effect:
  a pending Lightning-receive coin reads as a plain coin in the coin list.
  Pre-existing, not from the 0.28.0 bump (same formatting at both tags).
  Fix both sites together: match the Debug names (lowercased
  `serverhtlcrecv`, `serverhtlcsend`, `serverhtlcrecv_v0`, …) and add a
  test over bark's `VtxoPolicyKind` variant list.
  **Closed 2026-12-19**: `VTXOKind(barkKind:)` in `VTXOModel+Bark` normalises the Debug name (case, hyphens, `_v0` suffix) and both sites call it; `.htlc` added to `VTXOKind` for bark-0.9.3's `Htlc` variant (display name "HTLC"); `VTXOKindBarkMappingTests` pins all thirteen Debug names read at `bark-0.9.3`, the app's raw values and the HTLC-receive case. Ledger line (class 4). Not seen on a device yet: a pending Lightning receive should now list as an HTLC coin in X-Ray.

## Moved from the open list 2026-12-18
- [x] **Bindings v0.30.1 (bark 0.9.3) bump** (DECIDED 2026-12-18; Tier 3,
  no Swift API change): bark 0.9.3 is a hotpatch for the standalone
  `bark`/`barkd` 0.9.2 binaries, which panicked on their first TLS
  connection because two rustls crypto providers were enabled (#3006).
  The XCFramework never had the second provider (`swift/rust/Cargo.lock`
  at v0.30.0 lists ring only) and the 0.9.2 build had connected on
  2026-12-17, so the bump keeps the pin current rather than fixing
  anything. **Closed 2026-12-18**: pin switched in Xcode, built green,
  signet simulator and signet phone opened, connected and synced with the
  same bark log sequence as on 0.9.2, no crash; the phone launch recovered
  a delegated refresh into one 210,000-sat coin. New on 0.9.3: the signet
  server's "client version not recognised" handshake notice, cosmetic
  until Second deploys server 0.9.3. No code, no adversarial pass, no
  suite run. Record: `Migrations/Bark-0.30.0-to-0.30.1/README.md`.
- [x] **Exit local notifications still working?** → needs the X-Ray local
  notification listing (Tier 3, Refresh). **Closed 2026-12-18**: the
  check-in reminder fired on Christoph's phone for the signet exit 90
  minutes after the last arming (the first wait of "a little over an
  hour" was shorter than the first 90-minute step, so nothing was due).
  Delivery confirmed without the X-Ray listing. Design as recorded in
  `ExitProgressionNotifications`: five one-shot reminders at 90-minute
  steps, re-armed from zero at exit start, every launch, every
  backgrounding and every check-in, skipped silently when the app toggle
  or the system permission is off.

## Moved from the open list 2026-12-17
- [x] **Bindings v0.30.0 (bark 0.9.2) bump** (DECIDED 2026-12-17; Tier 1
  by the two funds-path gains): an interactive round (offboard, onchain
  send) the wallet failed but the server finished now gets its new VTXOs
  (#2978), and the daemon drives an interrupted recovery from seed on
  every tick instead of once at startup (#2986). Code side:
  `maintenanceRefresh` returns `MaintenanceRefresh?`, three schedule
  knobs on `Config` at `nil`. **Closed 2026-12-17**: built, adversarial
  pass (five findings, three doc corrections, two accepted: the rewritten
  exited-VTXO scan and the status request's non-NotFound retry), full
  suite green (889), signet simulator crossed schema 45 cleanly, phone
  launch kept the pending round count. Filed alongside: Tier 2
  arkoor-receive pending state, Tier 3 board pre-check, Tier 4 `tosLink`
  note. Plan, sweep and record: `Migrations/Bark-0.29.0-to-0.30.0/README.md`.
- [x] **"What's new" sheet on the first open after an update, with a
  feedback link** (DECIDED 2026-12-17, Christoph: "build it now for the
  next release", after a post about pairing a what's-new screen with a
  review screen; the review half is not built, there are no store
  reviews yet): `WhatsNewCatalog` holds release notes keyed by a
  hand-set id, `WalletView_iOS.presentWhatsNewIfDue` shows the current
  one once per install after the wallet's first appearance (deferred
  past a notification tap or another sheet), onboarding and the link
  screen acknowledge silently so fresh installs see nothing, any
  dismissal counts as read, "Send feedback" opens a mail draft to the
  interim address with version, build, device and OS in the body,
  Settings › Help & Learning reopens it. The "2026-12" entry was
  checked line by line against the plan docs (plan §3: "Faster start"
  dropped as false, "fewer refreshes" rewritten, the Activity refresh
  rows added). **Closed 2026-12-17**: `WhatsNewTests` (11), full
  mobile suite 889/889, simulator check on the 17e wallet with two
  layout fixes (actions pinned, Settings row tint; ledger rows), cold
  relaunch showed nothing; Christoph's phone build showed the sheet
  once and not again ("working as expected"); "Send feedback" opened
  the mail draft on his phone after the commit. `Features/Whats_New_Sheet.md`.
- [x] **Expiry-critical reminders are swallowed by a denied system
  permission** (DECIDED 2026-12-16, A + B; built, reviewed, suite green,
  simulator check passed the same day; **phone check owed**, plan §6.2):
  `VTXORefreshService.scheduleNextRefreshNotification` returns with one
  warning when the authorization is `.denied`, so a user who declined the
  prompt gets no expiry warning at all; the in-app toggle never gated this
  path (re-verified 2026-12-16). Fix: the service keeps the reminder it
  could not arm (`blockedReminder`); a notice under the balance card on
  the Activity tab names the due amount, or the time within which to
  reopen the app, with "Open Settings". Dismissal added 2026-12-17
  (DECIDED, plan §2.9): "Got it" for good on the calm notice, "Not now"
  for a day on the urgent one, a bell-slash on the card while dismissed, a
  Settings-page line, reset when the permission is granted. The 2026-10-09
  field log holds no reminder-path line (plan §3). Precondition for
  safety-net option (c). Plan, sweep, checks: `Features/Expiry_Reminder_Permission_Banner.md`.
  **Closed 2026-12-17**, phone check passed on Christoph's signet wallet
  (plan §6.2 including step (e): calm notice, "Got it", persisted across a
  relaunch, the bell's sheet, the Settings line, cleared on allow, the
  panel back on a second deny; "Everything worked great"). Three
  adversarial passes (plan §8), full mobile suite 878/873/5/0 after the
  dismissal layer, four simulator sessions on the 17e wallet. The
  in-round deferral (§2.10) and the sheet's final layout (§2.9) landed
  the same day; the deferral's state was not produced on a device, its
  log line is the fingerprint.
- [x] **Urgent expiry notice says "Refresh it now" while the card says
  "Refreshing"** (simulator 2026-12-17, `Features/Expiry_Reminder_Permission_Banner.md`
  §8 second pass): `BalanceRefreshCardState` is wallet-wide and goes
  `.refreshing` for any round in flight, hiding the card tag and the row's
  action; `ExpiryReminderNotice` names one due coin no refresh holds. For
  the length of a round the two surfaces disagree. Call for Christoph:
  defer the urgent notice while `hasActiveRefresh`, or accept the window.
  **Closed 2026-12-17**, DECIDED to defer ("I go with your
  recommendation"): while `RefreshSchedule.hasRefreshInFlight` is true
  over the rounds bark reports, due coins produce the calm notice with the
  coin's own grace-day lead; the card's wider `hasActiveRefresh` fallback
  is deliberately not copied (plan §2.10, review F2–F4 fixed or moot,
  ledger rows). Not exercised on a device; the log line "(due coins
  deferred: a round is in flight)" is the fingerprint.
- [x] **Notifications toggle: deep link on the denied alert** (sweep
  2026-12-16): `NotificationsSettingView_iOS.registerForNotifications`
  calls `requestAuthorization` blind; when the permission is already
  denied iOS returns `false` without a prompt and the alert says "Please
  enable in Settings" with no button. Add the
  `openNotificationSettingsURLString` button the Lightning sheet and the
  expiry notice already use (`Features/Expiry_Reminder_Permission_Banner.md` §4).
  **Closed 2026-12-17**, built with the expiry notice's dismissal layer
  (`Features/Expiry_Reminder_Permission_Banner.md` §2.9): the denied
  alert offers "Open Settings" next to OK, and the page shows a
  bell-slash status line with "Open Settings" while the system status is
  `.denied`, re-read on each return to the foreground. Simulator check in
  the plan's §8 second pass; the phone look rides with the Tier 0 item's
  §6.2 (e).

## Moved from the open list 2026-12-16
- [x] **Faucet 429 against the deployed route** (app side built 2026-12-16,
  pinned by stubbed responses only; the rate-limited route in `sites/web`
  was not yet deployed): on the wallet simulator, claim four times within
  an hour and look for the server's "Try again in …" line without a
  "Server Error:" prefix, the disabled button, and the `⏱️ Faucet rate
  limited for Ns` log line; reopen the contact and check the countdown row.
  `Features/Signet_Faucet.md` "API Documentation".
  **Closed 2026-12-16**, Debug run on the iPhone 17e wallet simulator
  after the route deploy (no build number; Debug, not TestFlight). Three
  claims: two succeeded (10,000 sats each, payment arrival dismissed the
  contact sheet to Activity), the third answered 429 because a claim from
  this network earlier in the hour counted. Status row read "Too many
  faucet requests from your network. Try again in 56 minutes." with no
  prefix, button `Disabled` in the hierarchy; console `⏱️ Faucet rate
  limited for 3316s: …`. Reopening the contact showed the app-side
  "Rate Limited: Please wait 54 minutes before trying again" row with the
  button still disabled. The 56 → 54 gap was floor vs the route's ceil
  rounding; the app now rounds minutes up too. Screenshots
  `data/sessions/screenshots/2026-12-16/` 220850, 220907, 220939.
- [x] **Replace the hand-rolled exit cost estimate with
  `estimateEmergencyExitFee`** (DECIDED 2026-10-19, Christoph: "do it").
  **Built and reviewed 2026-11-23**, premises re-verified at v0.28.0:
  `WalletManager.estimateExitCost` → the two legs on the card,
  `canAfford` compares `exitBroadcastFeeSats` against bark's confirmed
  onchain balance, a thrown estimate shows "could not be estimated" and
  never blocks Start; `ExitCostEstimateTests`, adversarial pass (one
  CONFIRMED premise, fixed), full suite after it. Dust partition and
  tappable summary card added on Christoph's device findings (§8, §9),
  card checked on the phone 2026-11-24. **Owed: the forced move itself**
  (`Features/Exit_Cost_Estimate.md` §6: one signet exit, card vs the `Exit
  cost estimate` and `Exit started for n VTXO(s)` log lines, which also
  covers the cold-start check-in tap below). Closes to the Done log after it.
  **Closed 2026-12-16:** signet forced move on the phone (build 28), one
  211,000-sat VTXO. Card: 2 exit transactions 765 sats, claim 129 sats.
  Actual: 2 exit transactions, claim fee 129 sats (exact), activity row
  −798 sats total, so the exit leg ran 14 % under the estimate. The
  export covered only the auto-claiming cold launch (the exporter is
  current-process scoped and the app was relaunched after the tap), so the
  start-time log lines and the check-in tap are not in it; the tap stays
  owed under the notification-taps entry. One Tier 3 display finding
  filed (status header fee sum). Record: `Features/Exit_Cost_Estimate.md` §6.
- [x] **DECIDE — Dust fold-in: stay dropped, or restore the no-host pad?**
  (PROPOSED 2026-12-12 as "drop", built that way with step 2 of the 0.9.1
  bump). bark's planner rides dust along with a host coin itself; what it
  lacks is the pad for dust already in its must window with no host, which
  the app's rule 2 used to fill with the smallest real coin. Without it a
  wallet whose only due coin is dust shows "Too small to refresh" and loses
  it at expiry. **DECIDED 2026-12-16: stay dropped** (Christoph: "I agree
  with your recommendation"). The watch lines became the Tier 2 look "Dust
  watch lines in phone exports". `Features/Refresh_Pass_Retirement.md` §3.
- [x] **DECIDE — Refresh sheet copy for the `scheduling` state** (step 2
  of the 0.9.1 bump, 2026-12-12): "Your coins are being scheduled for a
  refresh right now." and the "Already scheduling" result "These coins
  are being scheduled right now. Nothing new was scheduled." replaced two
  sentences that began "Arké is scheduling…". **DECIDED 2026-12-16: keep**
  (Christoph: "The scheduling copy is fine").
  `Features/Refresh_Pass_Retirement.md` §7.2.

## Moved from the open list 2026-12-12
- [x] **bark 0.9.1 / bindings v0.29.0 bump, step 1** — Tier 1, funds path,
  DECIDED 2026-12-11 (pre-empts: upstream release with two delegated-round
  and Lightning-receive vulnerability fixes and the mailbox reconnection
  fix). Plan `Migrations/Bark-0.28.0-to-0.29.0/README.md`: `delegated`
  strategy from the start, `reconnectServer` + `wakeDaemon`, threshold
  fallback 216. Built, adversarial pass returned (eight findings, three
  fixed), full suite 873 green, signet simulator cycle passed the same
  evening (plus a pre-existing scene-phase bug fixed: the foreground
  hook never ran). Closed 2026-12-12: phone launch export read (mainnet,
  five coins, threshold 216 live, all five app-placed participations kept
  with no churn, foreground daemon restart in about 340 ms on a live
  network); dust under 330 sats unexercised on both runs, carried into
  step 2's soak. Side findings: the open-time `[OPEN] Server connection
  FAILED` line is bark-ffi reading a cold lazy cell (feedback ask 29);
  ledger row 2026-12-11 for the scene-phase hook. Step 2 (retire the app's
  scheduling pass) is the Tier 1 Exits entry.
- [x] **Retire the app's scheduling pass (bark 0.9.1 bump, step 2)** —
  DECIDED 2026-12-11 as the second half of the bump. bark 0.9.1 plans
  and submits a delegated refresh for every spendable VTXO at the end of
  every `sync` (`bark/src/refresh/planner.rs`), so `RefreshSchedule`'s
  height rule and the `refreshVtxosScheduled` calls in
  `VTXORefreshService` duplicate it. Keep the card and X-Ray reading
  round states and the reminders. Plan, build, review and simulator run
  2026-12-12: `Features/Refresh_Pass_Retirement.md` (claims R1–R9, the
  reconcile pass, review F1 fixed: the actionable set is bark's due set;
  the dust call PROPOSED as "drop", built that way; suite 854 green;
  signet faucet coin went to bark's planner, never to the card). Closed
  2026-12-12: phone export read (mainnet, five coins, five pending round
  states, `0 due per bark`, `0 actionable`, no app submission, no dust
  lines, threshold 216 live, reminder renewed 4430 blocks out; plan §8).
  The F1 lesson is a ledger row (class 5): Guard C cannot see a
  planner-placed scheduled refresh, so step 1's "Guard C reports it
  covered" and the parent plan's C6 were wrong at 0.9.1.

## Moved from the open list 2026-12-11
- [x] **Backup restore is newest-wins with no wallet binding** (moved from
  Tier 0 and downscoped, DECIDED 2026-12-10): `restoreWalletIfNeeded` can
  replace a newer local database with an older same-wallet slot copy, which
  bark opens and the D2 park then discards. Scope now: a local database
  written during this device's primary tenure (`becamePrimaryAt`) is never
  replaced; the date rule runs only for a database frozen from an earlier
  tenure. Built 2026-12-10, device run owed; the hash sidecar and the rest
  stay deferred. Closes with the lost-primary item below on one device run.
  Evidence §1, plan §2, rulings §2.14, build record §2.15: `Features/Backup_Restore.md`.
  Closed 2026-12-11: two-phone signet run passed as reported (Christoph;
  run 1 lost-primary refusal with the tenure line and the receive intact,
  run 2 hand-back restore, no "Could not judge" line on either phone);
  full mobile suite 873/873 after the second adversarial pass; contract
  rule 29; ledger row 2026-12-10 for the withdrawn change-counter rule.
  Deferred parts parked (`Open_Follow_Ups.md` Parked, "Backup slot binding").
- [x] **A live lost primary refills the slot until its row deletion
  arrives** (PROPOSED 2026-11-17, H2's second shape): after a takeover the
  old primary keeps backing up on backgrounding until it sees its row gone;
  that copy is the same wallet's and opens, so the fix-4 restore guard does
  not help and the new primary's next relaunch restores the older state
  over its own. Candidates: ignore slot copies stamped before this
  device's own `becamePrimaryAt`; or the backup hook checks the mirror
  first. `Features/Device_Linking.md` §17.2 H2.
  Closed 2026-12-11 with the entry above: the tenure rule (local database
  written after this device's own `becamePrimaryAt` is never replaced,
  contract rule 29) is the first candidate inverted onto the local file;
  run 1 of the two-phone check was this scenario and passed as reported.
  `Features/Backup_Restore.md` §2.15.

## Moved from the open list 2026-12-10
- [x] **`Arke_mobile.init` does the full store, CloudKit and bark setup on
  system-initiated launches** — six of the eleven 0xdead10cc kills came
  0.8–2.2 s after a launch with role "unknown" (prewarm or push), thread 0
  still in `SwiftDataHelper.createModelContainer` or `BarkWalletFFI.init`
  while CoreData's CloudKit migrator held the store; the widest signature
  (four devices, latest 2026-11-21) is this shape. PROPOSED fix direction:
  defer the container and `WalletManager` construction to first scene
  activation. Holding a task assertion across the init is ruled out: the
  initializer runs before `UIApplicationMain`. Left in Tier 0 behind the
  current picks (DECIDED 2026-11-23). Evidence: `Features/Background_Execution.md` §4.
  **Built, reviewed and simulator-checked 2026-11-25** (`AppRuntime.obtain`;
  `Features/Launch_Init_Deferral.md` §11–§12); waits on the phone check §7.
  Closed 2026-12-10 (DECIDED, Christoph: "do it"): check 1 on the phone
  2026-11-25, check 2 on the phone 2026-12-10, check 3 on the simulator
  2026-12-10 (reading 3a; Xcode 26 has no background-fetch launch option);
  the phone's own cold background launch is the soak item with the next
  Organizer pull. `Features/Launch_Init_Deferral.md` §13.
- [x] **A background launch still builds the whole app**: `App.init()`
  constructs `WalletManager` → `BarkWalletFFI` and the CloudKit container
  before anything knows whether the launch is UI or a wake. Direction: lazy
  wallet/FFI construction; revisit with Background Execution Phase 2.
  Closed 2026-12-10 with the Tier 0 entry above: `AppRuntime.obtain` is
  the lazy construction (`Features/Launch_Init_Deferral.md`).

## Moved from the open list 2026-12-09
- [x] **Deletion abort after Step 1 strips this device's own blocker
  evidence** (found 2026-10-16, pre-existing): `performDeleteWalletData`
  unregisters first, so a CloudKit or keychain throw leaves the wallet
  working with no registration until the next cold launch; another device
  is then offered the full wipe. Fix DECIDED 2026-12-09 (Christoph: "I will
  go with your recommendation"): move Step 1 after the CloudKit step, before
  the keychain step; re-anchor the refresh-gate tests' proof. Built and
  reviewed 2026-12-09; owed: the two-phone check with `-failCloudKitDeletion`.
  Detail: `Features/Wallet_Deletion_Ghost_Hardening.md` §7, §12.
  Closed 2026-12-09: Step 1 runs between Step 2 and Step 3; gate tests
  re-anchored on seams, new `cloudKitFailureLeavesRegistrationIntact`;
  `fault-class-reviewer` pass (no production defect, F1–F4 fixed); full
  mobile suite 868/868; two-phone check with `-failCloudKitDeletion` passed
  (Christoph): A kept its registration and primary role, B saw A as a
  blocker with no full wipe.
- [x] **CloudKit Production schema was never deployed — no TestFlight build
  has ever synced a SwiftData row** (found 2026-10-26 in the Console:
  Production holds only `Users`, Development every `CD_` type). Remedy:
  Christoph deploys once ("Deploy Schema Changes…"), then watches for
  duplicate default tags / contacts as his TestFlight devices merge; the
  Tier 2 two-device checklist needs one TestFlight run after. Consequences
  and the process fix: `Architecture/CloudKit_Realtime_Sync.md` "Production schema".
  Closed 2026-12-09 as stale: the first deploy happened 2026-10-26 (four
  `ArkBalanceModel` fields, Builds table row 26; CLAUDE.md records the same
  date). The one remaining check, two devices syncing on a TestFlight build,
  moved to Tier 2 Two-device.
- [x] **Metadata import attaches addresses to existing contacts by name**
  (moved up from Tier 1 2026-10-09: a foreign file can set the default payee
  of a trusted contact, which misdirects funds). `MetadataImportService.swift`
  `matchContact` (`:55-63`): an imported contact merges by UUID, then by any
  shared address, then by normalized name alone; `mergeAddresses`
  (`:356-382`) inserts addresses without `AddressValidator` (no reference in
  the file), maps an unknown `format` string silently to `.bitcoin`, and
  applies an imported primary flag when the local contact has none (`:372`).
  The preview shows counts only (`MetadataBackupSectionView.swift:200-225`).
  Fix: validate imported addresses, drop or disclose name-only merges, list
  added addresses per contact in the preview.
  Closed 2026-12-09 (three `fault-class-reviewer` passes): one plan,
  `MetadataImportPolicy.planContacts`, drives preview and apply; no name
  match (a name-only match is skipped and named), addresses pass
  `AddressValidator` with format and network from it, additions to an
  existing contact are never primary and sort after its own addresses, an
  address never lands on a second contact, `contactType` is never imported,
  locked contacts take nothing, and the preview lists every added address
  and rename; apply refuses a plan that changed since the preview. Closed on
  `MetadataImportLogicTests` and the full mobile suite; Christoph tested
  the preview sheet the same day.
  Name skip, no `contactType` import and closing on tests DECIDED
  2026-12-09 (Christoph). `Features/Metadata_Export_Import.md` "Import
  hardening".


## Moved from the open list 2026-12-05
- [x] **A device-ID keychain read failure makes the delete override appear**
  — `otherDeviceReport` calls `getOrCreateDeviceId()` before reading either
  registry, so the 2026-10-16 throw-on-read-failure guard aborts with no
  evidence; `assessDeletion` maps that to `.undetermined` (nil report) and
  `shouldOfferOverride` answers true. CONFIRMED by trace, code-review
  2026-10-21; low likelihood (device unlocked, override still needs the
  acknowledgement + phrase). Fix: read both stores with an unknown own id.
  Closed 2026-12-05 (built 2026-12-04, two `fault-class-reviewer` passes,
  simplified 2026-12-05): an unreadable own ID excludes nothing, so this
  device's own row blocks the full wipe; `OtherDeviceReport.ownIdentityUnknown`
  makes the delete screen and Linked Devices show no rows (the existing
  "couldn't be checked" copy), so no self-unlink is reachable; the override
  keeps the unchanged all-doubtful rule. Closed on `OwnIdentityUnknownTests`,
  the full mobile suite and the reviews, with no device check (nothing can
  induce the fault). `Features/Wallet_Deletion_Ghost_Hardening.md` §11.
- [x] **DECIDE — Deletion with an unreadable own device ID: dead end or
  valve?** (2026-12-04, from the Tier 0 keychain-read fix). With the own ID
  unreadable the delete screen offers neither the per-device unlink nor the
  override, so the wallet cannot leave the account until the keychain reads
  again, or the row goes stale (30 d) with the mirror entry past 48 h.
  Before, the same state opened the full-wipe override with no evidence.
  DECIDED 2026-12-05 (Christoph, as recommended): keep the dead end — it is
  the screen a healthy other device produces, a persistent keychain failure
  also stops registration and heartbeats, the local delete still runs (Step
  1 records `.failed`), and the valve returns on evidence after 30 days.
  Second call DECIDED the same day: closed on the pure suite plus two review
  passes, since no scenario can induce the fault on a device.

## Moved from the open list 2026-12-03
- [x] **Lightning addresses are over-truncated in destination rows**: a
  17-character `hello@getalby.com` renders as `hello@ge...alby.com` with
  room to spare (`PaymentDestinationItem` / `shortAddress`, simulator
  2026-12-02, `165604.png`).
  Closed 2026-12-03 (DECIDED the same day): one rule in
  `String.shortenedAddress`, names whole, opaque strings cut only when it
  saves six characters or more; four copies swept
  (`Features/Send_Input_Resolution.md` §8).

## Moved from the open list 2026-12-02
- [x] **Paste button accepts unverified Lightning Addresses**: in
  `SendViewModel+Clipboard`, `tryParallelResolution` (`:154`, fallback
  `:216-219`) and `tryLightningAddressFallback` (`:239`, fallback `:251-253`)
  fall back to `AddressValidator.parsePaymentRequest` when both lookups fail,
  and its `user@domain.tld` regex (`AddressValidator.swift:350-352`) accepts
  anything. Typing the same address rejects it (`ManualSendView.swift:337`,
  `:386`). Seen with `chri@sto.ph`. Remove the fallback or show a "couldn't
  verify" state so both paths match. Shares a root with the Tier 1
  address-header proposal (d): `BIP353Resolver.detectFormatOrNil` accepts
  plain `user@domain` — fix the detector once for both.
  Closed 2026-12-02 (re-tiered to Tier 1 Send the same day, DECIDED; no
  funds path, bark re-resolves at pay time): the detector was right and
  the callers were wrong. `SendViewModel.processPaymentInput(_:source:)`
  is now the one entry point for paste, QR scan and NFC, returning a
  `PaymentInputOutcome`; both lookups failing rejects with the typed path's
  message; the dead fallback helper is gone; `PaymentRequest.resolvedFromName`
  titles a row with a name only when it differs from the destination.
  Adversarial pass 2 CONFIRMED + 1 PLAUSIBLE, all fixed (plan §7).
  Simulator: `chri@sto.ph` rejected with both reasons, `hello@getalby.com`
  one row "Pay from Payments", `matt@mattcorallo.com` row titled by the
  name over the resolved offer. Round two 2026-12-03 after the phone look
  (rejection into the address field with its reason, rejection replaces
  the open flow, names never abbreviated; second adversarial pass, 7
  findings fixed; `BitcoinAddressField` focused-field fix). Phone look
  passed 2026-12-04, thirteen steps (plan §8.5). Full suite 848/115.
  `Features/Send_Input_Resolution.md`.

## Moved from the open list 2026-11-30
- [x] **Scheduled refresh: schedule every VTXO's refresh with the server**
  (DECIDED 2026-11-29, **built and reviewed the same day**, uncommitted;
  prompted by Neil at Second asking why Arké needs a manual refresh tap).
  `VTXORefreshService` schedules each unscheduled spendable VTXO at the latest
  safe height (`RefreshSchedule`, bark's 144-block threshold or the first
  free block) via the adopted `refreshVtxosScheduled`; the server runs it
  with the app closed. Free-window wait, signet cap and hourly timer gone;
  card gains scheduled refresh/scheduled states; Activity hides failed and zero-fee
  refresh rows, X-Ray lists them all; exit screen advisories re-based.
  Adversarial pass: 2 CONFIRMED + 5 PLAUSIBLE, all fixed or redesigned
  (plan §10). 2026-11-30: pending refresh rows hidden too; "book" → "scheduled"
  vocabulary; dust folding (hourly 1–3 sat Arkpool payouts ride along with a
  real VTXO's refresh, plan §3.11); push wake runs the pass at once (§3.12).
  Phone: fold-in ran (108 inputs, fee 6 sats, expired inputs accepted);
  simulator: first scheduled refresh at expiry − 12, push-wake path
  exercised. Full suite 838/833/5 skipped. Forced moves stay advisory, no
  block (DECIDED 2026-11-30). Nothing owed before the commit plan; closes
  with the commit. `Features/Scheduled_Refresh.md`.
  Closed 2026-11-30: committed on main as fe309c4, 35731e6, 84a92eb, 0d7f40b,
  955b0a5 after two review rounds (plan §10), full suite 839/834/5/0, four
  phone exports and the signet simulator. Passive looks owed only: the
  simulator's scheduled height arriving, a suspended-app push wake.

## Moved from the open list 2026-11-29
- [x] **DECIDE — Hide failed and completed refreshes that were free?** (The growing
  "Failed refresh" list in the Tier 0 divergence cluster is the extreme
  case; this line is the general one. Options (a) relabel superseded /
  (b) hide in `Features/Scheduled_Refresh.md` §3.6, 2026-11-29.)
  DECIDED 2026-11-29 (Christoph): hide failed, cancelled and zero-fee
  completed refresh rows from Activity; amended 2026-11-30 to hide pending
  ones too (five scheduled refreshes had put five "Refreshing" rows on the phone), so
  the only refresh row Activity shows is a completed one that cost a fee;
  the full record lives in X-Ray's new "Refresh History" section. Built the same day as `TransactionVisibility` (pure,
  `TransactionVisibilityTests`), applied by both Activity lists only.
- [x] **Refresh reminder inside the free period** (bcdb0fa): confirm no
  reminder fires inside the fee-free window. Superseded 2026-11-29 by the
  scheduled-refresh change: there is no free-window reminder any more. The
  reminder is armed only while an unscheduled VTXO exists, at its scheduled refresh
  height plus 144 blocks of grace, and recomputed after every scheduling pass
  (`Features/Scheduled_Refresh.md` §3.7).
- [x] **Stale "Time to Refresh" reminder after an unusable-inputs rejection**
  — the auto check in `VTXORefreshService` returns inside the scheduling
  `catch`, skipping `scheduleNextRefreshNotification()`, so a reminder for
  VTXOs now held back still fires. CONFIRMED by reading, code-review
  2026-10-21; reschedule before returning. Closed 2026-11-29 by
  construction in the scheduled-refresh rewrite: `start()` and
  `checkAndRescheduleAfterForeground()` recompute the reminder after the
  pass whatever its outcome, and the reminder's candidate set excludes
  held-back VTXOs (`selectCandidates`). Not device-verified on its own.
- [x] **`refreshVtxosScheduled(vtxoIds:scheduledHeight:)`** — DECIDED
  2026-10-10 as the primary mechanism of the VTXO expiry safety net; adopt
  when that plan is written (later train, full process).
  `RoundState.scheduledHeight` is already in the binding. Adopted
  2026-11-29 (`Features/Scheduled_Refresh.md` §4; `Bark_Bindings_Unadopted_API.md`
  Adopted-since).

## Moved from the open list 2026-11-20
- [x] **Small Lightning and Ark sends fail against Second's 0.9.0 server
  until bark 0.9.0 bindings exist — done 2026-11-20** (device 2026-11-19, mainnet): the
  server refuses a cosign request with a dust output (< 330 sats) on the
  checkpoint tx; bark 0.8.1 leaves dust change there when a part's non-dust
  outputs sum below 660 sats (`lib/src/arkoor/mod.rs` `new_isolate_dust`),
  so 103, 104 and 400 sat sends failed with "upgrade your wallet and retry". Affects the shipped build too. Fix: bindings
  `v0.28.0+bark-0.9.0`, published 2026-11-20; built, reviewed and
  769/769 the same day (`Migrations/Bark-0.27.0-to-0.28.0/README.md`,
  REVIEWED); owed: signet device day, then the TestFlight release.
  `Features/Lightning_Send_Settlement.md` §12.
  Closed 2026-11-20: bindings v0.28.0+bark-0.9.0 built, reviewed, 769/769,
  device-checked the same day (`Development/Device_Day_2026-11-20.md`:
  mainnet ~100 and ~400 sat Lightning sends and a small Ark send passed, no
  dust refusal; board kept the full server lifetime; seed import, exit to
  confirmation, regression and relaunch passed). TestFlight release owed.

- [x] **DECIDE — interim for the 0.9.0 dust rejection: tell affected users to
  "Refresh all" in the coin list, or add a consolidating refresh to the
  balance flow — superseded 2026-11-20** (PROPOSED 2026-11-19, replaces the same-day 330 sat floor
  idea, which a 400 sat failure disproved): the rejections come from dust
  change pieces, which bark 0.8.1 leaves on the checkpoint whenever the
  part's non-dust outputs sum below 660 sats; a wallet full of dust coins
  (this one: 37 of 49 at 1–3 sats) makes that the normal case. One refresh
  round merges every submitted coin into one output.
  `Features/Lightning_Send_Settlement.md` §12.
  Closed 2026-11-20 (DECIDED): bindings `v0.28.0+bark-0.9.0` were published
  that day and bark 0.9.0 isolates dust change client-side, so no driver is
  left for a consolidating refresh; the "Refresh all" advice for users on
  the shipped 0.8.0 build goes into the TestFlight release note.
  `Migrations/Bark-0.27.0-to-0.28.0/README.md`.

## Moved from the open list 2026-11-18
- [x] **Lightning sends: pay with `wait: false`, "Sent" on bark's preimage,
  refresh after — done 2026-11-18** (filed 2026-11-18): today every format pays with
  `wait: true` (bark polls the server every 2 s, deaf to the mailbox), the
  invoice path refreshes before "Sent", and a refunded failure (`.unknown`)
  reads "Payment Sent". Step 0 is the bindings bump to v0.27.0+bark-0.8.1 as
  its own commit (DECIDED 2026-11-18). Plan: `Features/Lightning_Send_Settlement.md`.
  Closed 2026-11-18: committed `401156d` + `7aea58f`, reviewed (one
  CONFIRMED finding fixed), 764/764, four formats and the refunded failure
  device-checked on mainnet, bump's signet check closed by a completed
  unilateral exit.
- [x] **DECIDE — mainnet Esplora default and the two Lightning failure
  titles — ruled 2026-11-18** (PROPOSED 2026-11-18, `Features/Lightning_Send_Settlement.md` §7):
  switch `NetworkConfig.mainnet` from Second's explorer to `mempool.space/api`
  as a TestFlight trial, or make the field editable for built-in servers; and
  whether an unconfirmed Lightning outcome gets its own modal title.
  Rulings: default stays Second's explorer, the URL becomes changeable in
  Settings for the built-in servers (Tier 3 Settings entry); the unconfirmed
  outcome gets a fourth modal state "Payment Not Confirmed"; the three
  messages as proposed (plan §6, §7).

## Localization
- [x] **`balance_vtxos_expired_and_expiring %lld %lld` needs plural
  substitutions in de — fixed 2026-11-11** — English uses a `%#@expired@` substitution plus a
  count; German is a flat `%1$lld abgelaufen, %2$lld läuft in Kürze ab`,
  singular for any count. Needs `%#@…@` substitution pairs in the catalog
  (ja/zh collapse correctly). Found by the 2026-11-11 review pass.
- [x] **Concatenation keys the translations cannot honour — fixed 2026-11-11** — `label_ago`
  ("ago"), `label_this_will` ("This will"), `suffix_minimum` (" minimum."),
  `firstuse_welcome_to` ("Welcome to"), `accessibility_last_seen` ("last
  seen" + relative time): fragments joined in code, so German „vor" and
  Japanese word order come out wrong (`Localization_Guidelines.md` rule 5).
  Replace each with one full-sentence key with a specifier.
- [x] **English copy nits from the review pass — fixed 2026-11-11** — `backup_syncing`
  "Syncing.." (two dots); double space in `balance_emergency_move_help`;
  `transaction_explainer_exit` says "A recovery moves bitcoin" where every
  other string says forced move; `message_takes_24_hours` key says 24 h but
  the value says "10+ hours", and `settings_forced_move_duration_warning`
  hedges twice ("about 10+ hours"); `accessibility_no_primary_device_alert`,
  `linked_devices_no_active_wallet_description`, `settings_make_primary_help`
  say "primary/active wallet" for the primary device; `button_offboard`
  "Offboard" and `maintenance_offboarding` "Move to Savings" label the same
  action. English lives in code (`defaultValue:`); the translations follow.
  Closure 2026-11-11 (one commit): German got its own `expired` / `expiring`
  substitutions with one/other forms, and the zh-Hant value, which referenced
  `%#@expired@` without a substitution of its own, was flattened;
  `LocalizationCatalogTests.specifierParity` and `translation_lint.py` now
  read substitutions for every language. Concatenations: `label_ago` replaced
  by Foundation's relative date format (carries its own "ago"/"vor"),
  `suffix_minimum` → `boarding_minimum_amount %@`, `accessibility_last_seen`
  → `accessibility_last_seen %@`, `label_this_will` →
  `contacts_assignment_preview_heading` "What will happen" (a heading, not a
  fragment); `firstuse_welcome_to` kept — it is a layout line above the large
  app name, now with a translator comment. Copy: "Syncing…", double space
  removed, exit explainer says forced move, `message_takes_24_hours` renamed
  `message_forced_move_duration` with its translations carried over, "about
  10+ hours" → "10+ hours", the three device strings say "the primary
  device", `button_offboard` kept as developer jargon with a comment.
  Translations updated where the English changed meaning. Build green,
  lint 0, guard suite green.

- [x] **German "aktualisieren" for the VTXO refresh in five older keys — fixed 2026-11-11**
  (`action_refresh_payments`, `action_refresh_with_fee %@`,
  `status_refresh_started`, `status_refresh_successful`, `status_refreshing`),
  against the glossary term „erneuern" that the other 39 German refresh
  values use (found 2026-11-11 while translating the `status_refresh_*`
  chips). Tier 3: cosmetic, de is `needs_review` anyway. Fix in the catalog
  editor during the German native review; check each `ktualisier` hit is a
  VTXO refresh, not a UI refresh, before changing it.
  Fix 2026-11-11: each `ktualisier` hit classified by call site. Ten German
  values changed to „erneuern/Erneuerung" (`action_get_new_ones`,
  `action_get_new_ones_with_fee %@`, `action_refresh_payments`,
  `action_refresh_with_fee %@`, `error_refresh_failed`, `status_refresh_started`,
  `status_refresh_successful`, `status_refreshing`, `status_refreshing_balance`,
  plus ArkéUI `accessibility_hint_start_refresh`, `status_refreshing`,
  `error_refresh_failed`). `button_refresh` served two meanings (contact-link
  UI refresh and the VTXO developer action), so `VTXODeveloperActionsView`
  now uses the existing VTXO key `maintenance_refresh` and `button_refresh`
  stays „Aktualisieren". Kept as UI refresh: `data_bg_event_timer`,
  `accessibility_reload_all_data_hint`, `connection_troubleshooting_row_refresh`,
  the "Updated" labels. ja/zh already used 更新 throughout. Lint 0,
  `LocalizationCatalogTests` green, build green.
- [x] **"Coins" wording in the refresh modal — DECIDED 2026-11-11**:
  Christoph flagged de „Münzen" in the new refresh-outcome strings; the
  English itself was split (three siblings said "These VTXOs", two "these
  coins") on a user-facing screen. All six `balance_refresh_*` outcome
  strings now say "these coins" in English (code `defaultValue` edits in
  `RefreshModalView` and `BalanceRefreshStatusViewModel`, ArkéUI preview
  aligned; a "this bitcoin" variant was tried and reverted the same day),
  while the translations say de „Diese Bitcoin", ja このビットコイン, zh
  這些比特幣, since "coins" is idiomatic in English but „Münzen" is not; the
  two old `balance_transfer_*_progress` de values dropped „Münzen" and
  „transferiert" for „Bitcoin" / „verschoben". Test-network copy keeps
  Coins / Test-Coins. Glossary row updated.

- [x] **Import screen: `backup_file_section_description` changed meaning on
  2026-10-26 — retranslated 2026-11-11** (the backup file is now "recommended if you have one" and
  restores payment history and in-progress activity, funds either way);
  the de / ja / zh-Hant values still say "optional". The button's second
  line (`backup_file_not_selected`) was removed. Retranslate through
  `Scripts/apply_translations.py` with the next batch.
- [x] **Translation debt — 222 user-facing keys have no de or ja value,
  206 no zh-Hant — closed 2026-11-11** (recounted 2026-11-10 over `Shared/Localizable.xcstrings`,
  1,116 keys after `shouldTranslate=false`; 128 / 112 of 1,029 on
  2026-10-09). All render the English `defaultValue`, cosmetic. Route:
  `apply_translations.py` then `translation_lint.py` (the lint does not count
  missing languages). Key groups as of 2026-10-09:
  `Localization/Translation_Rollout_Plan.md` "Translation debt".
  Closure 2026-11-11: 236 keys (222 Shared + 14 ArkéUI, plus the
  backup-file key above) translated into all three languages in one batch
  (five glossary-bound drafting agents by feature family, applied with
  `apply_translations.py`, whose writer now reproduces Xcode's format so the
  diff is additive). `translation_lint.py` 0 issues, `LocalizationCatalogTests`
  5/5 green on the `Arke Tests` simulator, ICU `Hans-Hant` leakage check 0
  hits, missing count 0 / 0 / 0 across both catalogs. All values are
  `needs_review`; native review stays open in
  `Localization/Translation_Rollout_Plan.md`. New terms the batch had to
  decide are in the glossary's 2026-11-11 section, ⚠️ pending review.

- [x] **zh-Hant in `knownRegions` — done 2026-08-23** (user, in Xcode);
  verified: build green, `zh-Hant.lproj` present in ArkeMobile.app, the ArkéUI
  bundle, and the widgets extension.
- [x] **defaultValue migration — on-device smoke pass — verified 2026-08-17**
  (iPhone + macOS, no raw-key sightings). The desktop build's extraction also
  exposed one last hand-assembled plural in
  `TransactionLinkedOnchainView_macOS` — fixed with `^[…](inflect: true)`.
  Migration fully complete; see `Localization/Default_Value_Migration_Plan.md`.


## Multi-Device (guiding doc: `Architecture/Multi_Device_Design.md`)
- [x] **Seed-only phrase entry on a linked device without its key — device-checked 2026-11-17 (Christoph, B with iCloud Keychain off, passed as reported)**
  (`SeedEntrySheet_iOS`, device linking step 2, 2026-11-14): with iCloud
  Keychain off on B, a fresh install shows the link screen's key-missing
  line, "Enter Recovery Phrase" saves the seed after the account-hash check,
  B's log has no bark import line, and B stays a secondary. Not run on
  2026-11-14 (no device set-up for Keychain off); the path reuses the
  validated phrase grid and the existing keychain save.
  `Features/Device_Linking.md` §12.3.
Status 2026-08-19: S10 DECIDED (read-only + explain). S7 blocking, the S5
assistant sketch, and the security-check matrix are PROPOSALS in the doc
awaiting Christoph's call — the items below assume acceptance:

- [x] **Device-backup-twin identity problem — DROPPED 2026-09-21**, premise
  was wrong: the device-ID item is `WhenUnlockedThisDeviceOnly`, and Apple
  documents that such items do not migrate to a new device (absent after
  restoring another device's backup). A restored device generates a fresh ID
  and registers as a new device — an ordinary S11 ghost, not a shared
  identity. No liveness nonce needed.
- [x] **Read-only devices never re-read their synced data — FIXED
  2026-09-23**: `ReadOnlyBalanceService` / `ReadOnlyAddressService` read the
  CloudKit-synced rows once at init, which on a fresh install happens *before*
  the first import lands, so the second iPhone showed a 0 balance and an empty
  receive address for the whole session (correct after a relaunch).
  `ReadOnlyBalanceService.refreshBalances()` had no callers at all, and
  `WalletManager.refreshBalances()` forwarded only to the primary
  `balanceService`. Both services now observe `cloudKitDataDidChange` (the
  `DeviceRegistrationService` pattern), `refreshBalances()` is routed by mode,
  and `performRefresh()` short-circuits in read-only mode to re-read synced
  data instead of running server work that can only fail. The balance
  singletons also resolve newest-first, since CloudKit forbids the unique
  constraint that would keep `ark_balance` single. `ReadOnlySyncedDataTests`.
  Still needs the two-device on-device verify (below).
- [x] **`CloudKitObserver` dropped remote-change notifications instead of
  deferring them — FIXED 2026-09-24**: the publisher already spaces emissions
  ≥1.5s apart via `debounce`, and `handleRemoteChange` then returned early for
  anything arriving within `minimumChangeInterval` (2.0s) of the last handled
  one — with no re-schedule. Since debounce only emits after 1.5s of quiet, the
  whole 1.5–2.0s band was live and routinely hit, and those batches were
  discarded until some later, unrelated change. `@Query`-backed UI was
  unaffected (it observes the store directly); anything refreshed *only* by
  `cloudKitDataDidChange` inherited the hole — most of the read-only path.
  Now the decision is the pure `RemoteChangeThrottle.decide(...)`
  (handle now / defer by the remainder / fold into an already-pending
  deferral), pinned by `RemoteChangeThrottleTests` (8 cases, including the
  1.5–2.0s band, the coalesce, and a backwards clock jump). New tells:
  `⏳ [CloudKit] Rapid-fire notification deferred …s` and
  `🔁 … folded into the pending deferred refresh`; the old
  `⏭️ Ignoring rapid-fire notification` line is gone, so its presence in a log
  means an old build.

  This is a **candidate cause of the balance item below** — not a confirmed
  one. It explains the exact shape (tags via `@Query` updated, balance via
  notification didn't), but the write side was never ruled out, so keep
  collecting the paired log lines.
- [x] **A freshly installed secondary showed an empty wallet with no
  explanation — FIXED 2026-09-24** for the activity list: over a minute
  observed 2026-09-23, and it reads as "the wallet is broken".
  `ReadOnlyBalanceService.isWaitingForInitialSync` (neither balance row has
  arrived) now feeds `WalletManager.isWaitingForInitialCloudKitSync`, and
  `TransactionListEmptyState` gained a `.syncingFromCloud` context that takes
  precedence over the tag/contact filter contexts — with nothing synced,
  "no transactions in this tag" isn't a claim we can make either. Two new
  strings (`transaction_list_syncing_title`, `transaction_list_syncing_message`)
  on `defaultValue:`, so they need extraction + de/ja/zh-Hant like the rest.
  Remaining: the **balance card still reads 0** in that window (it renders a
  substituted zero-balance model); decide whether it gets the same treatment
  or stays quiet. Desktop's `TransactionList` takes the same component but was
  not wired — it has no read-only mode yet. Also remaining: the gate is
  balance-based, so a balance batch that lands before the transaction batch
  drops the syncing state early, and a primary that never persisted balance
  rows leaves it up indefinitely (no timeout); the honest upgrade is
  `NSPersistentCloudKitContainer`'s import events.
- [x] **Secondary devices seeded their own default tags and contacts — FIXED
  2026-09-23**: the seeding condition is "none exist", which is briefly true on
  a secondary device too (empty store until the first CloudKit import), so
  `initializeReadOnlyMode()` created its own 9 default tags and the faucet
  contact and then received the primary's — observed 18 tags and 3 contacts on
  the second iPhone. Seeding is now primary-only: guarded in
  `WalletManager.createDefaultTagsIfNeeded()` /
  `createDefaultContactsIfNeeded()` (so the TagsView "add default tags"
  shortcut can't do it either — that button is hidden on secondaries via
  `TagsViewModel.canAddDefaultTags`), and the calls are gone from read-only
  init. The avatar re-encode still runs on either kind of device: it repairs
  already-synced rows rather than creating data. No unit test —
  `WalletManager` has no test harness in this project — so this one rests on
  the on-device check below.
  **Superseded 2026-09-25 — the role-based guard was a half-fix** (review
  finding): the hazard is *store-not-yet-imported*, not device role, so a
  reinstalled PRIMARY (delete app → reinstall → import seed) still seeded
  duplicates before the account's originals imported. Seeding is now
  import-gated (contract rule 26): created wallets seed immediately (provably
  nothing to import), everything else waits for `CloudKitFirstImportGate`
  (first finished successful CloudKit import event; 90 s timeout) — decision
  pinned by `DefaultDataSeedingDecisionTests`, and the faucet contact gained
  insert-time store dedup as the timeout backstop. The role guards stay as
  defense in depth. On-device: the 2026-09-26 two-device session covered the
  deletion flow; the seeding scenarios were not separately reported, so they
  stay listed: (1) reinstalled primary →
  exactly 9 tags + 1 faucet + customs, gate-wait log line; (2) fresh account →
  seeds immediately, no 90 s wait; (3) reinstalled secondary → never seeds;
  (4) iCloud signed out + import → seeds after ~90 s timeout log
  (`log show --info --debug`, or the info lines vanish).

- [x] **Range-wide review `22829b1..HEAD` (2026-11-16): 24 findings, 8
  CONFIRMED — closed 2026-11-18: all eight fixed (fixes 1–5, two to three
  adversarial rounds each) and device-checked 2026-11-17/18; the PLAUSIBLE
  set has its own entries (Tier 1 Multi-device H4, G5; Tier 2 Two-device
  G4; Tier 3 Settings H5+H6, H7, G6; Tier 4 Startup D4; Parked desktop G3)** — four fault-class passes by area over
  everything since the 2026-11-04 release. Most severe: `launchRoute`'s
  self-heal is unscoped by wallet and runs before the left breadcrumb
  (undoes a local deletion, mis-links the upgrade cohort); the launch-check
  Restore exit's default backup-file path deletes the database it promises
  to keep; re-promotion rebuilds services without a model context; the FFI
  import backs up to the account slot before the server-key check. Record
  with all findings: `Features/Device_Linking.md` §17, import extras in
  `Features/Import_Screen_Split.md` §15, export copy in
  `Features/Wallet_Deletion_Export_Step.md` §12. Fix set needs a ruling;
  unfixed findings then get their own entries.

## Wallet Deletion & Device Registry
- [x] **Autocomplete on the phrase verification screen — declined 2026-11-12** — was DECIDED
  2026-11-12 (Christoph) for its own session: word suggestions while typing the
  two words on `DeletePhraseConfirmationView`. Design constraint to settle
  in that session: suggestions move the check toward recognition for
  anyone who remembers a first letter (why multiple choice was declined),
  so the plan should say how many typed letters precede a suggestion and
  whether the import screen's item (Tier 3 First use, "Import —
  autocomplete for seed words", `EnglishWordListProvider`) shares the
  component. `Features/Wallet_Deletion_Export_Step.md` §1.2. Plan with
  the four rulings owed: `Features/Phrase_Entry_Autocomplete.md`
  (PROPOSED 2026-11-12).
  Closure 2026-11-12: planned, then declined by Christoph on the plan's
  arithmetic (`Features/Phrase_Entry_Autocomplete.md` §3–§4): the four-letter
  rule already caps typing at four letters per word; a single-candidate
  completion saves one or two keystrokes for 31% of words, any list mode
  reintroduces the recognition menu declined with multiple choice and the
  per-field validity signal declined 2026-10-15. Nothing built. Autocomplete
  moves to the import screen's own Tier 3 item (First use), which inherits
  the engine design.
- [x] **Deletion export step + four-letter rule — DONE 2026-11-12**
  (Christoph, one phone, "works well", after four rounds of rulings the
  same day): required wallet backup file export (newer of live `db.sqlite`
  and iCloud slot) and optional metadata export before the two-word check;
  three-step intro list; tab bar hidden in the sub-flow; first four letters
  of each word accepted; metadata row only with user-added data. Plan and
  review record: `Features/Wallet_Deletion_Export_Step.md`. Still owed to
  the deletion set's Device stage: the two-device half (override route
  shows the step; a demoted device exports the newer slot copy). Also from
  the same session: swipe-down guard on the slider sheet during the wipe
  (§9.1, DECIDED and applied, not device-run). Later the same day: the
  four-letter rule was removed again (Christoph: hidden shortcut reads as a
  broken check), whole-word matching restored, scoped suite green; and the
  verification-screen autocomplete item was planned and declined (entry
  above).
- [x] **Two-device on-device verify of the deletion override — DONE
  2026-09-26** (Christoph, two linked devices, against the 2026-09-25 build
  with the recency gate, pre-wipe recheck and seed-last ordering): the flow
  "works much better". Individual scenarios below were not reported
  one-by-one, so treat the checklist as passed-in-aggregate rather than
  ticked line by line.
- [x] **(superseded checklist, kept for reference)** two-device verify of the
  deletion override (code landed 2026-09-24, contract rule 24). Check, with two
  linked devices: (a) Linked Devices and the delete screen agree on how many
  other devices hold the wallet, and the delete screen *names* them; (b) delete
  on device B, then on A within the KVS propagation window — A still takes the
  local-only path (correct) but now names B as the blocker and offers "Delete
  from the account anyway…"; (c) taking the override with the acknowledgement
  toggle wipes the seed, KVS hash, network config, backups and CloudKit rows,
  and a reinstall lands on **onboarding**, not a read-only activity screen;
  (d) a mirror-only ghost renders as "Unrecognized device" in Linked Devices
  rather than being invisible; (e) the fresh-secondary launch logs
  "🔒 Read-only: this device is registered as a secondary", not "🛑 Blocked …
  indicates demotion".
- [x] **The wallet could not be deleted from the account, and every reinstall
  re-adopted it — FIXED 2026-09-24** (found 2026-09-23 immediately after the
  rule 23 fix; unrelated to it). Deleting the wallet on device B and then on
  device A a minute later took the **local-only** path on *both* — device A's
  delete dialog still said "other devices will keep access" — so
  `clearEverywhere()` never ran and the seed, KVS hash, network config,
  backups and CloudKit rows all survived. Every later reinstall then found the
  seed and the hash, adopted the wallet, and (per the create/import-only claim
  policy) registered non-primary, landing on a read-only activity screen.

  Scope taken: the reduced S7 (blocker disclosure + informed override), not the
  full S7 build. The store ordering was left alone — it is correct, and the only
  safe way out of a block it creates is a user override. Five defects, worst
  first:

  1. **The last-device check loses to KVS lag** — mitigated, not "fixed", and
     deliberately so. `hasOtherActiveDevices(walletHash:)` still consults the
     KVS mirror before SwiftData, because a joining secondary reading the slower
     store would wipe the shared seed. What changed is that the block is now
     escapable: `includesCloudData(strategy:overrideConfirmed:)` makes an
     explicit, acknowledged override the *only* route from `.localOnly` to a
     full wipe, and `DeletePermanentlyConfirmationView` gates it on a
     "I have my recovery phrase written down" toggle. `hasOtherActiveDevices`
     is now a thin wrapper over the new `otherDeviceReport(walletHash:)`.
  2. **The two surfaces disagreed, which made it undiagnosable** — fixed.
     `otherDeviceReport(walletHash:)` merges both stores into one value that
     marks each blocker `.registry` or `.kvsOnly`, and every surface reads it:
     the delete screen names blockers (or says it couldn't check — the
     third state that was derived-work item 12), and Linked Devices renders
     mirror-only entries as `UnsyncedDeviceRow` instead of hiding them. Linked
     Devices also gained the **wallet-hash scoping** the deletion decision
     always had (derived-work item 10's display half).
  3. **A phantom primary was invented** — fixed. `WalletState`'s device name is
     now `String?`; `SecurityService.swift:243` and the second site,
     `lookupPrimaryDeviceName` (which fed the *rejoin* screen, so this was
     user-visible, in hardcoded English inside localized copy), return nil for
     a zero-primary account. `RejoinWalletView` has copy for it.
  4. **Self-inflicted demotion** — fixed, and it was worse than "misleading
     log": **every** write of `device_<id>_isPrimary` in the codebase targets
     the writer's own device, and promote/demote act only on the current device,
     so layer 2's cross-device demotion had *no reachable trigger* — its own
     registration write was the only thing it ever fired on. A local
     `device_<id>_selfWroteIsPrimary` breadcrumb (written at the single new
     choke point `writeOwnPrimaryFlag`) now distinguishes the cases.
     `MirrorPrimaryVerdict` deliberately has no "demoted by another device"
     case, because nothing can currently tell us that.
  5. **`unregisterCurrentDevice` generated permanent ghosts** — fixed; not in
     the original write-up. The mirror cleanup sat inside
     `if let registration = try? fetch(...)`, with no else, so a device whose
     CloudKit row hadn't imported yet (fresh adopt), had been collapsed by
     `dedupeOwnRecords`, or was unreadable deleted its wallet and left its
     mirror entry behind **forever** — and since the mirror is what the deletion
     decision reads, that ghost blocks every *remaining* device's full wipe, and
     each reinstall of that device re-writes it. Now cleared unconditionally and
     across every wallet hash (`mirrorKeys(forDeviceId:in:)`), which also kills
     the row-hash-vs-account-hash mismatch case.

  Note the device ID survives app deletion (local keychain, non-synchronizable
  — Apple documents that such items don't migrate, but they do survive an app
  delete/reinstall on the same device), so a reinstall is the *same* device to
  the registry while its UserDefaults tombstone is gone. The silent
  re-adoption half is left to the explicit device-linking proposal
  (`Multi_Device_Design.md`, cross-cutting section after S13) on purpose:
  strengthening the tombstone here would build that twice.
- [x] **Override offered on a healthy two-device account — FIXED 2026-09-24**,
  same day, found by the two-device verify below. `showsOverrideOption` was
  `deletionStrategy == .localOnly`, and `.localOnly` is the verdict whenever
  *anything* blocks — including one live, correctly-registered primary. So the
  delete screen named the primary correctly and then offered to wipe the account
  anyway, directly beneath. Now `WalletDataCleanupService.shouldOfferOverride(strategy:report:)`
  requires the block to be doubtful: a mirror-only blocker, a stale row the
  mirror keeps alive, or an unreadable registry. `OverrideAvailabilityTests`
  pins it, including that offering the override and *confirming* the wipe stay
  independent decisions. Not reproducible on a re-test, probably because the
  option sits below the fold on that scrolling screen — the condition itself was
  unconditional, so treat the fix as pinned by tests rather than by observation.
- [x] **Local-only deletion destroyed every tag and contact assignment in the
  account** — FIXED and **two-device verified 2026-09-23** (contract rule 23):
  after deleting the wallet on the secondary, the primary kept its activity
  list *and* its tag/contact assignments. Found on the same two-device verify:
  deleting on the secondary blanked the primary's activity list. Third instance
  of the rule 19/21 fault class — a device-scoped action destroying account-scoped state,
  one call after the strategy-aware service did the right thing.

  *Cause.* `WalletDataCleanupService` correctly skips all cloud data for
  `.localOnly`, but `DeleteWalletSettingView.swift:215` then calls
  `walletManager.deleteWallet()`, which takes no strategy and ran
  `resetManagerState()` → `clearTransactionModels()` (deleting every
  `PersistentTransaction`) and `resetBalancesAndDeletePersisted()`. Those
  models are CloudKit-mirrored (`SwiftDataHelper.swift:49-51`,
  `cloudKitDatabase: .private`), so the deletes replicated account-wide.
  Transactions returned on the primary's next refresh (re-upserted from bark
  movements — verified on device), but `PersistentTransaction` cascades to
  `TransactionTagAssignment` **and** `TransactionContactAssignment`
  (`PersistentTransaction.swift:49, 53`), and those are unrecoverable: bark
  knows nothing about tags. Balance cache rows went too — invisible on a
  primary (reads bark live), 0 balance on another read-only device.
  `closeWallet()` shared the same reset and would have done the same while
  deleting nothing; it has no callers today.

  *Fix.* `resetManagerState()` is in-memory-only and uses
  `BalanceService.resetBalancesInMemory()`, which had existed unused since the
  service was written. Both row-deleting methods were removed outright rather
  than gated, so no future caller can reintroduce this; the cleanup service
  already deletes both on a full wipe, and it runs first, so nothing is lost.
  `TransactionDeletionBlastRadiusTests` pins the cascade. The wipe-coverage
  test could not have caught this: it asserts the cleanup service's declared
  lists, not strays in other files.

  *Accepted behaviour change:* the rows now stay after a local-only delete, so
  if any transient screen renders the activity list before routing to the
  rejoin screen it shows the account's transactions instead of an empty list.
  Not observed on the verify; the deleting device routed to the rejoin screen
  as rule 20 requires.
- [x] **Shared network config deleted by local-only deletion — FIXED
  2026-08-20**: found by the first two-device verify — deleting the wallet on
  the primary cleared the iCloud KVS network config, stranding the secondary
  on default-mainnet (signet db refused to open; looked like total data
  loss). `NetworkConfigPersistence.clear()` split into `clearLocal()` /
  `clearEverywhere()` (cleanup-service-owned, strategy-scoped); wallet
  initialization now recovers a missing config from iCloud before first open;
  `SharedStateWipeCoverage` inventories shared keys with deletion scopes.
  Contract rule 21.
- [x] **Tombstone KVS-transient fix — DONE 2026-08-20**: a missing KVS hash
  clears the tombstone only when the keychain corroborates with a definitive
  `.notFound`; seed-still-present or unreadable keychain keep the rejoin
  route. Tested in `TombstoneRoutingTests`.
- [x] **Second mnemonic-deletion site removed — 2026-08-19**:
  `BarkWalletFFI.deleteWallet()` deleted the synchronizable seed on every
  deletion (including local-only), defeating the 2026-08-12 strategy fix
  account-wide. FFI now deletes files only; `SecurityService`'s duplicate
  (and incomplete) wipe implementation deleted. Launch contract rule 19.
- [x] **Pending send metadata missing from the full wipe — fixed 2026-08-19**:
  `PendingPaymentMetadata` / `PendingTagAssignment` were in the schema but not
  the wipe; found by the new wipe-coverage inventory (`WalletWipeCoverage`,
  asserted by `WalletDeletionRejoinTests` against
  `SwiftDataHelper.appSchemaModels`).
- [x] **Fail-safe direction of `getDeletionStrategy()`'s error fallback —
  DECIDED + DONE 2026-09-21**: an unreadable registry now resolves to
  `.localOnly`. Extracted as the pure
  `WalletDataCleanupService.deletionStrategy(for:)` over an
  `OtherDeviceEvidence` enum, so `.noneFound` is the *only* input that can
  reach the destructive strategy — pinned by `DeletionStrategyTests`,
  including a test that fails if a newly added evidence case defaults to
  full wipe.
- [x] **Full wipe offered to a non-last device (CloudKit lag) — FIXED
  2026-09-21**: found by a claims audit of `Multi_Device_Design.md`, never
  observed in the field. `hasOtherActiveDevices()` read only the
  CloudKit-backed SwiftData registry, so a secondary that asked before the
  primary's record was imported (seconds to never, when offline) was told it
  was the last device — "Delete Everything" would then have removed the
  synchronizable seed account-wide. Now `hasOtherActiveDevices(walletHash:)`
  consults the fast KVS mirror first (previously written on every
  registration and read by nothing), is scoped to the wallet hash on both
  sides, and answers "others exist" when the hash is unknown.
  `unregisterCurrentDevice()` now clears its KVS entry too, as
  `unlinkDevice()` always did — otherwise a local-only delete would leave a
  ghost that blocks every future full wipe. Tests: `KVSDeviceRegistryTests`.
  282/282 green on iOS. **Not yet on-device verified** — folds into the
  two-device verify below (add: delete on a freshly joined secondary while
  CloudKit is still importing → must say "Delete from This Device").

## Exits
- [x] **Fresh-import live activity respawn — on-device verified 2026-08-13**:
  importing a wallet whose exit already completed spawned a "Move complete
  5/5" activity because (a) bark replays finished exits through the state
  machine on a fresh DB so they read as in-flight for ~2s, and (b)
  `endLiveActivity` froze the pre-chain 5-step estimate instead of the real
  6-step total. Fix: `recreateMissingActivities` now runs only after the
  launch `checkAndProgressExits` pass (reattach still immediate), and
  `endLiveActivity` recomputes step totals from final statuses. Verified:
  re-import produced zero `[LiveActivity]` log lines; check-in reminders
  were cleared instead of armed-then-cancelled.

## VTXO Refresh (guiding doc: `Features/Refresh_Deduplication.md`)
Diagnosed 2026-09-21: three writers (auto service, manual UI, bark daemon)
schedule refreshes from overlapping pools with no "already being refreshed"
exclusion; balance card shows "Refresh now" during an ongoing refresh. Bark
facts verified at the bark-0.7.1 tag (our 0.24 bindings). Approved and
implemented 2026-09-21 (`RefreshExclusion` unit-tested 9/9, mobile build
green):

- [x] **Phase 2 — Guard C — done 2026-09-21**: `vtxoIdsBeingRefreshed()`,
  `RefreshExclusion` pure filter (+ near-expiry safety valve), exclusion in
  both service paths, `pendingRoundInputVtxos()` adopted; debug
  `VTXOListView` force-refresh deliberately left direct (see doc).
- [x] **Phase 3 — balance card — done 2026-09-21** with one recorded
  deviation: the "Refresh now" side is as specified; "Refreshing" still keys
  on `hasActiveRefresh` (movement-only) because it's a sync property and the
  round-input half needs an await (doc §3.1).
- [x] **Phase 4 — piggybacks — done 2026-09-21**: refresh stats only on
  actual schedules; notification auth prompted only while undetermined.
- [x] **Phase 5 — upstream + doc corrections — done 2026-09-21**: feedback
  doc §2.7 / ask 18; `Exit_Refresh_Coordination.md` facts 7+8 + two
  corrections (cancel path, `hasActiveRefresh` coverage).
- [x] **Manual-refresh outcome — done 2026-09-21**: `ManualRefreshOutcome`
  so the modal stops reporting success for the `isChecking` skip;
  `refreshVTXOsManually()` throws on a missing service.
- [x] **"Time to Refresh" reminder fired ~4x early on signet — fixed
  2026-09-27, device-verified same day**. `scheduleNextRefreshNotification`
  converted blocks to seconds at 150 s/block for any non-mainnet network;
  bitcoin signet runs ~10 min/block like mainnet (measured 10.8 min/block
  against mempool.space for 2026-09-26/27; the 2026-09-26 field log scheduled
  for block 323884 at "4.8 h out" and the chain hadn't reached it 18 h later).
  Because the app reschedules on every launch, the premature reminder
  repeated. Now uses `BlockTimeFormatter.secondsPerBlock` (600, same as the
  expiry UI) and recomputes on every foreground return
  (`checkAndRescheduleAfterForeground`, wired in `ArkeMobile.swift`). Not
  related to uninstall/reinstall churn — iOS drops pending local
  notifications on uninstall and in-app deletion cancels them.
- [x] **Hourly auto-refresh check silently skipped after 60 s — fixed
  2026-09-27** (found alongside the above; code-level, not seen in a log).
  `WalletCacheManager.getEstimatedBlockHeight()` read `blockHeight.value`,
  which is nil once the 1-minute cache expires, so the synchronous
  `estimatedBlockHeight` the hourly check and the reminder scheduler used
  was nil unless something had fetched the height in the last minute →
  "Missing required data … skipping". It also extrapolated by the Ark round
  interval instead of block time. Now extrapolates from the last *known*
  height at 600 s/block, and both service paths use the async
  `getEstimatedBlockHeight()` which refetches on expiry.
- [x] **Demotion left the refresh reminder pending — fixed 2026-09-27**:
  `resetManagerStateForMigration()` now calls `cancelScheduledNotification()`
  like the deletion path.
- [x] **Stale unified-transaction merge — fixed 2026-09-21**:
  `refreshAfterVTXOChange()` refetched the Ark-only service while every
  reader goes through `unifiedTransactionService.allTransactions`, a stored
  merge written only by `performRefresh()`. Guard C's primary signal was
  therefore inert after an auto-schedule, and the card only updated on sheet
  dismissal. Now calls `mergeTransactions()`. Affected all six callers, not
  just refresh.
- [x] **Read-your-own-writes on the post-write refetch — fixed 2026-09-21**:
  `refreshTransactions()` joins an in-flight dedup task, so a fetch started
  before the write could satisfy the call. Added
  `TaskDeduplicationManager.executeFresh` (drains, then fetches fresh — not a
  bypass, because the upsert awaits mid-loop and can't run concurrently with
  itself) and `TransactionService.refreshTransactionsAfterWrite()`.
- [x] **`execute` clobbered `executeFresh`'s registration — fixed
  2026-09-24** (found in review): when `executeFresh` drained an
  `execute`-created task and took over the key, the drained task's creator
  still removed the key unconditionally on completion — so an `execute`
  arriving while the fresh task ran found no key and started a **concurrent
  duplicate**, the exact double-upsert hazard the drain prevents (and the
  stale generation left behind cascaded the clobber onto the next taker).
  Both `execute` variants now remove the key only if it still holds their own
  task (Task identity `==`). Mutation-verified by
  `executeJoinsFreshTaskAfterDrain` (failed before the fix, passes after).
- [x] **Error paths refetch — fixed 2026-09-21**: bark writes the Pending
  movement before server registration (F1), so a throw could leave the app
  blind to it. Both scheduling paths refetch before propagating, scoped to
  the scheduling call so offline checks don't refetch hourly.
- [x] **`unusable_inputs` no longer reads as failure — fixed 2026-09-21**:
  mapped to `ManualRefreshOutcome.alreadyIssuedByServer` → "Already
  refreshing"; auto path stops setting `lastError`.

## Startup & Initialization
- [x] **Import — split into a recovery-phrase screen and a backup-file
  screen** — DONE 2026-11-13 (COMMITTED 9d89200..44fdab8). BUILT and simulator-checked 2026-11-12 (numbered grid,
  suggestions, unique-prefix completion, checksum pre-check through the
  binding, backup file as the default path with Skip + alert, Paste).
  Device-checked 2026-11-13 by Christoph: mainnet import with the exported
  file (log reviewed), a phrase-only import, and a backup file from
  another phrase (mismatch alert shown). Plan:
  `Features/Import_Screen_Split.md` §10, §13.
- [x] **Seed-recovery scan never runs on import** — fixed and field-verified:
  single `Wallet.open(createWithoutServer:)` shipped
  (`BarkWalletFFI+WalletCreation.swift`); imports on 2026-08-13 show the scan
  running and completing (`Seed recovery finished … complete=true`).
- [x] **`LaunchSequence` extraction** (done 2026-08-14):
  `ExitProgressionService.start()`'s ordered steps (reattach → first check →
  recreate → reminders) live in `LaunchSequence` (`ExitProgressionLogic.swift`)
  with injected effects and an order-pinning test
  (`LaunchSequenceTests/launchOrderIsPinned`); contract rule 8 now enforced.
- [x] **Import wipe-and-reopen retry decision extracted** (done 2026-08-14):
  `ImportRecoveryLogic` in `BarkWalletFFI+WalletCreation.swift`, decision
  matrix pinned by `ImportRecoveryLogicTests` (contract rule 2).
- [x] **The wallet can run a whole session on the wrong network** — FIXED
  2026-09-23 (contract rule 22), **both branches verified 2026-09-24**. Step 0-pre is
  now `WalletManager.reconcileNetworkConfigBeforeWalletOpen()`: it syncs from
  iCloud and re-applies the account's network to the wallet object on every
  path that opens the wallet — `performInitialization` and the background wake
  in `WalletManager+Notifications` — and skips entirely when the wallet is
  already open, because create/import save locally and mirror to iCloud
  asynchronously (syncing there would overwrite the newer local value and
  re-point a live wallet). An unresolvable cached id yields `.noUsableConfig`,
  never `load()`'s mainnet fallback. `hasSavedConfig()` is gone — its "no local
  config" framing was the bug. Decision covered by
  `NetworkConfigReconciliationTests` (8 cases); 309/309 mobile, macOS builds.

  **Fresh-install re-apply VERIFIED on device 2026-09-23.** A reinstall joining
  an existing signet account logged, in order: `No saved config found, using
  default: Bitcoin Mainnet` → `Synced network configuration from iCloud: signet
  (was none)` → `🌐 Network config mismatch before wallet open — wallet was
  built on Bitcoin Mainnet, account says Bitcoin Signet; re-applying` →
  `Updating network configuration to: Bitcoin Signet`, and a later pass logged
  `🌐 Network config in sync before wallet open: Bitcoin Signet`. No mainnet
  database was created. A signet import on the primary also completed normally,
  which exercises the skip-when-open guard without proving it by log.

  **Skip-when-open guard VERIFIED on a fresh simulator 2026-09-24** (erased
  iPhone 18 Pro, iOS 27.0, app installed via `simctl`, no debugger attached).
  Creating a signet wallet logged, in order: `Network configuration saved:
  Bitcoin Signet (ID: signet)` → `initialize() CALLED` from
  `MainView_iOS.swift:169` → `Starting initialization...` → `🌐 Network config:
  wallet already open on Bitcoin Signet — leaving it alone` → `Device is
  primary` → `Wallet already open`. Exactly one reconcile-branch line in the
  whole session: no `.reapply`, no `.inSync`, no `.noUsableConfig`. Relaunching
  then logged `Network config loaded: Bitcoin Signet` → `route=wallet` → `🌐
  Network config in sync before wallet open: Bitcoin Signet` → `wallet exists on
  Bitcoin Signet`, so the chosen network survived and the *other* side of the
  guard (wallet not yet open → `.inSync`) is covered too. Both remaining
  sub-checks done; the item is closed.

  Note on the `<private>` worry: network names rendered **in full** on the
  simulator with no debugger attached, read via
  `xcrun simctl spawn booted log show --last 15m --info --debug --predicate
  'subsystem == "GBKS.Arke"'`. Simulator log reads don't redact private data, so
  the concern applies to *physical-device* logs only. The suggestion to mark
  those four interpolations `privacy: .public` (as ~10 other files already do
  for non-sensitive diagnostics) still stands on its own merits — undecided, not
  done. Beware: `log show` omits `info`-level lines unless `--info --debug` is
  passed; without them this check silently shows nothing.

  A stale-but-present local config takes the same `.reapply` branch as the
  2026-09-23 device verify and is covered by the unit tests; it's only
  reproducible by hand on macOS (edit the container plist after
  `killall cfprefsd`).
  Original write-up:
  Two observations on the second iPhone, 2026-09-23:
  1. *Stale local config.* The device had `mainnet` in UserDefaults while iCloud
     said `signet`. `BarkWalletFFI` was built on mainnet at
     `WalletManager.init`; `syncFromiCloud()` later corrected the cache and
     posted `networkConfigDidSyncFromiCloud` — which **nothing observes** — so
     the correction only took effect on the next launch.
  2. *Fresh install (wallet deleted, app deleted, reinstalled).* No local config
     at all, so `performInitialization()`'s step 0-pre recovery
     (`WalletManager.swift`, contract rule 21) should have fired. It didn't:
     its guard is `!hasSavedConfig()`, and MainView's `.task` →
     `syncFromiCloud()` had already written signet into UserDefaults seconds
     earlier, so the guard read false and skipped both the sync *and* the
     `wallet?.updateNetworkConfig(recovered)` that fixes the wallet object. The
     recovery path is disarmed by the very sync that fetched the value. Tell:
     the `⚠️ No local network config` warning never prints, and the session
     fetches `mempool.second.tech/api` (mainnet, height 968278) instead of
     `esplora.signet.2nd.dev`.

  Read-only devices get off lightly — they never open the wallet, so no mainnet
  db is created. **On a primary device the same race opens bark on the wrong
  network**, and the next launch (cache now corrected) hits the network-mismatch
  refusal that looked like total data loss in the 2026-08-20 incident.

  Direction as implemented: reconcile before *every* open and never after,
  rather than "unconditionally" — the create/import-then-`initialize()` flow
  runs with the wallet open and a local config newer than iCloud's, where an
  unconditional sync would have reintroduced the same wrong-network db from the
  other direction. Relates to the network-mismatch self-heal item under Wallet
  Deletion & Device Registry. The explicit device-linking gate below would
  retire this patch rather than inherit it.

## Background Execution
See `Features/Background_Execution.md` (Phase 1 done, soak running).

### 0xdead10cc watch — answered 2026-11-02
- [x] **0xdead10cc kills: watch Organizer for build 25+ signatures — 2026-11-02**:
  the Tier 2 item asked for absence over a week of wakes; the answer is
  presence. Queried as TestFlight (`is_beta`), the feed holds five signatures
  (builds 21–26, 2026-08-14 to 2026-10-28) and every one is `RUNNINGBOARD
  0xdead10cc`, as is Christoph's own iPhone 17 report of 2026-10-27 (build
  26, CloudKit mirroring export mid-commit at suspension). Neither of the two
  sites wrapped on 2026-09-24 reappears; the new holders are the balance
  persist, CloudKit's own export, and `Arke_mobile.init` on system-initiated
  launches. Closed as answered; the fix work stays open in Tier 0 and the
  evidence table lives in `Features/Background_Execution.md` §4.

### Background runs are being killed for holding a store lock (0xdead10cc)
Found 2026-09-24 in Apple's TestFlight crash data (Xcode Organizer /
`GetTopCrashIssues`), not from the field reports or the journal. **Two of the
three crash signatures on build 23 are the same kill**, one device each:

- `Termination Reason: RUNNINGBOARD 0xdead10cc` — the process was suspended
  while holding a file or SQLite lock, so the system killed it outright.
- **2026-09-17, 1.8s into a background launch** (iPhone16,2, iOS 27.0): main
  thread blocked in `open()` inside `BarkWalletFFI.getWalletDirectory()` — the
  `.test` writability probe — while another thread ran CloudKit's
  `PFCloudKitMetadataModelMigrator` holding a SQLite connection. The probe ran
  on *every* `BarkWalletFFI.init`, which happens inside `App.init()`.
- **2026-09-16** (iPhone18,1): main thread in SwiftData `DefaultStore.save` from
  `DeviceRegistrationService.registerCurrentDevice`.

Why it matters for the release: a killed background run doesn't finish its
pass, so the wake silently achieves nothing — and this release has the relay
sending auth wakes on its own, raising wake frequency. The journal records the
wake but no completion row, which reads as "never granted" rather than "killed".

- [x] **Probe write removed from the launch path — 2026-09-24**:
  `getWalletDirectory()` no longer writes-and-deletes `.test` when the
  directory already exists (it still probes right after creating one, which
  happens once). Strictly less main-thread file I/O in `App.init()`.
- [x] **Task assertion around the exposed writes — 2026-09-24**: new
  `withBackgroundActivityAssertion(_:operation:)`
  (`Shared/Services/BackgroundActivityAssertion.swift`) wraps
  `registerCurrentDevice` (whole pass: save, devices reload, primary
  reconcile) and the headless `openWalletIfNeeded()` in
  `refreshRelayAuthInBackground`. Best-effort by design — a refused assertion
  runs the work unprotected, as before. No-op off iOS.
- [x] **BGTask grant frequency**: ~~evaluate soak results~~ answered from the
  relay side 2026-09-17 (124/151 mailboxes expired — not often enough); the
  `trigger` field on `/v1/register` now measures it server-side per wake path.

## Bark 0.23 Migration (minimal pass shipped 2026-09-08)
Guiding docs: `Migrations/Bark-0.19.0-to-0.23.0/`. Shipped: recompile,
`vtxoLifetime` migration, `UInt16` config-read widening, `stopDaemonWait()`
in all shutdown paths. Deferred adoption (see plan §2.2-2.4, §Phase 3):

- [x] **Update `Bark_Bindings_Unadopted_API.md`** for the 0.23 surface —
  done 2026-09-17 as a catch-up section during the 0.24 bump (baseline now
  v0.24.0).

## Bark 0.26 Migration (Track A built 2026-10-25; device + TestFlight pending)
Guiding docs: `Migrations/Bark-0.25.0-to-0.26.0/`. Built: 21 compile fixes,
`vtxoSwept` folded into cancelled (`isCancelled` now covers `.canceled` and
`.vtxoSwept`), four new balance fields with bark's total and the card's
`heldSat`, bark logger `redactMessages: false`, `OnchainWallet.initialScan`
after both import branches; `ArkBalanceTotalsTests` (6) and the swept pin
test; adversarial pass with two confirmed findings fixed (ledger
2026-10-25). The open release entry stays under Tier 4 "Bindings adoption"
until the device scenarios and the users' procedure are done. Closed here:

- [x] **0.25: `ExitClaimTransaction` included-ids gap** — answered upstream
  in v0.26.0 (`vtxoIds` / `skippedVtxoIds`, feedback ask 19) on 2026-10-25;
  the app-side adoption is the Tier 4 "0.26 Track B — claim link" entry.
- [x] **`initialScanOnchain(birthdayHeight:)` on import** — adopted
  2026-10-25 in `BarkWalletFFI.importWallet` for the seed-only and the
  backup-file branch (no UI state; the import view already blocks on the
  scan). Remaining halves filed separately: the launch-time iCloud restore
  path (Tier 1 Data safety) and a "scanning" import state (Tier 3).


## Bark 0.25 Migration (shipped 2026-09-26)
Guiding docs: `Migrations/Bark-0.24.0-to-0.25.0/`. Shipped: `drainAll`
plumbing (always `false`; empty-ids guard in `ExitClaimSequence`),
`mailboxAuthorization(expirySecs:)` with 30-day tokens
(`RelayRegistrationService.mailboxAuthorizationExpirySecs`), persisted relay
registration state + mid-life renewal rule (`needsRenewal` / `renewalDate`)
+ foreground trigger, `LightningReceive.amountSats` optional handling.
Open:

- [x] **On-device: first registration after the update — verified 2026-09-26**
  (Christoph, iPhone, signet): first run registered; second run's post-init
  path logged "Skipping relay registration (trigger: foreground) -
  authorization not yet due for renewal" and made no relay call; X-Ray shows
  "Relay auth expires" 30 days out and "Next auth renewal" 15 days out
  (log: `Docs/debug_logs.txt`, line 1120).
- [x] **Xcode Docs exclusion for the new Migrations folder — done 2026-09-26**
  (Christoph, Xcode UI): the four 0.25 doc files are excluded from
  ArkeDesktop's flat Docs copy (`project.pbxproj`).


## Bark 0.24 Migration (shipped 2026-09-17)
Guiding docs: `Migrations/Bark-0.23.0-to-0.24.0/`. Shipped: recompile +
`vtxoKeyGapLimit: nil` (gap limit 50 → 250 by design), widened
`foreign`-ids recovery retry (`ImportRecoveryLogic.retryPasses` +
`retryRecoveries`, `maxVtxoKeyGapLimit()` = 100_000), 4 new
`ImportRecoveryLogicTests`. Deferred:

- [x] **On-device import smoke of the widened retry** — done 2026-09-17:
  Christoph ran a seed import on device same day as the bump; import worked.
  (Log-line inspection of the per-pass retry outcomes wasn't part of the
  pass; revisit only if a foreign-VTXO case ever surfaces in the field.)


## BDK Transaction Reader Removal
Plan in `Features/BDK_Transaction_Reader_Removal.md` (planned 2026-08-12,
no code yet). Enabled by `OnchainWalletProtocol.transactions()` in the new
bindings.

- [x] **Phase 0**: A/B diagnostic PASSED 2026-08-12 (imported signet wallet
  with completed exit): 5/5 txid match, all nets/fees/heights identical;
  CPFP-fee-nil risk disproven (bark reports exact fees, even for receives).
  Findings folded into the plan doc (§3.2 net-sign derivation, §5 notes:
  post-import one-sync lag; claim tx outside descriptors unlinked — pre-
  existing; imported CPFP children origin=Block → never movement-linked).
- [x] **Phase 1**: DONE 2026-08-13 — history now comes from
  `onchainWallet.transactions()` via `OnchainTransactionMapper` (net-sign
  classification, raw-tx output-sum parser) with Esplora block-timestamp
  resolution (`BlockTimestampService`; `ConfirmationTime.timestamp` is now
  optional and entities keep a resolved timestamp when a refresh lacks one).
  Phase 0 diagnostic removed. 19 new unit tests green.
- [x] **Phase 1 defect — first render after fresh import shows 0 onchain
  txs**: FIXED 2026-08-13. (a) `WalletManager.refresh` now awaits
  `addressService.loadAddresses()` (which reveals index 0 on a fresh
  import) before the parallel service group, so the first onchain sync has
  something to scan; (b) `getOnchainTransactions()` loops sync+fetch via
  `OnchainHistorySyncer.syncUntilStable` (repeats while the txid set
  changes, cap 5 rounds, seeded with the previous fetch's txids so steady
  state costs one sync; reset on wallet shutdown). 5 new unit tests.
- [x] **On-device verify of Phase 1 + discovery fix**: PASSED 2026-08-13 —
  fresh seed import shows the full history on first Activity render, no
  pull-to-refresh needed.
- [x] **Stale balance overcount after fresh import**: FIXED 2026-08-13 —
  the parallel balance read raced the discovery walk and captured bark's
  transient mid-walk overcount (289,848 vs 143,041; a change output looks
  unspent until its spending tx is discovered). The refresh task group now
  re-reads the onchain balance (`refreshOnchainBalance()`, local state, no
  network) right after the onchain history fetch stabilizes. On-device
  verified 2026-08-13: balance settles without a manual refresh.
- [x] **Phase 2**: DONE 2026-08-13 — no shadow BDK wallet at startup (the
  three background full scans on create/import/open are gone). Renamed to
  `BDKFeeEstimator`, created lazily by `ensureFeeEstimator()` on the first
  send-flow fee estimate (fresh DB → one-time full scan), cleared at wallet
  shutdown. Light verify: open the send screen with an onchain source and
  confirm the fee preview + max-send still work (first use pays the scan).
- [x] **Feedback doc**: updated 2026-08-13 — §2.5 marked mostly resolved
  (block time on `BlockRef` remains), new §2.5b estimate/drain ask, §2.6
  extended with the seed-import invisible-funds case, pagination noted
  under Priority 3, summary table rows 7/7b/7c.


## Payments / Send
- [x] **`PaymentRequestInfoBanner` removed 2026-09-27** as dead code (defined,
  never referenced); its only string key `action_clear_payment_request`
  becomes an orphan the next catalog re-extraction prunes. Git history:
  `Shared/Views/Send/PaymentRequestInfoBanner.swift`.


## Payments / Receive
- [x] **Invoice creation feedback on slow networks — COMMITTED 81900a9,
  device-verified 2026-10-01** with Network Link Conditioner (the slow path).
  The failure path was not reached because the test didn't wait for bark's
  timeout; see the timeout item below. On a bad connection the iOS receive form gave
  no response to the checkmark for several seconds. `isGeneratingInvoice`
  and `invoiceError` were never read on iOS, so failures were silent too.
  Now the QR sheet opens right when the checkmark is tapped and shows "Creating
  Invoice..." in the QR's place. On failure it offers Try Again or Share
  Addresses Instead. Share stays disabled until the invoice exists. Repeat
  taps are ignored, and a late answer to a closed request is discarded
  (`invoiceRequestID`). The post-invoice `sync()` (added 976e488 with
  `LightningClaimService`) now runs in the background and can no longer throw
  away a valid invoice.

## Fiat Rates (guiding doc: `Features/Fiat_Rates.md`)
Phase 1 (client + cache + triggers + X-Ray section) shipped 2026-09-28,
19/19 unit tests, live-server check passed. Nothing user-facing shows fiat
yet, by design.

- [x] **Phase 2 — currency setting — built 2026-09-28**: `CurrencySettingView`
  (Shared, modelled on `ThemeSettingView`), `FiatCurrencyPreference`
  (stored → locale currency if cached → USD; 5 tests), `fiatCurrencyKey`,
  General-section row "Currency — Currently: USD". Owed: on-device look.
- [x] **Credit placement — decided 2026-09-28**: the "Rates by Exchange Rate
  API" link lives in the picker's footer; no About screen.
- [x] **`LightningInvoiceSheet_iOS` / BIP-21 read the unit-format amount as
  a sats string — FIXED 2026-09-29** in the fiat-input groundwork: the
  whole receive chain now passes `amountSats: Int?` from
  `ReceiveViewModel`. Under a decimal unit format the amount used to be
  dropped from every payment link and shown raw on the sheet.
- [x] **On-device look at X-Ray section and currency picker — done by
  Christoph 2026-09-28**, looked good.
- [x] **Lightning invoice limit mismatch — FIXED 2026-09-29**: both the
  keypad cap (was 1 BTC) and the view model cap (was 0.1 BTC) now derive
  from the server's advertised `maxVtxoAmount`; neither number had a
  technical basis (see `Features/Fiat_Rates.md` §7 step 2). Refused keys
  now give a warning haptic.

## Desktop Parity
See `Features/Desktop_Parity.md` (onboarding, settings, launch/registration
done).

- [x] **ArkeDesktop duplicate-doc-basename build break — FIXED 2026-09-21**
  (commit `834a1f4`), re-verified green 2026-09-24:
  `xcodebuild -scheme 'Arké' -destination platform=macOS` builds. ArkeDesktop
  flat-copies `Docs/` into `Contents/Resources`, so duplicate basenames
  collide; `Docs/Migrations/Bark-0.19.0-to-0.23.0/` and
  `Docs/Migrations/Bark-0.23.0-to-0.24.0/` (8 files) plus the review playbook
  were never added to the ArkeDesktop `membershipExceptions` list, unlike the
  other five migration folders. Still open as a process item: add a
  Migrations-folder exclusion step to the bindings-bump checklist so the next
  bump doesn't repeat it (third occurrence of this break). **Superseded by
  the item below** — a folder-level exclusion makes the per-bump step and
  the unique-basename rule unnecessary.
- [x] **Docs out of every target — DONE 2026-09-27** (decided by Christoph:
  "it's just documentation, there is no code there"). What actually
  happened, in order: (1) Christoph ticked ArkeMobile on the `Shared`
  synchronized folder; Xcode deleted the 313-entry Mobile inclusion list and
  attached Shared to the target — Mobile now gets every Shared file
  automatically, same as Desktop (ArkeWidgets stays opt-in with its 3-file
  list). (2) `git mv Shared/Docs Docs` moved all 229 docs to the repo root,
  outside any synchronized folder, so they belong to no target; Xcode pruned
  all 213 stale `Docs/...` entries from the Desktop exception list by
  itself. (3) Mobile build green via Xcode; Desktop build NOT run at the time — it
  turned out broken, see the ActivityKit item below. (4) All `Shared/Docs` path references rewritten to
  `Docs` (11 Swift comments, 19 docs, assistant memory). The unique-basename
  rule and the per-bump Migrations-exclusion step are retired
  (`Documentation_Inventory.md` updated). Pre-check: nothing in Docs is
  bundle-loaded at runtime.
- [x] **Desktop build broken by e744bb6, FIXED same day (2026-09-27) — `'ActivityAttributes' is
  unavailable in macOS`** at `Shared/Models/ExitProgressActivityAttributes.swift:15`.
  Cause: when Xcode rewrote the project after the Docs move it dropped the
  ArkeDesktop "Exceptions for Shared" set *entirely* — not just the 213 Docs
  entries but also its two other entries, `Models/ExitProgressActivityAttributes.swift`
  and `Images/cover-animation.mp4` (the working copy still showed them
  right after the move; Xcode's later save removed them before the commit).
  So macOS now compiles the attributes file, which imports ActivityKit
  unguarded, while its sibling `ExitProgressionService+LiveActivity.swift`
  is already wrapped in `#if canImport(ActivityKit) && os(iOS)`.
  **Fix applied (approved):** wrapped the attributes file in the same
  `#if canImport(ActivityKit) && os(iOS)` guard — one island, no
  project-file exclusion to lose again (exception sets were rewritten
  twice today). Safe because the only consumers are the guarded extension
  and the iOS-only ArkeWidgets target, and the app-level `ExitState` enum
  in that file is never used on macOS (all other code uses `Bark.ExitState`).
  Alternative: re-tick the exclusion in Xcode's File Inspector — fragile.
  Verified: `xcodebuild -scheme 'Arké' -destination platform=macOS` and
  `-scheme 'Arke mobile' -destination 'generic/platform=iOS Simulator'`
  (widgets included) both green. Side effect of the same loss:
  `cover-animation.mp4` (unreferenced) now ships in the macOS bundle too —
  covered by the dead-images item above.

## SwiftData / CloudKit Invalidation
Context: on 2026-09-23 the second iPhone crashed on launch rendering the
activity list — the CloudKit import deleted a `TransactionTagAssignment` row
while `PersistentTransaction.associatedTags` was walking the transaction's
already-materialized `tagAssignments` array, and reading the dead instance
trapped ("This model instance was invalidated because its backing data could no
longer be found the store"). The rule that came out of it: **resolve
relationships with a fetch and read the results in the same synchronous
main-actor pass; never read element properties off a cached relationship array
that may have been materialized in an earlier pass.** Fixed for the transaction
list path (`associatedTags`/`associatedContacts`, `PersistentTag`/
`PersistentContact.associatedTransactions`, `liveAddresses`, plus the bulk
`TransactionMetadataSnapshot` the lists render from), covered by
`TransactionMetadataResolutionTests`.

Extended to the **write paths** 2026-09-25 (review finding: the fix had
covered reads but not writes): new `liveTagAssignments`/`liveContactAssignments`
on `PersistentTransaction`, `liveAssignments` on tag/contact, and a live
accessor on `PendingPaymentMetadata` (whole-table fetch + `persistentModelID`
filter — no domain key, table holds only unmatched sends); the count/bool
accessors (`tagCount`, `hasTags`, `transactionCount`, `addressCount`, …) now
share the same fetches so they can't disagree with the resolved lists; swept
auto-tagging, pending-metadata application, the Send flow's replace-assignment
deletes, `ContactAddressService`'s primary-flag loops, `WalletManager+Contacts`
address learning, `PaymentInfoReceivedSheet`, and import/export. Remaining
cached-array reads are count/isEmpty-only and annotated in place. Dead code
removed: `cacheExistingTagAssignments`, the `TransactionModel+OnchainAdapter`
statics (file emptied; deleted in 34b938a). Pinned by
`TransactionMetadataWritePathTests` (8 tests, second-context deletes).

- [x] **`MetadataExportService` walks cached assignment arrays — FIXED
  2026-09-25**: exports now build from `liveTagAssignments`/
  `liveContactAssignments` (which carry `assignedDate`), so an export can
  neither trap nor emit rows a CloudKit import deleted. Pinned by
  `exportOmitsDeletedAssignments`.
- [x] **`PendingPaymentMetadata.associatedTags` — FIXED 2026-09-25**: the
  "no stable id" blocker dissolved — the live accessor fetches the whole
  `PendingTagAssignment` table (tiny: only unmatched sends) and filters by
  `persistentModelID`, which is instance metadata and can't fire a fault.
  Pinned by `pendingMetadataLiveAssignments`.
- [x] **Fetch-based accessors made the refresh path a fetch storm — FIXED
  2026-09-25** (review finding on eb4f520): the single-arg
  `TransactionModel(from:)` runs a fetch pair per transaction, and
  `ContactModel(from:)` aggregates over every one of the contact's
  transactions — mapping whole lists through them made each refresh
  O(transactions × contact usage) on the main actor. Hot paths
  (`TransactionService.transactions`, `UnifiedTransactionService`'s onchain
  merge, `TransactionListModel`) now bulk-bridge through one
  `TransactionMetadataSnapshot` per pass, and the snapshot uses a new
  row-weight `ContactModel(rowFrom:)` (aggregates nil — no list row reads
  them). Cold single-item sites deliberately stay on the single-arg init (its
  doc comment now warns against loops). Equivalence pinned by
  `TransactionBridgingEquivalenceTests`; a non-asserting `ContinuousClock`
  measurement lives in `bridgingCostMeasurement`. Candidate follow-up if the
  contacts screen ever lags: `ContactService`'s own loads still use the full
  aggregating init per contact — a statistics-service join would batch it.


## UI / Refactors
- [x] **Standardize `Docs/` filenames — DONE 2026-09-27** (assessed 2026-09-27, Christoph:
  "makes sense"). **Batch 1 DONE 2026-09-27:** inventory Steps 25–26 closed
  and 47 finished/superseded docs moved to `Archive/` after code
  verification (living 152 → 105; details + per-file evidence in
  `Documentation_Inventory.md` → "2026-09-27 archive pass"). 24 links
  auto-repointed, plain-text mentions and 2 Swift comments by hand; README
  rewritten. **Held items resolved 2026-09-27** (approved): auth-wake spec merged into
  `Features/Background_Execution.md` + archived; lightning fee-estimation
  issues archived (open item → Payments / Send above); quick-payment source
  guide merged into `SendView_Architecture.md` + archived; APNS spec →
  `API/Relay_Registration_API.md`; `Features/Theme_System.md` written.
  **Batch 2 DONE 2026-09-27** (inventory Step 27): all 27 living
  off-convention files renamed to `Title_Case_With_Underscores` with plain
  `git mv`; four `intro.md` indexes → `README.md` (rewritten to list every
  doc); `Address_History`, `Send_Metadata` rewritten plan → reference,
  `Process_State_Service`, `Balance_Persistence` refreshed against the
  code; `CloudKit/`, `Address history/`, `Payment destination selection/`
  folders dissolved; exceptions recorded in the inventory's naming section.
  Zero off-convention living docs remain. Follow-ups: `Features/Theme_System.md`
  written; consider `Data samples/` → `Data_Samples/` (folder names were
  out of scope).

## Themes
Setting + picker shipped 2026-08-20 (`AppTheme`, `ThemeSettingView`, iOS
settings row; both themes still point at the original assets). Remaining:

- [x] **All five surfaces themed — 2026-08-20**: BalanceView_iOS (balance
  background), TiltShareOverlay_iOS, LightningInvoiceFormView_iOS (keypad
  texture), LightningInvoiceSheet_iOS (receive QR) now read
  `theme.images.*` via @AppStorage; only AppTheme.swift still names the
  classic assets. On-device pass of all themes done 2026-08-21.
- [x] **BalanceCard themed — 2026-08-20**: card, card-mask, hidden-card via
  `theme.images.*` (@AppStorage stores the enum directly); cornfield/unicorn
  format easter eggs deliberately still override the theme's hidden image.
  Desktop card themes too (always `classic` there until a picker exists).
- [x] **Real art for the second theme — 2026-08-20**: renamed tuscany →
  ginkgo with dedicated `ginkgo-*` asset sets (Christoph); de/ja for
  `theme_name_ginkgo` applied via scripts.
- [x] **Hidden-card holo + per-theme text color — 2026-08-21**: hidden card
  renders as HoloCard on iOS when `ThemeImages.hiddenCardMask` is set (nil
  = flat; easter eggs and macOS stay flat); `AppTheme.textColor` colors the
  hidden wordmark, hex-overridable per theme, defaults to Arké gold. The
  holo sheen stays hard-coded gold by decision.
- [x] **Ginkgo hidden-card polish — 2026-08-21**: dedicated
  `ginkgo-card-hidden-mask` + `textColorHex` (`F3F4F2`) shipped; art
  finalized and device-verified by Christoph.
- [x] **Desktop settings entry — 2026-08-21**: `SettingsDetailItem.theme`
  case + General-section row in the desktop SettingsView, opening the
  shared `ThemeSettingView`; unblocked by moving the theme art into
  `Shared/Media.xcassets` (see below). Pending: visual pass on macOS.
- [x] **Reconcile the April theme plan doc — 2026-09-27**: plan archived (never built); `Features/Theme_System.md` now documents the shipped image-based system; the palette idea lives on in the item below. Original note:
  (`Archive/Implementations/theme-system-implementation.md`, commit 95c7828): sketches a
  color-first system (ThemeManager, per-theme color asset variants) that
  differs from the shipped image-only `AppTheme`; fold its palette ideas
  into the color-palette item below or archive it.
- [x] **Consolidate app art into one shared asset catalog — 2026-08-21**.
  Phase 1: `Shared/Media.xcassets` owned by both app targets (desktop
  automatic via the synchronized folder, mobile via one opt-in tick), 24
  theme imagesets moved there. Phase 2: all duplicated art deduped —
  51 identical mobile imagesets + the newer `safe` (loose/desktop copies
  were stale Oct 2025 art; desktop's safe image visually updated) moved
  to `Media.xcassets`, 5 desktop-only imagesets (`bodega`, `cover`,
  `kinto`, `second`, `success`) moved too, loose duplicates and desktop
  third copies deleted, dead `arke-qr-background 1` straggler removed.
  Both per-target catalogs now hold only icons + colorsets. Kept loose by
  design: `arke-icon(-100).png` (ArkeWidgets uses them; Media membership
  would drag theme art into the widget bundle), the 8 demo avatars
  (desktop-only, never duplicated), all videos, and
  `arke-recovery-phrase-backup-sheet.pdf` (loaded via
  `Bundle.main.url(forResource:)` — catalogs can't serve it; the dedup
  glob briefly deleted it, restored in a07f3fc). Note: `arke-qr-background`
  in Media is referenced nowhere — delete if no plans for it. Lesson: 
  deleting synchronized-folder files outside Xcode leaves stale
  membership-exception entries in the pbxproj that fail BOTH GUI and CLI
  builds ("Build input file cannot be found"); fixed by scripted removal
  of entries pointing at nonexistent files, verified by both-platform
  builds + bundle inspection (assetutil).

## Metadata Export / Import (guiding doc: `Features/Metadata_Export_Import.md`)
- [x] **Shrink avatar data at every write site — FIXED 2026-08-23** (found
  via a 1.2MB export where one avatar was ~900KB). Root cause was the
  default faucet contact storing the bundled `faucetto-signetto` asset as
  full-res PNG (`ContactService+DefaultContacts`), NOT the native-contact
  path (which already prefers the small thumbnail). Fix: new
  `AvatarImageProcessor` in ArkéUI (512px, JPEG 0.8, white-flattened alpha,
  scale-1 rendering so device scale doesn't multiply pixels) now used by the
  contact editor (was 300px PNG), profile picker (private duplicate
  deleted), the native full-image fallback, and default-contact creation;
  plus a one-time launch pass `reencodeOversizedAvatarsIfNeeded()`
  (>150KB → re-encode, UserDefaults-gated, piggybacks on
  `createDefaultContactsIfNeeded`) that shrinks existing stores, CloudKit
  payloads, and exports. Preset avatars are JPGs (no alpha) — safe. Both
  builds green, mobile suite green. Pending: on-device check that the
  faucet avatar re-encodes and the export drops to ~KB size.


## Reminders Backlog Merge (2026-10-07) — closed for the record

Shipped: exit live activity not cleared / fresh-import live widget (Exit
Completion Issues); BIP-353 unauthenticated DNS, ATS disabled, recovery
phrase on general pasteboard (PR #8, iOS; macOS half still open); receive
"share address instead" on slow networks (81900a9); delete on one or all
devices + all-data wipe coverage; Esplora/Ark config sync via iCloud; refresh
dates on foreground (bcdb0fa); background-process expiry tracking (answered:
relay wakes); ₿ prefix detection; onchain fee priority picker
(`FeeSelectionSheet`); identicons (Hallmarks); native-contact import, refresh
and unlink-on-delete.

Dropped: move bark-data-ffi into iCloud (contradicts the per-device wallet
database; only the seed is in iCloud); "does reinstall delete contacts, tags,
assignments" (CloudKit restores them); remove UTXOs if bindings don't expose
them (they do); review Kumulynjas custom onchain wallet (BDK reader removed).

Duplicates of items already in the index: `EmergencyExitFeeEstimate` and
`RoundFlowKind` (Bindings doc); "delete wallet – block if devices still
syncing, with override" (Multi-Device S7); payment-notification navigate,
onchain-deposit notifications (Background Execution Phase 2).


## Backlog Hygiene Pass (2026-10-09)

Every Decisions, Tier 0 and Tier 1 entry checked against the code and the
deployed bindings (v0.25.0+bark-0.7.1) by six parallel read-only agents, plus
a whole-file duplicate sweep; one claim settled by execution. About two
thirds of the entries held apart from line drift; corrections were applied
in place in the open file. Closed here:

- [x] **Get Patrick's private write-up** (2026-10-08): received with a
  parser repro harness; every claim spot-checked against `main` held. The
  new findings were filed in their tiers (the two backup items, the
  `shouldBlockWalletAccess` sibling, metadata import and store deletion,
  resolver and prefix notes, branch pins, `SECURITY.md`). Relay server-side
  observations are handled with the relay, outside the backlog. The harness
  runs on a Mac with a `swiftc` wrapper that adds `-sdk`; the eight parser
  traps it documented are confirmed fixed by execution.
- [x] **Blocked-strategy copy** — the third state ("couldn't check") already
  existed: `DeleteWalletSettingView.swift:238-243` shows
  `settings_delete_warning_check_failed` when the blocker report is nil,
  landed in ed9d8fe with the reduced S7. The item had outlived its fix; the
  old `DeletionStrategy.title/message` strings are now a Tier 4 dead-code
  line.
- [x] **Devices-list display scoping** — done 2026-09-24 with the Linked
  Devices wallet-hash scoping (both list views filter on
  `device.walletHash == accountWalletHash`); the Tier 4 line was a leftover.
- [x] **Delete the emptied `TransactionModel+OnchainAdapter` file** — deleted
  in 34b938a (2026-09-26). The `arke-qr-background` half stays open.
- [x] **Bark 0.16 v1-snapshot wallet upgrade path** — retired unverified:
  three bindings bumps later no field device can still hold a v1 snapshot.
- [x] **BIP39 checksum is not validated on import — demoted from Tier 0**:
  `MnemonicChecksumTests` (new, 6 tests, green on the iPhone 17 Pro
  simulator) shows `OnchainWallet.default` throws `invalid mnemonic: the
  mnemonic has an invalid checksum` / `mnemonic contains an unknown word`
  before any network I/O, and the binding's `validateMnemonic(mnemonic:)`
  returns `false` for both. A typo never opens a different wallet; the
  remaining gap is UX (the live pre-check tests word count only) and lives
  in Tier 3 First use.

Also recorded for the method: the entries that were wrong in kind, not just
in line numbers, were all "mechanism" claims — which gate drops a reminder,
which service polls, which view shows an error — rather than "what" claims.
Grep confirms a symbol exists; only a trace confirms it runs.

## Moved from the open list 2026-10-19

Sweep of `Open_Follow_Ups.md` on 2026-10-19: every ticked item still in the
open file, verbatim, grouped by the section it sat in, plus one question
answered and closed the same day. The seventeen 2026-10-10 rulings and two
2026-10-19 rulings are kept here because the entries they produced carry the
DECIDED label in place.

### Decisions needed (Christoph)

- [x] **DECIDED 2026-10-19 — ceiling alone for Lugano, the gate as a Train 2
  Tier 1 item; ceiling value 10,000 confirmed** (Christoph: "I'll follow
  your recommendation"). The gate is filed under Tier 1 "Send and fees".
- [x] **DECIDED 2026-10-19 — exit cost estimate: adopt
  `estimateEmergencyExitFee` as a replacement, Train 2 Tier 1; a thrown
  estimate does not block the exit; dead ArkéUI fee arithmetic deleted in
  Train 2's opening hygiene pass; bark's `OnchainWallet.feeRates()` recorded
  in the unadopted doc, not filed** (Christoph: "do it", on the
  recommendation from the unadopted-fee-bindings review). Filed under Tier 1
  "Exits" and Tier 4 "UI components, refactors, tooling".
  Original question: what an onchain send does when the mainnet fee estimate
  sits at the ceiling (`Features/Mainnet_Fee_Rate_Ceiling.md` §10,
  PROPOSED 2026-10-19, from the ceiling's adversarial pass F2). The
  10,000 sat/vB ceiling removes the crash but turns a poisoned estimate
  that used to fail the viability check into a 1.4 M-sat fee that passes
  it for any wallet holding that much onchain; the fee line is the only
  guard. Options: (a) ship the ceiling alone, the fee line is visible and
  the hazard class existed below the old refusal point anyway; (b) the
  explicit-gate pattern (O5): fast tier at the ceiling disables onchain
  sending with "fee estimate unreliable", Ark and Lightning stay usable.
  **Recommendation: (a) for the Lugano build, (b) as a Train 2 Tier 1 item**
  — (b) is small but is new policy on the send path and needs its own
  device look. Also to confirm: the ceiling value itself (10,000; anything
  from ~5,000 up keeps the arithmetic safe). Blocks nothing in Train 1.
- [x] **DECIDED 2026-10-10 — explicit device linking: direction accepted,
  build later.** No install adopts the account's wallet silently; it
  discloses what it found and asks for one acknowledgement (Christoph:
  "let's make it explicit"). Proposal: `Architecture/Multi_Device_Design.md`,
  cross-cutting section after S13. Sequencing: a **scope pass** answers the
  four open questions there (primary reinstall sees the same screen; no
  decline button; a late seed is not a second acknowledgement; background
  and push wakes on an unlinked install) before any build; the build is
  Train 2 or later and brings a new detection route
  (`accountWalletAwaitingLink`), one screen plus strings and translations, a
  Launch_Sequence_Contract rule ("never adopt an account wallet without a
  recorded local link"), rewrites of S2/S6/S9, and retires the pre-open
  network reconcile patch (`WalletManager.swift:586-617`) rather than
  inheriting it. Unblocks the design of the Tier 0 "Security checks first"
  gated-actions table (joining is explicit, so gating is about actions after
  the link). Shapes the Tier 1 "fresh secondary reads 0" item's first-launch
  half.
  - [x] **Reinstall after a local wallet deletion silently rejoins — closed
    as superseded 2026-10-10.** The `UserDefaults` tombstone dies with the
    app while the synchronizable seed + KVS hash survive, so a reinstall
    routed straight into the wallet (observed 2026-09-23). Under explicit
    linking the reinstall lands on the link screen instead; no tombstone
    lifetime change needed.
- [x] **DECIDED 2026-10-10 — S7: build only the ghost remedy now; the rest
  of full S7 stays a scoped proposal until explicit linking lands.** The
  reduced S7 shipped 2026-09-24 (blocker disclosure + informed override
  after the settle window). Of the four full-S7 pieces — unlink-first
  paths, per-device confirmed "forget this device" for mirror-only ghosts,
  forced promotion / device deletion and renaming, the "wallet deleted
  elsewhere" cleanup state — only the ghost remedy has an incident behind it
  (2026-09-26 blocked wipe), so it becomes its own Tier 1 item. The other
  three are designed after explicit device linking, which changes who can
  become a ghost; designing them first means designing twice. Tier 0
  "Ghost-device hardening (1)" never waited on this.
- [x] **DECIDED 2026-10-10 — S5 migration assistant: delete the dead
  function now, design the assistant after explicit linking.** The guided
  flow over S2 join → promote → S6 retire is deferred: the link screen is
  where a new phone first learns the account has a wallet, so "this is my
  new phone, move everything here" belongs on it, and designing the
  assistant before that screen exists means designing it twice. Until then
  the three steps stay manual with Linked Devices as the guide.
  `migrateToThisDevice()` (zero callers; writes `isPrimaryDevice` without
  `becamePrimaryAt`, which reconciliation relies on) is deleted now via the
  Tier 4 dead-code line, not held for S5.
- [x] **DECIDED 2026-10-10 — default source for onchain sends: Savings.**
  Rules: (1) Savings is the default for a bitcoin address when both sources
  are viable; the picker offers Payments with its fee and "settles at the
  next round". (2) The smart pick happens once, on load, with whatever the
  request carries (amount, balances, fees). (3) Viability is re-evaluated
  as the user types (ranking redone with the typed amount, debounced like
  fee estimation) so the exceeds-balance state and the picker rows are
  current, but **the selected source never switches automatically during
  amount input** — Christoph: auto-switching under the user's thumb leads
  to unexpected results. (4) If neither source covers amount + fee, the
  exceeds-balance state names both balances. (5) No fee-based auto-pick;
  both fees are shown, the choice is speed/liquidity vs. keeping onchain
  coins untouched. Build item: the Payments-balance onchain proposal in
  Tier 1. Rule (1)'s "settles at the next round" superseded 2026-10-27:
  bark's path is a collaborative offboard, not a round, and the row
  carries no settlement caption (`Features/Send_Onchain_From_Payments.md` §7).
- [x] **DECIDED 2026-10-10 — nearby-exchange payloads: fix the contact
  card now, defer the peer gating to the tilt-share pass.** Background (PR
  #8 description): payloads are accepted whatever the distance check says,
  parsed on arrival, from any connected peer, any number of times; the
  session is encrypted but unauthenticated and every invitation is accepted
  (`ProximityExchangeManager.swift:429-448`, `:567-573`, `:633-644`; the NI
  distance check gates sending only, `:777-796`). The received sheet shows
  a saved contact's card when only the URI's primary onchain address
  matches (`PaymentInfoReceivedSheet.swift:34-40`), while an `ark=`
  destination may outrank it at send time (not traced) — a confirmed Pay
  could go to a payee the card did not name. Ruling: (1) **now, small**:
  show a contact on the received sheet only when every destination in the
  URI belongs to that contact; rides with the Tier 0 send-inputs cluster.
  (2) **deferred** to the Tier 3 "Tilt share" item as its definition of
  done: gate receiving on the same distance check as sending, accept one
  payload per exchange, ignore invitations outside an active exchange.
  Reason: opt-in under Experimental, needs a tilt from the Activity tab and
  a confirmed Pay, no field evidence.
- [x] **DECIDED 2026-10-10 — duplicate default tags/contacts: hand-delete,
  no tool.** The second iPhone's extra 9 tags + 2 contacts in CloudKit are
  removed by Christoph through the normal Tags and Contacts delete paths
  (`TagService.deleteTag` / `ContactService`, user-initiated single-row
  deletes, allowed for mirrored rows). Check before deleting a tag that its
  assignments, if any, sit on the survivor. No dedup tool: one account,
  eleven rows, and prevention (import-gated seeding, 2026-09-25) is on the
  Device checklist as "Seeding scenarios" (1). Revisit a cleanup-service-
  owned merge only if a second account shows the same. Closes when the rows
  are gone — Christoph ticks it.
- [x] **DECIDED 2026-10-10 — wallet deletion and the rates cache: clear the
  currency preference with the other preferences, leave the cache.** The
  rates file (`Application Support/Rates/rates-cache.json`) is public market
  data, not wallet data; the fiat currency preference
  (`UserDefaults.fiatCurrencyKey`) is a user choice like unit format and
  resets with deletion. Both keys get an entry in `SharedStateWipeCoverage`
  with their scope recorded (preference: wiped; cache: kept) so the test
  documents the choice. Build line in Tier 4 "Device registry cleanup".
- [x] **DECIDED 2026-10-10 — dead Shared images: deleted.**
  `Shared/Images/avatar-{female,male}-{1..4}.jpg` (8) and
  `Shared/Images/cover-animation.mp4` shipped in both app bundles since
  Shared attached to both targets; referenced by no code (the avatar names
  in `ContactAvatarEditor` load from the ArkéUI package bundle, `Image(_:
  bundle: .module)` and `UIImage(named:in: .module)`, whose asset catalog
  holds its own imagesets). Removed from the tree 2026-10-10; the
  File-Inspector exclusion route was rejected because Xcode rewrites
  per-file exception sets wholesale. Build to confirm rides with the next
  Build-stage session.
- [x] **DECIDED 2026-10-10 — demotion ends the exit Live Activity.**
  Demotion runs `closeWalletForMigration()` → `resetManagerStateForMigration()`
  (`WalletManager+Wallet.swift:654-668`), which stops services and cancels
  the refresh notification but leaves an in-flight exit's Live Activity up,
  frozen on a state this device no longer advances; only `deleteWallet()`
  or exit completion ends it. Ruling: call the existing
  `endLiveActivityImmediately()` from the migration reset, next to the
  notification cancel, plus a test on the reset path. A "continued on
  another device" terminal state is not built; it would come with the exit
  terminal cases in the Tier 3 `cancelExit` item if ever. Also delete the
  caller-less `closeWallet()`. Rides with the Tier 0 deletion cluster, same
  file.
- [x] **DECIDED 2026-10-10 — "new device joined your wallet" notification:
  accepted, built with explicit device linking** (failure modes §C in
  `Multi_Device_Design.md`): the only visibility a user gets of an
  iCloud-account compromise, and the confirmation for honest S2/S5 joins.
  It is the receiving end of the link event, so it lands in the same
  cluster as the link screen with matching copy; the registry observer that
  detects a new registration row already exists, delivery is a local
  notification (permission handling shared with the expiry-reminder item).
  Part of the linking scope pass.
- [x] **DECIDED 2026-10-10 — phrase confirmation on full wipe: accepted,
  unconditional on the last-device full-wipe path** (failure modes §A in
  `Multi_Device_Design.md`): the final "Delete everything" asks for two
  recovery-phrase words (e.g. 4 and 9), a consent check and backup-existence
  proof in one. Not gated on balance — the spendable number can be wrong
  (divergence incident) and an empty seed can receive later. Local-only
  deletion keeps the seed on the account and is untouched. Word entry can
  borrow the import screen's field; new strings + de/ja/zh-Hant. Rides with
  whichever Tier 0 item touches `DeleteWalletSettingView` first (deletion
  cluster or forfeit warning); two-device verify with the deletion set.
  **DONE 2026-10-15 — flow decided, built, reviewed, committed
  (`b42d536..daabaf8`) and device-checked on one phone the same day**
  (plan `Features/Wallet_Deletion_Phrase_Confirmation.md`; the two-device
  override route stays on the Device checklist; the review's one
  CONFIRMED finding was a pre-existing erased abort error, fixed, ledger
  2026-10-15). Flow rulings: (1) the
  check is its own screen, pushed in the settings stack between the info
  screen and the unchanged slider sheet, not inside the sheet; (2) the
  info screen's manual-backup box gets a full-wipe copy naming the phrase
  deletion and the two-word step, local-only copy unchanged; (3) an
  unreadable keychain fails closed with retry, a definitive `.notFound`
  skips the check; (4) the override keeps its consent toggle next to the
  words; (5) positions are random per presentation. Entry points covered:
  the last-device "Delete wallet" and the "Delete from the account anyway…"
  override; local-only never sees the screen.
- [x] **DECIDED 2026-10-10 — deletion is never blocked on remaining VTXOs;
  warn, don't block.** (From Reminders; `DeletionStrategy` keeps
  distinguishing only last-device vs other-devices.) Christoph: warnings
  exist, the wallet is recoverable from the phrase and its history from the
  backup file, so a hard block has no justification; and two real cases in
  this backlog (dust under the fee floor, the divergence incident) have
  VTXOs that cannot be moved, where a block would strand the user. The
  informed path is the Tier 0 forfeit warning (amount + deadline) plus the
  two-word phrase confirmation decided above.
- [x] **DECIDED 2026-10-10 — network names in log lines are public.** The
  network name is not sensitive (the debug export header already prints
  it), so every network-name interpolation gets `privacy: .public`: the six
  in the pre-open reconcile block (`WalletManager.swift:586-617`) and the
  ~25 elsewhere (FFI wrapper, `NetworkConfigPersistence`, wallet manager,
  refresh service, create-wallet view). Only the name becomes public,
  nothing else on those lines. Build line in Tier 4 "UI components,
  refactors, tooling".
- [x] **DECIDED 2026-10-10 — VTXO expiry safety net: direction (a)
  pre-commit + (c) escalating reminders; plan deferred to a later train.**
  Design gap, no field loss behind it — the mainnet case that first
  motivated it turned out to be a missed mailbox message with the funds
  safe server-side (Tier 0 "Wallet state diverged from the server"); the
  2026-08-13 case was a deleted wallet and backs the forfeit warning. The
  plan, when written, must include how the app learns a server-run
  scheduled round completed (the divergence incident is exactly a round the
  wallet never heard about) and the height maths against the server's
  at-or-past-expiry rejection; full process, funds path. Background: today
  the only thing standing between a closed app and expiry is
  one local notification when the free-refresh zone opens; the hourly
  `VTXORefreshService` check runs in the foreground only and refreshes only
  what is already free. A user who does not open the app during that last
  stretch loses the VTXO to the server's expiry sweep. Options, not
  exclusive: (a) **pre-commit with the server** —
  `refreshVtxosScheduled(vtxoIds:scheduledHeight:)` is in the bindings and
  unadopted (`Bark_Bindings_Unadopted_API.md`, "Maintenance & scheduling");
  whenever the app is open, register a delegated refresh for a height inside
  the free zone and let the server run it later, no app wake needed, and the
  binding's own doc says scheduling further out never costs more than
  refreshing now; the server rejects a scheduled height at or past expiry
  (`server/src/round/mod.rs:1930-1940`, read at master `8adc8e7`, not
  confirmed at the deployed 0.7.1 tag), so the height maths must be right.
  (b) refresh earlier and pay ppm while in the foreground when expiry is
  within N days. (c) escalating reminders (zone opens / 3 days / 1 day) that
  name the amount at stake; its precondition is the Tier 0 "Expiry-critical
  reminders" item, since a reminder a denied permission swallows is no
  backstop. (d) Background Execution Phase 2 (push wake → refresh), already
  planned but slow and uncertain after Phase 1's grant numbers. PROPOSED
  2026-10-09: (a) as the primary mechanism plus (c) as the backstop for
  wallets never reopened after the VTXO was created. Changes the refresh
  model from "wait for free, in the foreground" to "pre-commit", touches
  funds — plan in a later train, full process. The four app defects in the
  Tier 0 divergence cluster do not wait on this.
- [x] **DECIDED 2026-10-10 — exits depend on the same operator as the
  server: accepted and recorded; the fallback is designed inside the
  offline feature.** The pre-signed exit path is only real if a user can
  exit while Second is down, and today both the chain source and the Ark
  server are Second's on both networks (`NetworkConfig.swift:43-59`), with
  no second chain source, no Settings entry, and nothing telling a user a
  custom config could point elsewhere. Ruling: (c) now — the dependency is
  recorded as rule 13a in `Initialization/Launch_Sequence_Contract.md` so
  nobody mistakes the exit path for operator-independent; (a) and (b) are
  folded into the Tier 1 offline / server-down feature's scope: when that
  feature designs the server-down state it also decides the fallback chain
  source per network (a trust decision about a third party such as
  `mempool.space`), whether it is automatic or a recipe, and whether an
  Esplora setting appears in Settings (the former Tier 3 line). Reason: the
  exit path has never been exercised against a server outage, so a
  standalone fallback patch would be untested policy; the outage feature is
  where the whole path gets designed. Verified 2026-10-08: both servers and
  both chain sources answered.

### Tier 0 — Funds or security at risk

- [x] **Mainnet fee rate can still crash the app** — **DONE 2026-10-19**:
  built, reviewed and device-checked the same day (uncommitted; plan
  `Features/Mainnet_Fee_Rate_Ceiling.md`):
  10,000 sat/vB sanity ceiling on mainnet, no uncapped mode left (the
  parser's cap defaults to the ceiling, the closure is non-optional), one
  warning line when a fetch is clamped, four tests replace
  `testNilCapPassesHighRatesThrough`. Adversarial pass (plan §8): no code
  defect, four findings, all acted on the same session. Corrections to the
  entry below: the ranker is the only `Int(...)` conversion, but the Exit
  screen's cost estimate (`ExitView_iOS.swift:313-323`) is a second
  overflow site that traps earlier; BDK and the FFI send fail soft (throw
  / error, verified at the tags). Confirmation screen at 250,000 sat/vB,
  traced not executed: a 0.35 BTC fee line, send enabled, the app's own
  viability check refuses the tap. Trade-off that needs a ruling (Decisions
  block): at the ceiling the same poisoning now prices a 1.4 M-sat fee that
  *passes* viability, so a visibly overpriced send becomes possible where
  it was refused before (ruled the same day: ceiling alone for Lugano, gate
  in Train 2). Device check PASSED 2026-10-19 (Christoph, mainnet phone,
  debug build; export `Docs/debug_logs.txt`): `Fee rates updated: fast 2,
  medium 2, slow 1 sat/vB` from `mempool.second.tech`, no clamp line; exit
  cost estimate rendered (33 VTXOs at 2 sat/vB → 75,019 sats, "can afford:
  false" against 20,000 sats onchain); the onchain destination ranked and
  the fee came from the ceiling-bounded fallback arithmetic (280 sats =
  2 × 140 vB) because BDK's estimator reported "0 BTC available" — a
  pre-existing gap filed as its own Tier 1 line under "Send and fees". Full
  mobile suite 565/565 after the adversarial pass (plan §9).
  Original entry: mainnet rates are
  uncapped and `FeeRateService.parse` only drops values past `UInt64`. A rate
  above ~6.6e16 sat/vB passes and crashes at
  `PaymentDestinationSelector.swift:482` (`Int(feeRate * estimatedVBytes)`,
  the only such arithmetic site) whenever an onchain destination is ranked.
  Sanity ceiling on mainnet (e.g. 10,000 sat/vB) or checked arithmetic, plus
  a test; note `FeeRateServiceTests.testNilCapPassesHighRatesThrough` pins
  the current uncapped behaviour and changes with the fix. Executed
  2026-10-08 (external parser harness against the working tree):
  `{"1": 250000.0}` yields 250,000 sat/vB for all three tiers. Also check
  what the confirmation screen shows for the fee at such a rate — not traced.
- [x] **"Delete everything" re-creates the iCloud backup it just deleted**
  — done 2026-10-14, device check passed the same evening (two full wipes
  logged the skip, the import between them found no backup; plan §8.1).
  Original entry: (traced 2026-10-08, not executed): `DeleteWalletSettingView.deleteWallet`
  runs `cleanupService.deleteWalletData` (which calls
  `WalletBackupService.deleteAllBackups()`), then `walletManager.deleteWallet()`
  → `BarkWalletFFI.deleteWallet()` → `shutdownWallet()` → `backupWallet()`,
  whose only guard is `wallet != nil` — true, the handle is still open
  (nothing in `WalletManager.deleteWallet` steps 1–4 touches the FFI handle).
  A fresh `Backups/db.sqlite` plus a timestamped copy land in iCloud Drive
  before the directory is removed, after a final `wallet.sync()` the
  delete-path shutdown also runs, and the cleanup service's own comment says
  such a leftover is restored over the next wallet created. Fix: skip the
  backup on the delete path (a flag on shutdown, or delete backups after
  shutdown). Same function as "Delete flow has no partial-failure handling"
  below: one build cluster. **BUILT, REVIEWED and DEVICE-CHECKED 2026-10-14**
  (uncommitted; 504/504 mobile; app-switch variant passed in the 21:50
  export, nothing left on device), plan in
  `Features/Wallet_Deletion_Backup_Skip.md`: `WalletManager.deleteWallet(scope:)`
  reads `DeletionSummary.scope` and on `.everywhere` runs the FFI shutdown
  with `backingUp: false` before the file delete; the backup slot joins
  `SharedStateWipeCoverage` as full-wipe-only. Consequence corrected there:
  the leftover is restored only on the no-local-file launch branch, not
  over a freshly created wallet (newest-wins keeps the newer local file).
  Test choice DECIDED 2026-10-14: no backup-directory injection, the device
  check is the proof. Adversarial pass 2026-10-14 (plan §10): one CONFIRMED
  finding fixed in-session — the app's background backup hook could refill
  the slot during the 5–15 s wipe window, so opportunistic backups are now
  suspended for the whole deletion; the local-only final backup still
  runs. Side findings filed in the plan's §9 for other items:
  `deleteAllBackups` skips hidden `.icloud` placeholders of a never-
  downloaded backup (goes with the newest-wins item below), and
  `restoreWalletFromBackup` would overwrite the slot with the local file if
  ever called with an open handle (Tier 4, guarded by the caller today).
  Done means: delete-everywhere then create on one device, backup slot
  stays empty (relaunch log says no backup available; the ordering test was
  dropped 2026-10-14, see the plan). Local-only
  deletion keeps the backup on purpose (rejoin) — do not touch that branch.
- [x] **Warn on wallet deletion about forfeitable offchain balance** — done
  2026-10-13 (uncommitted). The orange box on the Delete wallet screen now
  shows only for a Payments balance bark can still forfeit (its unspent
  list, Spendable + Locked) and names the amount in the user's unit plus
  the time to the earliest expiry ("in about 26d 5h", shared
  `BlockTimeFormatter`); last-device copy says forfeited unless recovered
  from the phrase and refreshed, other-devices copy says open another device
  so it refreshes in time; no time clause when the height is unknown or the
  expiry is already past (the app cannot tell whether the sweep ran).
  Onchain-only wallets get no box (DECIDED 2026-10-13: they come back with
  the phrase). Decision in `DeletionForfeitWarning` (pure, 10 tests);
  read-only secondaries fall back to the synced `totalSat - pendingExitSat`
  with no deadline. Sweep timing verified at bark `watchman/policy.rs`
  (`chain_tip >= expiry_height`, same at `bark-0.7.1` and HEAD). Adversarial
  pass fixed two CONFIRMED findings in-session (override and
  unreadable-registry cases now get the last-device copy; the amount no
  longer waits on the network block-height fetch, ledger line). Not carried
  over from the old generic box: a wallet whose only Ark funds are an exit in
  flight shows nothing now — filed in Tier 3 deletion. "About" still
  overstates by up to one round: the server refuses inputs with
  `expiry_height <= scheduled_height`, fine at days, loose at hours. Four new
  keys wait for the next translation batch; the old
  `settings_delete_balance_warning` sits stale in the catalog with its
  de/ja/zh-Hant values. Device check done 2026-10-14 (Christoph: Delete
  wallet on the primary with VTXOs, amount + time read fine; the
  other-devices copy still unseen, needs a second registered device). The
  two-word phrase confirmation
  (DECIDED 2026-10-10) did not ride along, next deletion-cluster item takes
  it. Original entry: (field
  incident 2026-08-13: 10,000-sat VTXO swept at expiry 6h after deletion, app
  showed 0 with no explanation). Minimum expiry height across spendable VTXOs
  is known at deletion time (`BalanceRefreshStatusViewModel.swift:55` already
  computes it) — say "your offchain balance of X is forfeited around <time>
  unless this wallet is re-imported and refreshed before then." Deleting the
  last device deletes the only agent that can refresh. The existing
  `settings_delete_balance_warning` string (`DeleteWalletSettingView.swift:57`)
  is what this replaces; the Reminders report "delete wallet amount-warning
  copy is not right" (merged here 2026-10-09) is the same string. The
  stronger alternative is the PROPOSED "delete only when the user has no
  VTXOs?" above.
- [x] **Delete flow has no partial-failure handling** — done 2026-10-16:
  built and reviewed 2026-10-15, device check passed (Christoph, "works
  great", in aggregate), uncommitted; plan
  `Features/Wallet_Deletion_Partial_Failure.md`. Original entry:
  (`DeleteWalletSettingView.swift:276-328`). Added 2026-10-14 from the
  deletion device log: the flow also does not wait for or cancel an
  in-flight refresh — wipe 1 ran while the launch refresh was in Step 3, the
  cleanup deleted the rows at 19:22:11.5 and Step 3.1 merged at 19:22:12.4,
  re-creating the deleted wallet's onchain row into the no-wallet state
  (rule 17 orders services, not the refresh task). Await or cancel the
  refresh before the cleanup's first destructive step. Original entry:
  `deleteWalletData()` runs first,
  then `walletManager.deleteWallet()`; if the second throws, shared state is
  already destroyed and the user stays in-app with no navigation
  (`onWalletDeleted` is wired, the generic catch never calls it). The view's
  `isDeleting` is never reset on success either (the service resets its own
  in a `defer`). User-visible face: Tier 2 "Startup routing retests".
  **Plan DECIDED 2026-10-15**, `Features/Wallet_Deletion_Partial_Failure.md`:
  the refresh is owned by an unstructured task in the dedup manager with no
  cancellation point (cancel is a known no-op, O4), so deletion is **gated**
  instead — the delete screen waits visibly while wallet data is loading
  (`isRefreshing` or the `initialize` key), the cleanup service re-checks at
  its first step and aborts with nothing deleted, and `refresh()` skips
  during the wipe (Christoph's principle: wait before committing, like
  explicit device linking; the first draft's pause-inside-the-wipe with
  resume + timeout was dropped). Fallible CloudKit deletes move ahead of
  the KVS/backup block with a `rollback()`; every pre-seed failure shows
  its error on the info screen with the wallet still working. Route-anyway
  on a late file-removal failure DECIDED 2026-10-15. **BUILT and REVIEWED
  2026-10-15** (uncommitted): adversarial pass found the route-anyway
  premise half wrong (import does not replace a leftover directory, bark
  refuses the fingerprint mismatch) → stale-directory marker consumed by
  create/import; plus the refresh skip moved ahead of the `isRefreshing`
  flip and a pre-deletion save so the rollback only undoes the cleanup's
  own work (plan §10). Device check in plan §9 owed. Sweep found
  two more late writers: the 90 s seeding waiter (fixed in the plan) and
  the launch device registration (filed on the ghost item below).
- [x] **Ghost-device hardening (1), residual — DONE 2026-10-19** (device
  check passed on both phones, plan §6.1; full-wipe step skipped on the
  mainnet pair; commits pending). Original entry: the mirror clear in
  `unregisterCurrentDevice` is already unconditional and across hashes
  (`DeviceRegistrationService.swift:475-486`, commit 3dc292c) but still
  skipped when `modelContext` is nil, `getOrCreateDeviceId` throws or
  `save()` throws (`:458`, `:462`, `:472`), and `WalletDataCleanupService`
  swallows the unregister error as non-fatal (`:293-304`) so
  `summary.deviceUnregistered` stays false with no typed error. Same
  ordering fault in `unlinkDevice` (`:942-943` throws `deviceNotFound`
  before the mirror clear at `:955`). Fix: clear first or in a `defer`,
  surface the failure in the deletion summary — typed error + test. From the
  2026-09-26 incident (full write-up in the Done log): an uncleared mirror
  entry blocks every remaining device's full wipe for 48h with no override.
  Items (2)–(4) of that incident are in Tier 4. Added 2026-10-15 from the
  partial-failure sweep: `MainView_iOS.registerDeviceIfNeeded` (launch
  `.task`, CloudKit round trip) and the `onWalletReady` registration run in
  parallel with the wallet and can land *after* `unregisterCurrentDevice`,
  re-creating the same ghost mirror entry; `registerCurrentDevice` should
  refuse while `isDeletionInProgress`, or the cleanup re-clears the mirror
  after its quiesce (`Features/Wallet_Deletion_Partial_Failure.md` §8).
  **Plan DECIDED, BUILT and REVIEWED 2026-10-16** (uncommitted),
  `Features/Wallet_Deletion_Ghost_Hardening.md`: full writer/clearer/reader
  trace (one writer, two clearers), mirror clear moved ahead of every
  fallible step in both functions with a typed `UnregistrationOutcome` →
  `DeletionSummary.deviceUnregistration` (deletion continues, error-level
  line for the export), registration skip inside the dedup closure via the
  existing `setWalletDeletionInProgress` switch, `unlinkDevice` succeeds on
  a mirror-only ID (the Tier 1 "forget this device" item is UI-only now),
  `getOrCreateDeviceId` mints only on `errSecItemNotFound`, dead
  `cleanupStaleDevices` / `migrateToThisDevice` removed. Adversarial pass
  in plan §9: two claim fixes, one false-alarm fix, one plan correction,
  one pre-existing hazard filed below. Device check 2026-10-19 (plan §6.1):
  B-side local deletion, no ghost line, and re-registration after rejoin
  PASS from the console log; on A the device row vanished within seconds
  and the delete screen offered the full wipe after ~10 s of KVS lag (the
  CloudKit row deletion arrived before the mirror removal — a short
  mirror-only window, then clean). Full-wipe step skipped on mainnet.

### Tier 1 — What users hit every day › Send and fees

- [x] **Send onchain from the Payments balance** — DONE 2026-10-28 (asked
  by Neil, Second, 2026-10-07): a bitcoin address ranks as two rows,
  Savings and Payments (`BalanceSource.arkToOnchain`, a collaborative
  offboard), selection keyed on `PaymentDestinationSelector.Choice`; the
  "Pay from" sheet keeps one row per balance; the collapsed row reads "Pay
  from Savings"; Activity calls an onchain send "Moved" only when it went to
  an own address. Fault-class pass fixed, 617/617, signet device check
  passed. Not run: the forced parked error. `Features/Send_Onchain_From_Payments.md`.
- [x] **Nothing on screen says the launch load is still running** — DONE
  2026-10-13: device look passed on the themes, pull-to-refresh and Reduce
  Motion on and off (Christoph: "looks great"); shipped shape is the glyph
  wave on the amount, 3 s continuous passes, ten glyph-widths at 60 %,
  label plain white, static 75 % amount only under Reduce Motion. Follow-ups
  filed on their own: VoiceOver value (Tier 3 Balance), secondary-device
  CloudKit import window (Multi-device fresh secondary), "Ark-fresh ends
  the wave" revisit (Tier 4 launch timing item, after Train 2), canvas
  preview host (Tier 4 tooling). Not observed on device: the numeric
  content transition at settle with the renderer installed — needs a
  balance that changes during a refresh. Move to the Done log with the
  write-up below. DECIDED
  2026-10-12: into Train 1, design below approved for a first build
  ("affects every user every time they open the app"); the on-device look
  across the four themes decides between the full version and the
  amount-state-only fallback.
  (Christoph's unattached log 2026-10-12: wallet ready at 27.7 s, the
  balance card showed a 3 h old persisted balance as current the whole
  time, no marker; the connection icon fixed the same day was the only
  accidental hint). Today: the list skeleton needs an empty cache plus a
  fresh import, "Loading transactions…" needs a missing service,
  pull-to-refresh spins only when pulled; `WalletManager.isRefreshingWithData`
  ("refresh running, data already shown") exists for exactly this and has
  no reader. Earlier attempts (pre-git): a pulsating dot, and an opacity
  pulse on "Your Balance" — still in `BalanceCard.swift` commented out,
  0.5↔1.0 autoreversing every 0.8 s on `isRefreshing`: continuous motion
  with no rest, hence distracting. Proposed design (Christoph's sweep idea
  + two additions, 2026-10-12):
  - **Highlight sweep across "Your Balance"**: one pass ≈ 1 s, then ≈ 2 s
    rest, repeat; the rest period is the difference from the pulse. Band
    tinted from the theme accent, not pure white — on light art a white
    band on white text vanishes and a darkening band reads as a glitch.
  - **Amount in a quiet state**, ≈ 75 % opacity while refreshing with
    data; no motion on the number.
  - **Visible ending**: sweep finishes its pass, amount settles to full,
    the existing number transition shows any change. The settle is what
    makes the wait feel finite.
  - Guardrails: start only after a refresh has run ≈ 1 s (a 2 s
    pull-to-refresh must not flash); stop at the end of a pass, never
    mid-sweep; trigger on `isRefreshingWithData`; Reduce Motion → static
    75 % state, no sweep.
  Caveat: shimmer is read as "placeholder", so on real text it may read as
  "this label is loading"; the rest period and tint are the bet against
  that. Fallback if it reads wrong: amount state + settle alone, no sweep —
  a subset of the full version, worth seeing first. Done means: on-device
  look on all four themes, cold launch and pull-to-refresh, Reduce Motion
  on and off. Independent of the Train 2 onchain-sync item above, which
  shortens the window but does not remove it.
  **BUILT 2026-10-13, awaiting the device look.** Full version as designed:
  `BalanceLoadIndicatorModel` (Shared/UI, pure state machine holding the
  four guardrails, 9 tests in `BalanceLoadIndicatorModelTests`),
  `GlyphWaveTextRenderer` (see below), `BalanceCard` drives
  the clocks (1 s arm, 1 s pass, 2 s rest, amount at 75 %, settle over
  0.3 s) and the old commented-out pulse is gone.
  First device look 2026-10-13 (Christoph): the tinted band, a gradient
  overlay masked to the text, was only visible when staring — a few glyphs
  got a white glow for a split second. Cause: white glyphs have no
  brighter to go, and the tint (`AppTheme.textColor`) is near-white on
  three themes. DECIDED 2026-10-13 (Christoph's idea): per-glyph opacity
  instead — `GlyphWaveTextRenderer`, a `TextRenderer` that dips each glyph
  to 35 % as a trough travels across the label,
  no tint, no motion, one `Text` so kerning, localisation and VoiceOver are
  untouched; `#Preview` in the file loops the cadence on dark, light and
  gradient swatches. Second device look 2026-10-13: better, not smooth —
  DECIDED (Christoph): trough six glyph-widths instead of three, pass
  0.5 s instead of 1 s, rest unchanged at 2 s. Third look: still stepped —
  DECIDED (Christoph): ten glyph-widths and a shallower dip, set to 60 %
  trough opacity. Fourth look: the label is the wrong carrier and short
  passes feel hectic — DECIDED 2026-10-13 (Christoph): the wave moves to
  the amount (the stale thing), label back to plain white, 3 s pass, no
  rest, ten glyph-widths at 60 %; the flat 75 % baseline dim on the amount
  is dropped outside Reduce Motion (two dimming signals on one number
  muddled both; under Reduce Motion the static 75 % stays as the only
  signal). Open risk for the device look: whether a custom `TextRenderer`
  keeps the numeric content transition that shows the changed value at
  settle. If the wave still reads as stepped, the next lever is per-pixel
  dimming (a moving opacity gradient as a soft clip layer in the renderer)
  instead of per-glyph opacity — PROPOSED, not built.
  Fifth look: Christoph likes it. One defect fixed: a quick wave running
  backwards at settle — the loop's reset of the progress from 1 to 0 landed
  in the same update as the settle, and the amount's
  `.animation(value: isQuiet)` interpolated it; the reset now runs in a
  transaction with `disablesAnimations`. Open question raised at this
  look: the wave runs for the whole launch refresh, ~25 of 27.7 s of which
  are the two esplora/BDK onchain syncs. Ending it when the Ark data is
  fresh would only halve the window today, because Step 2 runs its onchain
  sync *before* the Ark sync; the real lever is the Train 2 onchain-sync
  item. PROPOSED: keep the indicator honest to the full refresh now, and
  revisit "Ark-fresh ends the wave" once Train 2 has moved the Step 2
  onchain sync off the launch path. Seen before shipping this time: `GlyphWaveRenderTests`
  rasterises the label on the simulator and checks rest = untouched,
  mid-pass = a visible share of glyph pixels dimmed but legible (canvas
  previews could not be used, see the Tier 4 preview-host item). The band
  tint paragraph below is history. Planning finding
  (trusted claim, caught before code): `isRefreshingWithData` was
  `isRefreshing && hasLoadedOnce`, and `hasLoadedOnce` flips only when the
  first `performRefresh` returns, so it was false for the entire 27 s
  launch window this entry is about; redefined as
  `isRefreshing && totalBalance != nil` (no other reader; the review
  showed `totalBalance` is non-nil from `setModelContext` on because zero
  models are synthesised, so this is `isRefreshing` in practice, and a
  freshly created wallet's first refresh shows a quiet 0 — accepted).
  Adversarial pass 2026-10-13: two fixes landed (band start frame never
  rendered, so nothing would have swept; the flag's rationale was wrong —
  both in the Rework Ledger). Accepted as low: a Reduce-Motion
  double-toggle mid-pass can leave "quiet, no sweep" until the refresh
  ends; the cancelled loop's `defer` writes `@State` after a wallet
  delete unmounts the card (no-op in practice, unverified). Gap, not this
  item's: on a secondary device the launch load is the CloudKit import,
  which has no `isRefreshing` signal, so the indicator never shows there —
  belongs to the Multi-device "fresh secondary" item.
  Band tint: there is no per-theme accent property, so the band
  uses `AppTheme.textColor` (gold on Classic, the wordmark tints on the
  others) — swap for a dedicated colour if the device look says so. Hidden
  (privacy) card shows no indicator by design: no label, no amount.
  Not done: VoiceOver still hears nothing about the running load (the
  activity screen's balance element has no "updating" value) — a one-string
  follow-up if wanted.

### Tier 1 — What users hit every day › Data safety

- [x] **The wallet-created log line carries the mnemonic** — found and
  fixed 2026-10-19 (seen in the simulator log during the cosmetic-pass
  screenshots). `CreateWalletView_iOS.swift:247` and the desktop
  `CreateWalletView.swift:232` logged `createWallet`'s `String` result,
  which is the phrase, at info level; both now log the network and the
  word count. Interpolated values are redacted on device by default, so
  device logs and X-Ray exports never carried it; simulator logs are not
  redacted, and one `privacy: .public` edit would have exposed it. Sweep:
  the two import sites log the FFI's status string ("Wallet imported
  successfully…"), not the phrase — exempt; `BarkWalletFFI+Mnemonic.swift:41`
  logs entropy and word count only — exempt; `BIP39Usage.runExamples()`
  prints a demo mnemonic it generates itself and has no callers — dead
  example code, left as is; the old `[DEBUG] Loaded mnemonic` line in
  `BarkWalletFFI+WalletLifecycle.swift:73` is commented out. Rule for the
  playbook: a value that is or contains a seed is never interpolated into
  a log message, redaction or not.
- [x] **A deleted wallet's onchain row reappears in the next wallet created
  in the same process** — trigger (1) fixed 2026-10-14 (uncommitted):
  `resetManagerState()` now calls `OnchainTransactionService.resetTransactions()`
  (list + 30 s cache, dead entity-clear dropped) and the new
  `UnifiedTransactionService.resetMergedTransactions()`. Device check passed
  the same evening (21:50 export: delete → create in one session, Step 2b
  saved 0 rows, Activity empty). Trigger
  (2), deletion racing an in-flight refresh, closed 2026-10-16 with the
  Tier 0 partial-failure item (deletion gated on the refresh; plan
  `Features/Wallet_Deletion_Partial_Failure.md`). Original entry: (field, Christoph 2026-10-14 21:24
  export + four
  screenshots: new mainnet wallet, balance 0, one "Received +20,000 sats, 2
  wk. ago" row, category `onchain_transaction`, 2125 confirmations — the
  previous wallet's onchain receive; bark reported `Retrieved 0 onchain
  transactions` for the new wallet). Traced: nothing resets
  `OnchainTransactionService` on deletion — `resetTransactions()` has zero
  callers and `resetManagerState()` (`WalletManager+Wallet.swift`) skips the
  service — so its in-memory `onchainTransactions` still holds the deleted
  wallet's list. Every `UnifiedTransactionService.mergeTransactions()` turns
  that array into `PersistentTransaction` rows via
  `findOrCreatePersistentOnchainTransaction` (`:292-359`, insert + save,
  never a delete), and the list shows them through the ark service's
  all-rows fetch (`TransactionService.swift:100`). Two triggers in the log:
  (1) **regression from `31e2f10` (2026-10-13)** — Step 2b now merges at
  19:24:13.7, six seconds *before* Step 3's fresh onchain fetch replaced
  the array at 19:24:19.67, so the first refresh of every freshly created
  wallet re-creates the old rows; before Step 2b the only merge ran after
  the fetch and the fault was latent. (2) **deletion does not wait for the
  in-flight refresh**: wipe 1 ran while the launch refresh was still in
  Step 3; the cleanup deleted the rows at ~19:22:11.5 and Step 3.1 merged
  at 19:22:12.4, re-creating the row into the no-wallet state (contract
  rule 17 orders services, not the refresh task). Fix: reset the onchain
  service (array + 30 s cache) in `resetManagerState()`; note
  `resetTransactions()` also tries to clear `OnchainTransactionEntity`, a
  model that is **not in the schema** (`SwiftDataHelper.swift:49` lists
  `PersistentTransaction` only), so that persistence branch is dead and
  should go. For (2), the refresh should be awaited or cancelled before the
  cleanup's first destructive step — same family as the Tier 0
  partial-failure item. Ark rows are unaffected (their upsert diffs against
  bark's list, which is empty for a new wallet). Display only, no funds;
  Tier 1 because every delete → create in one session now shows a foreign
  transaction in a brand-new wallet.

### Tier 1 — What users hit every day › Multi-device (guiding doc: `Architecture/Multi_Device_Design.md`)

- [x] **Blocked-strategy copy** — already built (2026-10-09 hygiene pass):
  `DeleteWalletSettingView.swift:238-243` shows
  `settings_delete_warning_check_failed` when the blocker report is nil
  (landed in ed9d8fe). The old `DeletionStrategy.title/message` strings have
  no UI caller — Tier 4 dead-code line.

### Tier 3 — Polish by area › Receive

- [x] **Temporarily brighten the screen when showing a QR** — done
  2026-10-19: `ScreenBrightnessBooster` + `brightScreenWhileVisible()`
  (`ArkeMobile/Helpers/ScreenBrightnessBooster.swift`; the window scene's
  screen, not the deprecated `UIScreen.main`) on the two surfaces that
  render a QR: the invoice / addresses sheet (`LightningInvoiceSheet_iOS`)
  and the Tilt share overlay pages. User level saved on first boost,
  restored on dismiss and on leaving the foreground; iOS resets brightness
  on lock anyway. Simulator log 2026-10-19 (`category ==
  "ScreenBrightness"`, iOS 27.0 iPhone 17 sim): boost on sheet open,
  restore on Done, restore on Home with the sheet up, boost again on
  foreground, restore on Done, nothing on a tab round-trip — 6 lines, all
  as predicted. The first cut routed dismissal through an `onChange` on
  the sheet's own view and never restored (dismissed view tree, no body
  pass); caught by the same simulator run, fixed before build. The change
  ramps over 0.5 s (eased) after the instant jump read as a flash.
  Device-checked by Christoph 2026-10-19 ("works well"). Known limit: a
  Control Center change made while the sheet is up is overwritten by the
  restore. Finding on the way: the Receive tab's addresses page shows no
  QR at all — addresses with copy buttons and a share button only — so the
  QR lives in the sheet; the item's wording assumed otherwise.

### Tier 3 — Polish by area › Activity, transaction details, tags

- [x] **Balance tag shows "-0 B fees paid"; needs a no-fee state** — done
  2026-10-19: `TagRow` (`TagsView_iOS.swift`) shows "No fees paid"
  (`tags_no_fees_paid`) when `totalFees == 0`; the "—" for a tag with no
  transactions is unchanged. Not screenshotted in that state: it needs a
  wallet with fee-free internal transfers, which the simulator wallet
  lacks (list with "—" rows captured); device check with the real wallet.
- [x] **Exit status — long-press copy copies the truncated txid** —
  2026-10-19: not reproducible in the current code. The only long-press
  copy in the exit detail, `CopyableTxidRow` (since 152f0e3, 2026-07-15),
  copies the full id. Three txids in the state history
  (`ParsedStateDetails`: the processing-state transaction list and the
  "Claim TX" of claim-in-progress / claimed) were shown truncated with no
  copy at all; they now go through `CopyableTxidRow` too, so every exit
  txid on screen copies in full. If the report meant another screen,
  reopen with its name. Not screenshotted (needs an exit in progress).

### Tier 3 — Polish by area › Balance, board / offboard

- [x] **Loading wave on the balance details totals** (Christoph, 2026-10-19,
  PROPOSED — "not 100% sold"; built 2026-10-19, see the end of this
  entry): the balance card's glyph wave
  (`BalanceLoadIndicatorModel`) could also run on the separate payments and
  savings totals in the balance details view, each driven by whether *its*
  data is still loading (the Ark balance arrives before the onchain sync
  since the Ark-first refresh, so the two would settle at different
  moments). Purpose: someone wondering what is still loading gets the
  answer without a spinner or copy. **DECIDED 2026-10-19** (Christoph:
  "tackle the loading wave next") — rides in the Train 1 cosmetic pass.
  Premise check: no per-source loading signal existed; `isRefreshing`
  covers the whole refresh. Built as two flags written by `performRefresh`
  (Ark settles after Step 2b's early publish, onchain after Step 3's
  onchain balance read, both cleared when the refresh ends) and the card's
  wave machinery extracted into a `loadingWave(isLoading:)` modifier
  (`Shared/UI/LoadingWaveModifier.swift`) the two totals and the balance
  card share. Verified 2026-10-19 by the modifier's info-level log lines
  (`category == "LoadingWave"`) on the iOS 27.0 iPhone 17 simulator, two
  pull-to-refreshes on the details view: both totals arm at the pull; the
  Payments total returns to idle 0.2 s later when Step 2b publishes, so it
  never shows (the 1 s arming guard); the Savings total arms at 1 s, starts
  its pass, and finishes the pass when Step 3 ends; the Activity card still
  waves on the launch refresh. On the zero-balance simulator wallet the
  onchain sync lasts ~2 s, so the Savings wave is one pass; on the phone it
  runs for the ~25 s sync. Not seen in motion — device look owed. Tooling
  note: a first "no wave" verdict came from a stale simulator build (the
  run destination had been switched back to the phone, so Xcode built the
  device slice); always rebuild after switching destinations.

### Tier 3 — Polish by area › Refresh

- [x] **Warn when total VTXOs are under 330 sats** — done 2026-10-11 with the
  balance-card state: the row says "Too small to refresh" with the floor,
  the modal disables Start and names the amounts, the manual path returns
  `.belowMinimum` (`Features/Refresh_Deduplication.md` §10).

### Tier 3 — Polish by area › Settings, devices, deletion

- [x] **Rejoin wallet screen is unstyled** — already done by Christoph
  before 2026-10-19 (the committed `RejoinWalletView` has the circular icon
  and glass button); the line was stale from the Reminders merge. A second
  restyle generated on 2026-10-19 was reverted the same day. Note for
  Tier 3 evidence: Xcode previews cannot JIT-load the static `BarkFFI`
  framework in this setup (`CouldNotLoadInputStaticArchiveFile`, same for
  a view that imports nothing bark-related), so screens without a
  reachable simulator state need the device.

### Tier 3 — Polish by area › First use

- [x] **Image in move-to-payments has a slight white line on the left** —
  done 2026-10-19: it was in the asset. `board.jpg` column 0 averaged RGB
  (255, 253, 240) and column 1 (127, 112, 96) against ≈(90, 62, 33) for the
  picture; the two leftmost columns are cropped off (1001 → 999 px wide),
  re-measured clean. `offboard.jpg` has no such edge. The view's
  `.fill` + `.cornerRadius` + `.clipped()` chain is unchanged. Device check
  owed with the boarding minimum above (same modal, same gate).

### Tier 4 — Tech debt and deferred by design › Device registry cleanup

- [x] **Devices-list display scoping** — already done 2026-09-24 (Done log,
  Linked Devices wallet-hash scoping; both list views filter on
  `device.walletHash == accountWalletHash`). Closed 2026-10-09.

### Tier 3 — Polish by area › Send

- [x] **How to detect if an address is from a different Ark server?** —
  answered 2026-10-19, no app work filed: bark rejects an Ark address it
  cannot deliver to up front in `sendArkoorPayment` ("rejected up front,
  leaving the VTXOs spendable rather than cosigned", binding doc at
  v0.25.0), and `validateArkoorAddress(address:)` is the unadopted
  pre-check (`Bark_Bindings_Unadopted_API.md` §2) should the send flow want
  to tell the user before the attempt.

## Moved from the open list 2026-10-27

### Tier 0 — Funds or security at risk

- [x] **Pin `bark-ffi-bindings` and BIP39 to tags, not branches** — closed
  2026-10-27 (moved up from Tier 1 2026-10-09: supply chain into the
  component that holds keys). bark went to an exact revision on 2026-10-26
  (a68c69b, v0.26.0) and to `4670c1a` (v0.26.1+bark-0.8.0) on 2026-10-27;
  BIP39 went from branch `main` to exact 3.0.0 the same day (Christoph, in
  Xcode's Package Dependencies UI). Both were already resolving to those
  commits, so the resolved pins did not move. In the same pass bdk-swift
  went 2.3.1 → 3.1.1 (one call-site change in `BDKFeeEstimator`, the
  `NetworkKind` constructors) and qrcode 27.13.0 → 28.1.0 (no call-site
  change). Rules, the update recipe and the stale-`.pcm` trap are in
  `Development/Setup.md`.

### Tier 1 — Send and fees

- [x] **Fee row three-state, Lightning half** — closed 2026-10-27
  (PROPOSAL 2026-10-07; onchain half built the same morning). The ranker
  no longer hides a failed Lightning estimate behind a static 20 sats
  (`PaymentDestinationSelector.estimateFee` returns nil, viability judges
  the amount alone); the row says "Estimating…" while the request is open
  and "unavailable" when it failed; the unrendered `feeText` accessor chain
  is gone, so one screen can no longer show two fees. In quick mode with no
  viable destination Send is disabled by `canSendImmediately`. Write-up:
  `Features/Send_Fee_Quotes.md` §8.
- [x] **PROPOSED — gate Send while the fee row says "Estimating…"** —
  closed 2026-10-27, DECIDED and built as `SendBlocker.estimatingFee`: the
  row says "estimating" from the first keystroke (not from the end of the
  debounce, review F3) and Send is disabled with "Estimating the fee…"
  under it until the quote lands. The follow-on question, gating the
  approximate placeholder after a failed quote, is its own PROPOSED entry.
- [x] **Send-all can exceed bark's Savings balance** — closed 2026-10-27.
  `OnchainSendAll.cappedAmount` caps the drain at bark's `spendableSat`
  minus the drain fee; review F1 of the second pass found the capped
  amount re-quotes with a change output and a larger fee, so
  `OnchainSendAll.refit` shrinks it until amount plus fee fits, keeping the
  largest amount that fitted across BDK's non-deterministic coin
  selection. Simulator: 130,972 + 7,713 within 141,572, no orange flag,
  Send enabled. Write-up: `Features/Send_Fee_Quotes.md` §8.
- [x] **BDK fee estimator is blind to onchain funds after a relaunch** —
  closed 2026-10-27 (found 2026-10-19 as "blind to funds that arrived after
  its one full scan"). Root cause found the same day the fix shipped: the
  shadow wallet never called `Wallet.persist`, so in bdk 1.0+ nothing it
  learned reached SQLite and every launch started from an empty chain state;
  the revealed-address theory in the original entry was the symptom's
  shape, not its cause. Fixed by persisting after every applied update plus
  a 30 s sync window; the full-scan retry stays as the safety net. Device
  evidence (Christoph, mainnet, 2026-10-27): consecutive relaunches, no
  `finds no funds … running one full scan` line, first quote in about a
  second. Write-up: `Features/Send_Fee_Quotes.md` §8.7.
- [x] **Send-all waits ~5 s before the amount appears** — closed 2026-10-27
  (Christoph, mainnet device, same evening). The balance button filled the
  field only after the shadow wallet's incremental sync and drain build; it
  now fills at once with bark's spendable minus the rough placeholder fee
  while the fee row says "estimating" and the gate keeps Send disabled, then
  takes the exact drain amount. Same commit: the quick flow's destination
  row is a button only when there are alternatives, so a single destination
  is no longer dimmed as a disabled button. Device-checked "works great".
  Write-up: `Features/Send_Fee_Quotes.md` §8.9.

- [x] **Gate onchain sends while the mainnet fee estimate sits at the
  ceiling** — closed 2026-10-27 (DECIDED 2026-10-19 as a Train 2 item from
  the mainnet-ceiling adversarial pass). Built as `SendBlocker.feeEstimateUnreliable`
  and `FeeDisplayState.unreliable`: when the mainnet fast tier equals
  `FeeRateService.mainnetMaxRateSatPerVb` the fee row reads "Estimate
  unreliable" in orange and Send is disabled for onchain destinations; Ark
  and Lightning stay usable; the gate lifts on the next fetch below the
  ceiling. Unit-tested (`SendGateTests`). The definition of done asked for a
  device look with a forced clamp; **waived, DECIDED 2026-10-27** (no debug
  override; the condition cannot be produced on a real network, the state
  is rendered by the same path as the other fee-row states that were
  device-checked). `Features/Send_Fee_Quotes.md` §8.3.
- [x] **PROPOSED — gate Send on the approximate placeholder too** — DECIDED
  2026-10-27 **not to gate**. After a failed onchain quote the row shows the
  grey "~₿ …" placeholder and Send stays enabled. Reasons: the placeholder is
  marked approximate and sized not to undershoot the simplest Taproot send;
  the common failure (the never-persisted shadow wallet) is fixed; when
  Esplora is down bark's own send fails too, so a gate would add little while
  blocking all onchain sending. Revisit when bark exposes its own onchain
  estimate and the shadow wallet goes away.

## Train 1 (opened 2026-10-08, closed 2026-10-27) — archived Current train block

Moved verbatim from `Open_Follow_Ups.md` when Train 2 took over the block.

**Train 1** — opened 2026-10-08.

| Stage | Status |
|---|---|
| Decide | rulings done 2026-10-10 (15 of 16; exploration season explicitly deferred); picks below PROPOSED, Christoph to confirm |
| Build | started 2026-10-09 with the hygiene pass; **cut DECIDED 2026-10-19** (see below); **closed 2026-10-19** — fee ceiling, cosmetic pass and loading wave all committed (through b270c7d), 531/531 |
| Review | per cluster as built (deletion cluster: four adversarial passes, all filed); `/code-review` over the range since build 23 on 2026-10-21 |
| Device | deletion cluster fully device-checked (10-14, 10-15, 10-16, 10-19); owed cosmetic looks done 10-21; **manual pass on the frozen build done 2026-10-21, everything works** (Christoph); the remaining checklist items are Tier 2 debt and do not gate the upload |
| Release | **2026-10-21**: code frozen at `fd4e2f8`, suite 566/566, `/code-review` ten findings filed (DECIDED 2026-10-21: none fixed before the upload, all ride into Train 2 with their clusters), **build 25** bumped and committed; TestFlight upload + notes next |
| Soak | Plan B Forum, Lugano, from 2026-10-22 — a week of conference use on the new build |

**Cut DECIDED 2026-10-19** (Christoph: TestFlight before Lugano). Build
closes with: the Tier 0 mainnet fee-rate crash (cluster 4's first item,
pulled forward because mainnet payments at a conference are the field
condition) and a cosmetic pass from Tier 3 — QR screen brightening,
"-0 B fees paid" no-fee state, exit-status txid copy, onboard-modal minimum,
move-to-payments image line, rejoin screen styling, plus the two added the
same day: activity rows dated by the movement's own time rather than the
wallet's processing time, and (PROPOSED, not yet picked) the loading wave on
the payments / savings totals of the balance details view. Moved to Train
2: the rest of the deletion cluster (four unprotected store writes, exit
Live Activity on demotion + dead `closeWallet()`, abort-after-unregister),
clusters 3, 5 and 6, the remainder of cluster 4, the new Tier 1 gate on
onchain sends at the fee ceiling (DECIDED 2026-10-19), and the exit cost
estimate replacement via `estimateEmergencyExitFee` (Tier 1 "Exits",
DECIDED 2026-10-19, with the dead ArkéUI fee arithmetic deletion in the
opening hygiene pass).
Cosmetic pass built and committed 2026-10-19 (six items ticked in Tier 3;
the activity-dating item's step (c) came back negative and its (b) became
upstream ask 20; the loading wave was DECIDED the same evening and is
committed). Brightness device-checked. The device looks owed before the
upload (loading wave in motion, boarding modal minimum + image, tags no-fee
row, exit state rows) were done by Christoph, confirmed 2026-10-21. Code
frozen at `fd4e2f8` for his manual pass, mobile suite 566/566 via
`xcodebuild` on that commit. `/code-review` (medium, `06d3cfc..fd4e2f8`)
ran 2026-10-21 before the manual pass: ten findings, all filed (one Tier
0 deletion, two Tier 1, six Tier 3; the CloudKit import-gate claim is
already Tier 2 "Seeding scenarios" (2)), none fixed — fix-before-upload
is Christoph's ruling. Then bump to build 25 and upload.

The exploration-season ruling is parked until the most important items are
worked off (Christoph, 2026-10-09).

Tier 0 ranked on three axes — field evidence (observed loss / latent trap /
hardening), size of loss, cost of the fix including its device step. Twenty
items will not empty in one train; the ranking says which go now and why
the rest wait.

- Decide — done 2026-10-10, one decision per message in chat. Rulings that
  add Train 1 work: Savings default + no auto-switch (send cluster); nearby
  contact card (send-inputs cluster); Live Activity ends on demotion
  (deletion cluster); dead images deleted (build to confirm). Rulings that
  shape later trains: explicit linking accepted (scope pass first), S7
  ghost remedy only, S5 and the join notification after linking, expiry
  safety net (a)+(c) planned later, operator dependence recorded as contract
  rule 13a. Exploration season explicitly deferred.
- Build, Tier 0, in rank order, one cluster per session:
  1. **Divergence (field; funds safe server-side, user stuck):** the
     wallet-state-diverged cluster (classifier back-off ✓ 2026-10-11 and
     FFI log line ✓ 2026-10-11, committed `04e571f..b24fac1`; balance card
     refused state + floor on the manual path ✓ 2026-10-11, committed
     `31e0ad1..5a007ed`; orphan rows ✓ 2026-10-12 — a log artefact of the
     notification path, no rows existed, uncommitted); forfeit warning
     on deletion ✓ 2026-10-13 (amount + time to expiry, strategy-aware copy,
     uncommitted); permission-denied banner for expiry reminders.
  2. **Deletion (traced traps, same function):** skip the backup on the
     delete path ✓ 2026-10-14 (built, reviewed, device-checked the same
     evening, uncommitted; plan `Features/Wallet_Deletion_Backup_Skip.md`;
     the check surfaced the Tier 1 "deleted wallet's onchain row reappears"
     regression from 31e2f10, filed under Data safety); the two-word
     phrase confirmation next (DECIDED 2026-10-10, did not ride along;
     ✓ 2026-10-15 — own pushed screen between the info screen and the
     slider sheet; built, reviewed, committed `b42d536..daabaf8` and
     device-checked on one phone the same day, plan
     `Features/Wallet_Deletion_Phrase_Confirmation.md`; two-device
     override route on the Device checklist);
     partial-failure handling + `isDeleting` ✓ 2026-10-16 (gate on the
     refresh instead of a pause, DECIDED 2026-10-15; built, reviewed,
     device-checked, uncommitted; plan
     `Features/Wallet_Deletion_Partial_Failure.md`); ghost-hardening
     residual (clear-first + surfaced unregister error, same in
     `unlinkDevice`); wrap the four unprotected store writes; end the exit
     Live Activity on demotion + drop dead `closeWallet()` (DECIDED
     2026-10-10, same file).
  3. **Phrase exposure (hardening, cheap):** clipboard 2–3 min + QR-sheet
     selection off; screen-capture / `privacySensitive` on the four phrase
     surfaces. Device check: Handoff paste at 60 s and local paste at 70 s.
  4. **Send inputs (hardening, cheap, one detector):** mainnet fee ceiling +
     test; BIP-353 query skip + softer error; paste fallback + the shared
     `detectFormatOrNil` fix (also header proposal (d)); nearby received
     sheet shows a contact only when every URI destination is theirs
     (DECIDED 2026-10-10).
  5. **Boards (incident-derived, small):** `maxVtxoAmount` into the boarding
     form, refuse client-side, disable while the server is unreachable.
  6. **Ops, Christoph's hands:** rotate `RELAY_API_TOKEN` on the relay and
     move the token out of the tree; pin `bark-ffi-bindings` and BIP39 to
     revisions in Xcode's Package Dependencies.
  Then the Tier 1 cluster: the three send proposals (address header, fee
  three-state incl. the static-20 fallback, onchain from Payments) — the
  last one needs the onchain-default ruling. Added 2026-10-12 (DECIDED):
  the Tier 1 Connectivity icon fix, "no Ark connection" shown for the whole
  launch refresh — built and reviewed the same day, device check in the
  Device stage (one launch, icon must not appear); and the Tier 1 launch
  load indicator (built, reviewed and device-checked 2026-10-13 as a glyph
  wave on the amount; DONE, Device stage has nothing left on it). Added
  2026-10-14 (DECIDED): the Tier 1 Connectivity item "Ark data waits for the
  onchain sync on every refresh" — Step 2 split into Ark sync → early Ark
  publish → onchain sync, plus the balance service publishing the Ark
  balance on arrival; plan in `Features/Launch_Ark_First_Refresh.md`, device
  check one unattached cold launch with a mailbox payment waiting.
- Deferred to Train 2, each with its reason: claimed-exit funds (design pass
  on the claim address + test rewrite); backup binding to wallet hash
  (format change on seed-adjacent state, design first — moves into this
  train if the mainnet user confirms a restore); `checkReadOnlyMode` (fix
  after the Tier 2 self-unlink run in the Device stage settles the shape);
  metadata-import name merge (medium, no field evidence; pull forward if
  cluster 4 finishes early); security gating (design unblocked 2026-10-10,
  explicit linking accepted; build with or after the linking scope pass); the
  offline feature; CI; the bindings bump with bark's recovery fixes (waits
  on a bindings release from Second).
- Review — fresh-context adversarial pass per cluster against the five
  fault classes (`Development/Change_Review_Playbook.md`); findings fixed or
  filed, ledger lines written, then the device checklist
  (`Development/Device_Day_<date>.md`, dated the day Review closes).
- Device — the two-device set: deletion + rejoin, deletion strategy,
  second-iPhone read-only data, seeding scenarios (incl. the Faucetto
  duplicate), SwiftData import crash repro, self-unlink → relaunch; plus
  exit blocked state and exit completion with the stuck-signet wallet; plus
  the phrase-exposure paste checks from cluster 3.
- Release — bump build number, code-review pass, mobile suite via
  `xcodebuild`, TestFlight.
- Soak — 0xdead10cc signatures in Organizer, bark 0.25 day-15 renewal
  (~2026-10-11, observable on the current build already), auth-wake journal
  rows.

**Train 2 — PROPOSED 2026-10-19** (asked by Christoph while Train 1 waits
for its Release; Soak may overlap Decide and Build, not Release). Tier 0 is
not empty at Train 1's Release, so Train 2 takes nothing from Tier 3 or 4
beyond the already-DECIDED ArkéUI fee-arithmetic deletion. Build runs while
Christoph is in Lugano; Device is his first home stretch with both phones
afterwards, and the Lugano soak's findings are read into the picks before
Build closes. Picks, one cluster per session, in order:

0. **Bindings bump v0.26.0 (bark 0.8.0), Track A — the recovery release**
   (pre-empted to the front 2026-10-25 when Second cut the release; two
   mainnet users with diverged wallets re-import on it). Built 2026-10-25:
   compile fixes, balance totals with `needsRefreshSat`, `vtxoSwept` folded
   into cancelled, bark logger kept public, onchain `initialScan` after
   import; adversarial pass done, two findings fixed (ledger). Plan, device
   scenarios 1–6 and the users' procedure:
   `Migrations/Bark-0.25.0-to-0.26.0/`. Christoph next: pin the package to
   the tag, deploy the CloudKit schema (four new `ArkBalanceModel` fields) to
   Production, build 26, scenarios, TestFlight, procedure to the users.
   Track B (nine items) filed under Tier 4 "Bindings adoption" as the
   follow-on cluster. Soak of Train 1 closed 2026-10-25 on Christoph's
   return; its minor findings he records separately.
1. **Train 1 leftovers, Tier 0** — deletion residual (four unprotected store
   writes; exit Live Activity on demotion + dead `closeWallet()`, DECIDED;
   abort-after-Step-1 reorder, PROPOSED fix needs a ruling) and the
   permission-denied banner for expiry reminders. Plans exist, files are warm.
2. **Phrase exposure, Tier 0** — clipboard 2–3 min, QR-sheet selection off,
   `privacySensitive` / capture hiding on the four phrase surfaces.
3. **Send path, Tier 0 + DECIDED Tier 1** — BIP-353 query skip + softer
   error; paste fallback + the shared `detectFormatOrNil` fix; nearby sheet
   contact rule (DECIDED); onchain-send gate at the fee ceiling (DECIDED);
   BDK estimator full-scan-and-retry (option (a), PROPOSED). Lugano's
   send-path findings land here.
4. **Exits, DECIDED Tier 1** — `estimateEmergencyExitFee` replacement; its
   device step shares the stuck-signet session with the Tier 2 exit items.
5. **Boards, Tier 0** — `maxVtxoAmount` into the boarding form, refuse
   client-side. The "disable while unreachable" half waits on the
   connectivity signal (Tier 1 "can never show disconnected"), which is
   PROPOSED as the one Tier 1 connectivity pick if the soak evidences it.
6. **Ops, Christoph's hands** — rotate `RELAY_API_TOKEN` and move it out of
   the tree; pin `bark-ffi-bindings` and BIP39 in Xcode.

Pre-emption: happened 2026-10-25 (cluster 0 above); 5 and 4 move back one
slot each, and 4 is rewritten first (its premises changed at bark 0.8.0,
see the Tier 1 Exits entry). Deferred to Train 3 with
reasons: the three send proposals (design-heavy; the detector fix rides
with 3), claimed-exit funds and backup binding (design first),
`checkReadOnlyMode` (after the self-unlink run on this train's device day),
metadata-import name merge (no field evidence; pull forward if 2 is quick),
security gating (after the linking scope pass), the offline feature beyond
its signal. Device checklist: the Tier 2 two-device set, exit blocked state
+ completion, phrase paste checks, forced-clamp look, cold-launch export
with Step markers. Decide stage: the eight DECIDE lines below are PROPOSED
for bulk deferral except "disable the Settings exit entry while an exit is
active", which cluster 4 touches.

## Train 2 (opened 2026-10-25, closed 2026-11-23) — archived Current train block

Moved verbatim from `Open_Follow_Ups.md` on 2026-11-23 when the stage-gated
train was replaced by the change loop and release cuts
(`Development/Release_Process.md`, DECIDED 2026-11-23). The train never
closed on its own terms: four uploads shipped inside it, see the Builds
table at the top of the open file.

**Train 2** — opened 2026-10-25 with the bark 0.26 recovery release.

| Stage | Status |
|---|---|
| Decide | first cut DECIDED 2026-10-25 (recovery release, Track A / Track B); fee-cluster rulings 2026-10-27; the remaining picks are PROPOSED below |
| Build | 0.26 Track A built 2026-10-25; dependency bump (bark v0.26.1, bdk-swift 3.1.1, qrcode 28.1.0, BIP39 pinned) and the send-fee cluster in two batches built 2026-10-27 (`Features/Send_Fee_Quotes.md`) |
| Review | 0.26 Track A adversarial pass 2026-10-25; fee cluster two adversarial passes 2026-10-27, every confirmed finding fixed the same day, rework ledger updated |
| Device | 0.26 recovery scenarios (Christoph, before the upload); fee cluster device look 2026-10-27 (§8.8–8.9), two states unreachable on the phone and waived or left to their entries; device linking two-phone days 2026-11-16, 2026-11-17 and 2026-11-18 (`Development/Device_Day_2026-11-17.md`), everything passed except §5 deferred by ruling |
| Release | **build 26 shipped 2026-10-27**, the two diverged-wallet users informed. Next build (custom-server release): `/code-review` pass over `34bba59..HEAD` done 2026-11-04 at high effort, eight findings: four fixed the same day (Lightning Max returned a non-fitting probe, typed-amount precedence, import rollback left the bark handle open, resolver cancellation mapped to a failure; ledger rows), four filed (Tier 3 Send, Tier 3 Activity, Tier 4 Startup ×2). **Shipped 2026-11-04** (Christoph); the device re-check of "backup from another server refused" stays in Tier 2. **Range review `22829b1..HEAD` 2026-11-16:** four fault-class passes by area, 24 findings (8 CONFIRMED), record in `Features/Device_Linking.md` §17; fixes 1–5 built and reviewed 2026-11-17/18 (G1/D1, I1+I2, H1, H2+D2, N1 found on device), every CONFIRMED finding closed, the PLAUSIBLE set filed per tier 2026-11-18. **Build 28 shipped to TestFlight 2026-11-21** (range `99ed3ef..f7ffb5c`: bark 0.9.0 bump with the dust fix, device linking steps 1–6 and fixes 1–5, Lightning send settlement, import screen split, deletion export step, translation review pass); no `@Model` change since build 27, so no schema deploy; the single `/code-review` over the range was not run, the per-change adversarial passes stand |
| Soak | from 2026-10-27, Christoph's daily use |

Delivered from Train 1's deferral list: the Tier 1 gate on onchain sends at
the fee ceiling (DECIDED 2026-10-19; built as "Estimate unreliable" in the
fee row, device look waived 2026-10-27) and the Lightning half of the fee
row three-state. Also closed on the way: the blind shadow estimator (root
cause: it never persisted), send-all exceeding bark's balance, the pin-to-
tags Tier 0 item. Since the release: send onchain from the Payments
balance, built, reviewed and device-checked 2026-10-28
(`Features/Send_Onchain_From_Payments.md`), not yet in a build; recovery
phrase exposure (app-switcher and capture cover, hide toggle, QR text not
selectable, 180 s clipboard), device-checked 2026-10-29
(`Features/Recovery_Phrase_Exposure.md`), not yet in a build; Ark server
selection (cover-screen sheet, Default / Development / custom server),
built and reviewed 2026-10-29/30, committed and device-checked 2026-11-02
(`Features/Ark_Server_Selection.md`), not yet in a build; foreign-server
Ark address detection with the nothing-payable send form, built, twice
reviewed and device-checked 2026-11-04
(`Features/Foreign_Server_Ark_Address.md`), not yet in a build. These
four make the custom-server release (DECIDED 2026-11-04, Tier 0 does not
gate it). Also since: the deletion export step, built, reviewed and
device-checked 2026-11-12 (`Features/Wallet_Deletion_Export_Step.md`), not
yet in a build; its four-letter rule was removed again the same day.
Picked 2026-11-18: Lightning send settlement (`Features/Lightning_Send_Settlement.md`),
bindings bump v0.27.0 first as its own commit; both built, reviewed,
device-checked and committed 2026-11-18 (`401156d`, `7aea58f`).
Picked 2026-11-20: bindings bump v0.28.0+bark-0.9.0 (dust rejection on
Second's 0.9.0 server, forfeit unlock-hash fix), built, reviewed and
769/769 and device-checked the same day
(`Migrations/Bark-0.27.0-to-0.28.0/README.md`,
`Development/Device_Day_2026-11-20.md`); TestFlight release owed.

**Picks for the rest of Train 2 — PROPOSED 2026-10-27, Christoph to
confirm:** his Lugano UI observations first, one per session; then either
the Tier 0 security pass (relay API token in the repo; the phrase
cover and clipboard landed 2026-10-29) or the exit-cost
estimate replacement via `estimateEmergencyExitFee` (Tier 1 Exits, DECIDED
2026-10-19). Still deferred from Train 1 and not yet picked: the rest of the
deletion cluster (four unprotected store writes, exit Live Activity on
demotion + dead `closeWallet()`, abort-after-unregister), clusters 3, 5 and
6, the remainder of cluster 4, and the exploration-season ruling.

**Past trains:** Train 1 — opened 2026-10-08, build 25 frozen and shipped 2026-10-21 (mainnet fee ceiling, cosmetic pass, loading wave, part of the deletion cluster), soaked at Plan B Forum Lugano from 2026-10-22; Decide took two days, Build ten, Review and Device ran per cluster during Build, Release the day of the freeze. Its full block is archived in the Done log.

## Moved from the open list 2026-10-29

### Tier 0 — Funds or security at risk

- [x] **Recovery phrase screen-capture and app-switcher cover — DONE
  2026-10-29, device-checked by Christoph**: built
  2026-10-28 for the stored phrase (`PhraseExposureCover`, DECIDED: cover
  while not active, restore on return); device check passed
  (`Features/Recovery_Phrase_Exposure.md` §3). Import screen left uncovered
  (DECIDED 2026-10-29); delete confirmation and desktop stay open.
- [x] **Recovery phrase clipboard — iOS DONE 2026-10-29, device-checked;
  macOS half stays open (desktop residual entry)** (moved up from Tier 1 2026-10-09; the
  train and the ledger already treated it as Tier 0): expiry of 60 s
  (`copySecretToClipboard` default, `Shared/Helpers/Clipboard.swift:27`, sole
  caller `RecoveryPhraseSettingView.swift:78`) is too short to reach a
  password manager — raised to 180 s (DECIDED and built 2026-10-28). macOS still uses the plain general
  pasteboard with no expiry (`Clipboard.swift:17-18`) —
  `org.nspasteboard.ConcealedType` + delayed clear (**assumed**: a
  third-party clipboard-manager convention, not an Apple API; whether
  Universal Clipboard honours it is unverified — label stays until checked
  on a Mac + iPhone).
  - [x] **QR sheet bypasses the hardened Copy button — DONE 2026-10-29**
    (`ArkeQRCodeView(allowsTextSelection: false)`, device-checked; fault-class review of
    `0de06d4`, 2026-10-07, CONFIRMED, class 2): `RecoveryPhraseSettingView`
    (`:208-209`) hands the mnemonic to `ArkeQRCodeView`, which renders it as
    `Text(content).textSelection(.enabled)` (`ArkeQRCodeView.swift:73-76`,
    no selection parameter on the init); long-press → Copy writes the phrase
    to the plain general pasteboard with no `.localOnly` and no expiry, one
    button to the right of the fixed one. Fix: a parameter on `ArkeQRCodeView`
    to disable selection, or a secret-aware variant. Its only other caller is
    the desktop Receive QR (`ArkeDesktop/Views/Receive/ReceiveView.swift:215`);
    the mobile receive QR does not use this view. Same review also noted the
    desktop Send view calls `checkClipboardForAddress()` on every
    `didBecomeKey` (`ArkeDesktop/Views/Send/SendView.swift:93-97`) and the
    shared method (`Shared/Views/Send/SendViewModel/SendViewModel+Clipboard.swift`,
    comment at `:31` claims tap-only — false on macOS) logs the content at
    debug (`:48`); redacted on device, plaintext in the console. Desktop is
    parked, so note only. Device check owed for the iOS fix itself:
    two-device Handoff paste within 180 s (expect nothing) and local paste at
    ~190 s (expect nothing).
- [x] **Typed recovery words uncovered on the delete confirmation — CLOSED
  2026-10-29, kept as is (DECIDED 2026-10-29)**:
  `DeletePhraseConfirmationView` shows two typed words with their positions
  in the app switcher and during screen capture (review F3,
  `Features/Recovery_Phrase_Exposure.md` §4). A one-line
  `.phraseExposureCover()` was offered and declined. The import screen stays
  uncovered (DECIDED 2026-10-29).
- [x] **BIP-353: validate with DNSSEC instead of querying for nothing —
  DONE 2026-10-29** (merged the Tier 0 query-skip and the Tier 1 full-DNSSEC
  entries, DECIDED 2026-10-29). `BIP353Resolver` ran the DNS query and then
  a stub that always failed, so BIP-353 names were refused while the query
  still told the resolver who the user pays. Apple's validator
  (`kDNSServiceFlagsValidate`) was probed on the Mac, the simulator and the
  phone on Wi-Fi and cellular: it accepts the query, fetches the DNSKEY/DS
  chain and never reaches a verdict (mDNSResponder log evidence). DECIDED
  option B: two validating DNS-over-HTTPS resolvers (Cloudflare, Google) must
  both answer with AD set and identical `bitcoin:` records; TXT strings
  concatenated byte-wise; one `bitcoin:` record, case-insensitive; cache
  capped at the TTL. A documented deviation from the BIP's "MUST NOT trust a
  remote resolver". 24 tests, 607/607 suite, fault-class review (two
  CONFIRMED fixed, ledger rows), live check from the Mac, phone check
  2026-10-29: `₿matt@mattcorallo.com` resolves and pays, `satoshi@twelve.cash`
  refused as multiple records (by spec), a plain Lightning address still wins.
  Write-up `Features/BIP353_DNSSEC.md`.

## Moved from the open list 2026-11-02

- [x] **Ark server selection: cover-screen sheet with Default, Development
  and a custom server — DONE 2026-11-02** (DECIDED 2026-10-29). Built in
  three steps 2026-10-29: `ArkServerKind` beside the chain on
  `NetworkConfig`, full config persisted beside the id (UserDefaults + KVS),
  `BarkWalletFFI.probeServer`, `createWithoutServer: false`, testnet preset
  dropped; cover sheet (page one names the current server, Options page with
  the same rows, custom form with probe); faucet and relay gating on the
  server kind. Two adversarial passes 2026-10-29/30, every CONFIRMED finding
  fixed (same-chain server re-point guard, pending account sync gate, probe
  timeout race, backup server check). Committed `6b37012..d862c67`. Device
  2026-11-02: Zappin wallet created, Lightning both ways, second device
  synced the custom config and ran read-only, delete + re-import, signet
  regression, wrong URL at Check, backup from another server refused; the
  build-26 check waived (DECIDED 2026-11-02). Not yet in a TestFlight build.
  Plan and evidence: `Features/Ark_Server_Selection.md`.

## Moved from the open list 2026-11-04

- [x] **An Ark address from another server validates and fails only at
  send — DONE 2026-11-04** (DECIDED for the custom-server release). The
  ranker asks bark's `validateArkoorAddress` through
  `WalletManager.canPayArkAddress` (gated on bark's own `arkInfo()`, a
  server-cell read, since the app's connection flags are optimistic or
  never go false), remembers verdicts per server in
  `ArkAddressReachability`, and marks the row unviable with "Address
  belongs to a different server"; a BIP-21 falls through to Lightning or
  onchain. When every row is blocked by the request itself the three send
  flows hide amount, fee and Send (`nothingPayable`, typed
  `ViabilityReason`; fixable rows outrank dead ones). Two adversarial
  passes, four CONFIRMED findings fixed the same day (ledger rows):
  stale connection gate, verdict lost to `oneRowPerBalance`, dead row
  displacing the fixable one, contact flow reading an empty ranking.
  Coinos device check, simulator pass with a minted foreign signet
  address, copy and layout rework on Christoph's screenshots, then the
  full device list on his phone including the cold offline launch, all
  good 2026-11-04. Not yet in a TestFlight build. Plan and evidence:
  `Features/Foreign_Server_Ark_Address.md`.

## Moved from the open list 2026-11-10

Backlog hygiene pass 2026-11-10, relocation only. Rule DECIDED 2026-11-10
(Christoph: "do as you recommend", on the proposal of the same day): evidence
leaves the open file by verbatim move into a plan doc, never by rewriting; an
entry stays at a title plus about six lines, except a trace-shaped entry with
no history (no ticked sub-items, no superseded premises, no chronology), which
may run to about fifteen lines without a plan doc. Twenty entries over fifteen
lines and one history-bearing shorter one moved; the DECIDED fee-schedule
deletion (sixteen lines) was left in place because it closes with the next
hygiene commit. No `file:line` citation was converted to a symbol in the pass;
they travel as they stood. The stubs keep every verdict label (CONFIRMED,
PLAUSIBLE, PROPOSED, DECIDED + date), every cross-link and every pointer.

| Entry | Destination |
|---|---|
| Backup restore is newest-wins with no wallet binding | `Features/Backup_Restore.md` |
| Claimed exit funds invisible after seed import | `Features/Exit_Architecture.md` → Open gap: claim addresses after a seed import (moved from the backlog 2026-11-10) |
| Wallet state diverged from the server | `Features/Wallet_State_Divergence.md` |
| `checkReadOnlyMode()` infers primary | `Features/Read_Only_Mode.md` → Open finding: `checkReadOnlyMode()` infers primary (moved from the backlog 2026-11-10) |
| Deletion abort after Step 1 | `Features/Wallet_Deletion_Ghost_Hardening.md` → 7.1 Backlog entry text for the abort-after-Step-1 residual (moved 2026-11-10) |
| Failed boards leave onchain coins stranded on bark 0.7.1 | `Features/Board_And_Offboard.md` |
| Replace the hand-rolled exit cost estimate | `Features/Exit_Cost_Estimate.md` |
| The transaction upsert deletes duplicate rows | `Features/Transaction_Upsert_Duplicates.md` |
| CloudKit Production schema was never deployed | `Architecture/CloudKit_Realtime_Sync.md` → Production schema deployment (moved from the backlog 2026-11-10) |
| The activity screen shows "no Ark connection" | `Features/Offline_Experience.md` |
| Ark data waits for the onchain sync on every refresh | `Features/Launch_Ark_First_Refresh.md` → 10. The backlog entry and the first field result (moved 2026-11-10) |
| The app can never show "disconnected" once the wallet is open | `Features/Offline_Experience.md` |
| Offline / server-down experience | `Features/Offline_Experience.md` |
| A stuck Lightning receive is invisible | `Features/Lightning_Receive_State.md` |
| Debug export can come back empty or miss the first seconds | `Features/Debug_Log_Export.md` |
| Activity rows are dated by when the wallet processed the movement | `Features/Activity_Row_Dating.md` |
| Onboard modal (closed half) | `Open_Follow_Ups_Done.md` → Moved from the open list 2026-11-10 |
| Delete wallet with an exit in flight shows no funds warning | `Features/Wallet_Deletion_And_Rejoin.md` → Open: deleting with an exit, invoice or board in flight (moved from the backlog 2026-11-10) |
| Import — validate the phrase before handing it to bark | `Features/BIP39.md` → Open: pre-check the phrase before bark sees it (moved from the backlog 2026-11-10) |
| Translation debt | `Localization/Translation_Rollout_Plan.md` → Translation debt (moved from the backlog 2026-11-10) |
| Field cold launches run 10–20s, one at 74s | `Initialization/Launch_Performance.md` |
| Explicit daemon start is redundant and logs a bark error | `Initialization/Launch_Performance.md` |

The ticked text below sat inside open entries and moves here verbatim.

### Tier 0 — Wallet state diverged from the server: the four app defects

Closed 2026-10-11 and 2026-10-12 inside the open cluster; moved here verbatim on 2026-11-10. The open remainder lives in `Features/Wallet_State_Divergence.md`.

- [x] **`isAlreadyIssuedRejection` treats every `unusable_inputs` as "already
  issued into a round"** — done 2026-10-11 (`Features/Refresh_Deduplication.md`
  §9): verified at `server-0.7.1` that the tag fires for any unspendable
  input (spent, exited, banned; no expiry check) and the message names the
  ids. Now `isUnusableInputsRejection` + `RefreshRejection.classify`
  (in flight only when the ids are in `vtxoIdsBeingRefreshed()` after the
  refetch) + `RefreshRejectionBackoff` (24 h per id, device-local
  `com.arke.refresh.rejectedInputs`, pruned to the spendable set, batch
  entries yield inside the 144-block valve). Manual path returns
  `.rejectedByServer`; the modal says "Can't refresh from this device" with
  the recovery-phrase + contact-support hint, never "funds lost". 16 unit
  tests (four implementation-restating ones dropped on review, 2026-10-11);
  wipe key added. Adversarial pass 2026-10-11 fixed two CONFIRMED
  findings in-session (a stale Pending movement on an expired VTXO passed
  Guard C's valve and would have read as "in flight" — in-flight now means
  *newly* locked since the pre-call read; the card's list now mirrors the
  back-off so a partial batch cannot report success). Left open from that
  pass, no app fix: **bark's daemon joins every round's first attempt for
  maintenance refresh** (`join_round_for_maintenance_refresh`, bark-0.7.1
  `daemon/mod.rs:155-160`) with the same dead VTXOs, so one Failed refresh
  row per *round* keeps arriving regardless of the app-side back-off —
  confirm in the next field log (bark lines "Joining round … for maintenance
  refresh" / "Maintenance refresh rejected"); it is the bindings bump's to
  fix; defect 4 turned out to be a log artefact, no app-side rows to prune
  (2026-10-12), so the Failed rows that remain are bark's own. Also: a
  `NotFound` ("input vtxo does not exist") rejection is deliberately not
  matched and would still retry as an ordinary error — fold into the Tier 4
  typed-errors item. **Device check owed**: no reliable repro from the app
  (needs the server to refuse); watch the next debug export from the mainnet
  user for the new FFI line carrying the server text with ids (confirms the
  `{:#}` chain reaches the app — plan claim C4, derived), the warning
  "holding them back for 24h", and one app-side Failed row per day.
- [x] **The balance card has no expired state at all** — done 2026-10-11
  (`Features/Refresh_Deduplication.md` §10). The card now resolves one of
  refreshing / refresh now / refused / too small / countdown / idle via
  `BalanceRefreshCardState`, with the same Guard B → Guard C (valve) →
  back-off order as the service; refused shows "Can't refresh from this
  device" + the held-back amount, no CTA; the 330 floor is one shared
  constant on the auto path, the manual path (`.belowMinimum`) and the
  card; a new `refreshStatusVersion` reloads the card *after* a verdict is
  recorded (the refetch bumped `transactionVersion` too early). Adversarial
  pass fixed two CONFIRMED findings in-session (a dust sibling masked the
  refusal; modal/card contradiction), 8 new tests, 34/34 scoped. Mixed case
  (refreshable + held back) DECIDED 2026-10-11: the compact row shows the
  primary state only; the "Held back" row lives on the full card. New
  keys (5) wait for the next translation batch. Device check owed with defect 1's: the mainnet
  user's next export should show the row, and a tap landing on the refused
  screen. Headline balance untouched (DECIDED 2026-10-11, row only).
  Original entry: The only place the app
  labels a VTXO Expired is the X-Ray row (`VTXORowView.swift:22-48`), and
  even there `VTXOListView_iOS` offers "Refresh all (Free)" with no expiry
  exclusion. Both refresh-status containers hardcode `isExpired: false`
  (`BalanceRefreshStatusContainer.swift:63`, `…Compact.swift:68`), the view
  model has no expiry notion and says "Refresh now" whenever
  `hasVtxosToRefresh`, and the ArkéUI `expiredContent` branch is dead
  outside previews. Hook added 2026-10-11:
  `VTXORefreshService.recentlyRejectedVtxoIds` is the set the service will
  not re-submit, and `BalanceRefreshStatusViewModel` already excludes it
  from `vtxosNeedingRefresh` — so today a rejected VTXO draws **no CTA and
  no explanation** on the card while still counting as spendable; the honest
  copy exists only in the refresh modal's `.refused` state (reachable now
  only via the race). This item supplies the card's own state for that set. The balance counts expired VTXOs as spendable because
  bark 0.7.1's `Balance` has only `spendable`/`pendingExit`; upstream master
  adds `Balance.needs_refresh`, which keeps them out of spendable, so the
  next bindings bump may deliver the balance half. These VTXOs need their
  own state, and the copy must not claim "expired, funds lost" — the app
  cannot tell a sweep from a divergence. Honest version: no refresh CTA,
  "these coins can't be refreshed from this device; recovering the wallet
  from your recovery phrase may restore them — contact support first", the
  amount shown apart from spendable. Same gate, same fix: **don't show
  "Refresh now" below the 330-sat floor** `VTXORefreshService` already
  applies (merged from Tier 3 Refresh 2026-10-09) — the CTA should be
  driven by what the service would actually refresh.
- [x] **The FFI log line loses the server message** — done 2026-10-11:
  `BarkWalletFFI+VTXO.swift` now logs `localizedDescription` with
  `privacy: .public` for the delegated-refresh call only (the server text
  carries VTXO ids, which bark's own selection logger already prints). The
  other ~160 `\(error)` FFI log lines stay for the Tier 4 typed-errors item.
- [x] **Every failed refresh attempt leaves an orphaned local row, and the
  orphans are the user's "growing list of Failed refresh rows"** — closed
  2026-10-12, premise wrong: there are no orphan rows. In the 2026-10-09 log
  every full-list pass (41, 42, 43 movements) matched all local rows and
  reported no orphans; all 231 "no longer exists on server" lines came from
  `processSingleMovement`, which wraps one notification movement in an
  array and reused the full upsert, so the orphan check ran against a
  one-element list and named every other Balance-tagged transfer. The
  38 → 39 step is the new Failed refresh row receiving the Balance auto-tag
  (refresh → transfer → `autoTagInternalTransfer`), counted on the next
  notification pass. The growing "Failed refresh" list is bark's own
  movement list (one real Pending → Failed movement per attempt), reduced
  by defect 1's back-off and otherwise the bindings bump's; hiding such
  rows is the separate Tier 3 line (Christoph, 2026-10-12: own focused
  item, not this cluster). Fix: `upsertTransactionsFromServerData(_:
  isCompleteMovementList:)`, the notification path passes `false`; the
  full-list path logs one summary warning per refresh instead of one line
  per row, and only for `sourceType == "ark"` rows (Christoph's 2026-10-12
  device log showed the one remaining "orphan" was his single onchain
  receive, which shares the table and never matches a movement). No rows
  are deleted on either path (unchanged). Ledger line 2026-10-12. Original
  entry: In the 2026-10-09 log each attempt adds one bark
  movement (41 → 42 → 43) *and* one more "tag assignment on orphaned
  transactions" (38 → 39): a `PersistentTransaction` whose `movement_<id>`
  txid matches no movement in the next list, kept because auto-tagging
  gave it a tag (`TransactionService+Upsert.swift:357-369`, "let them
  remain to preserve user tags"). 38 orphans ≈ 38 attempts. Find the id
  mismatch first (the row created from the daemon notification in
  `processSingleMovement` vs. the row from the list — same movement,
  different txid?), then decide pruning (orphans with only auto-tags are
  safe to drop), and log once per refresh at warning level instead of
  231 ERROR lines per session.

### Tier 3 — Onboard modal: the closed half

The whole entry as it stood, moved here verbatim on 2026-11-10; the struck-through half closed 2026-10-19 and the open half stays in the open file as a shorter entry.

- [ ] **Onboard modal**: ~~minimum value only shows after X-Ray was
  visited~~ (done 2026-10-19 — root cause: `CacheManager.arkInfo` expires
  after five minutes and is not observable, so the modal read an empty
  cache and showed "Loading minimum amount…" until a refresh or an X-Ray
  visit refilled it; `BoardingModalView` now calls
  `WalletManager.cacheArkInfoIfNeeded()` on open and holds the minimum in
  view state. Not screenshotted: the modal is gated on a savings balance
  the simulator wallet lacks — device check owed, together with the image
  line below);
  add fee info; success message with duration; test the error state.
  **Offboard modal**: add fee info; add data to success (claim required?);
  test the error state. **Boarding**: calculate and display the network fee;
  adjust the amount input to the unit setting; offboard takes a long time.

## Moved from the open list 2026-11-13

- [x] **DECIDED 2026-11-13 — explicit device linking scope pass: state
  model and five flows, build pending.** Plan: `Features/Device_Linking.md`.
  Rulings, all Christoph's in one session: (1) a per-device state model
  replaces the inferred six-signal detection, with the evidence rule "no
  path opens bark without a valid link record and a primary own row;
  unknown is read-only"; (2) order of work: evidence rule and link record,
  link screen, fast entries with identity plus the Devices screen,
  make-primary flow, delete-flow remedy and launch-check screen, docs;
  (3) link screen: a primary reinstall sees it with its own copy, no
  decline button, a late seed is not a second acknowledgement, the action
  enables on the first CloudKit import or after about 30 s, existing
  installs self-heal silently; (4) the "Left" state, the tombstone and the
  rejoin screen are removed, a local delete routes to the link screen with
  a "you removed this wallet" variant, and a surviving breadcrumb covers
  the KVS-transient case; (5) make-primary is a three-branch guided flow:
  handover waits on the old primary's flag and its synced backup, takeover
  warns and unlinks then promotes with a plain confirm, direct promotion
  when no primary row exists; demote stays standalone and waits for its
  upload; the link-screen entry (S5) comes after the flow; (6) removal
  stays allowed on the primary with one explanatory line; (7) vocabulary
  is Primary / Secondary only; (8) fast KVS entries carry name and
  platform, the Devices list shows no sync state and no "Unrecognized
  device"; (9) the delete flow's blocked case gets a per-blocker unlink;
  (10) the launch check shows one view for deleted-elsewhere, signed-out
  and different-account, two safe exits, never automatic, and detection
  re-runs on the KVS account-change reason; (11) the hash-gone,
  seed-present window stays as today, documented. Correction: the
  2026-10-10 record's clause "retires the pre-open network reconcile
  patch" was wrong, rule 22 runs on every open; withdrawn. Five assumed
  facts (ubiquity identity token, metadata query and download for the
  backup, CloudKit-toggle detectability, bark's view of a stale restored
  backup, keychain deletion propagation) block the steps that rest on them
  until checked (§7 there).
- [x] **Unlink-by-other → relaunch run — done 2026-11-13 (Christoph, two
  phones).** Recipe in `Features/Read_Only_Mode.md`. Result: the traced
  session-long spend window did not occur; the first relaunch flashed the
  primary layout and went read-only in the same session, because the
  main-actor registration lands before the detached mode check reads the
  row. The Tier 0 entry carries the residual (race, UI flash, headless
  BGTask path) and a PROPOSED move to Tier 1; the fix stays the evidence
  rule in `Features/Device_Linking.md` §2.3.
- [x] **`checkReadOnlyMode()` infers primary — fixed 2026-11-13 (linking step 1, not yet device-checked):** a missing or unreadable
  device registration sets `isReadOnlyMode = false`, against Principle 2 /
  contract rule 15; sibling `shouldBlockWalletAccess()` answers `false` on
  an unreadable device ID. Reached when another device unlinks this one
  (S4). **Device run 2026-11-13: no spend window.** The relaunch flashed
  the primary layout and went read-only in the same session, because the
  main-actor registration lands before the detached mode check reads the
  row. Residual: a race with no ordering guarantee, the UI flash, and the
  headless BGTask path where nothing registers. Fix DECIDED 2026-11-13: the
  evidence rule, build step 1 of `Features/Device_Linking.md` §2.3.
  Moved here from Tier 0 (DECIDED 2026-11-13) as part of that step. Trace,
  result and recipe: `Features/Read_Only_Mode.md`;
  `Development/Contract_Audit_2026_11.md` A.1.
  Build record: `Features/Device_Linking.md` §11.5. `checkReadOnlyMode` and
  the access gate fail closed; the gate reads the own row on headless
  launches through the app container; unlink, unregister and the full wipe
  clear the KVS primary flag; create/import register with the hash they
  computed; device-ID item migrated to AfterFirstUnlockThisDeviceOnly.
  Adversarial pass: five findings, all fixed the same day (ledger rows).
  2026-11-14: Christoph confirmed the upgrade self-heal and a plain create
  on device; the forced-BGTask check cannot reach the headless gate (plan
  §11.5), covered by `OwnRowEvidenceTests` instead. Live unlink added the
  same day (§11.6, second adversarial pass, KVS fast path removed, no-backup
  closure, post-open mode re-check; three ledger rows). Tests: full mobile
  suite 694 (689 passed, 5 skipped, 0 failed). Two-phone live-unlink check
  and the mid-open race both passed on device 2026-11-14 (§11.6). Nothing
  owed; commit pending.

## Moved from the open list 2026-11-16

- [x] 2026-11-16 **Explicit device linking — build** (DECIDED 2026-11-13, plan
  `Features/Device_Linking.md` §8): six steps, each with its own adversarial
  pass. Steps 1–4 built, device-checked and committed (last 804aa72,
  2026-11-16; records §11–§14). **Step 5 (delete-flow per-blocker unlink,
  launch-check screen, account-change re-detection) built, reviewed and
  unit-tested 2026-11-16** (§15.4; five findings fixed, two of them
  confirmed); owed: the five device checks in §15.5, then commit. Next:
  step 6 (docs, translations). Open checks: per-app iCloud toggle
  (optional); the Keychain-off seed entry is Tier 2 debt.
  Closed 2026-11-16: step 5 device checks passed (§15.5) and committed
  (0e64ed8, 299f86d); step 6 docs and translations in the same session
  (§16). Six steps, five adversarial passes, every finding fixed or filed;
  records §11–§16. Open elsewhere: Keychain-off seed entry (Tier 2), native
  review of the translations, desktop parity of the guided flow.

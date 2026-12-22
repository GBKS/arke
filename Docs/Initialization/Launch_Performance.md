# Launch Performance

**Status:** OPEN (Tier 4 Startup). The one-onchain-sync-per-refresh
restructuring from section 1 was built 2026-12-22
(`../Features/Onchain_Refresh_Time.md`); section 1 is kept as history. Companion to `Launch_Sequence_Contract.md` (the invariants) and
`../Features/Launch_Ark_First_Refresh.md` (the Step 2 reorder that was split
out of section 1 on 2026-10-14).

Moved verbatim from `Open_Follow_Ups.md` on 2026-11-10 (backlog hygiene pass, relocation only; the open entry is now a stub pointing here).

## 1. Field cold launches and the two onchain syncs

- [ ] **Field cold launches run 10–20s, one at 74s** (background event
  journal of the mainnet user, 2026-10-04..09; the 2026-10-07 export caught
  the launch refresh still inside Step 3 at 11s, no "Step 3.1" yet). Which
  Step 3 task is the long pole — `refreshAllBalances`, the onchain sync, or
  the block-height fetch? Add per-task timings to the Step 3 task group
  before guessing. Same timings answer the older **18s gap between
  `initialize()` called and executed** (device log 2026-09-08, suspect the
  dedup/queueing layer; merged 2026-10-09). Related: the CoreData error
  flood and the whole-app background launch below.
  Measured 2026-10-12 on Christoph's phone (mainnet, 26 VTXOs, 250
  movements, 1 onchain tx), two launches of the same build: attached to
  Xcode, wallet ready at 48 s with a 20 s call→execute gap; unattached,
  27.7 s with a 61 ms gap — so the call→execute gap is a debugger artefact,
  not the dedup layer. Unattached breakdown: open 0.3 s, server connect
  1.0 s, Step 2 11.9 s of which the BDK onchain sync inside `sync()`
  (`BarkWalletFFI+Server.swift`, runs before the Ark sync) is 11.6 s and
  the Ark sync 0.1 s; Step 3 13.5 s, movements done after 0.4 s, the rest
  is the onchain balance read (6.3 s) and "Onchain history stabilized after
  2 sync round(s)" (6.7 s). About 25 of 27.7 s are esplora/BDK syncs, run
  twice per launch. Long pole answered; the lever is one onchain sync per
  refresh instead of two, or the Step 2 onchain sync off the launch path.
  DECIDED 2026-10-12: Train 2 candidate, not Train 1 — the second sync is
  the 2026-08-13 balance-overcount guard ("history stabilised"), so the
  restructuring needs its own design pass. DECIDED 2026-10-13: once this
  has landed, revisit whether the balance card's load wave should end when
  the Ark data is fresh instead of at the end of the full refresh (today
  that would only halve the window, because Step 2's onchain sync precedes
  the Ark sync); until then the wave stays honest to the full refresh.
  Data points 2026-10-14 evening (journal, unattached, same build as the
  Ark-first change): cold launches of 26.5 s and 32.6 s four seconds apart,
  no step breakdown because the export had evicted the launch's info lines;
  the pull-to-refresh a minute later took 2.65 s with a 1.9 s onchain sync,
  so esplora was not slow at that moment. Christoph saw the balance and
  list refresh quickly and the load wave run about 12 s — if the wave
  ended at 12 s, `refresh()` returned then and the remaining ~20 s to
  "Wallet ready" sat in the post-refresh part of `initializePrimaryMode`
  (exit cache, default-data seeding, arkInfo, service starts), which took
  80 ms in the 13:01 export. Unexplained; needs a Console.app launch.
  DECIDED 2026-10-14 (evening): the wave stays honest to the full refresh
  for now, even though the Ark-first change made "end it at Step 2b"
  possible; Christoph wants to watch the new launch behaviour for a few
  days first. Revisit after that.
  2026-10-14: the Step 2 reorder (Ark sync first, early Ark publish) was
  split out as the Tier 1 Connectivity item "Ark data waits for the onchain
  sync on every refresh" (DECIDED, Train 1); what stays here is the
  one-onchain-sync-per-refresh restructuring and the "Ark-fresh ends the
  wave" revisit.

## 2. The redundant explicit daemon start

- [x] **Explicit daemon start is redundant and logs a bark error** (B6
  re-verified at bark 0.8.0, 2026-10-25: `Wallet::open` calls
  `start_daemon()` when `WalletOpenArgs.run_daemon` is set, and the Swift
  `WalletOpenArgs` has had `runDaemon: Bool = true` all along — so the fix is
  either dropping the launch `runDaemon()` call or opening with
  `runDaemon: false` where the app wants to own the start): bark
  0.7.1's `Wallet::open` starts the daemon itself (`Starting daemon for
  wallet …` is logged before `Existing wallet opened successfully` on every
  launch, 2026-10-14), so `initializePrimaryMode`'s `runDaemon()` call
  produces `Called Wallet::start_daemon while daemon was already running` at
  error level on every launch, and the FFI wrapper still logs "Wallet daemon
  started successfully". Check the bindings for whether `runDaemon` is
  still needed on any path (create/import, after `stopDaemonWait`), then
  drop or guard the launch call and fix the misleading success line. Also
  counts toward the "four BDK syncs per launch" observation: the daemon's
  own esplora sync at open, Step 2's, and the two Step 3 history rounds.
  (The Tier 4 concurrency line "Daemon auto-start on `Wallet.open()` (bark
  0.7.0)" said the same thing and was merged here 2026-10-19.)
  **Closed 2026-12-20**: re-verified at bark-0.9.3 (`Wallet::open` runs
  `start_daemon()` when `args.run_daemon`, and fails the open if that
  fails; a second start only warns) and in the bindings at v0.30.1
  (`runDaemon: Bool = true`). The launch `runDaemon()` call is removed
  from `initializePrimaryMode`; `stopDaemonWait` runs only from shutdown
  and the import rollback that deletes the database, so nothing needs a
  restart. The misleading "daemon started successfully" line went with the
  call. Adversarial pass 2026-12-20 agreed (its (e)). One BDK sync per
  launch less is not measured yet. Phone export 2026-12-21: one bark
  `Starting daemon` line, no "already running" error.

## 3. Baseline after the launch init deferral (2026-12-10)

Unattached cold launch from the icon, Console.app, iPhone 17 (device A of
the 2026-12-09 deletion check), Debug build of the tree at `03a3e08`,
signet wallet with a short history — so the total is not comparable to the
mainnet numbers in §1, only the pre-network part is:

```
🏗️ App runtime built (reason: scene, prewarmed: false, appState: inactive, build 0.02s, 0.12s after launch anchor)
⏱️ Wallet ready (success: true, prewarmed: false) 7.27s after launch anchor
```

The runtime (container, `WalletManager`, bark object) now costs 0.02 s and
exists 0.12 s after the launch anchor, after scene connection
(`Features/Launch_Init_Deferral.md` §2.2). On the attached run of
2026-11-25 the same fields read 0.02 s and the known debugger gap. This is
the number later launch changes compare against; the "half a second"
rule in that plan's §7 applies to these two fields, not to the total,
which the two esplora syncs in §1 dominate.

One reading from the secondary (iPhone 11 Pro, device B) the same day:
`build 0.19s`, but on a launch iOS had started itself for a BGTask
(`reason: backgroundTask, appState: background`), recorded in
`Features/Launch_Init_Deferral.md` §13; its 27.88 s `Wallet ready` is the
read-only path after a background launch and is not a baseline.

## 4. No server wait at wallet open (DECIDED and BUILT 2026-12-22)

`tryOpenExistingWallet` ended with `waitForServerConnection`, a 1 s poll of
`arkInfo()` for up to 20 s whose result only fed a log line. bark's dial had
never landed by the first look, so every launch slept a full second, and an
offline launch waited 20 s before Step 1 could report a failure. Removed.

What replaces it: the first refresh after an open retries the real handshake
after 1, 2, 2 and 2 s, with no attempt starting later than 8 s after the
first (`refreshServerAfterOpen`), because the poll also hid a first dial that
failed while the radio or DNS came up. Every other refresh makes one attempt.

Measured on the wallet simulator (iPhone 17e, signet, Debug, unattached, five
cold launches each, seconds after the launch anchor, median and range; "after"
is the final build):

| | Before | After |
|---|---|---|
| Server connected | 6.6 (6.5–7.1) | 5.8 (5.5–6.0) |
| Movements and Ark balance published (Step 2b) | 10.1 (9.3–13.4) | 10.0 (9.5–10.9) |
| Wallet ready | 16.9 (16.3–21.4) | 17.0 (16.4–18.6) |

So the connection is faster, and the data is not measurably faster on this
wallet. Two earlier builds of the same change read 9.5 and 9.7 for Step 2b.

"Server connected" before is derived from line timestamps; the line now
carries the anchor time and is notice level, so a phone export has it. The
trace shows bark scheduling a refresh the server rejects, twice, between the
connection and Step 2b; that is this wallet's state and probably hides the
gain (derived, not isolated). Not measured on the
phone yet, and no failing or hanging dial has been executed.

Other launch costs seen in one trace, not touched: about 1 s creating the
onchain wallet, 0.85 s in `Wallet.open`, 0.6 s in `printWalletState`, a
diagnostic that runs before the refresh.

Adversarial pass and re-check 2026-12-22:

- **Fixed:** a hanging dial could be repeated without a time limit (bark sets
  no connect timeout); the retry gate used `hasLoadedOnce`, which a read-only
  refresh also sets; a wallet closed during the dial got its verdict written
  back and its services started. The first fix for the last one also stopped
  a mailbox push after a headless open; `closeGeneration` replaced it.
- **Superseded the same day:** each handshake now also has a 10 s limit
  (`Features/Offline_Experience.md` §2.3).
- **Recorded:** a network that comes up 8 to 20 s after the open now ends in
  "disconnected" until the next refresh (Tier 1 "Nothing reconnects when the
  network comes back" owns it).
- **Recorded:** the card's next-round time is read once at open; if that dial
  fails it stays empty until a reload.
- **Recorded:** Step 2a now overlaps bark's own startup sync more, so Step 2b
  can publish just before a payment bark is still processing; Step 3 corrects it.
- **Recorded, older:** a close during Steps 2 to 4 still writes the verdict back.

Phone, 2026-12-22 (iPhone 17, mainnet, journal `cold_launch`, wallet ready):
8.9 and 8.9 s on the build before this change, 7.2 and 7.0 s after it. Two
launches each and no step breakdown, because the export covers only the last
session.

**Correction from the same export:** an airplane-mode launch never reaches
the handshake. `Wallet.open` itself fails (bark checks the genesis block with
Esplora first), so no retry runs, no verdict is written, and the icon comes
from the 15 s fallback. The offline waits described above apply only when
Esplora answers and the Ark server does not. The closed wallet is its own
Tier 1 item in `Open_Follow_Ups.md`.

# Closing the Wallet on a Silent Server

**Status:** DECIDED, BUILT and REVIEWED 2026-12-23 (Tier 1 Connectivity).
Required phone checks passed the same day (§7). §1 to §6 are the plan as approved; where the build
differs, §9 says so. Source facts are from `bark-0.9.3`; runs used the pinned
macOS binary (bindings v0.30.1) and, for §1, the app at `c2eab55`.

## 1. What happens today

Reproduced in the simulator with throwaway wallets. The server went silent
after the delete screen's check had passed, just before the confirmation.

| Run | Seed deleted after | Daemon stop | Final `sync()` | Total |
|---|---|---|---|---|
| Ark silent | 0.04 s | 6 ms | 61.8 s | 65 s |
| Ark and Esplora silent | same step | under 1 s | 187.7 s | 191 s |

- The sheet shows no progress and its Cancel does nothing.
- **Force-quit during the wait:** the seed and account data are gone, the
  database stays. The relaunch shows onboarding. Importing another phrase then
  fails every time with a raw "Descriptor mismatch" error. Create works,
  because it removes the folder first.
- So in the common case the sync hangs, not the daemon stop. The daemon stop
  hangs when the daemon is still connecting, for example after a launch.
- Already silent at launch: Continue did not appear in 3.5 minutes. The
  2026-12-22 gate works, but its advice to restart the app does not help.

## 2. Facts

### Calls around a close

All **verified** by running them, silent server:

| Call | Result |
|---|---|
| Relay unregister, before every close | 61 s (URLSession's default timeout), same request shape in a test program |
| `stopDaemonWait()`, daemon connecting, TLS | not back after 150 s |
| `stopDaemonWait()`, daemon connecting, plain HTTP/2 | 78 s |
| `stopDaemonWait()`, daemon connected and idle | 1 ms |
| `sync()` after the stop, TLS, never connected | not back after 120 s |
| `sync()` after the stop, connected before | 77 s |
| wake, then stop, daemon connecting | 2.0 s, 11 of 11 (one with TLS, one with Esplora silent too) |

### Is wake, then stop, safe?

- **Verified (run): the order cannot be reversed.** After a `stopDaemonWait()`
  that was given up on, wake and stop did not return within 30 s. The first
  stop has already taken the daemon's handle, so nothing can abort it. "Stop
  first, wake as a fallback" is not possible.
- **Verified (run): the new daemon can start work if stop comes late.** Hung
  closes with an idle daemon: 0 of 40 back to back, 1 of 8 with a 10 ms gap,
  5 of 8 with 200 ms. `run_startup_tasks` does not look at the stop signal, so
  a started daemon also finishes its dial and a full sync.
  Our wrappers return to the main actor between calls, so using `wakeDaemon()`
  and `stopDaemonWait()` as they are would risk exactly that gap.
- **Verified (run):** on a healthy server, 80 of 80 returned within 2.0 s.
- **Verified (source): what gets cut.** Work still running after 2 s is aborted
  at its next await. A round stores its state before the forfeits go out.
  Payments, HTLC claims and boards are stored checkpoints that resume.
  bark documents the abort as equal to a crash.
- **Derived:** the app already does this on every return to the foreground.
- **Verified (source):** an incoming payment is safe too. The mailbox position
  moves only after a message was processed, so the next sync reads it again.
- **Run 2026-12-23** with funds, a round and payments: §9. Not run: exits,
  Lightning.

### Is the final sync needed?

No, on no path.

- **Verified (source):** each bark write opens its own connection and commits,
  so the sync flushes nothing.
- **Corrected by the review:** it does not only fetch. It also posts coins to the
  recovery mailbox again if an earlier post failed. The database remembers
  those, so the next primary or an exported backup file posts them. Lost only
  for a user who deletes everywhere and restores from the phrase alone.
- **Derived:** on a demoted or unlinked device it can do harm. It claims,
  sends and books refreshes for a wallet another device now owns, with no
  backup afterwards. With a time limit it would be worse for the hand-over: a
  late sync could write after the backup was copied.

### An old call still holds the database

**Verified (run)** with a `reconnectServer()` and a `sync()` still pending:

- Deleting the folder works at once.
- Opening or creating a wallet there is refused ("already using datadir"), so
  old and new wallet cannot mix. The refused attempt leaves an empty
  `db.sqlite`, which `setAsideDatabaseWithoutWallet` already handles.
- Once the server answered and the calls ended, creating worked.
- After wake and stop with no other call pending, 9 of 9 reopens worked at once.

## 3. Every path that closes the wallet

Relay, stop and sync can each hang. "Already done" is the state at that point.

| Path | Already done | Stuck at |
|---|---|---|
| Delete everywhere | rows, hash, network config, backup slot, registration, **seed**, link | sheet; files remain |
| Delete on this device | registration, link; seed kept | sheet; files remain, **final backup not written** |
| Hand-over | row, flag and breadcrumb say secondary | **backup not written**; "still uploading" after 120 s; the other phone can continue from an older one |
| Lost primary conflict | same as hand-over; no backup by design | loading screen |
| Unlinked by another device | registration, by the other device | wallet closed, link screen never shown |
| Account mismatch | nothing | link or launch-check screen waits |
| Launch check, remove | nothing | spinner |
| Mode changed during the open | the demotion's writes | launch does not finish |
| Import from file, rollback | phrase and hash rolled back | spinner; own database still parked, put back on the next launch |
| Phrase import, second gate | nothing | spinner |
| Create or import over an open wallet | nothing | spinner; also writes a backup |
| Import, recovery retry | nothing | `stopDaemonWait()` directly, no sync |

Not reachable today: `closeWallet()` has no caller, and
`restoreWalletFromBackup()` is only called with the wallet closed.

## 4. Proposal: one change

**Second review, 2026-12-23.** Four corrections to the first version:

- **The final sync hid a race in the hand-over.** The close does not wait for a
  refresh in flight. The sync usually gave it time to end before the backup was
  copied. Removing the sync alone would make a backup that misses its last
  writes more likely, also on a healthy server. Hence step 3.
- **Two closes can overlap**, for example a demotion and an account mismatch.
  With wake and stop, the second would start a daemon again. Hence step 1's
  single close.
- **Deleting a folder at launch is dropped.** A wrong marker would delete a
  live database, which is worse than the bug.
- **The marker can already outlive its purpose.** If a deletion's file step
  fails today and the device later links and opens a wallet, the marker stays,
  and a later import would delete that wallet's database. Hence step 5's clear.

Steps:

1. **One close call.** A nonisolated helper calls wake and stop back to back,
   off the main actor. `shutdownWallet` and the import's recovery retry use it.
   A second `shutdownWallet` joins the running one. The wait ends after 5 s
   with an error in the log; the close then goes on. The close holds a
   background assertion (contract rule 25).
2. **Remove the final sync** and its 500 ms pause, on every path.
3. **Before a final backup, wait for server calls in flight**, 10 s at most
   (`runningServerCalls`). Deletion is already gated on this; the hand-over is
   not. At the limit the backup is written anyway and the log says so.
4. **Relay unregister waits 3 s at most.** The request runs on and does not
   count as busy, because it holds no database.
5. **Mark the folder before the close, on "delete everywhere" only.** First
   step of `deleteWallet(scope: .everywhere)`, when the seed is already gone,
   together with clearing the local evidence flag. The next create or import
   removes a marked folder, as today. The marker is cleared when the files are
   deleted, and **whenever a wallet opens successfully**, so it can never point
   at a wallet in use. A local-only delete keeps today's behaviour.

Expected on a silent server: deletion about 7 s instead of 65 to 191 s. A
hand-over takes up to 10 s more if a call is hanging.

After a force-quit the old database stays on disk until the next create or
import, as today. The seed is gone by then.

**Rejected**
- *Splitting it:* steps 1 to 3 depend on each other, 4 and 5 are small, and all
  need the same review and device checks.
- *Time limits on stop and sync only:* leaves a locked database behind, and a
  late sync can write after the hand-over's backup.
- *Close first, then delete the account data:* a failed CloudKit delete would
  leave a closed wallet, against contract rule 17.
- *`stopDaemon()` without waiting:* the folder stayed locked in the baseline run.

## 5. Risks

| Risk | Guard |
|---|---|
| Marker deletes a live wallet | set only after the seed is deleted; cleared on every successful open; unit tests for both |
| Hand-over backup misses a write | step 3; two-phone check right after a payment |
| Abort cuts a payment or round | bark resumes from stored state (read); funded signet run before the phones |
| New daemon starts in the gap | back-to-back calls; 100 closes per case under a busy main thread |

If the funded run or the 100 closes fail, the change stops there.

## 6. Order of work

1. **Prove the risky part first:** the helper in the harness, 100 closes each
   for a connecting, an idle and a healthy daemon. Then the funded signet run:
   close during a round and during a payment, reopen, compare balance and state.
2. Build steps 1 to 5 with unit tests: limits, joined close, wait before the
   backup, marker set, cleared and honoured.
3. Simulator: the three runs from §1, silent before the relay call, force-quit
   then import of another phrase, import rollback, launch check's remove.
4. `fault-class-reviewer` on the diff. Fix, then the full mobile suite once.
5. Phones (§7). Then the docs: contract rule 17, `Bark_Bindings_Feedback.md`
   §2.15 (the race and the lost handle), backlog, ledger.

## 7. Phone checks

**One phone**
- Delete everywhere at 100% loss (Network Link Conditioner), started once the
  final slider is showing.
- Delete everywhere on a healthy network, then create a wallet at once.

**Two phones**
1. Hand-over right after receiving a payment, and once during a pull to refresh,
   locking the first phone at once: the second phone shows the same balance and
   history.
2. Hand-over with only the Ark server silent, through the proxy on the Mac:
   the backup uploads and the second phone continues from it.
3. Delete on this device only: the other phone keeps wallet and seed, and can
   become primary from the final backup.
4. Unlink the primary while its server is silent: link screen within seconds.

**Result 2026-12-23** (Christoph, two phones, signet): checks 1 and 3 passed,
reported by hand. B's export covers the second hand-over and what followed the
delete on A; A's logs were not exported.
- Second hand-over, B to A, app left right after confirming: the backup on
  leaving the app was refused ("Backup skipped - the wallet is closing"), and
  the close took about 4 s. The refresh had ended 0.8 s before the close, so the
  wait for a call in flight was not exercised.
- After the delete on A: B replaced its older database with A's final backup,
  opened it, and later received a payment.
- "did not stop within the limit" and "A bark call is still running" do not
  appear.
- The onchain balance stayed 0 on B: a known, separate gap (the backup has no
  BDK store), backlog "Savings funds invisible after a launch-time iCloud
  restore".

Both one-phone checks passed the same day, reported by hand, no log.

Checks 2 and 4 are left for the next device day.

1 and 3 are required before this is recorded as done. 2 and 4 can wait for the
next device day. The primary conflict is checked by trace only.

## 8. Left out

- **Server already silent at launch:** the delete button stays hidden and the
  advice to restart does not help. Backlog.
- **What the hand-over's wait does not see:** a payment, "Refresh now" from
  another screen's own sync, an exit action or a Receive sync started seconds
  before. They can write after the backup was copied. Backlog, "Other server
  calls without a wait limit".
- **Daemon does not stop within 5 s** (0 of 300): the close goes on. A late
  write could then land in the database an import rollback has just put back,
  or a backup copy could be torn. Accepted; before, the app hung there.
- **A bark call still runs when the 10 s wait ends:** the backup is copied
  anyway, and a copy made during a write can be torn, not only incomplete. Not
  tested. Before, the final sync only happened to give such a call time.
- **Handing back, or linking again, within a few minutes on a slow relay:** the
  late unregister can remove the new registration. Pushes then stay away until
  the next renewal, up to about 15 days. If iOS suspends the app before the
  request lands, the closed phone stays registered instead.
- **Hand-over and back within seconds:** the new primary can find the handle
  still open and lose it when the close ends. Existed before. Backlog.
- **Hand-over while the launch still opens the wallet:** no backup may be
  written. Plausible, not checked, existed before.

## 9. Build record (2026-12-23)

**Before building** (harness, main thread and all cores kept busy):

| Run | Result |
|---|---|
| Close, daemon connecting | 100 of 100, slowest 2.004 s |
| Close, daemon idle, server silent | 100 of 100, slowest 2.002 s |
| Close, healthy server | 100 of 100, slowest 2.002 s |
| Close while a payment comes in, reopen | 8 of 8 amounts correct |
| Close while a payment goes out, reopen | 10 of 10 sums correct |
| Close with a delegated round pending (4 closes), and as it completed (2) | 2,400 of 2,400 sats spendable afterwards |

The outgoing payments were still finished by the call itself once the server
answered. A payment resumed by the daemon and then cut was not run.

**Differs from §4:**
- The local relay registration is cleared before the request, which then runs on
  without touching it: landing late, it would have cleared the next wallet's.
- The wait before a final backup also sees round, exit and refresh passes, and
  covers the local-only delete too.
- A close that must not back up calls off the backup of any other close still
  in progress, from its first step on.
- The backup on leaving the app is refused while a close runs.
- One background assertion covers the whole close, and one the file deletion.

**Simulator**, throwaway wallets, confirm to end:

| Run | Before | After |
|---|---|---|
| Ark silent | 65 s | 2.7 s |
| Ark and Esplora silent | 191 s | 3.9 s |
| Healthy server | not measured | 2.7 s |
| Force-quit, then import another phrase | failed every time | works, survives a relaunch |

Repeated on the final build: Ark silent (3.3 s) and the force-quit with import.
The other two ran on earlier builds of the same day. Import rollback was only seen failing
before the wallet opened, so a close inside a rollback was not run.

**Review** (`fault-class-reviewer`, two passes). Fixed: writers the hand-over's
wait missed, the wait running without background assertion, a stale relay
registration after the cancel, a joined close ignoring "no backup", the
local-only delete without the wait, wrong claims in this doc. Recorded in §8:
the rest. A third pass by a fresh reviewer, on the hand-over and the local-only
delete, found nothing worse than before on a healthy network. Fixed: the backup
on leaving the app bypassed the wait, the call-off was lost if the hand-over
reached its shutdown later, a relay slower than 3 s kept alerting the closed
phone, a needless wait with no wallet open. The
reviewer checked these fixes too and found no further defect.

**Tests:** `WalletCloseTests` (7). Full mobile suite 2026-12-23: 1002 passed.

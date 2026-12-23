# Onchain Funds After a Hand-Over

**Status:** DECIDED, BUILT and REVIEWED 2026-12-23 (funds visibility; backlog
"Savings funds invisible after a launch-time iCloud restore"). Phone checks passed
the same day (§6). §1 and §2 are the plan's facts; §3 is what was built, which differs from
the approved plan. Source facts are from `bark-0.9.3`.

## 1. The problem

Signet hand-over, 2026-12-23: the old phone had onchain funds, the new primary
shows 0. Its onchain sync ran without errors and found 0 transactions.

- **Verified (code):** the iCloud backup holds bark's `db.sqlite`, not the
  onchain wallet's own database under `bdk/`. A new primary starts with an empty
  one, or with an old one if it was primary before.
- **Verified (source):** bark's onchain `sync` asks only about addresses this
  database has revealed. `initialScan` checks from address 0 until 50 in a row
  are unused. Only the two import paths call it.
- Nothing is lost: the keys come from the phrase. But the funds cannot be spent
  or used for exit fees on that phone.

## 2. A scan alone is not enough

- **Verified (run):** one store handed out addresses 0 to 5. A second store of
  the same wallet, after a full scan, still gives out address 0 next.
- **Derived, first case:** the address list syncs through iCloud, so the new
  primary shows an unused address its database has not revealed. A scan reveals
  only up to the last *used* address. A payment to the shown one stays invisible.
- **Derived, second case:** asked for a new address, the wallet returns ones
  already in the list. `AddressService` rejects each with `duplicateAddress`, so
  Receive fails once per known address.
- **Derived, handing back:** the first phone's old database misses everything
  the second one revealed. So an empty database is not the only case.
- **Verified (run)** with real signet history (the public BIP39 test phrase): a
  sync with one address revealed found 166 transactions, a full scan 183. The
  missing 17 stayed invisible to the sync until the next address was revealed.
- **Not run:** an own payment between two stores. The signet faucet answered 500
  all day.

## 3. What was built

The approved plan scanned inside the refresh, revealed addresses once, and held
back the onchain side until the scan had worked. The first review showed that a
failing scan would then block exit claims and hide deposits, that imports never
revealed, and that an address syncing late was missed. So the two parts were
separated:

1. **Every full refresh reveals the known addresses**, before it loads addresses
   and syncs (`revealKnownOnchainAddresses`). It derives the shared list's
   positions itself and remembers how far bark is, so it usually does nothing.
   This alone finds what the listed addresses hold, in the first refresh.
2. **The whole history is scanned once per primary tenure, in the background**
   after that refresh (`startOnchainScanIfOwed`), and also for a database never
   scanned. It finds the rest: change and exit claims on unlisted addresses. A
   refresh follows. A failed scan is tried again after the next refresh.
3. **Nothing is blocked.** Only a balance of 0 is not published while a scan is
   owed and no sync has found a history; the last known one stays, on screen and
   in iCloud.

`bdk/onchain-scan.json` holds the scan's date and the revealed position. It is
deleted with the folder. Every wallet scans once after the update.

**Rejected**
- *Scan only when the database is empty:* misses the hand-back.
- *Scan on every launch:* 5 s of requests each time.
- *Add `bdk/` to the backup:* does nothing for phones already affected.
- *Ask for new addresses until an unknown one comes:* bark uses addresses itself
  that are not in the list, so this stops too early.

## 4. Build record (2026-12-23)

**Simulator** (empty wallet, throwaway simulator), onchain database deleted to
stand in for a hand-over:

| Launch | Result |
|---|---|
| Emptied database | 1 address revealed, 0 not published, scan 5.1 s in the background, one more refresh |
| Next launch | no reveal, no scan |
| Network cut during the scan | logged, 0 not published, nothing recorded |
| Relaunch after that | scan repeated, 5.0 s |

**Review** (`fault-class-reviewer`, three passes). Fixed beyond the redesign:
every new address cost a second one; a real 0 after sending everything stayed
hidden; a refresh could erase the scan's date; a scan left over from a closed
wallet blocked the next one; after a hand-back with a failed sync an old
database's 0 was published. The last two fixes had no second look.

**Tests:** `OnchainScanTests`, including positions against addresses bark handed
out. Full mobile suite passed.

## 5. Accepted

- Until the scan ends (about 5 s), a balance that lacks funds on unlisted
  addresses can be published. Longer if the scan keeps failing.
- The scan holds bark's onchain lock: a send, an exit step or a new address waits
  for it, about 5 s, a minute or more on a silent Esplora. Deletion waits too.
- An address that syncs after a refresh is watched from the next full refresh on.
- If another device wipes the wallet during a scan and a new one is created here
  before it ends, the late result could reach the new database. Sync has the same
  shape today.

## 6. Phone checks

1. **B as it is now** (primary, 0 onchain): install, launch, wait 15 s. The
   onchain balance appears without any action, and the old transactions with it.
   Export the log: `Revealed`, `Scanned the whole onchain history`.
2. **Launch again:** no scan in the log.
3. **Hand over** with onchain funds: right balance on the new primary.
4. **There, receive onchain** at the address shown: it appears after a refresh.
5. **Hand back:** the first phone shows that payment too.

**Result 2026-12-23** (Christoph, two phones, signet): all passed. Exports of
both phones cover the hand-overs from 14:42 on:
- B, primary again with an onchain database far behind: 62 addresses revealed,
  353,262 sats and 54 transactions after the first sync, before the scan. The
  scan (8.9 s) found the same.
- A, handed back to: the same 353,262 sats and 54 transactions, nothing to
  reveal, scan 9.5 s.
- An onchain payment of 4,000 sats arrived on A before that and is in B's total.
- Neither log holds check 1 (B's first launch after the update); reported by hand.
- B's first onchain sync with 62 new addresses took 31 s. From the open to the
  end of the refresh it was 48 s; the hand-over screen gives up after 90 s.
  Backlog.

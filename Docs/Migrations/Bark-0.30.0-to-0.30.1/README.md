# Bark FFI Bindings Migration: v0.30.0 → v0.30.1

**Date:** 2026-12-18
**Status:** DONE 2026-12-18. DECIDED 2026-12-18 (Christoph: "Let's bump
now", after the assessment below recommended waiting). Tier 3: no Swift
API change, no app code change, a re-cut of the binary against the bark
0.9.3 hotpatch. Package switched in Xcode, built green, signet simulator
and Christoph's signet phone opened and synced on the rebuilt binary with
the same log sequence as on 0.9.2; the phone launch also recovered a
delegated refresh. One new signal: the signet server's "client version
not recognised" handshake notice, cosmetic until Second deploys server
0.9.3. See the record at the end. Uncommitted at the time of writing;
commit plan proposed. Done log entry under "Moved from the open list
2026-12-18".
**Bark Version:** v0.9.2 → **v0.9.3**
**FFI Bindings Version:** v0.30.0 → v0.30.1 (tag `v0.30.1+bark-0.9.3`,
annotated tag object `fa74cf6d61fca99402294798fac54213b3665c33` on commit
`00c5aa7ae07dc7c595b911112a330c7b4f43cf53`, which is also
`golang/v0.30.1`; the project pins the tag object as for v0.30.0). bark-ffi
is pinned by bark tag commit `cc63468c0fb84af6cceb68cfea2e2903dc55eeef`
(`bark-0.9.3`, `swift/rust/Cargo.toml`); uniffi stays 0.31.2. Binary
XCFramework checksum
`f4b9517b4b2eaa667d377bc0240bcb98ea346672a83732f513d20345ee15953b`
(`Package.swift` at the tag).

Everything below was read on 2026-12-18 at tags `bark-0.9.2..bark-0.9.3`
in `~/workspace/arke/upstream/bark` and `v0.30.0+bark-0.9.2..v0.30.1+bark-0.9.3`
in `~/workspace/arke/upstream/bark-ffi-bindings` after `git fetch --tags`.
Nothing was executed before the build step.

## What 0.9.3 is

**Verified** in `CHANGELOG.md` at `bark-0.9.3` and in the 23 non-merge
commits between the tags. 0.9.3 is a hotpatch for the standalone `bark`
and `barkd` 0.9.2 binaries, which panic on their first TLS connection
(Ark server, Esplora, NWC relay) because the build enabled two rustls
crypto providers, ring and aws-lc-rs, and rustls refuses to choose
(#3006). The fix has three parts:

- `bark-cli` installs the ring provider at startup in both binaries.
- `server-rpc`'s `tls-native-roots` and `tls-webpki-roots` features now
  also enable `tonic/tls-ring`, so tonic uses ring when the process has
  no provider installed.
- `bitcoin-ext`'s SOCKS5 transport builds `ureq` without default features
  (`rustls-no-provider`) and hands it the ring provider itself; before,
  ureq's defaults pulled aws-lc-rs next to bark's ring.

Everything else between the tags is server or CI: `watchmand rpc wallet`
(#3001), captaind returning the same wallet address until it is used, a
signet CI test group, cosignerd 0.4.0 in the test harness, compat jobs
moved to 0.9.2, and changelog corrections for 0.9.2 (extra BREAKING lines
for Rust-only types: `VtxoClause` v2 variants, `ArkoorCosignRequest.input_spend`,
`BarkPersister` HTLC preimage methods, `WalletActionCheckpoint` HTLC
variants, `CachedChainSource` signatures; none of these is in the FFI).

## Does the panic affect the app?

**No, verified two ways.**

- `swift/rust/Cargo.lock` at `v0.30.0+bark-0.9.2` lists `ring` and
  `rustls` and no `aws-lc-rs` or `aws-lc-sys` package, so the 0.9.2
  XCFramework the app has been running never had two providers. The
  bindings' own `ffi/Cargo.toml` already pinned rustls to `ring` for the
  NWC feature, and the Swift wrapper crate's graph does not reach ureq's
  default features.
- Empirically: the 0.9.2 build connected on 2026-12-17, signet simulator
  (server reconnect, `[SYNC] Sync completed`, Esplora sync) and mainnet
  phone (clean open), see `Bark-0.29.0-to-0.30.0/README.md`.

So the bump buys the app nothing functional. It keeps the pin on the
current release and the next real bump's diff small.

## API changes

**None.** The `ffi/` directory in bark changed only in Cargo version
numbers between the tags (`git diff bark-0.9.2..bark-0.9.3 -- ffi/`), so
the generated `Bark.swift` is identical and no app file changes. The
bindings repository diff is version strings, Cargo.lock revision bumps,
the new XCFramework URL and checksum, and a CI change that builds the
Apple targets in parallel with `--lib`.

What differs inside the binary: tonic now has `tls-ring` enabled
explicitly (harmless, ring was the only provider already) and the SOCKS5
transport carries its own provider. The app configures Esplora, never a
bitcoind SOCKS5 proxy, so the second change is dormant.

## Sweep

- `BarkWalletProtocol`, `BarkWalletFFI*`, `MockBarkWallet`: no change
  needed, no generated-type diff to mirror.
- `Bark_Bindings_Unadopted_API.md`: baseline paragraph updated to v0.30.1;
  no section added since nothing new is unadopted.
- `Open_Follow_Ups.md` "Bindings adoption" intro: baseline line updated.
- Bark facts B1–B6 in the playbook: re-verified trivially, the FFI and
  `bark/src` (excluding docs) did not change between the tags.

## Verification plan

1. Christoph switches the package pin in Xcode to the tag object
   `fa74cf6d61fca99402294798fac54213b3665c33` (the project file is not
   edited by the assistant while Xcode is open). Confirm `Package.resolved`
   shows commit `00c5aa7…` and the checksum resolves.
2. One `BuildProject` on "Arke mobile".
3. Signet simulator (`iPhone 17e`): launch on the existing wallet, expect
   the same open sequence as the 2026-12-17 run (daemon start, Step 1
   reconnect, `[SYNC] Sync completed`, onchain sync), no new warning
   class. This is the one check that exercises the rebuilt TLS path.
4. Record: this file's status, Done log entry. No adversarial pass (Tier
   3, no code), no full suite (no Swift change; the 889 of 2026-12-17
   stand), no phone check owed.

## Build and verification record (2026-12-18)

Package switched in Xcode by Christoph (tag object `fa74cf6`),
`Package.resolved` at `00c5aa7`, the active DerivedData checkout
(`Arke-gpcphvwunmyayebwvvwrinxsurah`) at the same commit, the
`BarkFFI.xcframework` artifact re-downloaded. One `BuildProject` from the
IDE: green in 11.7 s (Debug, iphonesimulator), no code touched, so no
`XcodeRefreshCodeIssuesInFile`, no scoped suites, no adversarial pass, no
full-suite run (Tier 3, verification plan step 4).

### Simulator, signet wallet (2026-12-18 09:09 to 09:11, `iPhone 17e`)

The IDE's `ArkeMobile.app` (binary 09:09) installed and launched with
`simctl` over the existing wallet `8bda8beb`, logs read with `log show
--info --debug` for the process.

- **Open sequence identical to 0.9.2**: `[ONCHAIN] Using Esplora at
  https://esplora.signet.2nd.dev`, `Starting daemon for wallet 8bda8beb`,
  `[OPEN] Seed recovery not run`, the known `[OPEN] Server connection
  FAILED` lazy-cell line (feedback §2.13), `waitForServerConnection`
  established in 1.06 s on attempt 2, round interval 300 s, VTXO expiry
  144 blocks. This is the TLS path the hotpatch touched (tonic with
  `tls-ring` explicit): handshake fine, no provider or panic line.
- `[SYNC] Starting sync` → `[SYNC] Sync completed` 0.6 s later; onchain
  wallet synced over Esplora, history stabilized after two sync rounds,
  ten onchain transactions, 75,989 sats onchain, as before.
- bark's flush unchanged: `Refreshing 1 VTXOs (0.00048954 BTC, fee = 0)`
  and `Server rejected 1 unusable input(s) of a scheduled refresh
  ([8f2f…:0]); scheduling the rest`, twice within 1.6 s, for the same
  expired coin as on 0.9.1 and 0.9.2.
- The app's reconcile: `2 spendable VTXO(s), 1 pending round state(s), 1
  due per bark, 0 of those in flight or exiting, 1 actionable (48954 sats),
  0 held back, tip 335652, threshold 36`; one pending round progressed;
  reminder scheduled 70 blocks out. No migration or schema line (the
  database was already at schema 45), no `another process is already
  using datadir`, no new warning class, no crash report in the 100 s
  watched.
- Observed, not caused by the bump: the wallet now holds two coins
  (50,000 and 48,954 sats) where the 2026-12-17 run saw three (two
  10,000-sat coins with pending participations plus the 48,954 one). The
  state was read from `db.sqlite` at open before any network call, so it
  changed during or after yesterday's session; not investigated here.
- Pre-existing, not bark: two `TransactionLinking` error-level lines `No
  cached exit status for VTXO …` per refresh pass, from
  `TransactionLinkingService` on a wallet with no exit cache entries.

Not exercised in the simulator: a faucet coin arriving, a foreground
cycle, any interactive round, a recovery, an exit.

### Phone, signet wallet `d809b5cb` (2026-12-18 00:18 to 00:21 UTC, export read)

Christoph built and launched on his phone and exported `debug_logs.txt`
(git-ignored under `Docs/`, 6,478 lines). Read in full for the open
sequence, every error and warning line, and bark's round handling.

- **Open and connection as on 0.9.2**: Esplora configured, `Starting
  daemon for wallet d809b5cb`, the lazy-cell `[OPEN] Server connection
  FAILED` line, `waitForServerConnection` established in 1.00 s on
  attempt 2 (TLS to `ark.signet.2nd.dev`, `connected to 91.134.58.91:443`),
  `[SYNC] Sync completed`, onchain history stabilized after two sync
  rounds, `All wallet data refreshed successfully on Bitcoin Signet`.
- **A delegated refresh recovered on this launch, the 0.9.2 B2/B1 path
  working as described.** At open the wallet held two coins (10,000 sats
  expiring at 335670 "must be refreshed", 200,000 at 335702) and one
  pending round state. The daemon's first sync got `Server informed that
  round participation is ready, unlock_hash c53b…`, logged `Recovering
  delegated round participation`, then `Persisting newly finished round.
  1 new vtxos, movement ID Some(31)`: one 210,000-sat VTXO, movement 31
  successful at 00:19:00Z. The stale participation from yesterday's
  scheduled refresh (movement 30, created 2026-12-17 22:16:44Z, failed
  12 s later) got the benign branch `Server reports round participation
  not found (no forfeits sent)` → `Round failed`; `round/mod.rs` at
  `bark-0.9.3` unlocks the inputs on that branch and marks the movement
  failed, so nothing was at risk. The wallet then scheduled the next
  delegated refresh at height 335763. Reconcile afterwards: `1 spendable
  VTXO(s), 1 pending round state(s), 0 due per bark, 0 actionable`,
  reminder 112 blocks out.
- **New with 0.9.3, server-side and cosmetic:** four `Message from Ark
  server: "Your bark client version is not recognised by this Ark
  server…"` warnings, one per handshake. The server's handshake matches
  the client's `bark_version` against `ALLOWED_BARK_VERSIONS` in
  `server/src/telemetry.rs`; the list at `server-0.9.2` ends at `0.9.2`
  and `server-0.9.3` adds `0.9.3`, so the signet server is still on 0.9.2
  and will stop sending the PSA when Second deploys 0.9.3. The handshake
  comment says unknown versions are never refused. The same four lines
  appeared in today's simulator run and none in yesterday's 0.9.2 run
  (same simulator log store, 64 bark lines in that window). bark logs it
  at warn level in `server-rpc/src/client.rs`; the app does not read or
  show handshake PSAs. Nothing to do; re-check on the next launch after
  Second's server bump.
  2026-12-21: the mainnet server (`ark.second.tech`) sends the same
  four lines on a phone launch, so it is on 0.9.2 as well; still
  cosmetic, Ark operations ran normally in that session.
- Known, unchanged: one `Error storing mailbox checkpoint: Checkpoint not
  advanced` on a one-message mailbox catch-up (feedback ask 23); the twelve
  `"status" : "failed"` entries in the movement dump are the same three
  historical rounds (30, 15, 13) listed four times; system noise
  (CoreMotion managed-preferences plist, FastPath, an IPC port line).

Not exercised on the phone: an interactive round, a recovery from seed,
an exit, a foreground cycle. The mainnet wallet was not launched today;
the 2026-12-17 mainnet check stands for the app code, which did not change.

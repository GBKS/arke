# Send input resolution: one path for pasted, scanned and typed names

**Status:** DECIDED 2026-12-02 (three rulings in §4); built, reviewed and
simulator-checked the same day (§7). **Round two 2026-12-03** after
Christoph's phone look: three more rulings (§8), built, second adversarial
pass with its findings fixed, simulator re-check (§8). **Phone look passed
2026-12-04** (§8.5, all thirteen steps). Uncommitted. Tier 1 Send
(re-tiered from Tier 0 2026-12-02, §4 ruling 3). Nothing owed.

Closes the Tier 0 entry "Paste button accepts unverified Lightning
Addresses" and Tier 1 proposal (d) of "Human-readable address header".
Proposals (a)–(c) of that entry stay open as the design question they are.

## 1. What is wrong today

Claims are **verified** by reading the named symbol unless marked otherwise.

- `BIP353Resolver.detectFormatOrNil` accepts plain `user@domain.tld` as
  `.userAtDomain`. That is the BIP-353 spec, which allows the ambiguous
  form; `LightningAddressResolver.isLightningAddressFormat` and
  `AddressValidator.isLightningAddress` use the same regular expression.
  The detector is right. The defect is in callers that read "looks like a
  human-readable name" as "was resolved".
- **Paste.** `SendViewModel.checkClipboardForAddress` races BIP-353 and
  Lightning Address resolution in `tryParallelResolution`. When both fail
  it falls back to `AddressValidator.parsePaymentRequest`, which classifies
  any `user@domain.tld` as a `.lightning` destination, and enters quick
  mode. The user sees a normal payable row and learns of the problem only
  when bark's `payLightningAddress` fails. Seen with `chri@sto.ph`.
- `tryLightningAddressFallback` carries a second copy of the same fallback
  and has no callers (grep, 2026-12-01).
- **Typed.** `RecipientInputSection.validateInput` → `.validBIP353Format` →
  `ManualSendView.resolveBIP353Address` tries BIP-353 then Lightning
  sequentially; both failing ends in `.invalid` with
  `send_address_resolution_failed`. No fallback. The contact prefill path in
  `SendViewModel+Initialization` and `ContactPaymentView.resolveBIP353Address`
  behave the same way (grep: `parsePaymentRequest` appears in
  `ContactPaymentView` only on the resolved URI).
- **Scanned.** The QR handler in `SendView_iOS.cameraView` resolves LNURL
  itself and hands everything else to `parsePaymentRequest`. A scanned
  `user@domain` becomes a `.lightning` destination with no lookup at all. A
  scanned `₿user@domain` becomes a `.bip353` destination that nobody
  resolves; `executeSend`'s `.bip353` case logs a warning and calls
  `walletManager.send(to:)` with the name as if it were an Ark address.
- **Header.** `QuickPaymentView` passes `formatNameOverride:
  paymentRequest.originalString` whenever `BIP353Resolver.isBIP353Format`
  matches it. `PaymentRequest.init(destination:)` sets `originalString` to
  the destination address, so for a Lightning address the row's title and
  its short address are the same string, shown twice. For a resolved
  BIP-353 the original string is the name and the destinations come from
  the BIP-21 URI, so the override is informative there. `ManualSendView`'s
  Lightning fallback sets `originalBIP353Address = trimmedInput` and reuses
  `.bip353Resolved`, so the manual flow doubles the address too.
- `PaymentRequest` is `Codable` but nothing encodes or decodes it (grep for
  `encode(`/`decode(` with the type, 2026-12-01), so a computed property is
  free of persistence concerns and no stored field is needed.
- No test covers the clipboard decision, the scan handler or the header
  override. `AddressValidatorTests` (Tests/Mobile) and `BIP353ResolverTests`
  (Tests/Shared) exist.
- The iOS paste failure message "No valid payment address found in
  clipboard" and the scan failure messages in `SendView_iOS` are raw
  strings.

Severity, **derived**: funds are not misdirected by the paste fallback,
because bark runs the LNURL-pay flow itself at payment time and an
unresolvable name fails at send. The scanned `₿name` sent as an Ark address
is **assumed** to be rejected by bark's address parser; not verified against
the bindings, and the fix removes the path rather than relying on it. The
cost today is a late, confusing failure and three entry points with three
behaviours (fault class 2).

Out of scope, filed in Tier 3 Send: when the Lightning lookup wins the
race, a BIP-353 failure such as `resolversDisagree` is discarded, which
downgrades a DNSSEC-authenticated result to TLS-only without telling the
user. Also out of scope, desktop parked: the Mac `SendView` runs the
clipboard check on every `didBecomeKey`, so any email address on the
clipboard triggers two DNS-over-HTTPS queries and an HTTPS request to that
domain.

## 2. The change

1. **Detector unchanged.** `detectFormatOrNil` stays as is.
2. **One entry point for automatic input.** The body of
   `checkClipboardForAddress` after the clipboard read becomes
   `SendViewModel.processPaymentInput(_:source:)`: trim, race the two
   resolvers for an ambiguous name, resolve LNURL with fixed-amount
   pre-fill, resolve a ₿ name, otherwise parse. The paste button calls it
   with `.clipboard`; the QR and NFC handlers in `SendView_iOS` call it
   with `.qrCode` and `.nfc` and drop their own LNURL and parse code. The
   helpers take the source through to `enterQuickMode`. It returns a
   `PaymentInputOutcome` (`.applied`, `.unresolved(message)`,
   `.unrecognized`, `.busy`) and never writes `error` for a rejection; the
   iOS views decide what to show, and the Mac's activation-triggered call
   stays silent (review F1, §7). One input at a time: a second call while
   a lookup is in flight returns `.busy` (review F3).
3. **Both lookups failing is a failure.** `tryParallelResolution` carries
   each error in its result cases; when both have failed it returns
   `.unresolved` with `send_address_resolution_failed` and both reasons
   (the string the typed path already shows). A resolved BIP-353 whose
   BIP-21 URI the validator cannot parse is `.unresolved` with
   `L10n.sendResolvedAddressUnparseable`, the string the typed and contact
   paths already used (review F2). The unvalidated fallback and the dead
   `tryLightningAddressFallback` are deleted.
4. **Header override is data-driven.** `PaymentRequest.resolvedFromName`
   returns `originalString` when it is a human-readable name and differs
   from the primary destination's address, else nil. `QuickPaymentView`
   passes it as the override. `ManualSendView`'s Lightning fallback stores
   nil instead of the typed address, so its row shows the pay-from title.
5. **Strings.** The paste and scan failure messages at the iOS call sites
   get `defaultValue:` keys; the resolution error reuses the existing key.

What the user sees: pasting or scanning a name that resolves to nothing
stays on the input screen with "Couldn't resolve this address" and both
reasons, the same as typing it. A real Lightning address shows one clean
row with the pay-from title instead of the address twice. A scanned ₿ name
resolves through DNS like a pasted one. A scanned Lightning address now
waits one round trip before the sheet appears, as paste already does.
Offline, a pasted Lightning address fails at paste instead of at Send.

## 3. Sweep

Call sites of `BIP353Resolver.isBIP353Format` (grep 2026-12-01, seven):

| Site | Verdict |
|---|---|
| `SendViewModel+Clipboard` ambiguous check | covered (§2.2, §2.3) |
| `SendViewModel+Clipboard` ₿ check | exempt, it resolves |
| `QuickPaymentView` header override | covered (§2.4) |
| `QuickPaymentView` commented-out indicator | exempt, dead |
| `RecipientInputSection.validateInput` | exempt, feeds the typed resolution |
| `SendViewModel+Initialization` contact path | exempt, it resolves |
| `BIP353Resolver.detectFormat` | exempt, the resolver's own guard |

Entry points that build a `PaymentRequest` from free text:

| Path | Verdict |
|---|---|
| Paste (`checkClipboardForAddress`) | covered |
| QR scan (`SendView_iOS.cameraView`) | covered |
| Typed (`RecipientInputSection` → `ManualSendView`) | exempt, resolves already |
| Contact prefill (`handleInitialSetup`) | exempt, resolves already |
| `ContactPaymentView.resolveBIP353Address` | exempt, resolves already |
| Prefilled recipient without contact (`handleInitialSetup` second branch) | exempt-because: callers pass addresses from the app's own data, not free text; a name there would stay unresolved as today. Noted, not changed |
| Desktop `SendView` paste on `didBecomeKey` | covered by the shared view model code, which now stays silent on a rejection; the lookups without a user action remain and are filed under Parked → Desktop parity; desktop not built (parked) |
| NFC (`SendView_iOS.handleNFCResult`) | covered: it parsed directly at HEAD, now calls `processPaymentInput(_, source: .nfc)` |

Behaviour change accepted with the shared entry point: QR and NFC input
now clears `manualInput`, `amount` and the selection before entering quick
mode, as paste always did; a typed amount no longer carries into a scanned
request's sheet.

`formatNameOverride` sites: `QuickPaymentView` covered; `ManualSendView`
covered; `ContactPaymentView` exempt, it passes the contact's stored
address, which is a name by construction.

## 4. Rulings

1. **Paste rejects like typing**, no "couldn't verify" state. DECIDED
   2026-12-02.
2. **The QR scan path is part of this change.** DECIDED 2026-12-02.
3. **Re-tier the entry to Tier 1 Send.** DECIDED 2026-12-02.

## 5. Tests

`Tests/Shared/PaymentRequestResolvedNameTests.swift`: a plain Lightning
address request has no resolved name; a request built from a BIP-21 URI
with a ₿ name as its original string has the name; the same with a plain
`user@domain` name; a bare bitcoin address has none. The both-failed
decision is network-bound and gets no harness.

## 6. Review and device check

Tier 1: fresh-context adversarial pass on the commit range. Device check
on the phone, nothing seed-touching: paste `chri@sto.ph` and see the
resolution error on the input screen; paste a real Lightning address and
see one row titled by its pay-from balance; scan a QR of a Lightning
address and see the same; scan a QR of a ₿ name and see the resolved
destinations. Simulator covers the rest.

## 7. Record

**Built 2026-12-02.** Files: `SendViewModel+Clipboard.swift` (entry point,
outcome enum, race, apply helpers), `SendViewModel.swift`
(`isResolvingPaymentInput`), `SendView_iOS.swift` (paste, QR, NFC handlers
switch on the outcome), `PaymentRequest.swift` (`resolvedFromName`),
`QuickPaymentView.swift`, `ManualSendView.swift`, `ContactPaymentView.swift`
and `L10n.swift` (one key for the unparseable resolved URI, three sites),
`Tests/Shared/PaymentRequestResolvedNameTests.swift`. Seven new catalog
keys, English only; translations follow the usual batch.

**Adversarial pass 2026-12-02** (fault-class-reviewer, working-tree diff):

- F1 CONFIRMED, class 2/3: the first draft cleared and wrote
  `SendViewModel.error` inside the view model, so the Mac's
  activation-triggered clipboard check would have wiped a showing error
  and painted resolution errors with no user action. Fixed by the outcome
  enum; the Mac side effect that remains (lookups on activation) is filed.
- F2 CONFIRMED, class 2: the `error == nil` convention broke for a resolved
  BIP-353 whose URI does not parse, mislabelled as "invalid QR code" with
  the name dropped into the input. Fixed: `.unresolved` with its own key.
- F3 PLAUSIBLE, class 3: double paste during a slow lookup could paint a
  late failure over an opened sheet. Fixed with the in-flight guard.
- Checked sound: race cancellation and the `URLError.cancelled` mapping;
  `resolvedFromName` cannot be non-nil without a resolution (every
  `originalString` writer enumerated); no store written, nothing before the
  bark handle; a raw `.bip353` destination is unreachable from paste, scan
  or NFC (the ₿ regex is intercepted first) and reachable only through the
  prefilled-recipient branch, which carries app-sourced addresses.
- Not verified by the reviewer: the on-device looks, a desktop compile,
  whether an unparseable BIP-353 URI exists in the wild, the double-paste
  race on a device, the origin of `prefilledSendAddress`.

**Simulator 2026-12-02** (iPhone 17e signet wallet, screenshots in
`~/workspace/arke/data/sessions/screenshots/2026-12-02/`, 165352 / 165604 /
165648): `chri@sto.ph` stays on the input screen with "Couldn't resolve
this address. BIP-353: No payment instructions are published for this
address. Lightning: Network error: A server with the specified hostname
could not be found."; `hello@getalby.com` opens the quick flow with one row
"Pay from Payments" over `hello@ge...alby.com`, the address once on the
screen; `matt@mattcorallo.com` opens the quick flow with the row titled
`matt@mattcorallo.com` over the resolved offer `lno1…`, two destinations
ranked. `satoshi@twelve.cash` was tried first and refused with the
multiple-records and 404 reasons, which is correct (the name publishes five
TXT records, as `BIP353_DNSSEC.md` §6 already recorded). Side findings
filed in Tier 3 Send: the error card sits under the tab bar; Lightning
addresses are over-truncated; a lost BIP-353 race is silent. Environment
note: the simulator's pasteboard permission for `GBKS.Arke` had to be set
to Allow in its TCC database, since the simulator cannot show the paste
prompt; that is simulator state only.

**Full mobile suite 2026-12-02**, after the review fixes, on `Arke Tests`:
843 tests in 114 suites passed, none failed.

## 8. Round two: the rejection surface, stale flows, abbreviation (2026-12-03)

Christoph's phone look on round one (four screenshots, 2026-12-03) found
three things. Rulings DECIDED 2026-12-03:

1. **A rejected automatic input goes into the "Send to" field, marked
   invalid with its reason under it**, not into the error box at the
   bottom. The string stays editable for the usual typo. The box's Retry
   had run `executeSend`, which produced "Payment Failed. No payment
   destination selected" for an input error.
2. **A rejection replaces whatever form or quick flow is open**, for
   paste, scan and NFC alike. Round one left the previous quick flow live
   under the error, so an amount typed for `hello@getalby.com` was still
   on screen when `chri@sto.ph` was rejected. The protection of partial
   input was written for garbage arriving unasked; an explicit paste or
   scan is the user's intent. Clearing on the switch to the camera was
   rejected: an accidental picker tap would lose a typed amount.
3. **Names are never abbreviated; opaque strings keep prefix and suffix
   only when it saves room.** The fixed 8…8 rule over 16 characters turned
   `hello@getalby.com` (17) into `hello@ge...alby.com` (19). The four
   copies of that rule are swept into one helper.

### 8.1 What changed

- `PaymentInputOutcome.unresolved` and `.unrecognized` carry the trimmed
  input. `SendViewModel.rejectPaymentInput(_:reason:)` calls `clearAll()`,
  stores a `RejectedPaymentInput`, puts the string into `manualInput` and
  sets `recipientState = .invalid(reason)`. The three iOS handlers call it;
  the Mac's activation-triggered check still discards the outcome. An
  empty input (a denied paste prompt reads nil) does not replace the form;
  its message goes to the error box (review F3).
- `RecipientInputSection` takes a binding to the rejected input: the same
  text is not validated again (no second pair of lookups, no "Valid"
  flash), any edit releases it, a pending debounce is cancelled when a
  rejection arrives (review F4, F6). The reason is rendered under the
  field; the badge above still says "Invalid". That display was missing
  for the typed path too, where `.invalid(reason)` had only ever been
  printed to the console (review F1).
- `ManualSendView.handleRecipientStateChange` now cancels an in-flight
  typed resolution on `.resolvingBIP353 → .invalid`, so a rejection cannot
  be overwritten by a lookup started before it (review F2). The task's own
  failure write finds it finished; cancelling then is a no-op.
- `SendView_iOS.errorView` passes no Retry. No payment failure reaches
  `viewModel.error`; `executeSend` reports through the send modal, so every
  message in that box is an input or setup problem and a Retry could only
  pay a selection the error was not about (review F5, which found an NFC
  error over a scanned invoice would have paid it).
- `String.shortenedAddress(prefix:suffix:)` in `Shared/Helpers/
  AddressShortening.swift`: whole when the string contains `@` or when
  cutting saves fewer than six characters, else prefix…suffix. Callers:
  `PaymentDestination.shortAddress`, `PersistentContactAddress.shortAddress`,
  `MovementDestination.shortAddress` (10/10) and `veryShortAddress` (8/6,
  both without callers today), `AddressNotFoundErrorCard`. The row's
  address text in `PaymentDestinationItem` gets `lineLimit(1)` with middle
  truncation so a very long name cannot wrap. Tests:
  `Tests/Shared/AddressShorteningTests.swift`.

### 8.2 Sweep additions

| Site | Verdict |
|---|---|
| `.invalid(` writers `ManualSendView` typed failure and unparseable URI | exempt-because: the new reason display under the field covers them |
| `error =` writers `SendView_iOS` NFC unavailable / reader error | exempt-because: still the error box, now without Retry |
| `error =` writers `SendViewModel+Initialization`, `StateManagement.lockInPaymentRequest` | exempt-because: fresh view model, no selection; box without Retry |
| Desktop `SendView` `ErrorBox` | missed by design: desktop parked, Retry still unconditional there; Parked list |
| `UnilateralExitListView_iOS` `prefix(8)...suffix(8)` | exempt-because: a VTXO id, not an address |
| Widget target and the four shortener hosts | exempt-because: the widget opts in only `ExitProgressActivityAttributes` from Shared |

### 8.3 Second adversarial pass (2026-12-03, working-tree diff)

- F1 CONFIRMED, class 2/5: the rejection reason was never rendered;
  `ValidationFeedbackView` showed "Invalid" and printed the payload. Fixed
  by the reason text under the field (typed path included).
- F2 CONFIRMED, class 3: a rejection during an in-flight typed resolution
  did not cancel it; the old task could then write `.bip353Resolved` for a
  previously typed name over the scanned garbage. Fixed in the transition
  table.
- F3 CONFIRMED path, PLAUSIBLE trigger, class 2: a nil pasteboard read
  wiped the form and showed nothing. Fixed: empty input keeps the form,
  message to the box.
- F4 CONFIRMED, class 3: the rejected verdict was pinned for the view
  model's lifetime; delete-and-retype the last character returned a stale
  "Network error" without a lookup. Fixed: any edit releases it.
- F5 CONFIRMED, class 2: the `selectedDestination != nil` Retry gate let an
  NFC error over a scanned invoice re-run the payment. Fixed: no Retry in
  this box.
- F6 PLAUSIBLE, class 2: a pending debounce could overwrite a rejection
  for a string already in the field. Fixed: cancelled on rejection.
- F7 CONFIRMED, class 5: code cited a §8 that did not exist yet; this
  section, the ledger lines and the backlog close are that record.
- Checked sound: no store written; widget compile unaffected; bech32,
  BOLT11, BOLT12 and LNURL strings all exceed 24 characters so the
  threshold change touches only user-entered contact strings.
- Not verified by the reviewer: any run; whether a denied paste prompt
  yields nil or an empty string (both end in the same branch now); whether
  a `PaymentDestination.address` can be a BIP-21 URI with `@` in a label.

- `BitcoinAddressField` (found by the simulator re-check, §8.4): the
  representable skipped every programmatic text change while the text view
  was first responder, so a rejection arriving with the field focused
  (tap into the field, switch to the scanner, paste) never reached the
  view; the model said `.invalid(reason)` over an empty field. The guard
  now skips only while the coordinator's own async binding writes are in
  flight (`pendingBindingWrites`), which is the keystroke-echo case it was
  written for; once they have landed a mismatch is programmatic and lands
  even when focused. Same change on the macOS branch.

### 8.4 Simulator re-check (iPhone 17e signet wallet, 2026-12-03)

Screenshots and notes: `~/workspace/arke/data/sessions/screenshots/2026-12-03/`.

- `chri@sto.ph` pasted: the input form shows `chri@sto.ph` in "Send to",
  badge "Invalid", under the field "Couldn't resolve this address. BIP-353:
  No payment instructions are published for this address. Lightning:
  Network error: A server with the specified hostname could not be found."
  No error card, no Retry anywhere, Send disabled.
- `hello@getalby.com` pasted: quick flow, one row "Pay from Payments" over
  the full `hello@getalby.com`. Amount 400 typed, Send enabled (not
  tapped). Scanner segment, `chri@sto.ph` pasted: quick flow and amount
  gone, form shows the rejection as above, amount back to the placeholder.
- Delete and retype the last character of the rejected string: typing
  indicator, lookups, then the same "Invalid" and reason. No "Valid" seen
  between captures ten seconds apart; not a tight observation.
- `hello world` pasted: `hello world` in the field, "Invalid", "No valid
  payment address found in clipboard", no card. First attempt failed with
  an empty field because the field had focus; that is the
  `BitcoinAddressField` defect above. After the fix, rerun with the field
  focused and holding `ab`: `chri@sto.ph` landed with its reasons;
  `hello world` landed with its message; typing `x` afterwards gave
  `hello worldx`, the reason cleared, and two seconds later "Invalid"
  with "Invalid address format". No keystroke eaten.
- `matt@mattcorallo.com` pasted: "Payment Request found", row titled by
  the name over `lno1zr5q...k2xc3lpq`.

Environment notes: `xcrun simctl pbcopy` does not land on this setup; use
`pbcopy` on the Mac followed by `xcrun simctl pbsync host <udid>` and a
second's wait. The 17e simulator has the hardware keyboard connected, so
no software keyboard is drawn while a field is focused.

**Full mobile suite 2026-12-03**, after every round-two fix, on
`Arke Tests`: 848 tests in 115 suites passed, none failed.

### 8.5 Phone look (passed 2026-12-04)

Thirteen steps on Christoph's phone, all passed: rejected paste in the
field with its reasons and no error box; the rejected text editable into a
valid address; a rejection replacing an open quick flow and its amount; a
rejection landing while the field had focus, and a keystroke afterwards
not lost; a denied paste prompt leaving the form untouched with the
message in the box and no Retry; a rejection standing against a typed
lookup started two seconds earlier; QR scans of a Lightning address and of
a ₿ name resolving like paste; a contact's Lightning address shown whole;
and offline, a Lightning address rejected at paste rather than at Send.
NFC was covered as far as a tag was at hand.

## 9. Backlog entry relocated 2026-12-19 (verbatim)

Moved from `Open_Follow_Ups.md` Tier 1 › Send and fees because it ran past the fifteen-line cap; the open file keeps a stub. Nothing below is rewritten.

- [ ] **PROPOSAL (2026-10-07) — Human-readable address header**: a plain
  Lightning address shows the address twice in a greyed, disabled destination
  row. `QuickPaymentView.swift:481` passes `formatNameOverride` whenever
  `BIP353Resolver.isBIP353Format` is true, and that test accepts plain
  `user@domain`; `ManualSendView`'s Lightning fallback stores the typed address
  as `originalBIP353Address` and reuses `.bip353Resolved`. The row is a button
  disabled when there are no alternatives. Proposal: (a) make the address the
  title line (replacing "Address found") with a caption like "Lightning
  address, paid from Payments balance" and drop the row; (b) keep the row only
  when there is a choice; (c) manual flow shows a one-line caption since
  "Send to" already shows the address; (d) restrict the override to
  ₿-prefixed or actually-resolved BIP-353 input. **(d) done 2026-12-02**
  with the paste-fallback fix (`Features/Send_Input_Resolution.md` §2.4:
  `PaymentRequest.resolvedFromName`, the row titles itself with a name only
  when the name differs from the destination); a plain Lightning address
  now shows "Pay from Payments" over the address once. (a)–(c) stay open
  as the design question they are.

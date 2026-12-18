# What's new sheet: release notes in the app, with a feedback link

**Status:** DONE 2026-12-17 (DECIDED 2026-12-17, Christoph: "We should
build it now for the next release", interim feedback address his own).
Scoped suite green (`WhatsNewTests`, 11), full mobile suite 889/889,
self-review §7, simulator check passed on the 17e signet wallet after
two layout fixes (§6.1, §8). Phone: Christoph's build showed the sheet
once and not on the next launch (§6.2). The backlog entry moved to the
Done log. Tier 3.

## 1. Why

TestFlight's "What to Test" text is shown once in the TestFlight app and
never to a tester who updates from the notification or on auto-update.
The build after 28 carries an unusually long list (launch deferral, send
input resolution, exit cost estimate, the expiry notice, bark 0.9.1 and
the refresh retirement, notification routing); testers who do not know a
feature exists cannot report on it. The sheet puts the list in front of
them on the first open after the update, with a "Send feedback" button,
because TestFlight's own feedback path (screenshot, then share) is
clunky and cannot be opened from inside the app.

The idea came from a post about pairing a "What's new" screen with a
review screen (2026-12-17). The review half is **not** built: Arké has
no App Store reviews to show and the system review prompt is silent in
TestFlight. When the store has reviews, that half can follow the same
slot (see §9). The first store build shows nothing (§2.1), by design.

## 2. Design

### 2.1 Content gate, not version arithmetic

`WhatsNewCatalog.releases` (`Shared/Services/WhatsNew.swift`) is a table
of release notes keyed by a hand-set `id` ("2026-12"), oldest first;
`current` is the last entry. The sheet shows when `current.id` differs
from the install's last-seen id. A release cut adds an entry only when
the build carries something worth telling (Release_Process.md cut step
6), so a cut without an entry shows nothing, and the store launch build
needs no special case. Build numbers are not used because they are not
bumped per upload (the 2026-11-04 upload has none in git). The version
scheme stays 1.x.

### 2.2 The slot

`WalletView_iOS.presentWhatsNewIfDue()` runs from the view's `.task` on
its first appearance only (the existing `hasAppearedBefore` branch),
sleeps 0.8 s so MainView's wallet transition has finished, then asks
`WhatsNewPresentation.decide(lastSeen:current:hasPendingRoute:otherSheetShowing:)`:

| State | Decision |
|---|---|
| no current note, or `lastSeen == current` | `.nothing` |
| due, but a notification tap route is pending or was consumed this launch, or another sheet is up | `.waitForNextLaunch` (nothing acknowledged) |
| due | `.present(id)` |

"Consumed this launch" was added 2026-12-18 (build 29 range review):
the wallet is already initialized when `WalletView_iOS` first appears,
so `consumePendingNotificationRoute` takes the route on the first body
pass and `tapRouter.pendingRoute` is nil by the time the slot decides.
`notificationRouteConsumedThisLaunch` records the take and counts as
spoken-for. The §6.1 simulator check launched the app normally, so it
never exercised this branch; the build 29 check launches from a tap.

The sheet is `.sheet(item:)` on `WalletView_iOS`, next to the Payment
Info sheet. It rides over the Activity tab; the expiry notice panel under
the balance card is covered for one tap and stays after. The exit claim
banner and the launch-check / link / onboarding screens are separate
roots and never meet it. The read-only (secondary device) path shows
the same `WalletView_iOS` and gets the sheet too.

### 2.3 Fresh installs

An install without a wallet has nothing "new" to read. `OnboardingFlow_iOS`
and `LinkWalletView` in `MainView_iOS` call
`WhatsNewStore().acknowledgeCurrentSilently()` on appear, so the first
wallet appearance on a fresh install, a reinstall, a new linked device, or
the onboarding after a deletion shows nothing. The upgrade from build 28
(no marker, wallet present) is the case that shows. `LaunchCheckView` is
an existing install and does not acknowledge.

### 2.4 The marker

`UserDefaults.whatsNewLastSeenReleaseKey` (`com.arke.whatsNew.lastSeenRelease`),
device-local, written by `WhatsNewSheet.onDisappear`, so a swipe counts
as read as much as "Continue" or Done. Never nag. The key is about this
install's UI, not the wallet: it is not mirrored, not in
`SharedStateWipeCoverage` (that inventory is for shared state), and
deliberately not cleared by `WalletDataCleanupService`, so a wallet
recreated on the same phone does not replay notes already read.

### 2.5 The sheet

`Shared/Views/WhatsNew/WhatsNewSheet.swift`. The header takes the device
flows' register (DECIDED 2026-12-18, Christoph: "keep the circular
icon", after a look at both options): `ArkeCircularIcon` with white
`sparkles` on the scratch texture, centred, the 30 pt serif title
"What's new in Arké" and the period centred under it. The first build
had the info sheets' 40 pt gold symbol left-aligned; the circular icon
was chosen because this is the one sheet where the app talks about
itself. A rounded-rectangle variant was considered and not taken; the
component clips to a circle only. Below the header the body stays in
the info-sheet language: one left-aligned semibold-title-plus-secondary-
detail row per item (no row symbols: the header carries the one symbol),
`ArkeGlassButton` "Continue" (prominent) and "Send feedback" (secondary)
pinned under the scroll view, Done in the toolbar, a measured `.height`
detent plus `.large`, content in a `ScrollView` with `.basedOnSize`
bounce. A lede line under the period was offered and declined.

### 2.6 Send feedback

`WhatsNewFeedback.mailURL(for:)` builds a `mailto:` to the interim
address (Christoph's own, DECIDED 2026-12-17, until the launch
inventory's support address exists) with the subject "Arké feedback" and
a body that opens with the app version, build, release id, hardware
identifier (`utsname.machine`) and OS version, so a report can be placed
without asking. If `openURL` reports the link was not taken (no mail
client), the address is copied to the pasteboard and named under the
button. The address is a constant in code; the launch inventory's
support decision replaces it.

### 2.7 Reopen from Settings

Settings › Help & Learning gets a "What's New" row (sparkles, the period
as the footnote) that presents the same sheet on demand, hidden while the
catalog has no entry.

## 3. The first entry ("2026-12")

Range: build 28 (`f7ffb5c`, 2026-11-21) to this cut. The first draft
was written from commit titles; Christoph asked whether it was accurate
and a check against the plan docs (2026-12-17) changed it:

| Item | Source | Check |
|---|---|---|
| Paste anything | `Send_Input_Resolution.md` §4, §8 | holds: one entry point for paste, QR and NFC; rejections land in the field with the reason; names never abbreviated |
| The cost of a forced move | `Exit_Cost_Estimate.md` §9, `ExitCostEstimateCard` | holds; commits `022606e`, `d1f61d2` are after 28 |
| Refresh reminders without notifications | `Expiry_Reminder_Permission_Banner.md` | holds |
| Refreshes planned by bark | `Refresh_Pass_Retirement.md` §0, `ExitView_iOS` advisory | **rewritten**: the draft said "fewer refreshes", which no doc claims; bark plans and runs them, the app reconciles and reminds, the Exit screen notes one within a day |
| A quieter Activity list | Done log "Hide failed and completed refreshes that were free?", commit `84a92eb` | **added**: Activity shows only paid completed refreshes, X-Ray's Refresh History has all |
| Notification taps land where they point | `Notification_Tap_Routing.md` §2 | holds; the destinations table added the refresh and check-in routes to the line |
| ~~Signet faucet: try again in…~~ | `Signet_Faucet.md`, Done log "Faucet 429 against the deployed route" | added, then **dropped** (Christoph, 2026-12-17) |
| ~~Device linking~~ | Builds table, build 28 row | asked 2026-12-17; **not in range**: steps 1–6 and fixes 1–5 shipped in 28. After 28 only deletion and backup hardening touched devices (`1264702`, `1406fb9`, `64c43ef`), internal rules without a new screen |
| ~~Faster start~~ | `Launch_Init_Deferral.md` §11 ("foreground launch is unaffected") | **dropped**: the change stops background wake-ups from building the wallet, which iOS was killing; nothing a user sees at launch. Could return as "steadier in the background" once the phone's cold background launch (check 4) is confirmed |

Not listed, user-facing but niche: the metadata import preview now
lists every addition and rename (`56bb03f`); the Notifications page's
denied alert offers Open Settings. The strings are English only and go
through the catalog with `defaultValue:` (translations never gate a
release).

**Copy rewrite (DECIDED 2026-12-18, "Yes to your copy proposal").**
Christoph asked whether the text was interesting to read; it was
accurate but read as a changelog. Rewritten in the app voice
(`handbook/brand/tone-and-voice-app.md`, the marketing guide's writing
rules): subject first, benefits as facts, short declarative titles with
a period, no "bark 0.9.1" or "wallet engine". The six facts are
unchanged. Titles: "Paste it.", "Know the price of leaving.", "No
notifications? Still a nudge.", "Refreshes, handled.", "Less noise in
Activity.", "Taps go where they point." The two voice guides disagree
on "enables"/"provides" (app guide prefers them, marketing guide bans
them as hedges); the copy uses neither.

## 4. Claims

- **verified** `hasAppearedBefore` runs the first-appearance branch once
  per `WalletView_iOS` instance (`WalletView_iOS` `.task`, read 2026-12-17).
- **verified** `NotificationTapRouter.pendingRoute` is set when a tap is
  parked and cleared on consumption (`NotificationTapRouting.swift`).
- **verified** `OnboardingFlow_iOS` and `LinkWalletView` are the two
  no-wallet roots in `MainView_iOS`; `LaunchCheckView` is the third root
  and is an existing install.
- **verified** no `.alert` or other sheet is attached to `WalletView_iOS`
  besides the contact editor and Payment Info (grep 2026-12-17).
- **derived** a `.height` detent larger than `.large` collapses into it;
  the `ScrollView` makes a long note scroll either way.
- **assumed** `openURL`'s completion reports `false` when no mail client
  is installed; the copy fallback is the hedge. Not device-checked.

## 5. Sibling sweep

Other launch-time presentations the sheet could stack with:

| Site | Status |
|---|---|
| Payment Info sheet (tilt share) | covered: `otherSheetShowing` defers |
| Contact editor sheet | covered: `otherSheetShowing` defers |
| Notification tap route | covered: `hasPendingRoute` defers, nothing acknowledged |
| Expiry notice panel (inline) | exempt: inline panel, covered for one tap, stays after |
| Exit claim banner (inline) | exempt: inline |
| LaunchCheck / Link / Onboarding | exempt: separate roots; two of them acknowledge silently |
| Make-primary / make-secondary flows | exempt: user-initiated from Settings |
| macOS target | exempt: `WalletView_iOS` only; the Shared files compile with UIKit/AppKit guards, desktop not built (parked) |

A tap on a notification while the sheet is up routes underneath it; the
sheet stays until dismissed. Accepted.

## 6. Checks

### 6.1 Simulator (assistant, passed 2026-12-17)

Two sessions on the iPhone 17e signet wallet simulator, captures in
`data/sessions/screenshots/2026-12-17/` (`133842`–`134124`, then
`134524`–`134816`, notes in that day's `index.md`).

First build: the sheet appeared on the first capture after launch over
the Activity tab, title, period and six items intact, nothing clipped;
"Continue" dismissed it; a home-and-reactivate showed no sheet; the
Settings row reopened it. Two defects, both fixed and in §8: the actions
sat inside the scroll view and "Continue" rendered below the sheet's
bottom edge on 390 × 844; the Settings row title painted gold.

Fixed build, after removing the marker from the simulator's preferences
plist: the sheet at launch with "Continue" (y 665) and "Send feedback"
(y 730) both on screen without scrolling, the list scrolling above them
with no overlap; "Continue" dismissed; a **cold relaunch** via `simctl
terminate` + `launch` showed no sheet after 4 s and again after 7 s, so
the marker survives a process restart; the Settings row title now the
same black as its neighbours; the sheet from Settings identical, Done
closed it. Not tapped: "Send feedback" (no mail client in the
simulator). Observed, not fixed: the toolbar "Done" is black over
Activity and gold over Settings, inheriting the presenting stack's tint,
as the other sheets do.

Header and copy rebuild, 2026-12-18 (`083723`, `083745`, `083845`):
the circular icon centred at x 195, title and period centred, all six
new titles on one line each at x 27, details two to three lines,
buttons unchanged and on screen; scrolled to the end, the last detail
ends above Continue; Continue dismissed. The toolbar Done floats over
scrolled list text on a translucent bar, the same as the other
NavigationStack sheets. Marker reset by removing the key from the app
container's preferences plist (the container id changes per install).

### 6.2 Phone look (Christoph, 2026-12-17)

Built from Xcode onto the signet phone: the sheet showed on the first
open and not again on the next launch ("working as expected"). "Send
feedback" tapped after the commit: the mail draft opened ("works fine,
I tested it"), the one path the simulator could not exercise. Not
reported from the phone: a swipe dismissal and the Settings row, both
seen on the simulator.

### 6.3 Simulator, notification-tap launch (assistant, passed 2026-12-18)

After the §8 "spoken-for" fix (`36236af`), on the 17e wallet simulator
with the marker removed from the app container's preferences plist and
the app terminated: a `simctl push` `mailbox_arkoor` payload tapped from
its banner cold-started the app (log: "Notification tap routed:
receivedPayment(count: 1)"). Activity showed with no sheet immediately,
at 2 s and at 4 s, and the marker stayed unset. A `simctl terminate` and
a tap on the home-screen icon then presented the sheet within 2 s, title,
period and six items intact; the marker was still unset while the sheet
was up, since it is written on dismissal. Not exercised: the payment
detail, because the synthetic push had no payment behind it. Two invalid
attempts preceded this and are worth knowing for the next run:
`simctl spawn <udid> defaults delete GBKS.Arke …` reports success but
never reaches the app container, so the first tap launch ran with the
marker still set; and taps on the Notification Center cover sheet do not
launch the app under event synthesis, only the live banner does. Captures
`203510`–`204515` and `204347-tool.png` in
`data/sessions/screenshots/2026-12-18/`.

## 7. Self-review (playbook, Tier 3)

- Derived signal: the decision is a pure function with the table in
  §2.2 pinned by `WhatsNewTests`.
- Guard: `hasPendingRoute` reads the router at the moment of decision,
  0.8 s after appearance, by which time a cold-launch tap has been
  parked by the app delegate (verified in `Notification_Tap_Routing.md`'s
  description of the funnel).
- Cache: the marker is written on dismissal only; a crash while the
  sheet is up shows it again next launch (acceptable, never silent).
- Startup ordering: nothing here touches bark, the keychain or CloudKit.
- Second site: the Settings row reuses the sheet and acknowledges too.

## 8. Rework ledger

Two lines dated 2026-12-17, both class 4 (boundary assumption), both
found by the simulator check in the same session: the actions inside
the scroll view pushed "Continue" below the fold on a 390 × 844 screen
(fix: actions pinned under the `ScrollView`, the detent sums content and
actions); the Settings row's `Button` label took the List's accent gold
over `.foregroundStyle(.primary)` (fix: `.tint(.primary)` on the row).

A third line dated 2026-12-18, class 2 (a path nobody traced), from the
build 29 range review: the spoken-for rule never saw a notification tap
because the route was consumed before the slot decided (§2.2). The same
review also found a plausible collision between the note and the
nearby-exchange payment-info sheet, filed as Tier 3 (`Open_Follow_Ups.md`,
Activity), not fixed.

## 9. Later

- The review half: when the store has reviews, a second sheet after this
  one, gated by `SKStoreReviewController` and a local cooldown; social
  proof only from real quotes. PROPOSED, not built.
- Replace `WhatsNewFeedback.address` with the launch inventory's support
  address (handbook, `plan/app-store-launch-inventory.md` §7).
- Translations of the note when a store release carries one.

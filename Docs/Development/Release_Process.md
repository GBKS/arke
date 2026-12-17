# Release Process

**Status:** DECIDED 2026-11-23 (Christoph: "Approved") — a rewrite of the
stage-gated train (DECIDED 2026-10-10, text in git history at `0b06121`)
around what the first two trains actually did. Renamed from
`Release_Train.md` the same day; the fourteen pointers outside
`Docs/Archive/` were rewritten with it.

How open work in `../Open_Follow_Ups.md` gets built, verified and shipped to
TestFlight. Written 2026-10-07 after the backlog was restructured into
priority tiers; rewritten 2026-10-10 from a fixed two-week calendar to a
stage-gated train; rewritten again 2026-11-23 from a per-release train to a
per-change loop plus release cuts, because that is the rhythm the project
has run at since 2026-10-25 and the train vocabulary had stopped describing
it. This file describes the rhythm; the queue and the build record live at
the top of `Open_Follow_Ups.md` so they sit next to the backlog.

## What the first two trains taught

Train 1 (2026-10-08 → 2026-10-27) ran as the 2026-10-10 text describes:
Decide took two days, Build ten, one build (25) shipped before Lugano, Soak
at the conference, the block archived. The model fit because the release
had a date and the picks held still.

Train 2 (opened 2026-10-25) never closed, and the record of what happened
inside it is the case for this rewrite:

- **Releases were cuts, not stages.** Four uploads shipped (build 26 on
  2026-10-27, the custom-server release on 2026-11-04 with no build-number
  bump in git, 27 on 2026-11-11, 28 on 2026-11-21), roughly every two
  weeks, each a cut of whatever was committed and device-checked at the
  time. No stage opened or closed between them; the block grew a 400-word
  Release cell instead.
- **Picks did not predict the work.** Of the six picks PROPOSED on
  2026-10-27, two were built (the 0.26 bump, phrase exposure). About a dozen
  items that were on no list were built instead, each pulled by an event:
  three bindings bumps (0.26, 0.27, 0.28 after Second's server moved to
  bark 0.9.0 and small sends started failing), the device-linking scope
  pass (six steps and five fixes over 2026-11-13 → 18), Lightning send
  settlement, the deletion export step, notification routing, Christoph's
  own observations from daily use. Pre-emption was the normal case, not
  the exception the text allowed for. The picks paragraph was never
  confirmed and never rewritten.
- **Device checks ride with the change.** Nearly every change was
  device-checked the same evening it was reviewed, by Christoph, at home.
  Only two `Device_Day_<date>.md` checklists were written (2026-11-17 for
  the two-phone linking scenarios, 2026-11-20 for the 0.28 migration); for
  single-change checks the plan doc's own device section was the record.
  The "Device waits until Christoph is next home with both phones" shape
  was Train 1's conference-week reality, not the rule.
- **Decide was not a gate.** Nine entries sit in "Decisions needed", eight
  of them since the 2026-10-19 sweep; rulings happened one per message when
  an item blocked a pick, which worked, and never as a stage.
- **Tier 0 was never empty at a release** (about twenty entries at Train 1's
  open, fourteen now) and the rule "then the next train picks nothing from
  Tier 3 or 4" was broken at every cut (cosmetic pass, payment sound,
  import-screen split, translations). The rule was wrong, not the picks:
  Tier 0 holds design-heavy items whose cost is not what a session between
  field events can carry.
- **The per-change review is what worked.** 95 rework-ledger lines since
  2026-10-01, clustered on review days (eight on 2026-10-27, eight on
  2026-11-04, eleven on 2026-11-14, eleven on 2026-11-17): the fresh-context
  adversarial pass catches most faults before the device sees them, which
  is exactly the ratio the 2026-10-10 text hoped to measure after three
  trains. The range-wide `/code-review` at release ran once (2026-11-04,
  eight findings, four fixed) and was skipped for build 28 because every
  change in the range had already had its pass.

So the unit that carried the process was the **change**, with its own
plan, build, review, device check and record, and the **release** was a
cut across finished changes. The rest of this file names it that way.

## The change loop

Every change runs the same loop, normally one change per session, and the
loop is not shortened by tier; only the depth of each step is (see
"Definition of done by tier").

| Step | Owner | Done when |
|---|---|---|
| **Plan** | assistant | A plan with every claim labelled verified / derived / assumed, the sibling-site sweep listed, the definition of done stated, and the device check named. Anything resting on an assumed bark, CloudKit or keychain claim stops here until the claim is verified. Plans for Tier 0/1 live in `Features/*.md`; smaller changes plan in chat. |
| **Build** | assistant | Code plus the tests that pin the decisions, scoped suite green, backlog entry updated in the same change. Christoph steers; the diff stays unstaged for his review in Xcode. |
| **Review** | assistant | Tier 0/1 and anything touching seeds, deletion, exits, funds, startup ordering or the FFI boundary: a fresh-context adversarial pass (`fault-class-reviewer`, handed only the diff and the area). Every finding fixed or filed; each confirmed one gets a `Rework_Ledger.md` line. Tier 3/4: the playbook's self-review. |
| **Device** | Christoph | The check named in the plan, run on the phone (two phones where the scenario needs them), the same day where he is home; the evidence (log line, screen) noted in the plan doc. Multi-scenario days get a `Device_Day_<date>.md` checklist. |
| **Record** | assistant, then Christoph | Done log entry with the date, plan doc status updated, commit plan proposed; Christoph commits on `main`. A change is committed only after its device check, except where the plan names the check as owed and the entry says so. |

Full mobile suite via `xcodebuild` once per change, after Review has
returned (its findings usually change code; DECIDED 2026-10-11).

## Release cuts

A TestFlight build is a cut across committed, device-checked changes. It
is not a stage; it is triggered by one of two conditions:

- **A field-facing fix is waiting**: a bindings bump that users need (the
  0.9.0 dust rejection), a money-path or Tier 0 fix with field evidence, a
  fix a tester has reported.
- **About two weeks of committed work have piled up** since the last cut.

The cut checklist, in order:

1. Nothing seed-touching in the range is unverified on a device. If it is,
   it comes off the build, not onto it.
2. Build number bumped, committed as its own commit ("Build N").
3. Full mobile suite green via `xcodebuild` on the frozen commit.
4. **CloudKit schema deployed to Production** if any `@Model` changed since
   the last deploy: run a Debug build once so Development has the fields,
   then "Deploy Schema Changes…" in the CloudKit Console for
   `iCloud.gbks.sigma`. TestFlight builds talk to Production, which never
   creates types on its own (found 2026-10-26; Production had no schema at
   all until then). A `@Model` field is permanent once deployed.
5. Range review: `/code-review` over the range **only for changes that
   did not get their own adversarial pass** (Tier 3/4 riding along). A
   range in which every change had its pass needs no second one; the
   build-28 precedent (2026-11-21) stands.
6. Upload; release notes are the Done-log titles since the last cut. If
   the build carries something testers or users should hear about, add a
   `WhatsNewCatalog` release with a new id before the freeze; the in-app
   "What's new" sheet shows once per id and nothing for a cut without an
   entry (`Features/Whats_New_Sheet.md`, added 2026-12-17).
7. A row in the **Builds** table (next section) with the range, the
   contents, what was skipped and why.

The previous build's soak closes at the cut: one Organizer crash pull
(the `is_beta:true` feed) and a look at TestFlight feedback, noted in that
build's row. Soak is otherwise Christoph's daily use and needs no stage.

## The "Next up" block

At the top of `Open_Follow_Ups.md`, replacing the "Current train" block.
Two parts:

**Builds** — a table, one row per TestFlight upload: build, date, commit
range, what shipped (Done-log titles), review status of the range, schema
deployed yes/no, soak notes added at the next cut. Rows are never
rewritten, only appended to; this is the fingerprint record the
`git log -S` habit used to stand in for.

**Next up** — an ordered list of three to five items, each one line with
its tier and its plan pointer, and the reason it is next. Order of pull:

1. **Field evidence first**: an incident, an upstream release, a tester
   report, something Christoph hit in daily use. These pre-empt; the list
   reorders, nothing is "deferred to the next train".
2. **DECIDED Tier 1 items** with a finished plan, oldest first. (The exit
   cost estimate, DECIDED 2026-10-19, waited through three builds because
   it was never a pick; this rule is for it.)
3. **Tier 0** by the three axes already in use: field evidence, size of
   loss, cost of the fix including its device step. A Tier 0 item that
   needs a design pass is a plan-doc session first, then a build session.
4. **Tier 2** items whose fix is already committed go on the next device
   check for free.
5. **Tier 3/4** when a change touches that screen or file anyway, or when
   Christoph asks for a light session.

The list is rewritten whenever an item closes or pre-empts; the old order
is not archived, the Done log carries the history. "Decisions needed" is
walked one entry per message when an entry blocks an item on this list;
"deferred" is a valid ruling and stays on the list as a reminder.

## Definition of done by tier

- **Tier 0 and anything touching seeds, deletion, exits or funds**: unit test
  pinning the decision + on-device check, two devices where the scenario
  involves them. No exceptions. See the memory rule "seed-touching changes:
  definition of done" and `Initialization/Launch_Sequence_Contract.md` for
  the invariants a fix must add a rule to.
- **Tier 1**: tests for logic, on-device look for UI, log evidence named in
  the backlog entry.
- **Tier 2**: the named log lines or screens observed; the item is checked
  off with the date and the build number.
- **Tier 3**: simulator screenshot or RenderPreview is enough. Copy changes
  ride along with whatever cut is next.
- **Tier 4**: tests green, nothing else.
- **Translations**: never gate a cut; they cannot break anything and ride
  along.

## Device checks

Single-change checks are named in the plan and recorded there: (a) the
setup state, (b) the steps, (c) the exact log lines or screen states that
mean pass, (d) what to export if it fails. A `Docs/Development/Device_Day_<date>.md`
checklist is written when a day covers several scenarios or needs both
phones (device linking 2026-11-17, the 0.28 migration 2026-11-20), dated
the day it is written. Christoph ticks the sections and pastes the exported
log path. Afterwards the assistant closes the passing items in the backlog
and files the failures as new entries with the evidence attached. Simulator
log reads need `log show --info --debug`, or info lines vanish; device logs
redact private data and simulator logs do not. Nothing seed-touching counts
as verified in the simulator.

## Infrastructure this plan still assumes (Tier 4 items)

- CI on GitHub running the mobile suite on every push. Until it exists, the
  cut runs the suite by hand.
- A trustworthy macOS test suite (68 flaky failures today) before desktop
  work rejoins the loop. Desktop is parked until then.

## Seasons (PROPOSED, unchanged)

A season is a named run of cuts with the pick weighting changed on purpose
and a consolidation pass budgeted at the end. The first one proposed is the
exploration season in `Exploration_Season.md` (2026-10-07): features and
scope docs over stability, the app labelled experimental, flagged features
with kill-or-ship dates, and a floor of Tier 0, seed, schema,
network-config and money-path work that keeps the full loop throughout.
Parked by Christoph 2026-10-09 until the most important items are worked
off; not a decision until he rules on the calls at the end of that document.

## Review cadence of this document

Revisit after ten more builds, together with `Rework_Ledger.md`. Questions
to answer then: how many ledger lines came from Review versus Device versus
the field (Review should still be catching most), which fault class
dominates (that class gets the next contract rule or test), how often a cut
was triggered by a field event versus the two-week pile, whether any
DECIDED item waited more than two cuts, and whether the Builds table was
kept.

## Retired by this rewrite

For the record, and so nobody reads them back out of an old memory: the
six stages as gates (Decide → Build → Review → Device → Release → Soak);
the two-week soft Build budget; "no second train enters Build while the
first is unreviewed"; "Tier 0 empty at Release or no Tier 3/4 next train";
the 60/20/20 time split; a mandatory `/code-review` over every release
range; the "Past trains" one-liners (Train 1's and Train 2's archived blocks
in the Done log stay as history; Train 2's moved there verbatim on
2026-11-23 with this rewrite).

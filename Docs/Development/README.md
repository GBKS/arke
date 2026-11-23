# Development Documentation

Practical guides for working with the codebase: setup, testing patterns, common workflows, and how review passes are run.

## Documents

- **[Setup.md](Setup.md)** — toolchain, schemes, how the bark binary arrives, the test command, log recipes, localization scripts (rewritten 2026-10-07; the bark-CLI-era guides are in `../Archive/Development/`)
- **[Testing_Patterns.md](Testing_Patterns.md)** — how the real test suite is organised and the patterns it uses (rewritten 2026-10-07)
- **[Change_Review_Playbook.md](Change_Review_Playbook.md)** — how review passes are run and recorded (claims audited against the code, findings tracked in `../Open_Follow_Ups.md`); the fresh-context adversarial pass is packaged as the `fault-class-reviewer` agent in `.claude/agents/`
- **[CLAUDE.md](../../CLAUDE.md)** (repo root) — the short list of operating rules every AI session reads first; change a rule there before anywhere else
- **[Release_Process.md](Release_Process.md)** — the change loop (plan, build, review, device, record) and the release cut that ships finished changes to TestFlight; definition of done per tier; what the first two trains taught (DECIDED 2026-11-23)
- **[Exploration_Season.md](Exploration_Season.md)** — PROPOSED 2026-10-07: a run of trains in four phases (scope docs, foundations, flagged features, consolidation) favouring new features over stability, with the floor that keeps full process, the flag convention, the ten roadmap features sorted by what they can reach, and the calls Christoph owns
- **[Rework_Ledger.md](Rework_Ledger.md)** — one line per time generated code had to be revisited, by fault class; reviewed every ten builds to decide where the next contract rule or test goes

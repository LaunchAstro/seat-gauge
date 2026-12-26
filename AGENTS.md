# AGENTS.md

Start here. This file says where things live, how to check a change, and the rules that are easy to break. `CONTEXT.md` has the words, `docs/adr/` has the decisions behind them.

## Layout

Three SwiftPM targets, Command Line Tools only (no Xcode project).

- `Sources/SeatGaugeCore/` imports Foundation only, so every type in it is testable without a screen. All the rules live here.
- `Sources/SeatGauge/` is the Mac app: AppKit window, SwiftUI cards, menus, login item, notifications. It turns core values into pixels and holds no rules of its own.
- `Sources/seatgauge-cli/` drives the core headless: `read`, `record`, `watch`, `spend`, `state`, `attribute`, `import-codex`, `login`.
- `Tests/Support/` is a library both test targets share: `ScriptedRunner` and the `Fixture` loader. Nothing in it ships.

### Core modules and their one job

| File | Job |
| --- | --- |
| `Domain.swift` | `Seat`, `Window`, `Reading`, `SeatState`, `Snapshot` (with the best-seat rule) and `PlanText` (which plan a card shows). |
| `Config.swift` | Reads and validates `seats.json`, seeds it on first launch from what `SeatDiscovery` finds, never over an existing file, and re-reads it when it changes. |
| `SeatDiscovery.swift` | What first launch finds, by name and existence only: each profile under the app's profile root `~/.seat-gauge/profiles` (`SeatDiscovery.profileFolder`), and a signed-in Codex. With no profile, one fresh `claude` seat there. |
| `ProfilePlace.swift` | Where a profile is on disk, compared one way for `seats.json`, first launch and Sign in: same profile as another seat, or the home, `~/.claude` or inside it, through links, dangling links, `..`, the data volume, case and Unicode form. |
| `AppPaths.swift` | The bundle ID and the folders the app keeps: Application Support and the primer directories its own polls run in. |
| `Fetchers.swift` | The `SeatFetching` seam, and one fetcher per seat kind that runs the seat's CLI. |
| `ChildEnvironment.swift` | The allowlist of variables each CLI child gets, proxy settings included. Nothing else the app inherited reaches it. |
| `ProcessRunner.swift` | The `ProcessRunning` seam: `RealProcessRunner` spawns the CLI. In tests, `ScriptedRunner` (`Tests/Support/`) replays fixture lines instead. |
| `SearchPath.swift` | Where a CLI child looks for `claude` and `codex`: the login shell's `PATH`, asked once with a timeout, then a fixed list of the usual installs. Only `PATH` comes from the shell, and only the app and `seatgauge-cli` ask it (`SearchPath.loginShell`); a runner's default is the fixed list. |
| `ClaudeUsageParser.swift`, `ClaudeRateLimitEventParser.swift`, `CodexRateLimitsParser.swift` | Turn one CLI transcript into windows. Each wire format is known in exactly one parser. |
| `AccountPlan.swift` | Reads the exact plan from a seat's own login file: the plan tier, or the organisation type when the tier names no plan. |
| `ProviderMark.swift` | `MarkCache`: fetches each provider's favicon once, when none is cached, and keeps it in Application Support. |
| `SeatLogin.swift` | Signs one seat in: `claude auth login` on a pseudo-terminal under the seat's own profile, the link out, the pasted code in, and `claude auth status` as the proof. Every front end signs in through it. |
| `HiddenEntry.swift` | The terminal while `seatgauge-cli login` reads the pasted code: echo off, every setting put back however the command ends, and a refusal when Ctrl-C could not put it back. |
| `SeatOpener.swift` | Runs a seat's `open` command when its card is clicked: no shell, a built environment, detached after a short start check. |
| `SeatToken.swift` | Where a token seat's token file is, read at fetch time and handed to one child process. |
| `Poll.swift` | The seat loop as every front end starts it, from the config file and a few options: the watcher, the store, the primer, the login shell's `PATH`, the spend roll-up on its schedule, and a timer poll a few seconds after each wake. The app's `main.swift` and `seatgauge-cli watch` each start one. |
| `RefreshService.swift`, `Poller.swift`, `GaugeStore.swift` | Fetch the seats one after another, loop on the poll interval, and keep the last readings on disk. |
| `SeatView.swift`, `Headroom.swift` | What a seat shows, decided once: its windows (an unstarted 5-hour one included), freshness, plan, pace, sign-in offer, best pick, offstage reason, the synced line and the 60 and 85 meter lines. The card, `headroom.json` and `seatgauge-cli` all print from it. |
| `Pace.swift`, `Alerts.swift` | The pace verdict and countdown text, and when a reset alert is due. |
| `SpendCoordinator.swift` | The one writer of `spend.csv`. Takes a file lock, runs both collectors, adds up their `SpendCollection`s, merges and writes once. |
| `ClaudeCollector.swift`, `CodexCollector.swift`, `CodexRollout.swift` | Walk Claude transcripts and Codex rollouts into hourly spend cells. |
| `Spend.swift`, `SpendCSV.swift`, `SpendRecord.swift` | Token counts, the rate card, and the CSV record: its day and hour columns and its sealing rule. |
| `Attribution*.swift`, `IdentityObserver.swift`, `SpendAttribution.swift` | Which seat the default `~/.claude` login was at each hour, so its spend lands on the right account. |
| `SpendView.swift` | The spend read side: `spend.csv` from `spendFrom`, through `attribution.json` (one fallback when it is missing or malformed), on one rate card, read once. It answers the Spend tab's chart and model rows, a card's history and the record problems, and holds the tab's choices (`SpendChoices`). Read only. |
| `SpendChart.swift`, `SeatHistory.swift` | Series for the Spend tab and a card's history chart. |
| `MachineLoad.swift` | The LOAD tab's figures: the probe each machine runs (here in `sh`, elsewhere over `ssh`), its parse into CPU, memory, disk and herdr's agent count, the room verdict, `MachineMonitor`'s loop and `machines.json`, and `MachineShare`, its once-a-minute copy to each other machine over the same ssh connection. |
| `FactoryParts.swift` | A machine's Code Factory parts (`docs/code-factory-parts.md`): the probe's lines for the folder, their parse, each part's light and the one light over them all. Read only. |
| `ClearableFolders.swift` | The fixed list of folders worth clearing, the background-priority `du` that sizes them every 15 minutes on each machine, and its parse. Report only. |
| `SessionLog.swift`, `SessionProbe.swift`, `SessionTokens.swift` | The Log snapshot, private pane ledger, machine-local discovery and incremental reads through the Spend parsers. |
| `State.swift` | `state.json`: roll-up watermark and panel choices, under a file lock. |
| `PrivateFile.swift` | How every file the app keeps is written: 600 in a 700 folder, replaced in one rename, an older wider one narrowed on the next write. |

In the app, `PanelModel.swift` turns each seat's `SeatView` into the card's colours and layout, `PanelRoot.swift` holds `GaugeMirror` (the main-actor copy of the latest state), `WindowController.swift` and `PanelHeight.swift` size the window, `WakeSource.swift` turns `NSWorkspace.didWakeNotification` into the wakes `Poll` reads, `SignIn.swift` is a card's Sign in (the browser, the code prompt and the proof around `SeatLogin`), and `main.swift` wires it all together.

## Check a change

Test only what the change builds. This is the owner's rule and it is not optional.

- Run the build, the tests for the feature you are building (by filter), and the privacy scan:
  ```sh
  scripts/check.sh MachineLoadTests
  ```
- Then prove it the way the owner does: install the app (`make install`) and use the new feature itself. If the change is CPU load, look at the CPU figures; if it is a click, click it.
- Do not run, add or rework tests for parts of the panel the change does not touch. A change to the LOAD tab never re-checks the seat cards, their 5-hour or weekly bars, the Spend tab or anything else it did not change. An existing test outside the change that now fails because of it gets the smallest fix that makes it true again, and nothing more.
- Look at the section you changed, in the real app, and check it properly: it displays right, its figures are true, and it holds up when you resize the window or change the text size. Visual checks (screenshots, mockups, sizing sweeps) stop at that section; nothing else is photographed, compared or re-checked.
- The full suite (`scripts/check.sh` with no filter) takes about 4 minutes on a busy M5: most suites side by side, then those in the script's `ALONE` list one case at a time. Run it only when the owner asks for it. A new suite that times real child processes, timers or memory goes in `ALONE`.

`swift build` and `make test` are the parts. The two tests that launch the real `claude` and `codex` run only under `SEATGAUGE_INTEGRATION=1` (see `CONTRIBUTING.md`).

The test suite uses Swift Testing (`@Test`), which ships with the Command Line Tools. Every `swift` command needs the framework flags in the `Makefile`, so prefer `make build` and `make test` to bare `swift`.

## Add a seat kind

A new provider, beside `claude` and `codex`. The compiler flags every exhaustive `switch` you miss.

1. Add a case to `SeatKind` in `Domain.swift`.
2. Accept its `kind` string in `ConfigLoader.decode` (`Config.swift`), with a one-sentence `ConfigProblem` for anything it refuses.
3. Write a parser that turns the CLI's output lines into a `FetchOutcome`. Look at what a real seat prints with `seatgauge-cli record <seat>`, then hand-write a synthetic fixture in that shape (invented timestamps, round numbers) and test the parser against it. Never commit the recording.
4. Write a `SeatFetching` adapter in `Fetchers.swift` that runs the CLI through `ProcessRunning`, and return it from `seatFetcher(for:)`. The app and the CLI both build fetchers there.
5. Add a `Provider` case in `Domain.swift` with its `name` and the `site` whose icon is its mark. `MarkCache` (`ProviderMark.swift`) fetches that icon at runtime; no provider image goes in the repository.
6. If the provider keeps usage logs, add a collector beside `ClaudeCollector` and `CodexCollector` that returns a `SpendCollection`, and add it up in `SpendCoordinator`.

## Add a window

A new quota bucket, beside 5-hour, weekly and Fable.

1. Add a case to the end of `WindowKind` in `Domain.swift`. `readings.json` stores the raw value, so never reorder or insert.
2. Map it in the parser that reads it, with its length.
3. Name it in `SeatView.swift`: the card's label in `WindowKind.shortName` and the CLI's word in `WindowKind.word`. The card, `headroom.json` and `seatgauge-cli` all read it from there; `headroom.json` also needs a key for it in `Headroom.SeatRow`.

The best-seat rule, pace and alerts read every window already.

## Rules

- **Seats are read through their own CLIs.** The gauge runs `claude` or `codex` headless and parses what they print. It never calls a usage endpoint, never reads the Keychain, and never refreshes a token. The only exceptions are four named fields read from login files, for identity and plan, listed in ADR 0005. See ADR 0001 before you reach for an API.
- **No secrets in the repo.** Tokens, OAuth credentials, account ids and email addresses never go into code, fixtures, tests, docs or commits. Fixtures are hand-written. A recording from `seatgauge-cli record` stays on your machine.
- **No personal data in the tree.** Seat names in examples and tests are neutral (`personal`, `work`, `codex`). No home paths.
- **Every Claude seat has its own profile directory.** Never `~`, `~/.claude` or anything inside `~/.claude`, and never one another seat uses. `ProfilePlace.swift` is the one rule: `seats.json` refuses each at load time, first launch never lists one and Sign in refuses one, so no card reads whatever the main login is signed into. First launch looks for profiles only under `~/.seat-gauge/profiles`, never under anyone's own naming, and seeds every Claude seat with `"login": "own"`, so no seeded seat takes a token.
- **Each CLI child gets a built environment.** `ChildEnvironment.swift` allowlists what reaches `claude` and `codex`; an inherited API key never does.
- **`spend.csv` is a record, not a cache.** Sealed rows are never rewritten, and only `SpendCoordinator` writes the file (ADR 0004).
- **Tests never touch the real home.** They run under `scripts/scratch-home.sh`. A dev build uses the `.dev` bundle id for the same reason.

## Writing

Australian English, sentence-case headings, no em dashes. Comments say why, not what.

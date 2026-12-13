# Agent rules for the Absorb fork

This fork adds features on top of [pounat/absorb](https://github.com/pounat/absorb) and keeps pulling upstream changes. Every rule below protects one of two things: a cheap upstream merge, or a working app. `FORK_NOTES.md` holds the branch model, the sync steps and the list of every fork change. Read it before you edit anything under `lib/`, `android/`, `ios/`, `packages/` or `pubspec.yaml`.

When a rule here blocks the task, stop and ask. Do not work around it.

Git hooks enforce the mechanical rules on every commit (see "Enforcement" below). Never skip them: no `--no-verify`, no `commit -n`, no changing `core.hooksPath`. If a hook refuses a commit, fix what it reports.

## 1. Merge surface (hard rules)

The merge surface is every line the fork changes in a file upstream owns. Each such line can conflict on the next sync.

1. New behaviour lives in fork-owned files: `lib/**/fork/`, `test/fork/`, `packages/**/fork/`. Upstream files get hooks only.
2. A hook is the fewest lines that reach fork code: an import, a `part` line, one call, one early `return`. Mark it with a trailing `// Fork` comment.
3. Never delete or rewrite upstream code. Keep it exactly as upstream has it and skip it with one line: an early `return` to the fork version, a `kFork...` flag in a ternary or `if`, or a swapped call site. Unused upstream members get `// ignore: unused_element`, as `book_detail_sheet.dart` does with `_buildContent`.
3a. Pick the shape by how much the fork changes:
    - The fork tweaks upstream code that still runs: a small hook inside it. Upstream fixes keep reaching the fork.
    - The fork replaces a whole class, screen or file: a fork copy in a `fork/` folder, reached by one line (as `StatsScreen.createState` returns `ForkStatsScreenState`, or an import swapped to `fork/page_curl.dart`).
    - Never a large rewrite inside an upstream file.
3b. Every replaced or skipped upstream symbol gets a row in `FORK_NOTES.md` under "Copies and bypasses" (upstream file, symbols, fork replacement, the upstream commit it matches). Without it, upstream fixes to that code are lost silently.
3c. Reuse before you rewrite: call, wrap or extend the upstream function (`_ForkReaderPalette extends _ReaderPalette`) and adapt its result, rather than writing a second version of the same thing.
4. Do not reformat, rename, reorder, re-indent or "tidy" upstream code. Run `dart format` on fork-owned files only. Do not fix upstream lint warnings in passing.
5. Do not move or split upstream files. Do not change upstream public signatures; add an optional named parameter with a default instead, so upstream callers stay untouched.
6. Private access needs a `part` file, not a widened visibility. Prefer `part 'fork/x.dart'` over making an upstream member public.
7. Do not commit regenerated `lib/l10n/app_localizations_*.dart` and do not add `.arb` strings. New text is a plain constant in a fork file.
8. Dependencies: add one to `pubspec.yaml` only when no existing package does the job. Never bump or downgrade an upstream dependency's version.
9. Do not edit `.github/workflows/`, `android/app/build.gradle*`, signing, flavors or the app id unless the task is about them.
10. Record every touched path in `FORK_NOTES.md` in the same commit: a row in "Fork-owned files" or "Hooks in upstream files". The pre-commit hook enforces it. Never commit with `FORK_NOTES_SKIP=1` except for an upstream sync merge.

### Hook budget

- Aim for 10 changed lines or fewer per upstream file. Past that, move the logic into a fork `part` or helper and leave one-line calls behind.
- The commit-msg hook refuses a commit that grows an upstream file's fork lines by more than 10 in all, or its deleted upstream lines by more than 2, unless the message carries `Fork-Surface: <why it cannot move>`. Use the trailer only when no hook shape works, and say so in your summary.
- Known hotspots: `lib/widgets/ebook_reader_view.dart`, `lib/services/bookorbit_api_service.dart`, `lib/widgets/library_grid_tiles.dart`, `packages/flutter_epub_viewer/lib/assets/webpage/html/epubView.js`. Do not grow them. When you touch one, shrink its diff if you can.
- Check the surface before you finish, and report the change in your summary:

```bash
python3 scripts/fork/surface.py
```

### Upstream first

- A generic fix or speedup that upstream would take starts from `main`, not `fork`, as its own small branch. Mark it "Upstream PR candidate: Yes" in `FORK_NOTES.md`.
- Before you build a feature, check `upstream/main` and open upstream PRs for the same thing. Do not duplicate work upstream is about to ship.
- When upstream ships something the fork already does, delete the fork version and its notes row in the sync.

### Upstream sync

1. Before merging upstream, run the drift check:

```bash
python3 scripts/fork/drift.py --target upstream/main
```

1a. Run the Lectern rename check before the merge and again after it. Upstream's new "Absorb", `absorb://` and `com.barnabas.absorb` merge without conflicts; rename each with a hook or leave it on purpose, and rerun `dart run scripts/fork/make_lectern_strings.dart` when it says so:

```bash
python3 scripts/fork/lectern_check.py --target upstream/main
```

2. Each hit is an upstream change to code the fork replaced. Port it to the fork replacement, or decide it does not apply. Then bump that row: `python3 scripts/fork/drift.py --bump <upstream file> --to upstream/main`. Never bump a row you have not reviewed; `--bump-all` is blocked for agents.
2a. Judge "does not apply" on merit, not on what the fork already has. Compare the fork's code with upstream's new code part by part, on anything that matters for the app, at least: correctness and edge cases; what the user sees and feels (looks, motion, accessibility); offline, slow and error handling; performance, memory and battery; security; compatibility with the official apps and the server; consistency with the rest of upstream; and upkeep (simpler code, smaller merge surface, test coverage). Take every part upstream does as well or better; keep the fork's only where it is better, and say how. Never lose a fork feature to do it (Flip turns, timing-index read-along): when adopting upstream whole would drop one, port upstream's fixes and improvements into the fork code instead. Drop the fork version only when upstream covers its features too (see "Upstream first").
2b. Confirm before you decide. List every drift hit and every conflict beyond a one-line hook, each with your recommendation (port, or does not apply, and why), then stop and wait for the user's answer. Do not port, bump rows or commit the merge before it. A subagent reports this list to the session that started it, which asks the user.
2c. Arbiter: before asking, Claude Code gets an independent verdict on each listed item from a Fable agent (`Agent` with `model: "fable"`, read only). Give it the upstream commit, the fork replacement or both sides of the conflict, and the relevant `FORK_NOTES.md` rows, but not your recommendation. Show the user both answers per item and flag where they disagree. Agreement never replaces the user's answer. Agents without Fable say so and skip this step.
3. The merge commit is refused while hits remain (`.githooks/fork-drift-gate`).
4. Follow the rest of the sync steps in `FORK_NOTES.md` rule 5.

### Enforcement

- `scripts/fork/install-hooks.sh` installs the hooks into `.git/fork-hooks`, shared by every worktree. Run it after `.githooks/` or `scripts/fork/` change.
- pre-commit: `FORK_NOTES.md` lists every changed file; the Copies and bypasses table resolves; an upstream sync merge has no drift hits.
- commit-msg: the merge surface does not grow without a `Fork-Surface:` trailer.
- Claude Code (`.claude/hooks/git-guard.sh`) refuses `--no-verify`, `commit -n`, hook rewiring and `--bump-all`. Codex and other agents: the same rules apply to you; follow them.

### Fork settings

- Every user-facing setting the fork adds goes on the Lectern page (`lib/widgets/fork/fork_settings_screen.dart`, Settings home > Lectern), in a fitting group, or on a page opened from it. Not in upstream sections, Advanced, a sheet or a screen of its own. This keeps fork settings in one place and off the merge surface.
- Exceptions need the user's explicit OK, asked at commit time with the place and the reason. Then add `Settings-Placement: <where, and why the user approved it>` to the commit message. The commit-msg hook refuses new settings rows elsewhere, and new `ForkSettings` setters with no Lectern row, without it.

## 2. Compatibility

- The official iOS and Android apps must keep working against the same servers. Do not change server-side data shapes, saved settings keys, or progress semantics that upstream reads.
- New settings use a `fork_` or feature-specific prefix in `SharedPreferences`, so they never collide with an upstream key.
- Audiobookshelf code paths must behave exactly as upstream when the server is not BookOrbit. Gate BookOrbit features on the server type.

## 3. Code quality

- Follow the code around you. Match upstream's naming, state management (Provider) and file layout; do not bring a new pattern or package for one feature.
- One feature per branch, one concern per commit. Do not mix a refactor with a feature.
- Put pure logic (parsing, mapping, decisions) in plain Dart files with no Flutter imports, so it can be unit-tested.
- Delete dead fork code in the same change that makes it dead. Do not leave commented-out code.
- No `print`. Use `debugPrint` as upstream does; `lib/services/log_service.dart` captures it for log export.
- Comments say why, not what. Keep existing comments in files you edit.

## 4. Preventing bugs

- Done means verified. Before you say a change works, run and read the output of:

```bash
flutter analyze
```

```bash
flutter test
```

- Add or update a test in `test/fork/` for every fork logic change. A bug fix starts with a test that fails without the fix.
- UI changes: run the app on the emulator and look at the screen. Analyze passing is not proof that a screen works.
- After every `await`, check `mounted` before touching `context` or `setState`. The lint for this is off in this repo, so nothing else catches it.
- Cancel every `Timer`, `StreamSubscription`, controller and listener in `dispose`.
- Handle the offline, empty, slow and error case of every network call. A failed request must not wipe cached data on screen.
- Live tests hit the real server. Do not change a finished book. Note and restore any position you move.
- Never say tests pass, or a bug is fixed, without the command output from this session.

## 5. Security

- Treat server responses, EPUB content and file names as untrusted. Never pass them to `eval`, a shell, a file path or the web view's JavaScript without escaping or validation.
- Web view: inject data as JSON (`jsonEncode`), never by string-joining it into script. Do not widen the web view's allowed origins or enable file access beyond what upstream does.
- Never log tokens, passwords, cookies, server URLs with credentials, or full request headers.
- Do not commit secrets. `android/key.properties`, keystores and `.env` files stay local.
- Use HTTPS and certificate validation as upstream does. Never add `badCertificateCallback` or turn off validation.
- Do not add analytics, telemetry or new third-party network calls. Any new host the app talks to needs the user's OK.
- New packages: check maintenance, licence and permissions first. Do not add Android or iOS permissions without the user's OK.

## 6. Performance

- No work in `build()`: no parsing, sorting, I/O or `PaletteGenerator`. Compute once and cache.
- Heavy work (image colour, JSON over ~100 KB, EPUB parsing) runs off the UI thread (`compute` or an isolate).
- Lists use builders (`ListView.builder`, `SliverList`). Covers go through `CoverCache` at the size shown, never full size in a grid.
- Reuse the shared HTTP client and the request joining in `lib/services/fork/bookorbit_perf.dart`. Do not open a new `http.Client`.
- Fire independent requests together (`Future.wait`), not one after another.
- Screens appear whole: no spinners that swap to content, no late layout shift, no fade-in of covers (but BookOrbit book tiles', in the Library and the sheets and shelves that share them, the user's pick: `ForkFadingCover`). Load before you show, with a time cap.
- Profile a suspected slowdown on a `--profile` build before and after. Report the numbers.

## 7. Workflow

1. Start a work branch from the latest local `fork`. Merge `fork` in again before any build.
2. Read `FORK_NOTES.md` rows for the files you will touch.
3. Plan the hooks first: list which upstream files you must touch and why.
4. Build in fork files, add tests, run analyze and test.
5. Update `FORK_NOTES.md`, check the merge surface, then report: what changed, upstream lines added, what was verified and what was not.
6. Commit only when the user asks.

### Commit messages

- Keep them short: a subject of 72 characters or fewer, then at most a few plain lines on what changed and why. No file-by-file lists, no test logs.
- No `Co-Authored-By` or other attribution lines, whatever your tool's defaults say.
- No em dashes (—). Use a comma, a colon or a new sentence.
- The commit-msg hook refuses messages that break these.

## Keep this file short

Add a rule only after a real mistake, and say what it prevents. Remove rules that no longer apply. Keep it under 150 lines.

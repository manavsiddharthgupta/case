# Case

A native Mac assistant that lives in the notch. It runs on your own Claude Code.

## Build

1. `brew install xcodegen`
2. `xcodegen` to create `Case.xcodeproj` from `project.yml`
3. Open `Case.xcodeproj` and press ⌘R

While it's being rebuilt, the bundle ID is `com.manav.case.next` and data lives in `Application Support/Case Next`,
so it never mixes with the old Case's permissions or data.

## Layout

- `App/` is the thin app shell: launch, wiring, Info.plist.
- `Packages/CaseKit/` holds everything else, one module per feature:

| Module | What it does |
|---|---|
| `CaseCore` | Shared models, protocols, paths, logging |
| `Safety` | Rules for searching, opening, reading and sending |
| `Brain` | Claude Code session, Haiku calls, tool server |
| `Notes` | Daily notes, SQLite records, keyword and meaning search |
| `Embeddings` | Qwen3-Embedding-0.6B on the Mac |
| `Capture` | Downloads watcher and text extraction |
| `Connections` | Gmail, Git, GitHub |
| `Meetings` | Recording, transcription, speakers, notes |
| `Hands` | Apps, files, browser, screen, iMessage |
| `Tools` | Turns features into tools Claude can call |
| `Input` | The ⌥⌘ hotkey and on-device speech |
| `NotchUI` | The notch bar and its views |

`cd Packages/CaseKit && swift test` runs the tests without launching the app.
`CASE_LIVE=1 swift test` also runs them against your real Claude Code (uses your plan) and this Mac's files.
`CASE_RENDER=<folder> swift test --filter RenderExport` draws the logo and notch views to PNGs.

The look follows the Case brand system (Darkroom): colours, buttons and the mark live in `NotchUI/Theme.swift`
and `NotchUI/CaseMark.swift`. Fonts stay the Mac's own. The app icon is `App/AppIcon.icon` (Icon Composer, vector);
its `mark.svg` outline comes from the brand grid.

## Files and safety

Claude finds files with `find_files` (Spotlight, names only, at most 10), then opens or reads one it found.
`Safety/FilePolicy.swift` decides what's reachable, using the lists in `Safety/FileRules.swift`:

- **Searched:** the home folder, iCloud Drive, cloud drives in `~/Library/CloudStorage`, external drives.
- **Never:** secrets (SSH and GPG keys, `.env`, certificates, password-manager exports, wallets, cloud credentials),
  hidden files, the rest of `~/Library`, and system folders. Judged after following symlinks, in any letter case.
- **Skipped as noise:** dependencies and build output (`node_modules`, `DerivedData`, lowercase `build`), logs, databases.
- **Opening** refuses anything that runs, installs or redirects (`OpenPolicy`); fresh downloads ask first.
- **Reading** refuses files containing private keys; identity, money and health documents ask first (`Sensitivity`).

Every question, tool call (with its input and the start of its reply) and answer is written to
`~/Library/Application Support/Case Next/activity.jsonl`, on this Mac only, so you can always see what Case did.

The secret lists come from [shhgit's signatures](https://github.com/eth0izzle/shhgit/blob/master/config.yaml),
what macOS stealers like [Atomic Stealer](https://www.trendmicro.com/en_us/research/25/i/an-mdr-analysis-of-the-amos-stealer-campaign.html)
go after, and password-manager export formats. Add a rule there, then a line in `FilePolicyTests`.

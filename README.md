# Case

A native Mac assistant that lives in the notch. It runs on your own Claude Code.

## Build

1. `brew install xcodegen`
2. `xcodegen` to create `Case.xcodeproj` from `project.yml`
3. Open `Case.xcodeproj` and press ⌘R

While it's being rebuilt, the app is called **Case Next** (`com.manav.case.next`) so it can run beside the old Case.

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
`CASE_LIVE=1 swift test` also runs them against your real Claude Code (uses your plan).
`CASE_RENDER=<folder> swift test --filter RenderExport` draws the logo, app icon and notch views to PNGs.

The look follows the Case brand system (Darkroom): colours, buttons and the mark live in `NotchUI/Theme.swift`
and `NotchUI/CaseMark.swift`. Fonts stay the Mac's own.

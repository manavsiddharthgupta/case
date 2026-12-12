# Contributing to Case

This is a guide for developers who want to understand Case and work on it. `docs/how-it-works.md` is the detailed
reference for every feature; this page is the map.

## What Case is

Case is a Mac assistant that lives in the notch. Tap or hold **⌥⌘** anywhere, type or say what you want, and the answer
appears in a small black card that drops out of the notch. It's made to be used in the middle of something else, at a
glance, without switching apps.

Under the hood it's Claude, through Claude Code, with hands on the Mac. It can read the screen, use apps, manage files,
send iMessage and WhatsApp, keep notes, set reminders, take meeting notes and research the web. It all runs on the
user's Mac, through their own Claude Code login.

## How it feels to use

- **Notch chat:** tap ⌥⌘ to type, or hold it to talk (speech is recognised on the Mac). The answer streams in, and
  each step shows as a quiet line, like "✓ Web · 2 searches ›". **Esc** stops or closes; **↑** hides the chat behind a
  dot, and another ⌥⌘ tap brings it back.
- **Approvals:** risky actions (pay, order, send, delete) stop and show a Cancel / Allow card inside the answer.
- **The window** (from the menu bar):
  - **Chat:** the same chat as the notch, with history in the sidebar.
  - **Notes:** daily notes with project chips.
  - **Reminders**
  - **Meetings:** transcripts and notes.
  - **Memory:** what Case knows about the user, people and apps.
  - **Connect apps:** linking WhatsApp.
- **Heads-up cards:** a WhatsApp message, a screenshot copied, a meeting starting.

## The big picture

```
 ⌥⌘ / voice ──► Input ──► Assistant (App/) ──► Claude Code CLI (Brain/ClaudeAgent)
                                │                    │  stream-json in and out
                                │                    ▼
                                │            Case's tool server (Brain/ToolServer, MCP)
                                │                    │
                                │                    ▼
                                │            Tools/ (notes_add, whatsapp_send, screen_click…)
                                │                    │ use
                                │                    ▼
                                │            Hands / Notes / Connections / Meetings / Knowledge
                                ▼
                         NotchModel ──► NotchUI (notch views and the window)
                                │
                                ▼
                         ChatStore (one JSON file per chat)
```

- **Claude Code is the brain.** Case runs the `claude` CLI as a long-lived process in
  `--input-format stream-json --output-format stream-json` mode, with Case's own instructions (`App/Instructions.swift`).
- **Case's tools are served over MCP** from inside the app (`Brain/ToolServer`, `MCPHandler`). Claude sees them as
  `mcp__case__notes_add` and so on.
- **The stream is read** by `Brain/ClaudeOutput` into `AgentEvent`s: text, a tool starting, a tool finishing. The
  `Assistant` turns those into the live chat.
- **Two helpers** (Claude Code subagents, given with `--agents`):
  - **Research:** WebSearch and WebFetch, at most about 3 searches and 3 pages.
  - **Computer:** clicking, typing, menus and scrolling in apps.

  A helper's steps arrive tagged with `parent_tool_use_id` and nest inside its own step.

## One request, end to end

"Tell mom I'm running late", said while a WhatsApp card is showing:

1. **Input:** `Input` catches ⌥⌘, and speech is turned into text on the Mac.
2. **Question:** `Assistant.answer` makes an `Exchange` (the question and its answer's parts). Because a WhatsApp card
   was on screen, its message goes with the question as reply context (`WhatsAppTools.replyContext`). It shows as a
   quote above the question.
3. **Lookup:** before Claude is asked, `Lookup` adds the notes and people that matter to the message.
4. **Claude decides** to call `whatsapp_send`. The stream says `.tool(id, name, input)`, and the notch shows a running
   step line.
5. **The tool runs:** Claude Code calls Case's tool server, with `_meta.claudecode/toolUseId` on the call. Case puts
   that id in a `@TaskLocal` (`ToolCallContext.stepID`), so whatever happens inside the tool lands on that exact step:
   an approval, or an outcome like "sent to Mom".
6. **It finishes:** `.toolFinished(id, failed, sites)` marks the step ✓ or ×, and Claude writes its short answer.
7. **Saved:** the chat is saved to `chats/<id>.json` as ordered parts: text, step, text.

## Modules

The code is a Swift package in `Packages/CaseKit`, plus the app target in `App/`.

| Module | What lives there |
|---|---|
| `CaseCore` | Shared models (`AnswerPart`, `Step`, `ChatLog`, `ChatStore`, `Confirmation`, `JSON`), app paths, the activity log |
| `Safety` | Redaction (passwords, codes, ID numbers) and rules for what's safe to read and open |
| `Brain` | `ClaudeAgent` (the CLI process), `ClaudeOutput` (reading the stream), `ToolServer` and `MCPHandler`, quick Haiku calls |
| `Hands` | Doing things on the Mac: apps, files, Chrome, reading and using the screen (Accessibility), iMessage, permissions |
| `Connections` | WhatsApp (a Go helper process, messages kept in memory) and the built-in apps Case uses |
| `Tools` | Features as Claude tools: names, descriptions, schemas, how steps read (`StepWords`), the helpers (`Helpers.swift`), the memory `Learner` |
| `Notes` | Daily Markdown notes, the SQLite index (GRDB), keyword and meaning search |
| `Embeddings` | An embedding model on the Mac (Qwen3, through MLX), for meaning search |
| `Knowledge` | Memory: About you, People, and Apps notes |
| `Meetings` | Recording, transcription, speakers, meeting notes |
| `Input` | The ⌥⌘ hotkey and speech (Apple's recogniser, or Parakeet through `TranscribeCpp`) |
| `Cleanup` | Tidies dictated text |
| `Capture` | Watches for screenshots and copies them to the clipboard |
| `NotchUI` | The notch views (`ChatCard`, `AnswerView`, step lines, cards) and the window (`NotchUI/Window/`) |
| `Setup` | The permissions checklist and the onboarding chat |

The **app target (`App/`)** wires everything together:

- `Assistant.swift` runs the show.
- `Instructions.swift` holds Case's instructions.
- The keepers (`NotesKeeper`, `MemoryKeeper`, `ConnectKeeper`, `MeetingTaker`) each look after one area.

`Helpers/WhatsApp` is a small Go program (whatsmeow) that Case runs and talks to in JSON lines.

## Ideas to understand before changing code

- **An answer is a list of parts in order**, like messages in the AI SDK: `[.text, .step, .text…]`.
  - A `Step` holds its state (running, done or failed), an approval, an outcome, sites, a card, and a helper's own
    steps.
  - The notch, the window and saved history all draw the same parts with the same views.
- **Every step line has one shape:** a mark (● running, ✓ done, × failed), then the app, then what it did.
  - Steps that sit together in one app share a line.
  - Several are counted ("2 searches ›") and open on a click.
  - Only one thing pulses at a time, and nothing that's working ends in "…".
- **Tool names start with their area** (`notes_`, `screen_`, `whatsapp_`…).
  - Each description says what the tool does and returns, when to use it, when to use another instead, and gives an
    example.
  - Tests check that every name has its area and that no description points at a tool that doesn't exist.
- **Quick facts and helpers:** one quick search Case does itself, because Claude reads the results directly, which is
  fast and exact. Research or work in apps goes to a helper.
- **Approvals** go through `Confirmations.ask` and show on their own step, in the notch or the window.

## Where data lives

Everything is in `~/Library/Application Support/Case Next/`:

| Path | What's kept there |
|---|---|
| `chats/` | One JSON file per chat: the chat history |
| `notes/` | One Markdown file a day, with `notes.sqlite` as the index |
| `knows/` | Memory: `you.md`, `people.json`, and app notes |
| `meetings/` | Recordings, transcripts and notes |
| `activity/` | A monthly JSONL diary of what happened, for working out what went wrong, with secrets hidden |
| `whatsapp/` | The linked-device session, only while WhatsApp is linked |

**Privacy rules that never bend:**

- WhatsApp text never goes into the activity log.
- The memory learner never reads WhatsApp steps or quotes.
- Secrets are hidden before anything is saved.
- Nothing of the user's goes anywhere except to Claude.

## Building, running and testing

You need macOS on Apple silicon, Xcode, and Claude Code installed and signed in.

| Task | Command |
|---|---|
| Build the app | `xcodebuild -project Case.xcodeproj -scheme Case -configuration Debug -derivedDataPath build build` |
| Run it | `open build/Build/Products/Debug/Case.app` |
| After adding files under `App/` | `xcodegen` |
| Package tests (about 1,000) | `cd Packages/CaseKit && swift test` |
| The Go helper's tests | `cd Helpers/WhatsApp && go test -race ./...` |
| Draw views to PNGs | `CASE_RENDER=<folder> swift test --filter RenderExport` |

- **Pictures:** `RenderExport` draws the real views, and that's how UI changes are reviewed.
- **Live tests** are off unless asked for, because they use your Claude plan: `CASE_LIVE=1` for the general ones,
  `CASE_LIVE_HELPERS=1` for the Research helper.

## House rules

1. **Design first.** A UI change starts as rendered pictures, approved before it's built. Colours are black, amber and
   white; red only for real errors.
2. **Tests never touch real apps.** Use fakes for Reminders, WhatsApp, Messages and the rest. An early live test once
   made four real reminders, which is why this rule exists.
3. **No real names or numbers** in code or tests.
4. **Plain names, few comments.** A comment says why, in plain words.
5. **The same patterns everywhere.**
   - Shared views: `StepLine`, `ChatBox`.
   - Delete with Undo rather than a confirm dialog.
   - Esc and ↑ behave the same everywhere.
6. **Keep `docs/how-it-works.md` up to date** in the same change as the code.
7. **Small commits** with a one-line message, straight to `main`.

## Good first changes

- **A new tool:**
  1. Add it in `Tools/` with an area-first name and a description in the shape above.
  2. Add how its steps read in `StepWords.swift`.
  3. Add a test with a fake.
- **A step with a look of its own,** like the reminder card, in `NotchUI/States/AnswerSteps.swift`.
- **Research speed:** in `Tools/Helpers.swift`, for example trying a faster model.
- **Polish:** read `docs/how-it-works.md`, pick a page in `NotchUI/Window/`, and draw it with `RenderExport`.

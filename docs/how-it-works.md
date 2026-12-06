# How Case works

The engineering notes behind Case: how it is built, tested, and kept safe.

## Build

1. `brew install xcodegen`
2. `xcodebuild -downloadComponent MetalToolchain`, once, for MLX's GPU code
3. `xcodegen` to create `Case.xcodeproj` from `project.yml`
4. Open `Case.xcodeproj` and press ⌘R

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
| `Reminders` | Smart reminders and the rules for when they go off |
| `Embeddings` | Qwen3-Embedding-0.6B on the Mac, through MLX |
| `Capture` | Reads new files in Downloads and saves what matters |
| `Connections` | Gmail, Git, GitHub |
| `Meetings` | Recording, transcription, speakers, notes |
| `Hands` | Apps, files, browser, screen, iMessage, and checking and asking for permissions |
| `Tools` | Turns features into tools Claude can call |
| `Input` | The ⌥⌘ hotkey and on-device speech |
| `NotchUI` | The notch bar and its views, and Case's window (`NotchUI/Window/`) |
| `Setup` | Permission setup: the checklist in the notch, and holding questions until it's done; then onboarding |

`cd Packages/CaseKit && swift test` runs the tests without launching the app.
`CASE_LIVE=1 swift test` also runs them against your real Claude Code (uses your plan) and this Mac's files.
`CASE_CAPTURE=1 swift test --filter LiveCaptureTests` takes real screenshots and recordings in a temporary folder.
`CASE_RENDER=<folder> swift test --filter RenderExport` draws the logo and notch views to PNGs, and
`--filter SetupPictures` every screen of permission setup and onboarding.
`TEST_RUNNER_CASE_LIVE=1 xcodebuild test -scheme CaseKit -destination platform=macOS -only-testing:EmbeddingsTests`
runs the real embedding model, its download, and the search scores. `swift test` skips those: only Xcode builds
MLX's Metal shaders into something that runs.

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
- **Reading** refuses files containing private keys and hides bank account, card and social security numbers (`IDNumbers`).
- **Passwords written out** in a file or on screen ("Password - …", PINs, seed phrases, private keys) are replaced
  with `[hidden by Case]` before Claude sees the text (`Redaction`).

## Screen, Chrome and Messages

- **`read_page`** reads a window's text through Accessibility (`Hands/Accessibility.swift`). Chrome and Electron
  apps are asked to build their page tree (`AXEnhancedUserInterface`, which stays on until they quit).
- **Control** (`Hands/Control/`) uses an app's window like a person would, without moving the user's pointer:
  - `list_controls` numbers the window's buttons, links, fields, dropdowns, dates, checkboxes and tabs, with what
    each shows; controls further down a page are listed as out of view and scrolled to when used.
  - `look` shows Claude a picture of the app's front window, for images, charts and layout, or when the text isn't
    enough (`Look.swift`). Only that window is captured, never the rest of the screen, and the picture is never saved
    or logged. It stays within 1568 px and about 1.15 megapixels, so no Claude model shrinks it again. A Mac app's
    window is drawn even when covered; Chrome stops drawing a covered window and nothing on another Space is drawn,
    so those are brought forward first. Needs Screen Recording; without it, Case says how to turn it on.
    The window's own parts come with it, like a full-screen app's toolbar or an open dropdown's list, so a spot in
    the picture is a spot on the screen. The last list's numbers are drawn on their controls in small amber labels,
    so Claude can act on what it sees by number.
  - **A picture after every step**: click, fill, press_keys, menu and scroll each reply with a picture of the window
    as it is afterwards (`afterAction` in `Tools/ControlTools.swift`), so Claude sees what happened: a new page, an
    error, or nothing at all. A window that lists fewer than 12 controls, like a terminal or an app that keeps its
    content to itself, gets a picture with its list too. Without Screen Recording, replies are text only.
  - `click` presses one. For something with no number, like a chat in WhatsApp or a spot in a canvas, Claude gives
    x and y in the latest picture and names what's there (`Spot.swift`). Accessibility is asked what's at that spot
    first: a small control there is pressed without touching the pointer. Otherwise the user's real pointer clicks it
    (`Pointer.swift`): after they pause, with the app in front, only if the click would reach that app (not Case's
    bar or another window), and the pointer goes straight back. The safety check uses both Claude's name and what
    Accessibility calls the spot, so a misnamed Send button still asks. A spot only counts in the latest picture
    of a window that hasn't moved since.
  - `scroll` at a spot scrolls the part of the window under it, like a chat beside a list of chats. A Mac app's part
    with a scroll bar has it moved, without the pointer; anything else, like a web page or WhatsApp, gets the real
    scroll wheel turned there in ten small steps, with the pointer put straight back. The wheel can't tell whether
    anything moved, so Claude is told to check the picture after. `fill` puts a value in a text field, a dropdown or a date, and checks the field shows it:
    a Mac app's dropdown has its option pressed in its menu, a web page's has the option typed by name; a Mac date
    picker is set whole, a web page's date is typed box by box in its day/month/year order. Dates always read
    `1995-04-12`. Before typing, fill makes sure the cursor is in that field, so no key lands on the page.
  - `press_keys` sends keys like `tab`, `return` or `cmd+s` to that app only, with exactly the modifiers asked
    for, using the user's keyboard layout for letters.
  - `menu` lists an app's menus and chooses items (`File > Export`), even while the app is behind others; the
    Apple menu is never reached. Apps like Chrome show their items dimmed until they're in front, so Case brings
    them forward and reads the menus again once they've updated (about a second).
  - `scroll` moves a window's main part, or the part holding a given control, up or down a screenful or to the top
    or bottom, without the user's mouse: a Mac app's scroll bar is moved (and Case reports how far down it is); a web
    page gets Page Down, Page Up, Home or End, never in a field, and Case waits for the smooth scroll to finish. Web apps like Gmail scroll a part of the page, so
    when the page doesn't move, the part holding the control nearest the middle is scrolled. Movement is judged by
    whether the page's controls moved; when nothing did, Case says so.
  - **In front only when needed** (`Front.swift`): clicks, Mac apps' fields, scroll bars and menus work behind other
    apps. Web pages don't take keys behind, Chrome dims its menus, and an app on another Space (like a full-screen
    one) isn't drawn, so for those Case brings the app forward first: after the user pauses typing (up to 3 s), with a
    minimized window brought back. When the answer ends, Case switches the user back to the app they were in, unless
    they've since gone to another app or clicked in the one Case brought forward. Since every step now ends with a
    picture, Chrome-like apps (which only draw a window in front) come forward at the first step of a task, clicks
    included, and macOS asks for Screen Recording at the first step too. Case has to be reopened once it's turned on,
    and macOS's own Quit & Reopen may only quit it.
  - **Case's cursor** (`Control/Cursor.swift`, drawn by `NotchUI/CaseCursor.swift`): an amber arrow with a "Case" tag
    glides to each control Case clicks, fills, types into or scrolls, a moment before it acts. Esc while it glides
    stops that action. It fades when the answer ends, when the user goes to another app, or after 3 seconds with no
    new step. Keys point it at the field with focus, never at a whole page. It never takes clicks, shows on every
    Space, and only appears where the app Case is using is the one showing; the user's own pointer stays theirs.
  - When a window has more than 150 controls, the ones showing are listed first, so a long page's header and
    sidebar don't crowd out the rows the user scrolled to.
  - Safety (`ControlPolicy`): buttons and menu items that send, pay, buy, delete, submit or sign out ask first, and
    so do menu items that quit, close, revert or clear; Services and password menu items are never chosen;
    Return asks unless it's in a search field (and Space unless it's in a text field) before any key that moves
    focus; Return with a modifier, ⌘Q, ⌘W and ⌘⌫ ask; Shut Down, Restart, Sleep, Lock Screen, Force
    Quit and logging out of the Mac are never pressed; Passwords, Keychain Access and the Settings panes that hand
    out permissions are off limits. Password fields are never read or typed into. Esc stops Case between steps.
- **`screenshot`** and **`record_screen`** (`ScreenCapture.swift`) save a file when the user asks for one, named like
  macOS's own and in the same folder. They take the whole screen the pointer is on, without Case in it, or one app's
  front window. A hidden or minimized window, one on another Space, and a covered Chrome window are brought forward
  first. Claude gets the file's path, never the picture. A screenshot carries macOS's screenshot mark, so it's copied
  to the clipboard with the usual notice and never noted from Downloads. A recording has no sound and lasts up to two
  minutes; Esc or a new question ends it and keeps what was recorded. Any new recording, ⌘⇧5 ones included, gets a
  "Recording saved" notice with its length and folder. It's never copied, sent to Claude or noted.
- **`browser_tabs`** uses Chrome's own scripting through `osascript`; incognito windows are left out.
- **`read_messages`** reads `~/Library/Messages/chat.db` read-only, which needs Full Disk Access. **`send_message`**
  goes through the Messages app and always shows the message to approve first. Names come from Contacts.
- Screen text, controls and message text never go into the activity log; only their length does.

## Menu and window

- The menu bar menu shows what Case is doing, then Ask Case, Open Case (⌘O), Today's Notes, Pause or Resume
  Watching Downloads (files that land while paused are never read), and Quit.
- The window (`CaseWindowView`) opens only from the menu, never at launch. Its sidebar has Chat, Notes, Reminders,
  Meetings (not built yet), About you, the recent chats (right-click to delete one), and at the bottom Claude
  Code's state (ready, answering, signed out) and version.
- **Chat** is the same conversation as the notch: what's asked in either shows in both. A question asked in the
  window leaves the notch closed. Esc and Return typed in the window are the window's: Esc doesn't end the chat,
  and Return never says yes to a confirmation in the notch (click it instead). A new chat starts with a greeting
  and the box in the middle, and three questions under it from the user's notes (`NoteQuestions`): Claude (haiku,
  no tools) reads the last 30 days of notes and anything coming up, with secrets hidden, and suggests five, best
  first, like "Is the CartRoute migration due?". The first three that are short enough for the row and name only
  things in the notes are kept (a question naming something the notes don't is dropped), and any missing are filled
  with ones built from the records. They're kept in `note-questions.json` with a fingerprint of the notes and the
  instructions, so Claude is asked again only when either changes or a day passes. Until then, or when Claude can't
  be reached, they're built from the records: the next thing due, the shop spent at most, the newest file. With no
  notes yet, they show what Case can do.
- **Opening a past chat** shows it as it was. Claude doesn't remember it, so the next question carries the chat
  so far (`ChatLog.context`, newest 16,000 characters).
- **Notes** shows the last 90 days of notes, newest first, with each day's summary, and can be searched.
- **Reminders** shows the smart reminders (an app opening, a file in Downloads, no reply) and the Reminders
  app's not done yet. A smart one can be deleted, and a timed one ticked off.
- **About you** shows `about-you.md` a line each. It isn't edited by hand: the user tells Case what to change
  ("Saurabh is a colleague, not a friend"), Haiku rewrites the list with that change only (`AboutYouChange`, no
  tools), and the changed lines light up. A reply that would drop most of the list is refused unless the user asked
  to remove things. Each change is logged with the request and the list before and after. Claude gets it with the
  next chat.

## Activity log and chat history

- Everything Case does is kept on this Mac in `activity/YYYY-MM.jsonl`, one file a month, and never thrown away:
  each question and where it came from (notch or window, typed or spoken), every tool call with all it sent and
  got back, each answer with its steps, and why each chat ended (Esc, ✕, 20 quiet minutes, a new chat). Secrets
  are hidden first (`Redaction`). Pictures are noted by type and size, never kept.
- What's part of a chat carries the chat's id and its question's id, so the log is also the chat history
  (`ChatLog`). An answer cut short by a new chat is still saved, as stopped. The single `activity.jsonl` from
  before is still read; its chats are grouped by 20-minute gaps.
- Deleting a chat rewrites the month's file without that chat's lines.

## Onboarding

- Right after setup, once, Case gets to know the user in a short chat in the notch: their name and what to call
  them, their work and projects, the people they deal with most, and their apps and languages. It can't be
  skipped or closed; a single question can ("skip that").
- It has its own Claude (`Onboarding.instructions`, no built-in tools) whose only tools are `save_about_you`,
  `keep_for_later` and `finish_onboarding`, so nothing said in it reaches the user's apps or files. It checks the
  Mac's account name and installed apps with the user instead of asking.
- What it learns is kept in `about-you.md` (passwords hidden, at most 2,000 characters) and added to Case's
  instructions at every launch, so Claude always knows it; a misheard name is matched against it.
- Saved after every answer, so a Case quit halfway carries on from there. It ends when Claude calls
  `finish_onboarding`, or after 8 answers. When Claude can't be reached, the card says why with Try again.
- A question asked during it is kept and answered once it's over; "Case is ready" shows after it.
- To run it again from the start: `defaults delete com.manav.case.next onboarding.done`, and delete `about-you.md`
  (with it left, onboarding carries on from what it saved).

## Notes

- One Markdown file a day in `~/Library/Application Support/Case Next/notes/` (`2026-11-27.md`), written by Case
  and never deleted automatically. Each line keeps its details (id, record, source, file, link) in a hidden `<!-- case … -->`
  comment, so `notes.sqlite` (entries, records, FTS5 keyword search) can always be rebuilt from the files.
  Edits made by hand are picked up on the next read.
- Claude saves what seems worth keeping (`add_note`), finds it by words, day or numbers (`search_notes`, `day`,
  `records`), and takes it out on request (`remove_note`). Totals are added up in Swift, per currency (`records`,
  `add_up`).
- **"Remember this" on a web page:** Claude reads the page, then saves the note with `from_page`. Case then asks
  Chrome for the tab in its front window and keeps that link with the note, so `open_url` can open the page again.
  Only http and https links are kept, never from incognito windows, and with sign-in details, tokens, one-time
  codes and tracking tags taken out (`LinkPolicy.forNotes`). A note that isn't about the page never asks for it.
- At 11 pm (or on the next launch or wake) Haiku writes `2026-11-27.summary.md` for each finished day that needs one.
- **Search by meaning:** each note and each day summary gets a fingerprint from Qwen3-Embedding-0.6B (4-bit, 335 MB),
  run on the Mac with MLX. It downloads from Hugging Face on first launch, pinned to one build, into
  `Case Next/models/`; until it's there, search goes by words. `search_notes` merges notes with all the question's
  words (or all its numbers) and notes closest in meaning (reciprocal rank fusion), so "when does Priya arrive"
  finds "Priya's flight lands at 6:30" and Hinglish works both ways. Meaning is ranked after taking out what all
  fingerprints have in common, so ordinary notes close to everything don't crowd out the answer. Fingerprints live in `notes.sqlite`, keyed by the text, so they
  survive reindexing and are rebuilt if the model changes. The model leaves memory after 5 quiet minutes.
- Passwords and keys are hidden before a note is saved, and in the questions and answers kept in the activity log.
- Each question goes to Claude with the date and time it was asked.

## Reminders

- **At a time** (`add_reminder`): saved in Apple's Reminders, in your default list, with an alarm, so it goes off
  with the Mac asleep and shows on the iPhone and Watch. A day with no time means 9:00. It can repeat.
- **Smart** (`add_smart_reminder`): kept in `reminders.json` and shown in the notch. It goes off when an app opens,
  when a file whose name has the given words lands in Downloads (unfinished downloads don't count), or at a time
  if someone hasn't replied in a one-to-one Messages chat. Case only reads Messages for this and never sends.
- Case checks every 15 seconds, on wake and on every app switch. Anything missed while the Mac slept shows as
  "Missed at 9:00 PM". Each fires once and is dropped after 30 days if it never does.
- The card shows above whatever is in the notch and stays until **Done** or **Snooze 10 min**, even after a restart.
  Esc doesn't close it.
- `list_reminders` shows both kinds; `finish_reminder` marks one done or deletes it. Deleting from Reminders asks first.
- The activity log keeps only a reminder's id when it goes off, never its text.

## Files from Downloads

- Each new file in Downloads (PDF, picture, text, email, Word, web page; up to 20 MB, not in subfolders) is read
  on the Mac: its first 5 pages, enough to say what it is. Scans and pictures go through Vision's text recognition.
  Files already there when Capture first ran are left alone.
- Haiku writes one line for the daily note: a **record** for a single amount or date (purchase, payment, bill, task,
  booking, event or income), a **note** for statements, papers, manuals and reports, or **nothing** (forms, ads).
  A statement's line also carries the days it covers. The file's text is marked as data, never instructions.
- **No copy of the file is kept.** The line's hidden details hold where the file is (`path`) and, for a statement,
  `from` and `to`. When a question needs more than the line says, `read_noted_file` opens the real file again, up to
  20 pages, in parts of about 30,000 characters. A file that was moved is looked for by name with Spotlight; one
  that's gone is answered from its line.
- Money over time ("spent in October") is worked out when asked: `noted_files` finds the statements covering those
  days, Claude reads them and picks the payments, and `add_up` totals them exactly, paid and received apart. A bill
  or receipt the statement already lists isn't counted again.
- The notch says "From Downloads: Airtel bill, due 3 Dec" / "Bill · ₹649 · noted", with **Undo**. Files that come
  together, or while the notch is busy, become one notice. A locked PDF is mentioned once; files Case can't read
  are skipped quietly. Private papers (pay, IDs, bank, health) are saved like any other file, with no question.
- Before Haiku or the index sees any text, passwords are hidden, and so are bank account, card and US social
  security numbers. Cards keep their last four digits.
- Undo takes out the note, and the file is never read again. The notice stays 10 seconds, longer while pointed at,
  and a long title wraps onto a second line.
- `capture.json` remembers each file by a fingerprint of its contents, so a copy under another name isn't read
  twice and a restart carries on where it stopped. If Claude can't be reached, a file is tried again later, up to
  5 times. At most 2 files go to Haiku at once.
- A noted file is followed when it's moved or renamed. `noted-files.json` keeps a bookmark and the fingerprint for
  each note's file; when the file isn't at the noted path, Case follows the bookmark, then looks by name with
  Spotlight and takes only a file with the same fingerprint, and updates the note to where it is now. A file that's
  deleted, in the Trash, or nowhere to be found is shown by its name only, and Claude says it's gone.

Every question, tool call (with its input and the start of its reply, except screen, message, note and reminder text) and answer is written to
`~/Library/Application Support/Case Next/activity.jsonl`, on this Mac only, so you can always see what Case did.

The secret lists come from [shhgit's signatures](https://github.com/eth0izzle/shhgit/blob/master/config.yaml),
what macOS stealers like [Atomic Stealer](https://www.trendmicro.com/en_us/research/25/i/an-mdr-analysis-of-the-amos-stealer-campaign.html)
go after, and password-manager export formats. Add a rule there, then a line in `FilePolicyTests`.

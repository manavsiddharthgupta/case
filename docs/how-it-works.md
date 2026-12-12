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
| `Notes` | Daily notes, the SQLite index, keyword and meaning search |
| `Embeddings` | Qwen3-Embedding-0.6B on the Mac, through MLX |
| `Capture` | Watches for new screenshots so they can be copied to the clipboard |
| `Knowledge` | Memory: what Case knows about you, the people in your life and how you use your apps |
| `Connections` | Apps Case connects to: the built-in ones it uses (Messages, Contacts, Reminders, Chrome) and linking WhatsApp, with its helper, its messages in memory and sending |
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

Claude finds files with `files_find` (Spotlight, names only, at most 10), then opens or reads one it found.
`Safety/FilePolicy.swift` decides what's reachable, using the lists in `Safety/FileRules.swift`:

- **Searched:** the home folder, iCloud Drive, cloud drives in `~/Library/CloudStorage`, external drives.
- **Never:** secrets (SSH and GPG keys, `.env`, certificates, password-manager exports, wallets, cloud credentials),
  hidden files, the rest of `~/Library`, and system folders. Judged after following symlinks, in any letter case.
- **Skipped as noise:** dependencies and build output (`node_modules`, `DerivedData`, lowercase `build`), logs, databases.
- **Opening** refuses anything that runs, installs or redirects (`OpenPolicy`).
- **Reading** refuses files containing private keys and hides bank account, card and social security numbers (`IDNumbers`).
- **Passwords written out** in a file or on screen ("Password - …", PINs, seed phrases, private keys) are replaced
  with `[hidden by Case]` before Claude sees the text (`Redaction`).

## Screen, Chrome and Messages

- **`screen_read`** reads a window's text through Accessibility (`Hands/Accessibility.swift`). Chrome and Electron
  apps are asked to build their page tree (`AXEnhancedUserInterface`, which stays on until they quit).
- **Control** (`Hands/Control/`) uses an app's window like a person would, without moving the user's pointer:
  - `screen_controls` numbers the window's buttons, links, fields, dropdowns, dates, checkboxes and tabs, with what
    each shows; controls further down a page are listed as out of view and scrolled to when used.
  - `screen_look` shows Claude a picture of the app's front window, for images, charts and layout, or when the text isn't
    enough (`Look.swift`). Only that window is captured, never the rest of the screen, and the picture is never saved
    or logged. It stays within 1568 px and about 1.15 megapixels, so no Claude model shrinks it again. A Mac app's
    window is drawn even when covered; Chrome stops drawing a covered window and nothing on another Space is drawn,
    so those are brought forward first. Needs Screen Recording; without it, Case says how to turn it on.
    The window's own parts come with it, like a full-screen app's toolbar or an open dropdown's list, so a spot in
    the picture is a spot on the screen. The last list's numbers are drawn on their controls in small amber labels,
    so Claude can act on what it sees by number.
  - **A picture after every step**: click, fill, screen_keys, menu and scroll each reply with a picture of the window
    as it is afterwards (`afterAction` in `Tools/ControlTools.swift`), so Claude sees what happened: a new page, an
    error, or nothing at all. A window that lists fewer than 12 controls, like a terminal or an app that keeps its
    content to itself, gets a picture with its list too. Without Screen Recording, replies are text only.
  - `screen_click` presses one. For something with no number, like a chat in WhatsApp or a spot in a canvas, Claude gives
    x and y in the latest picture and names what's there (`Spot.swift`). Accessibility is asked what's at that spot
    first: a small control there is pressed without touching the pointer. Otherwise the user's real pointer clicks it
    (`Pointer.swift`): after they pause, with the app in front, only if the click would reach that app (not Case's
    bar or another window), and the pointer goes straight back. The safety check uses both Claude's name and what
    Accessibility calls the spot, so a misnamed Send button still asks. A spot only counts in the latest picture
    of a window that hasn't moved since.
  - `screen_scroll` at a spot scrolls the part of the window under it, like a chat beside a list of chats. A Mac app's part
    with a scroll bar has it moved, without the pointer; anything else, like a web page or WhatsApp, gets the real
    scroll wheel turned there in ten small steps, with the pointer put straight back. The wheel can't tell whether
    anything moved, so Claude is told to check the picture after. `screen_fill` puts a value in a text field, a dropdown or a date, and checks the field shows it:
    a Mac app's dropdown has its option pressed in its menu, a web page's has the option typed by name; a Mac date
    picker is set whole, a web page's date is typed box by box in its day/month/year order. Dates always read
    `1995-04-12`. Before typing, screen_fill makes sure the cursor is in that field, so no key lands on the page.
  - `screen_keys` sends keys like `tab`, `return` or `cmd+s` to that app only, with exactly the modifiers asked
    for, using the user's keyboard layout for letters.
  - `screen_menu` lists an app's menus and chooses items (`File > Export`), even while the app is behind others; the
    Apple menu is never reached. Apps like Chrome show their items dimmed until they're in front, so Case brings
    them forward and reads the menus again once they've updated (about a second).
  - `screen_scroll` moves a window's main part, or the part holding a given control, up or down a screenful or to the top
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
  - Safety (`ControlPolicy`, `ClickPolicy`): buttons and menu items with send, pay, buy, purchase, transfer,
    withdraw, order, checkout, book, subscribe, unsubscribe, delete, remove, trash, discard or don't save in their
    name ask first, and so do menu items that quit, close, revert, clear or replace; Services and password menu items are never chosen; of keys, only
    ⌘⌫, ⌥⌘⌫ and ⇧⌘⌫ ask (Return, Space, ⌘Q and ⌘W just go); Shut Down, Restart, Sleep, Lock Screen, Force
    Quit and logging out of the Mac are never pressed; Passwords, Keychain Access and the Settings panes that hand
    out permissions are off limits. Password fields are never read or typed into. Esc stops Case between steps.
- **`capture_screenshot`** and **`capture_recording`** (`ScreenCapture.swift`) save a file when the user asks for one, named like
  macOS's own and in the same folder. They take the whole screen the pointer is on, without Case in it, or one app's
  front window. A hidden or minimized window, one on another Space, and a covered Chrome window are brought forward
  first. Claude gets the file's path, never the picture. A screenshot carries macOS's screenshot mark, so it's copied
  to the clipboard with the usual notice and never noted. A recording has no sound and lasts up to two
  minutes; Esc or a new question ends it and keeps what was recorded. Any new recording, ⌘⇧5 ones included, gets a
  "Recording saved" notice with its length and folder. It's never copied, sent to Claude or noted.
- **`browser_tabs`** uses Chrome's own scripting through `osascript`; incognito windows are left out.
- **`messages_read`** reads `~/Library/Messages/chat.db` read-only, which needs Full Disk Access. **`messages_send`**
  goes through the Messages app and sends right away. Names come from Contacts.
- Screen text, controls and message text never go into the activity log; only their length does.

## The approval card

- Before a careful step, Case stops and shows a card inside the answer, right where it had got to (`Confirmation`,
  `ApprovalCard` in `AnswerMoments.swift`): a title saying what will happen in the app's own words ("Pay ₹1,499",
  "Close Window", "Delete"), one grey line saying where (the app and window, the menu path, or the shortcut), and
  always the same two buttons, **Cancel** and **Allow**. The chat's key line says "↩ to allow · esc to cancel".
  Return (after half a second) or saying "allow" or "yes" allows; Esc or saying "cancel" or "no" cancels; no answer
  in 2 minutes, a new question, or stopping the answer cancels. ↑ doesn't hide the chat while it waits, and a chat
  hidden before comes back to show it.
- Once answered, the card becomes one line in the answer ("✓ Allowed · Pay ₹1,499 · Chrome · Amazon checkout", or
  "Cancelled"), and the answer carries on under it. The approval is kept on its step in the chat's file, so a chat
  opened again shows it too.
- A question asked in the Case window shows its approval in the window's chat (click to answer; Return and Esc typed
  there stay the window's), and the notch stays shut. With no chat on screen to show it in (the window behind other
  windows, or nothing being answered), the card shows on its own in the notch (`ConfirmView`), with the keys on it.
- It shows only for the careful buttons, menu items and shortcuts above, and for opening Full Disk Access
  settings. Sending an iMessage, quitting an app (its own "Save changes?" still shows), opening a file, closing
  Chrome tabs and deleting a reminder don't ask.

## Keys in the notch

- The rules live in `NotchUI/EscapeKey.swift` (`EscapeKey`, `UpArrowKey`), so each state is tested.
- **Esc** stops an answer that's running; otherwise it ends the chat, closes the typing box or a notice, cancels
  listening, and answers no to a question. While the notch shows something, Case takes Esc from other apps.
- **↑** hides an open chat (an answer, a hint, or the typing box when nothing is typed) without ending it. While the
  notch is open, Case takes ↑ from other apps the same way; once hidden, ↑ works normally again. A small dot beside
  the notch shows a hidden chat: grey while Case is still answering, amber when the answer is ready. A quick tap of
  ⌥⌘ brings it back exactly as it was. During a meeting the dot sits beside the meeting's timer; while Case offers
  to take meeting notes, the offer shows instead and the dot comes back after. Holding ⌥⌘ to talk, a new chat, or
  20 quiet minutes ends it and the dot goes away. ↑ does nothing during a question, a notice, setup, onboarding or
  listening, or when the Case window is in front.

## Menu and window

- The menu bar menu shows what Case is doing, then Ask Case, Open Case (⌘O), Today's Notes, and Quit.
- The window (`CaseWindowView`) opens only from the menu, never at launch. Its sidebar has Chat, Notes, Reminders,
  Meetings, Memory, the recent chats grouped by day (Today, Yesterday, Previous 7 days, Previous 30 days, then by
  month; right-click to delete one), and at the bottom Claude Code's state (ready, answering, signed out) and version.
  Each page has its own file in `NotchUI/Window/`, and they share the search field, tabs and section titles in
  `WindowPieces.swift`. Esc in a search field clears it; Esc on Memory closes the open person or app.
- **Chat** is the same conversation as the notch: what's asked in either shows in both. A question asked in the
  window leaves the notch closed. Esc and Return typed in the window are the window's: Esc doesn't end the chat,
  and Return never says yes to an approval in the notch (click it instead). A new chat starts with a greeting
  and the box in the middle, and three questions under it from the user's notes (`NoteQuestions`): Claude (haiku,
  no tools) reads the last 30 days of notes and anything coming up, with secrets hidden, and suggests five, best
  first, like "Is the CartRoute migration due?". The first three that are short enough for the row and name only
  things in the notes are kept (a question naming something the notes don't is dropped), and any missing are filled
  with ones built from the notes. They're kept in `note-questions.json` with a fingerprint of the notes and the
  instructions, so Claude is asked again only when either changes or a day passes. Until then, or when Claude can't
  be reached, they're built from the notes themselves. With no
  notes yet, they show what Case can do.
- **Opening a past chat** shows it as it was, from its file. Claude doesn't remember it, so the next question carries the chat
  so far (`ChatLog.context`, newest 16,000 characters).
- **Notes** shows the last 90 days of notes by day (Today, Yesterday, then dates), with search and a chip per project
  to filter by ("All" first; the picked one is amber). Every project has a chip, even one with no notes yet.
  Double-click a chip to rename it in place: Return saves, Esc cancels, and a name that's already a project merges
  the two (clicking away saves a plain rename but never merges). Right-click a chip to rename or delete it; deleting
  keeps its notes and has Undo.
  Each note is its text and a grey line: time · project · site ↗ or file · Reminder ↗, which opens that reminder on
  the Reminders page. A note Case learned from a chat by itself, rather than one the user asked for, has a small
  sparkles mark.
- **Reminders** shows the Reminders app's not done yet and those done today, grouped by the day each was made
  (Today, Yesterday, then dates; ones with no made date under Earlier), with the due time on the right. In a day,
  open ones come first by due time, then done ones. Ticking one marks it done in Reminders and strikes it through.
- **Memory** has three tabs, each with one box at the bottom. **You**: lines about the user, read before every chat.
  **People**: one list; a person is a name and one short note (a few plain sentences, who they are first, at most
  400 characters), and comes into a chat when the user names them. One opens in place; its trash icon forgets them
  with Undo for 6 seconds, then for good: the learner won't add them back unless the user names them in the box.
  **Apps**: a short list; each app has one note on how the user uses it (at most 800 characters), and its trash icon
  clears it with Undo the same way. Nothing is edited by hand: the user tells Case what to change, and Claude
  (Sonnet, for care) makes only that change (`LinesChange` for You, `PeopleChange`, `AppsChange`). A misspelled or
  misheard name is matched to the person it means; when it could be more than one, Case asks ("Did you mean A or
  B?") and changes nothing. "A is B" merges two people. Claude gets it with the next chat.
- **Connect apps** lists the apps Case uses. Messages, Contacts, Reminders and Chrome are built in (`BuiltInApp`):
  each shows On, or Allow ↗ when a macOS permission it needs is off or refused; "can't tell", like Chrome being
  closed, counts as on, and Case asks when it needs it. WhatsApp shows Connect, which opens a QR code with the steps
  to link Case as a device, then Connected with the number and Disconnect. What Case knows about each app stays in
  Memory → Apps.
- **WhatsApp** links the way wacli does: `Helpers/WhatsApp` is a small Go program using whatsmeow, built and signed
  into `Case.app/Contents/Helpers/case-whatsapp` by the "Build the WhatsApp helper" phase (`build.sh`, needs Go).
  Case runs it only after Connect, or at launch when a session is saved in `Case Next/whatsapp/` (folder 0700, files
  0600, a lock so only one helper opens it). The session file exists only while WhatsApp is linked: a code that's
  cancelled, runs out or is left by leaving the page removes it, so Case never reconnects to nothing. They talk in JSON lines: commands `link`, `cancel`, `logout`, `send` on
  its input; events `notLinked`, `qr`, `connected`, `linkFailed`, `loggedOut`, `disconnected`, `message`, `sent`,
  `sendFailed`, `error` on its output (`WhatsAppEvent`, `WhatsAppCommand`). Each new code replaces the last on the
  page; a code that runs out shows Try again. It shows up on the phone as "Case". Disconnect unlinks it on the phone
  and deletes the session (Case deletes it itself if the helper can't start); removing it on the phone does the
  same. The helper quits when Case closes its input,
  logs only its own errors, and never writes a code or a message anywhere; Case logs only "connected", "unlinked"
  and "link failed". Run by hand with `--verbose`, it also prints whatsmeow's warnings and the kind of each event
  (never what a message says), for looking into a problem. If it quits while linked, Case starts it again, up to 3 times (the count starts over after
  10 minutes of running fine), run by `WhatsAppConnection`.
- **WhatsApp in a chat:** Claude has `whatsapp_read` (the latest chats; a person's or group's chat; or messages with
  some words) and `whatsapp_send` (to a name, group or number, sent right away), shaped like the iMessage tools, and
  is told to use them instead of opening the WhatsApp app. Messages are only the ones that arrived since Case
  connected, kept in memory (`WhatsAppInbox`: the newest 200 per chat, 10,000 in all) and gone when Case quits or
  WhatsApp is disconnected; nothing is saved on disk, and older messages aren't in Case. Names come from WhatsApp's
  own contact list (the phone's address book, synced) and group names; a name that fits several is listed back so
  Claude asks which. A number without a country code takes the user's own. The activity log keeps who a WhatsApp
  tool was used for, but never the messages it read or the text it sent.
- **WhatsApp cards in the notch:** a new message gets a heads-up card (`MessageCards`, the queue in `WhatsAppCards`)
  for any chat or group, like the phone shows; not from muted chats, the user's own messages, or anything older
  than 5 minutes (what WhatsApp hands over on reconnecting). One card per chat, so a busy group keeps one card with
  its newest line, the oldest chat first, with "N more" for the others. It waits while the notch is busy (a
  recording, an approval, meeting notes) and stays until Esc; ↑ tucks it behind an amber dot that ⌥⌘ brings back,
  before a hidden chat. While the notch is open on a finished answer, the message shows under it instead, in place of
  the chat's keys (`MessageInChat`, `NotchModel.messageInChat`): sender, "WhatsApp · now", up to two lines, and
  "Tap or hold ⌥⌘ to reply · ↑ to hide". So the user can reply, see the answer, and reply again without closing the
  chat. It waits while Case answers, the user types, or a hint or approval shows; closing the chat turns it into a
  card, and ↑ hides it behind the dot with the chat. The card has no box of its own: its line says "Tap or hold ⌥⌘ to reply · ↑ to hide" (no suggestion, so a
  message goes to Claude only when the user replies). Tapping or holding ⌥⌘ while it shows hands its message to the
  chat (`NotchModel.replyingTo`, then `WhatsAppTools.replyContext` with the chat's id), once, so Claude knows what
  "tell her I'm stuck in traffic" is a reply to and sends it with `whatsapp_send`, and only if what the user said is
  clearly a message for that person. A quote with an amber bar ("↩ Mom  Reached? When will you be home", one line)
  shows above what the user types or says, and stays above their question once asked (`ReplyQuote`, kept with the
  chat). A card hidden with ↑ or still waiting isn't handed over; Esc, saying nothing, or closing the chat drops it.
  What came of a send shows as a quiet step line, "✓ WhatsApp · sent to Mom", or a red "× WhatsApp · couldn't send
  to Priya" (`StepLine`), with Claude's own words under it. A reply sent from the chat, or from the phone, closes
  that chat's card, but not a message that came in after what the user was replying to (`WhatsAppCards.answered`:
  up to the quoted message, or up to when the question was asked); the card's "now" turns into minutes while it shows.
  Nothing on a card is logged or learned from, and unlinking clears them all. Memory → Apps has a WhatsApp note once
  it's connected.
- **Hints in the chat:** a short line like "Didn't catch that. Hold ⌥⌘ while you speak." shows in place of the chat's
  key line when a chat is on screen, so the chat stays in view, and goes after 4 seconds or at the next question.
  Only errors are red; "Case is still starting" is grey. With no chat open it shows on its own, as before.
- **Nothing learned meanwhile is lost.** Claude rewrites a person's or app's whole note, so before saving, Case
  checks that note hasn't changed since Claude read it (`KnowsStore.change`). If the learner changed it meanwhile,
  Case asks Claude again with the new note, up to three times, then says to try again. The learner does the same
  the other way: it leaves alone a note the user changed while it was thinking. A change that would make a note too
  long (a merge, say) is refused as "Memory is full" rather than cut; the learner just keeps the old note.
- **Phone numbers never go to the learner.** It sees "(number 1)", "(number 2)" in their place, and Case puts
  each number back where its placeholder is when it saves the note, adding any it dropped at the end. The user's own edits in the box do see numbers, so
  they can change them.

## Activity log and chat history

- Everything Case does is kept on this Mac in `activity/YYYY-MM.jsonl`, one file a month, and never thrown away:
  each question and where it came from (notch or window, typed or spoken), every tool call with all it sent and
  got back, each answer with its steps, and why each chat ended (Esc, ✕, 20 quiet minutes, a new chat). Secrets
  are hidden first (`Redaction`). Pictures are noted by type and size, never kept.
- **Chat history is its own files**, one per chat in `chats/<id>.json` (`ChatStore`), written as the answer goes:
  when the question is asked, at each step and approval, and when it ends. Each question keeps its answer as its
  parts in the order they happened (`AnswerPart`): Case's words, and the steps it took between them (`Step`: the
  tool, the app, what went in with secrets hidden, running/done/failed, the approval it waited on and what the user
  said, and a few words on what came of it, like "sent to Mom"). The question also keeps the message it replied to
  (`QuotedMessage`) and the notes and people Case used. The notch and the window draw these same parts, live or
  reopened, so they look alike. Approvals and outcomes find their step by the id Claude Code sends with each tool
  call (`ToolCallContext`), never by guessing. An answer cut short by a new chat is still saved, as stopped.
- **Steps read by app** (`AnswerItem`, `StepGroup`, `StepLine`): every step line has one shape, "✓ Web · searched
  “Mysuru train”", and only its mark changes: an amber pulse while it runs, ✓ once done, a red × when it didn't work.
  The words stay the same apart from the tense ("searching “Mysuru train”" while it runs, `Toolbox.label`; "searched"
  once done, `Toolbox.summary`), and long words wrap to two lines. Steps next to each other in the same app share a
  line: one step says what it did and has nothing to open; several are counted ("Web · 2 searches ›", "WhatsApp · sent
  1 message, 1 didn't send", from `Toolbox.count`) and open on a click to show each one in its own words. Steps
  counted with the same words are counted together ("2 steps"). Words between steps split them, and a step on the
  screen is in the app it acted in, or "Your Mac". Groups never open by themselves. Only one thing pulses at a time:
  the question's dot stays grey, and "● Thinking", or the step running now, carries the pulse.
- No "…" after anything that's working ("Thinking", "Listening", "Starting", "Writing notes"…); only text cut short
  to fit ends in one.
- **Tool names start with their area** (`mac_`, `apps_`, `browser_`, `screen_`, `capture_`, `files_`, `messages_`,
  `whatsapp_`, `notes_`, `projects_`, `reminders_`, `meetings_`, `onboarding_`), and each description says what the tool
  does and returns, when to use it, when to use another instead, and an example, as Anthropic's "Writing tools for
  agents" suggests. A test checks every name has its area and that no description points at a tool that doesn't
  exist. Chats saved before the renaming are read with the new names (`Step.renamedTools`). Case's instructions
  (`Instructions.main`) come in labelled sections (answering, looking things up, doing things, messages, notes, the
  past, reminders), each rule with its reason.
- **Helpers** (`Toolbox.research`, `Toolbox.computer`, given to Claude Code with `--agents`): heavy jobs go to a helper
  that works on its own with only its tools and reports back to Case. Research searches the web and reads pages
  (WebSearch, WebFetch), at most 3 searches and 3 pages, so a research question takes about a minute; one quick fact
  stays a single WebSearch Case does itself, which is faster and keeps the facts exact. Computer clicks, types,
  chooses menu items and scrolls in apps; Case no longer does that itself. A helper's tools must be allowed for Claude
  too (Claude Code checks one list), so Case keeps to its side by its instructions. A helper's steps arrive tagged with
  its step (`parent_tool_use_id`) and nest inside it (`Step.inner`); its own words never stream into the answer. On
  screen a helper is one line however much it does (`HelperLine`): "● Research · reading zomato.com" while it works,
  then "✓ Research · 2 searches, read 4 pages ›" with its sites, opening to show every step; an approval it asks for
  shows under its line, never hidden in it.
- **Some steps have a look of their own:** a web search shows the sites its results came from as chips under its line
  (site names only, the first three and "+3" for the rest; kept up to six, from `ClaudeOutput.sites`); a reminder or note Case made shows as a small card with its day and
  time or project, and Open goes to that page of the window (`Toolbox.card`).
- WhatsApp text (what was sent, and the quote) is kept only in the chat file, never in the activity log, and the
  memory learner reads only the user's questions and Case's words, never steps or quotes.
- Chats from before this, kept only in the activity log, were brought over once (`ChatLog.fromDiary`, marked by
  `chats/.brought-over`); the activity log is now only for working out what went wrong. Its chats from the single
  old `activity.jsonl` are grouped by 20-minute gaps.
- Deleting a chat removes its file and rewrites the month's activity file without that chat's lines.

## Onboarding

- Right after setup, once, Case gets to know the user in a short chat in the notch: their name and what to call
  them, their work and projects, the people they deal with most, and their apps and languages. It can't be
  skipped or closed; a single question can ("skip that").
- It has its own Claude (`Onboarding.instructions`, no built-in tools) whose only tools are `onboarding_save_about_you`,
  `onboarding_save_projects` (which makes them projects for notes, not lines in About you), `onboarding_keep_for_later` and
  `onboarding_finish`, so nothing said in it reaches the user's apps or files. It checks the Mac's account name
  and installed apps with the user instead of asking.
- What it learns is kept in `knows/you.md` (passwords hidden, at most 2,000 characters) and added to Case's
  instructions at every launch, so Claude always knows it; a misheard name is matched against it.
- Saved after every answer, so a Case quit halfway carries on from there. It ends when Claude calls
  `onboarding_finish`, or after 8 answers. When Claude can't be reached, the card says why with Try again.
- A question asked during it is kept and answered once it's over; "Case is ready" shows after it.
- To run it again from the start: `defaults delete com.manav.case.next onboarding.done`, and delete `knows/you.md`
  (with it left, onboarding carries on from what it saved).

## Notes

- One Markdown file a day in `~/Library/Application Support/Case Next/notes/` (`2026-11-27.md`), written by Case
  and never deleted automatically. A note is its text, time, source (chat, website or file), an optional project and
  an optional linked Apple reminder. Each line keeps those details (id, source, link, project, reminder) in a hidden
  `<!-- case … -->` comment, so `notes.sqlite` (entries, FTS5 keyword search) can always be rebuilt from the files.
  Edits made by hand are picked up on the next read.
- Claude saves what seems worth keeping (`notes_add`, with a `todo` that becomes an Apple reminder linked to the
  note), finds it by words or day (`notes_search`, `notes_day`), and takes it out on request (`notes_remove`).
- **Projects** are one list: the names in `notes/projects.json` (made with `projects_create`, even before any notes)
  plus any project a note already uses. Every message to Claude carries the list. `notes_add` only takes a name on it
  (any case); another name saves nothing and Claude gets the real names back, so a near miss can't quietly become
  a second project. `notes_move` changes notes' project in place, keeping their dates and to-dos;
  `projects_rename` renames every note in a project, merging when the new name is taken; `projects_delete` leaves the
  notes with no project. The learner after a chat gets the list too, and drops a project that isn't on it. Projects
  used to be a line in About you; that line is taken out on launch.
- **"Remember this" on a web page:** Claude reads the page, then saves the note with `from_page`. Case then asks
  Chrome for the tab in its front window and keeps that link with the note, so `browser_open` can open the page again.
  Only http and https links are kept, never from incognito windows, and with sign-in details, tokens, one-time
  codes and tracking tags taken out (`LinkPolicy.forNotes`). A note that isn't about the page never asks for it.
- At 11 pm (or on the next launch or wake) Haiku writes `2026-11-27.summary.md` for each finished day that needs one.
- **Search by meaning:** each note and each day summary gets a fingerprint from Qwen3-Embedding-0.6B (4-bit, 335 MB),
  run on the Mac with MLX. It downloads from Hugging Face on first launch, pinned to one build, into
  `Case Next/models/`; until it's there, search goes by words. `notes_search` merges notes with all the question's
  words (or all its numbers) and notes closest in meaning (reciprocal rank fusion), so "when does Priya arrive"
  finds "Priya's flight lands at 6:30" and Hinglish works both ways. Meaning is ranked after taking out what all
  fingerprints have in common, so ordinary notes close to everything don't crowd out the answer. Fingerprints live in `notes.sqlite`, keyed by the text, so they
  survive reindexing and are rebuilt if the model changes. The model leaves memory after 5 quiet minutes.
- Passwords and keys are hidden before a note is saved, and in the questions and answers kept in the activity log.
- Each question goes to Claude with the date and time it was asked.

## Reminders

- **At a time** (`reminders_add`): saved in Apple's Reminders, in your default list, with an alarm, so it goes off
  with the Mac asleep and shows on the iPhone and Watch. A day with no time means 9:00. It can repeat.
- `reminders_list` shows what's open; `reminders_finish` marks one done or deletes it.

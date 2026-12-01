# Case

**The assistant that lives in your Mac's notch, and actually gets things done.**

Hold ⌥⌘ and talk, or tap it and type. Case answers right under the notch, without opening a window or pulling
you out of what you're doing. It reads what's on your screen, works your apps for you, and remembers what
matters. It runs on the Claude Code you already have.

## What it does

**Does the work, not just the talking.** "Fill this form." "Open my resume." "Text Devansh I'm running late."
Case clicks, types and scrolls in your apps, with its own amber cursor, while yours stays where you left it.
Anything that sends, pays or deletes waits for your yes.

**Knows what you're looking at.** "Summarise this page." "What does this error mean?" Case reads the window in
front of you, including pages you're signed in to, and can look at it when the text isn't enough.

**Remembers, so you don't have to.** Tell it something once and it's noted: plans, bills, people, ideas. Ask
later in your own words, even in Hinglish, and it finds it by meaning, not just keywords. Every day gets its own
note and an evening summary.

**Reads your downloads for you.** A bill, a ticket, a bank statement lands in Downloads and Case notes what it is,
the amount and the due date. "How much did I spend in October?" gets an exact total.

**Reminds you at the right moment.** "Remind me at 6" goes to Apple Reminders, so it reaches your iPhone and
Watch. "Remind me if Priya hasn't replied by 5" or "when I open Slack" is something only Case can do.

**Gets to know you in two minutes.** The first time, Case asks a few quick questions: your name, your work, the
people you talk to most, your apps. From then on it knows who "Devansh" is, even when your voice gets the name wrong.

## Private by design

- Your notes, files and history are kept on your Mac, not in someone's cloud. Claude sees only what a question
  needs, and search by meaning runs on the Mac itself.
- Passwords, card numbers and keys are hidden before Claude ever sees them.
- Secrets like SSH keys and `.env` files are off limits, always.
- Every question, action and answer is logged on your Mac, so you can always see what Case did.

## Built properly

Native Swift and SwiftUI, not a web app in a wrapper. On-device speech, an on-device embedding model, and over
500 tests, including live runs against real Claude.

## Get it running

Case needs macOS 26 and [Claude Code](https://code.claude.com/docs/en/setup), signed in.

1. `brew install xcodegen`, then `xcodegen` in this folder
2. `xcodebuild -downloadComponent MetalToolchain`, once
3. Open `Case.xcodeproj` and press ⌘R

Setup walks you through each permission in the notch, one at a time.

How it's built, tested and kept safe: [docs/how-it-works.md](docs/how-it-works.md).

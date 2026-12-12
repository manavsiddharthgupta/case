import CaseCore
import Foundation
@testable import Tools
import Testing

struct StepWordsTests {
    @Test func everyToolReadsDoneInThePast() {
        #expect(Toolbox.summary(for: "WebSearch", input: ["query": "Mysuru train"]) == "Searched “Mysuru train”")
        #expect(Toolbox.summary(for: "find_files", input: ["words": "resume"]) == "Searched for “resume”")
        #expect(Toolbox.summary(for: "scroll", input: ["direction": "top"]) == "Scrolled to the top")
        #expect(Toolbox.summary(for: "menu", input: [:]) == "Looked at the menus")
        #expect(Toolbox.summary(for: "read_page", input: ["app": "Chrome"]) == "Read the page", "the line already says Chrome")
        #expect(Toolbox.summary(for: "read_page", input: [:]) == "Read your screen")
        #expect(Toolbox.summary(for: "browser_tabs", input: ["action": "close", "tabs": ["1", "2"]]) == "Closed 2 tabs")
        #expect(Toolbox.summary(for: "add_reminder", input: [:]) == "Set a reminder")
        #expect(Toolbox.summary(for: "add_up", input: [:]) == nil, "a tool Case no longer has keeps the label it was saved with")
        let names = ["WebSearch", "system_info", "open_app", "close_app", "open_url", "find_files", "open_file", "read_file", "read_page",
                     "browser_tabs", "read_messages", "send_message", "read_whatsapp", "send_whatsapp", "list_controls", "look", "click",
                     "fill", "press_keys", "menu", "scroll", "add_note", "remove_note", "create_project", "rename_project", "delete_project",
                     "move_notes", "search_notes", "day", "add_reminder", "list_reminders", "finish_reminder", "find_meetings", "read_meeting"]
        for name in names {
            let done = Toolbox.summary(for: name, input: [:]) ?? "missing"
            #expect(!done.hasSuffix("ing") && !done.contains("ing ") && done != "missing", "\(name): \(done)")
        }
    }

    @Test func everyBranchReadsRight() {
        #expect(Toolbox.summary(for: "find_files", input: ["folder": "/Users/someone/Downloads"]) == "Looked in Downloads")
        #expect(Toolbox.summary(for: "find_files", input: ["words": "  "]) == "Searched your files")
        #expect(Toolbox.summary(for: "scroll", input: ["direction": "bottom"]) == "Scrolled to the bottom")
        #expect(Toolbox.summary(for: "scroll", input: ["direction": "up"]) == "Scrolled up")
        #expect(Toolbox.summary(for: "scroll", input: [:]) == "Scrolled down")
        #expect(Toolbox.summary(for: "menu", input: ["path": "File > Save"])?.hasPrefix("Used ") == true)
        #expect(Toolbox.summary(for: "browser_tabs", input: ["action": "close", "tabs": ["1"]]) == "Closed a tab")
        #expect(Toolbox.summary(for: "browser_tabs", input: ["action": "show"]) == "Switched tabs")
        #expect(Toolbox.summary(for: "WebSearch", input: [:]) == "Searched the web")
        #expect(Toolbox.summary(for: "open_url", input: ["url": "https://www.amazon.in/cart"]) == "Opened www.amazon.in")
    }

    @Test func oneAppIsOneNameSoItsStepsShareALine() {
        #expect(Toolbox.app(for: "click", input: ["app": "Google Chrome"]) == "Chrome")
        #expect(Toolbox.app(for: "fill", input: ["app": " chrome "]) == "Chrome")
        #expect(Toolbox.app(for: "open_url") == "Chrome" && Toolbox.app(for: "browser_tabs") == "Chrome")
        #expect(Toolbox.app(for: "click", frontApp: "Google Chrome") == "Chrome", "left out, it's the app in front")
        #expect(Toolbox.app(for: "click", input: ["app": "Notes"], frontApp: "Google Chrome") == "Notes", "the app it names comes first")
        #expect(Toolbox.app(for: "click") == nil)
        #expect(Toolbox.app(for: "search_notes", frontApp: "Google Chrome") == "Notes", "only steps on the screen take the app in front")
    }

    @Test func anOldStepIsFilledInWhenItsChatOpens() {
        let old = Step(id: "s", name: "WebSearch", label: "Searching the web", input: ["query": "dosa"], state: .done)
        let filled = Toolbox.filled(old)
        #expect(filled.app == "Web" && filled.summary == "Searched “dosa”" && filled.count == Toolbox.count(for: "WebSearch"))
        #expect(filled.state == .done && filled.id == "s")
        var mine = old
        mine.summary = "Kept as it is"
        mine.app = "Kept"
        #expect(Toolbox.filled(mine).summary == "Kept as it is" && Toolbox.filled(mine).app == "Kept", "what a step has, it keeps")
        #expect(Toolbox.filled(mine).count != nil, "and gets only what it's missing")
        let gone = Step(id: "g", name: "add_up", label: "Adding up", state: .done)
        #expect(Toolbox.filled(gone).summary == nil && Toolbox.filled(gone).label == "Adding up")
        let approval = Step(id: "a", name: "approval", label: "Pay", approval: .init(Confirmation(title: "Pay")))
        let said = Step(id: "o", name: "", label: "sent to Mom", outcome: "sent to Mom")
        #expect(Toolbox.filled(approval) == approval && Toolbox.filled(said) == said)
    }

    @Test func stepsOfAKindAreCountedRight() {
        #expect(Toolbox.count(for: "WebSearch").said(1) == "1 search" && Toolbox.count(for: "WebSearch").said(2) == "2 searches")
        #expect(Toolbox.count(for: "send_whatsapp").said(3) == "sent 3 messages")
        #expect(Toolbox.count(for: "send_whatsapp").saidFailed(1) == "1 didn't send")
        #expect(Toolbox.count(for: "click").saidFailed(2) == "2 didn't work")
        #expect(Toolbox.count(for: "menu").said(2) == "2 steps", "a kind without its own words is counted as steps")
        #expect(Toolbox.count(for: "open_url").said(1) == "opened 1 page")
    }

    @Test func aSearchSaysWhatItsLookingFor() {
        #expect(Toolbox.label(for: "WebSearch", input: ["query": "Mysuru train"]) == "Searching “Mysuru train”")
        #expect(Toolbox.label(for: "WebSearch", input: [:]) == "Searching the web")
    }

    @Test func aStepOnTheScreenIsInTheAppItActedIn() {
        #expect(Toolbox.app(for: "click", input: ["app": "Finder"]) == "Finder")
        #expect(Toolbox.app(for: "open_app", input: ["name": "Finder"]) == "Finder")
        #expect(Toolbox.app(for: "click") == nil && Toolbox.app(for: "system_info") == nil)
    }

    @Test func aReminderOrNoteBecomesACard() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Kolkata"))
        let reminder = Toolbox.card(for: "add_reminder", input: ["text": " Call the CA ", "at": "2026-12-19 10:00"], calendar: calendar)
        #expect(reminder?.kind == .reminder && reminder?.title == "Call the CA" && reminder?.detail.contains("19") == true)
        #expect(Toolbox.card(for: "add_reminder", input: ["text": "Call", "at": "whenever"], calendar: calendar)?.detail == "Reminders")
        #expect(Toolbox.card(for: "add_note", input: ["text": "Flight booked", "project": "Goa trip"])
                == Step.Card(.note, title: "Flight booked", detail: "Goa trip"))
        #expect(Toolbox.card(for: "add_note", input: ["text": "Flight booked"])?.detail == "Notes")
        #expect(Toolbox.card(for: "add_note", input: ["text": "  "]) == nil && Toolbox.card(for: "click", input: ["text": "x"]) == nil)
    }
}

struct HelpersTests {
    @Test func eachHelperHasOnlyItsOwnTools() {
        #expect(Toolbox.research.tools == ["WebSearch", "WebFetch"])
        #expect(Toolbox.computer.tools.allSatisfy { $0.hasPrefix("mcp__case__") })
        #expect(Toolbox.computer.tools.contains("mcp__case__click") && !Toolbox.computer.tools.contains("mcp__case__send_whatsapp"))
        let names = Set(Toolbox.tools(notes: nil) { _ in false }.map(\.name))
        #expect(Toolbox.computer.tools.allSatisfy { names.contains(String($0.dropFirst("mcp__case__".count))) }, "every tool it lists is real")
    }

    @Test func aHelpersStepIsNamedForIt() {
        #expect(Toolbox.app(for: "Agent", input: ["subagent_type": "research"]) == "Research")
        #expect(Toolbox.app(for: "Agent", input: ["subagent_type": "computer"]) == "Computer")
        #expect(Toolbox.label(for: "Agent", input: ["description": "Find dosa places"]) == "Find dosa places")
    }

    @Test func readingAPageSaysWhichSite() {
        #expect(Toolbox.label(for: "WebFetch", input: ["url": "https://www.zomato.com/bangalore"]) == "Reading zomato.com")
        #expect(Toolbox.summary(for: "WebFetch", input: ["url": "https://lbb.in/x"]) == "Read lbb.in")
        #expect(Toolbox.sites(for: "WebFetch", input: ["url": "https://www.zomato.com/a"]) == ["zomato.com"])
        #expect(Toolbox.sites(for: "WebFetch", input: [:]) == nil && Toolbox.sites(for: "WebSearch", input: ["url": "x"]) == nil)
        #expect(Toolbox.app(for: "WebFetch") == "Web")
    }

    @Test func aHelpersStepsAreFilledInToo() {
        let old = Step(id: "h", name: "Agent", label: "Find dosa", input: ["subagent_type": "research"], state: .done,
                       inner: [Step(id: "s", name: "WebSearch", label: "Searching the web", input: ["query": "dosa"], state: .done)])
        let filled = Toolbox.filled(old)
        #expect(filled.app == "Research" && filled.inner?.first?.summary == "Searched “dosa”")
    }
}

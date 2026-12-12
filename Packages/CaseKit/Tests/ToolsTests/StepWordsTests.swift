import Brain
import CaseCore
import Connections
import Foundation
import Meetings
import Notes
@testable import Tools
import Testing

struct StepWordsTests {
    @Test func everyToolReadsDoneInThePast() {
        #expect(Toolbox.summary(for: "WebSearch", input: ["query": "Mysuru train"]) == "Searched “Mysuru train”")
        #expect(Toolbox.summary(for: "files_find", input: ["words": "resume"]) == "Searched for “resume”")
        #expect(Toolbox.summary(for: "screen_scroll", input: ["direction": "top"]) == "Scrolled to the top")
        #expect(Toolbox.summary(for: "screen_menu", input: [:]) == "Looked at the menus")
        #expect(Toolbox.summary(for: "screen_read", input: ["app": "Chrome"]) == "Read the page", "the line already says Chrome")
        #expect(Toolbox.summary(for: "screen_read", input: [:]) == "Read your screen")
        #expect(Toolbox.summary(for: "browser_tabs", input: ["action": "close", "tabs": ["1", "2"]]) == "Closed 2 tabs")
        #expect(Toolbox.summary(for: "reminders_add", input: [:]) == "Set a reminder")
        #expect(Toolbox.summary(for: "add_up", input: [:]) == nil, "a tool Case no longer has keeps the label it was saved with")
        let names = ["WebSearch", "mac_info", "apps_open", "apps_quit", "browser_open", "files_find", "files_open", "files_read", "screen_read",
                     "browser_tabs", "messages_read", "messages_send", "whatsapp_read", "whatsapp_send", "screen_controls", "screen_look", "screen_click",
                     "screen_fill", "screen_keys", "screen_menu", "screen_scroll", "notes_add", "notes_remove", "projects_create", "projects_rename", "projects_delete",
                     "notes_move", "notes_search", "notes_day", "reminders_add", "reminders_list", "reminders_finish", "meetings_find", "meetings_read"]
        for name in names {
            let done = Toolbox.summary(for: name, input: [:]) ?? "missing"
            #expect(!done.hasSuffix("ing") && !done.contains("ing ") && done != "missing", "\(name): \(done)")
        }
    }

    @Test func everyBranchReadsRight() {
        #expect(Toolbox.summary(for: "files_find", input: ["folder": "/Users/someone/Downloads"]) == "Looked in Downloads")
        #expect(Toolbox.summary(for: "files_find", input: ["words": "  "]) == "Searched your files")
        #expect(Toolbox.summary(for: "screen_scroll", input: ["direction": "bottom"]) == "Scrolled to the bottom")
        #expect(Toolbox.summary(for: "screen_scroll", input: ["direction": "up"]) == "Scrolled up")
        #expect(Toolbox.summary(for: "screen_scroll", input: [:]) == "Scrolled down")
        #expect(Toolbox.summary(for: "screen_menu", input: ["path": "File > Save"])?.hasPrefix("Used ") == true)
        #expect(Toolbox.summary(for: "browser_tabs", input: ["action": "close", "tabs": ["1"]]) == "Closed a tab")
        #expect(Toolbox.summary(for: "browser_tabs", input: ["action": "show"]) == "Switched tabs")
        #expect(Toolbox.summary(for: "WebSearch", input: [:]) == "Searched the web")
        #expect(Toolbox.summary(for: "browser_open", input: ["url": "https://www.amazon.in/cart"]) == "Opened www.amazon.in")
    }

    @Test func oneAppIsOneNameSoItsStepsShareALine() {
        #expect(Toolbox.app(for: "screen_click", input: ["app": "Google Chrome"]) == "Chrome")
        #expect(Toolbox.app(for: "screen_fill", input: ["app": " chrome "]) == "Chrome")
        #expect(Toolbox.app(for: "browser_open") == "Chrome" && Toolbox.app(for: "browser_tabs") == "Chrome")
        #expect(Toolbox.app(for: "screen_click", frontApp: "Google Chrome") == "Chrome", "left out, it's the app in front")
        #expect(Toolbox.app(for: "screen_click", input: ["app": "Notes"], frontApp: "Google Chrome") == "Notes", "the app it names comes first")
        #expect(Toolbox.app(for: "screen_click") == nil)
        #expect(Toolbox.app(for: "notes_search", frontApp: "Google Chrome") == "Notes", "only steps on the screen take the app in front")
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
        #expect(Toolbox.count(for: "whatsapp_send").said(3) == "sent 3 messages")
        #expect(Toolbox.count(for: "whatsapp_send").saidFailed(1) == "1 didn't send")
        #expect(Toolbox.count(for: "screen_click").saidFailed(2) == "2 didn't work")
        #expect(Toolbox.count(for: "screen_menu").said(2) == "2 steps", "a kind without its own words is counted as steps")
        #expect(Toolbox.count(for: "browser_open").said(1) == "opened 1 page")
    }

    @Test func aSearchSaysWhatItsLookingFor() {
        #expect(Toolbox.label(for: "WebSearch", input: ["query": "Mysuru train"]) == "Searching “Mysuru train”")
        #expect(Toolbox.label(for: "WebSearch", input: [:]) == "Searching the web")
    }

    @Test func aStepOnTheScreenIsInTheAppItActedIn() {
        #expect(Toolbox.app(for: "screen_click", input: ["app": "Finder"]) == "Finder")
        #expect(Toolbox.app(for: "apps_open", input: ["name": "Finder"]) == "Finder")
        #expect(Toolbox.app(for: "screen_click") == nil && Toolbox.app(for: "mac_info") == nil)
    }

    @Test func aReminderOrNoteBecomesACard() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Kolkata"))
        let reminder = Toolbox.card(for: "reminders_add", input: ["text": " Call the CA ", "at": "2026-12-19 10:00"], calendar: calendar)
        #expect(reminder?.kind == .reminder && reminder?.title == "Call the CA" && reminder?.detail.contains("19") == true)
        #expect(Toolbox.card(for: "reminders_add", input: ["text": "Call", "at": "whenever"], calendar: calendar)?.detail == "Reminders")
        #expect(Toolbox.card(for: "notes_add", input: ["text": "Flight booked", "project": "Goa trip"])
                == Step.Card(.note, title: "Flight booked", detail: "Goa trip"))
        #expect(Toolbox.card(for: "notes_add", input: ["text": "Flight booked"])?.detail == "Notes")
        #expect(Toolbox.card(for: "notes_add", input: ["text": "  "]) == nil && Toolbox.card(for: "screen_click", input: ["text": "x"]) == nil)
    }
}

struct HelpersTests {
    @Test func eachHelperHasOnlyItsOwnTools() {
        #expect(Toolbox.research.tools == ["WebSearch", "WebFetch"])
        #expect(Toolbox.computer.tools.allSatisfy { $0.hasPrefix("mcp__case__") })
        #expect(Toolbox.computer.tools.contains("mcp__case__screen_click") && !Toolbox.computer.tools.contains("mcp__case__whatsapp_send"))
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

private actor NoWhatsApp: WhatsAppAccess {
    func status() async -> WhatsAppStatus { .notConnected }
    func inbox() async -> WhatsAppInbox { WhatsAppInbox() }
    func contacts() async -> [WhatsAppContact] { [] }
    func send(_ text: String, to chat: String) async throws {}
}

struct ToolNamesTests {
    // Every tool Case has, notes and WhatsApp included; none of them is run.
    private let tools: [Tool] = {
        let notes = try? NotesStore(folder: FileManager.default.temporaryDirectory.appending(path: "names-\(UUID().uuidString)"), index: nil)
        return Toolbox.tools(notes: notes, meetings: MeetingStore(folder: FileManager.default.temporaryDirectory.appending(path: "m-\(UUID().uuidString)")),
                             whatsApp: NoWhatsApp()) { _ in false }
    }()

    // Every tool starts with the part of the Mac it works on, so Claude can tell like tools apart at a glance.
    @Test func everyToolStartsWithItsArea() {
        #expect(tools.count >= 35, "all of them are here")
        let areas: Set = ["mac", "apps", "browser", "screen", "capture", "files", "messages", "whatsapp", "notes", "projects", "reminders", "meetings"]
        for tool in tools {
            let area = String(tool.name.prefix { $0 != "_" })
            #expect(areas.contains(area) && tool.name.contains("_"), "\(tool.name)")
        }
    }

    // A description or helper that points at another tool points at one that exists, so a rename can't leave one behind.
    @Test func everyToolNamedInADescriptionIsReal() {
        let names = Set(tools.map(\.name))
        let fields = Set(tools.flatMap { $0.schema["properties"]?.object?.keys.map { $0 } ?? [] } + ["from_page", "within_days"])
        let texts = tools.map(\.description) + Toolbox.helpers.map(\.instructions)
        for text in texts {
            for match in text.matches(of: /\b[a-z]+_[a-z_]+\b/) {
                let word = String(match.output)
                #expect(names.contains(word) || fields.contains(word), "\(word) in: \(text.prefix(60))")
            }
        }
    }

    // Each says when to reach for something else, where something else fits better.
    @Test func lookalikesPointAtEachOther() {
        func description(_ name: String) -> String { tools.first { $0.name == name }?.description ?? "" }
        #expect(description("messages_send").contains("whatsapp_send"))
        #expect(description("files_read").contains("screen_read"))
        #expect(description("notes_search").contains("notes_day") && description("notes_day").contains("notes_search"))
        #expect(description("screen_fill").contains("screen_click"))
        #expect(description("capture_screenshot").contains("screen_look"))
    }
}

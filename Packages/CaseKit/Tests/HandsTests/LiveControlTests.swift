import AppKit
import Foundation
@testable import Hands
import Testing

/// Control on a real page in Chrome: `Pages/control-form.html`, a form with every kind of field, a search box,
/// and a checkbox and button far down the page. Chrome comes to the front, so it only runs with CASE_CONTROL=1.
/// The page puts what it received in its title, which is what's checked.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CASE_CONTROL"] == "1"), .serialized)
struct LiveControlTests {
    private static let page = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Pages/control-form.html")
    private var chrome: NSRunningApplication { NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").first! }

    // MARK: Listing

    @Test func everyKindOfFieldIsListedIncludingWhatsBelow() async throws {
        let items = try await openPage()
        let kinds = items.map { "\($0.kind): \($0.label)" }
        #expect(kinds == [
            "text field: Full name", "text field: Nickname (records typing only)", "text field: Invite code (keys only)", "text field: Password", "dropdown: Country", "date: Date of birth",
            "option: Email", "option: Phone", "text field: Search the site", "button: First message", "button: Last message", "checkbox: I agree to the terms",
            "button: Submit application",
        ])
        #expect(items.first { $0.label == "Country" }?.value == "Choose…")
        #expect(items.first { $0.label == "Date of birth" }?.value == "")
        #expect(items.filter(\.isOutOfView).map(\.label) == ["Last message", "I agree to the terms", "Submit application"])
    }

    // MARK: Filling

    @Test func everyKindOfFieldIsFilledAndThePageGetsIt() async throws {
        var items = try await openPage()
        #expect(try await Control.fill("Riya Test Sharma", into: number("Full name", items)) == "Riya Test Sharma")
        #expect(try await Control.fill("Ria", into: number("Nickname", items)) == "Ria")
        _ = try await Control.fill("WRONG", into: number("Invite code", items))
        #expect(try await Control.fill("CASE-42", into: number("Invite code", items)) == "CASE-42", "typed over what was there")
        #expect(try await Control.fill("United Kingdom", into: number("Country", items)) == "United Kingdom", "not United States, which starts the same")
        #expect(try await Control.fill("1995-04-12", into: number("Date of birth", items)) == "1995-04-12")
        items = try await listed()
        try await Control.click(number("Email", items))
        try await Control.click(number("I agree", items))
        try await Control.click(number("Submit", items))
        #expect(try await title() == #"Sent: {"name":"Riya Test Sharma","nick":"Ria","code":"CASE-42","country":"United Kingdom","dob":"1995-04-12","contact":"email","agree":true}"#)
    }

    @Test func mistakesComeBackAsReasons() async throws {
        let items = try await openPage()
        await #expect(throws: FillError.self) { try await Control.fill("Germany", into: number("Country", items)) }
        await #expect(throws: FillError.self) { try await Control.fill("1995-02-30", into: number("Date of birth", items)) }
        await #expect(throws: FillError.self) { try await Control.fill("yes", into: number("I agree", items)) }
    }

    // MARK: Keys

    @Test func returnInTheSearchBoxRunsTheSearch() async throws {
        let items = try await openPage()
        _ = try await Control.fill("Riya", into: number("Full name", items))
        #expect(Control.focus(in: chrome) == .textField)
        _ = try await Control.fill("upi", into: number("Search the site", items))
        #expect(Control.focus(in: chrome) == .searchField)
        try await Control.press([KeyCombo("return")!], in: chrome)
        #expect(try await title() == "Searched: upi")
    }

    /// Words are typed exactly as written, capitals included, and so are capitals pressed as keys.
    @Test func typingKeepsCapitals() async throws {
        let items = try await openPage()
        _ = try await Control.fill("CASE", into: number("Invite code", items))
        try await Control.type("-42 Ok", in: chrome)
        try await Control.press([KeyCombo("C")!, KeyCombo("shift+d")!], in: chrome)
        #expect(try await listed().first { $0.label.hasPrefix("Invite code") }?.value == "CASE-42 OkCD")
        await #expect(throws: Control.TypeError.self, "a field takes one line") { try await Control.type("a\nb", in: chrome) }
    }

    @Test func typingNeverGoesIntoAPassword() async throws {
        let items = try await openPage()
        // Tab from the field above, as a person would: pressing a field doesn't give it focus in Chrome.
        _ = try await Control.fill("CASE", into: number("Invite code", items))
        try await Control.press([KeyCombo("tab")!], in: chrome)
        await #expect {
            try await Control.type("hunter2", in: chrome)
        } throws: { error in
            if case .password = error as? Control.TypeError { true } else { false }
        }
    }

    @Test func typingOnlyGoesIntoAField() async throws {
        let items = try await openPage()
        try await Control.click(number("First message", items))
        await #expect(throws: Control.TypeError.self) { try await Control.type("hello", in: chrome) }
    }

    @Test func escStopsCaseBeforeItsNextStep() async throws {
        let items = try await openPage()
        Control.stop()
        defer { Control.resume() }
        await #expect(throws: Control.Stopped.self) { try await Control.fill("Riya", into: number("Full name", items)) }
        await #expect(throws: Control.Stopped.self) { try await Control.click(number("Email", items)) }
    }

    // MARK: Scrolling

    @Test func scrollsThePageEvenFromInsideAField() async throws {
        let items = try await openPage()
        _ = try await Control.fill("Riya", into: number("Full name", items))
        #expect(try await Control.scroll(.bottom, in: chrome) == .moved(position: nil))
        #expect(try await listed().first { $0.label.hasPrefix("I agree") }?.isOutOfView == false, "the bottom shows")
        #expect(try await Control.scroll(.bottom, in: chrome) == .stayed, "already there")
        #expect(try await Control.scroll(.top, in: chrome) == .moved(position: nil))
        #expect(try await listed().first { $0.label.hasPrefix("I agree") }?.isOutOfView == true)
        #expect(try await Control.scroll(.down, in: chrome) == .moved(position: nil))
        #expect(try await listed().first { $0.label == "Full name" }?.value == "Riya", "the field kept its text")
    }

    @Test func scrollsAPartThatScrollsOnItsOwn() async throws {
        let items = try await openPage()
        let panel = try number("First message", items)
        #expect(try await Control.scroll(.bottom, in: chrome, near: panel) == .moved(position: nil))
        let after = try await listed()
        #expect(after.first { $0.label == "Last message" }?.isOutOfView == false, "the panel's end shows")
        #expect(after.first { $0.label == "Full name" }?.isOutOfView == false, "the page itself stayed")
        // At the panel's end the keys move the page instead, as they do for a person.
        #expect(try await Control.scroll(.bottom, in: chrome, near: try number("Last message", after)) == .moved(position: nil))
        #expect(try await listed().first { $0.label == "I agree to the terms" }?.isOutOfView == false)
    }

    @Test func escStopsScrollingToo() async throws {
        _ = try await openPage()
        Control.stop()
        defer { Control.resume() }
        await #expect(throws: Control.Stopped.self) { try await Control.scroll(.down, in: chrome) }
    }

    // MARK: Behind other apps

    @Test func behind_scrollingBringsChromeForwardThenSwitchesBack() async throws {
        _ = try await openPage()
        // Chrome keeps a page's place when it reloads, and an earlier test may have left it at the bottom.
        _ = try await Control.scroll(.top, in: chrome)
        let user = try await putChromeBehind()
        #expect(try await Control.scroll(.bottom, in: chrome) == .moved(position: nil))
        #expect(await Control.isFront(chrome))
        await Control.switchBack()
        #expect(await Control.isFront(user), "back where the user was")
    }

    @Test func behind_keysReachThePage() async throws {
        let items = try await openPage()
        let user = try await putChromeBehind()
        _ = try await Control.fill("upi", into: number("Search the site", items))
        try await Control.press([KeyCombo("return")!], in: chrome)
        #expect(try await title() == "Searched: upi")
        await Control.switchBack()
        #expect(await Control.isFront(user))
    }

    @Test func behind_menusAreReadOnceChromeIsInFront() async throws {
        _ = try await openPage()
        let user = try await putChromeBehind()
        #expect(try await Control.menu(["View", "Reload This Page"], in: chrome) == .item(path: ["View", "Reload This Page"], isEnabled: true))
        await Control.switchBack()
        #expect(await Control.isFront(user))
    }

    @Test func behind_nothingToSwitchBackFromWhenNothingCameForward() async throws {
        _ = try await openPage()
        let user = try await putChromeBehind()
        // Clicking works behind, so Chrome stays where it is.
        try await Control.click(number("Full name", try await listed()))
        #expect(await Control.isFront(user))
        await Control.switchBack()
        #expect(await Control.isFront(user))
    }

    // MARK: Pictures

    @Test func look_showsTheWindowAsItIsNow() async throws {
        let items = try await openPage()
        let before = try await Control.look(at: chrome)
        #expect(before.width > 300 && before.height > 200)
        #expect(Double(before.width * before.height) <= Control.mostPixels + 1)
        _ = try await Control.fill("WWWWWWWWWWWWWWWWWWWW", into: number("Full name", items))
        let after = try await Control.look(at: chrome)
        #expect(after.data != before.data, "the typing shows")
    }

    @Test func look_drawsTheListsNumbersWhereTheControlsAre() async throws {
        let items = try await openPage()
        let picture = try await Control.look(at: chrome)
        #expect(picture.numbers > 10, "the toolbar's and the page's controls")
        let window = try await Accessibility.frontWindow(of: chrome)
        let field = try #require(Control.listedControls(in: window.element)[number("Full name", items)])
        #expect(picture.area.contains(Accessibility.attributes(of: field.element).frame))
        #expect(picture.area.contains(Accessibility.attributes(of: window.element).frame), "the whole window is in it")
        // Only the listed window's picture gets the list's numbers, not another element of the same app.
        #expect(Control.listedControls(in: AXUIElementCreateApplication(chrome.processIdentifier)).isEmpty)
        Control.forgetList()
        #expect(try await Control.look(at: chrome).numbers == 0, "no list, no numbers")
    }

    @Test func spot_pressesAButtonWithoutThePointer() async throws {
        _ = try await openPage()
        let picture = try await Control.look(at: chrome)
        let pointer = CGEvent(source: nil)?.location
        let spot = try await Control.spot(try pixel(of: "Spot button", in: picture), in: chrome)
        #expect(spot.control != nil && spot.label == "Spot button")
        try await Control.click(spot)
        #expect(try await waitForTitle { $0 == "Pressed spot button" })
        #expect(CGEvent(source: nil)?.location == pointer, "the pointer never moved")
    }

    @Test func spot_clicksACanvasWithThePointerAndPutsItBack() async throws {
        _ = try await openPage()
        let picture = try await Control.look(at: chrome)
        let canvas = try await frame(ofID: "spot")
        let pointer = try #require(CGEvent(source: nil)?.location)
        // 60 points in from the canvas's left, in its middle.
        let target = CGPoint(x: canvas.minX + 60, y: canvas.midY)
        let scale = Double(picture.width) / picture.area.width
        let spot = try await Control.spot(CGPoint(x: (target.x - picture.area.minX) * scale, y: (target.y - picture.area.minY) * scale), in: chrome)
        #expect(spot.control == nil, "a canvas has nothing to press")
        try await Control.click(spot)
        #expect(try await waitForTitle { $0.hasPrefix("Spot: ") })
        let clicked = try await currentTitle().dropFirst("Spot: ".count).split(separator: ",").compactMap { Double($0) }
        #expect(clicked.count == 2 && abs(clicked[0] - 60) <= 3 && abs(clicked[1] - canvas.height / 2) <= 3, "at the spot")
        let after = try #require(CGEvent(source: nil)?.location)
        #expect(abs(after.x - pointer.x) <= 1 && abs(after.y - pointer.y) <= 1, "the pointer is back")
    }

    @Test func spot_scrollsThePartUnderItWithTheWheel() async throws {
        let items = try await openPage()
        // The panel, like a chat beside a list of chats, scrolls on its own; the page around it stays put.
        let first = try #require(items.first { $0.label == "First message" })
        let field = try #require(Control.listedControls(in: try await Accessibility.frontWindow(of: chrome).element)[first.number])
        let panel = try await frame(ofID: "panel")
        let name = try await frame(ofID: "full_name_field")
        let picture = try await Control.look(at: chrome)
        let pointer = try #require(CGEvent(source: nil)?.location)
        let scale = Double(picture.width) / picture.area.width
        let spot = CGPoint(x: (panel.midX - picture.area.minX) * scale, y: (panel.midY - picture.area.minY) * scale)
        #expect(try await Control.scroll(.down, in: chrome, at: spot) == .wheeled)
        let moved = Accessibility.attributes(of: field.element).frame
        #expect(Control.isOutOfView(moved) || moved.minY < panel.minY, "the panel's first message went up out of view")
        #expect(try await frame(ofID: "full_name_field") == name, "the page didn't move")
        let after = try #require(CGEvent(source: nil)?.location)
        #expect(abs(after.x - pointer.x) <= 1 && abs(after.y - pointer.y) <= 1, "the pointer is back")
    }

    @Test func cursor_goesToWhatCaseClicksThenAway() async throws {
        let items = try await openPage()
        let moves = Control.cursorMoves()
        var heard = moves.makeAsyncIterator()
        let number = try number("Email", items)
        let button = try #require(Control.listedControls(in: try await Accessibility.frontWindow(of: chrome).element)[number])
        try await Control.click(number)
        guard case .to(let point) = await heard.next() else { Issue.record("no move"); return }
        #expect(Accessibility.attributes(of: button.element).frame.insetBy(dx: -1, dy: -1).contains(point), "on the option it clicked")
        Control.hideCursor()
        #expect(await heard.next() == .away)
        withExtendedLifetime(moves) {}
    }

    /// Esc while the cursor glides to a control is the user seeing where Case is about to click and saying no.
    @Test func cursor_escWhileItGlidesStopsTheClick() async throws {
        let items = try await openPage()
        let moves = Control.cursorMoves()
        defer { Control.resume() }
        var heard = moves.makeAsyncIterator()
        let phone = try number("Phone", items)
        let clicking = Task { try await Control.click(phone) }
        guard case .to = await heard.next() else { Issue.record("no move"); return }
        Control.stop()
        await #expect(throws: Control.Stopped.self) { try await clicking.value }
        #expect(await heard.next() == .away, "the cursor went")
        Control.resume()
        #expect(try await listed().first { $0.label == "Phone" }?.isOn == false, "Phone wasn't chosen")
        withExtendedLifetime(moves) {}
    }

    @Test func spot_anOldPictureDoesntCount() async throws {
        _ = try await openPage()
        let picture = try await Control.look(at: chrome)
        let place = try pixel(of: "Spot button", in: picture)
        Control.forgetPicture()
        await #expect(throws: Control.SpotError.self) { try await Control.spot(place, in: chrome) }
    }

    @Test func look_bringsChromeForwardFromBehind() async throws {
        _ = try await openPage()
        let user = try await putChromeBehind()
        let picture = try await Control.look(at: chrome)
        #expect(picture.data.count > 10_000, "a real picture, not an empty one")
        #expect(await Control.isFront(chrome))
        await Control.switchBack()
        #expect(await Control.isFront(user))
    }

    // MARK: A page that swaps its field

    /// Like Wikipedia's search box: once the field has focus, the page puts a new one in its place.
    @Test func swap_fillsAFieldThePageSwapsAndSaysSo() async throws {
        let items = try await openSwapPage()
        #expect(try await Control.fill("Mysuru", into: number("Search the wiki", items)) == "Mysuru")
        try await Control.press([KeyCombo("return")!], in: chrome)
        #expect(try await title() == "Searched wiki: Mysuru")
    }

    @Test func swap_typesIntoTheNewFieldWhenItStartsEmpty() async throws {
        let items = try await openSwapPage()
        #expect(try await Control.fill("Mysuru", into: number("Search the docs", items)) == "Mysuru")
        try await Control.press([KeyCombo("return")!], in: chrome)
        #expect(try await title() == "Searched docs: Mysuru")
    }

    /// Once clicked, the field's number means the new one.
    @Test func swap_clickThenFillUsesTheSameNumber() async throws {
        let items = try await openSwapPage()
        let wiki = try number("Search the wiki", items)
        try await Control.click(wiki)
        try await Task.sleep(for: .milliseconds(300))
        #expect(try await Control.fill("Hampi", into: wiki) == "Hampi")
        try await Control.press([KeyCombo("return")!], in: chrome)
        #expect(try await title() == "Searched wiki: Hampi")
        try await closeTabs("swap-field.html")
    }

    @Test func lastly_closeThePage() async throws {
        _ = try await AppleScript.run("""
            const chrome = Application("Google Chrome");
            chrome.windows().forEach(w => w.tabs().slice().reverse().forEach(t => { if (t.url().includes("control-form.html")) t.close() }));
            """, app: "Chrome")
    }

    // MARK: Helpers

    /// The page, fresh, in Chrome's front tab; then its own controls, never Chrome's tab strip.
    private func openPage() async throws -> [Control.Item] {
        let chromeApp = try #require(NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome"))
        _ = try await NSWorkspace.shared.open([Self.page], withApplicationAt: chromeApp, configuration: .init())
        try await Task.sleep(for: .seconds(1))
        _ = try await AppleScript.run("Application(\"Google Chrome\").windows[0].activeTab.reload()", app: "Chrome")
        // Chrome can take a few seconds to come forward and show the page.
        for _ in 0 ..< 10 {
            try await Task.sleep(for: .milliseconds(500))
            if let items = try? await listed() { return items }
        }
        return try await listed()
    }

    private static let swapPage = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Pages/swap-field.html")

    /// The swap page, fresh, in Chrome's front tab; then its two fields.
    private func openSwapPage() async throws -> [Control.Item] {
        let chromeApp = try #require(NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome"))
        _ = try await NSWorkspace.shared.open([Self.swapPage], withApplicationAt: chromeApp, configuration: .init())
        try await Task.sleep(for: .seconds(1))
        _ = try await AppleScript.run("Application(\"Google Chrome\").windows[0].activeTab.reload()", app: "Chrome")
        for _ in 0 ..< 10 {
            try await Task.sleep(for: .milliseconds(500))
            let items = try await Control.controls(in: chrome).items.filter { $0.label.hasPrefix("Search the ") }
            if items.count == 2 { return items }
        }
        throw ScreenError.empty("the swap page")
    }

    private func closeTabs(_ part: String) async throws {
        _ = try await AppleScript.run("""
            const chrome = Application("Google Chrome");
            chrome.windows().forEach(w => w.tabs().slice().reverse().forEach(t => { if (t.url().includes("\(part)")) t.close() }));
            """, app: "Chrome")
    }

    private func listed() async throws -> [Control.Item] {
        let items = try await Control.controls(in: chrome).items
        guard let first = items.firstIndex(where: { $0.label == "Full name" }),
              let last = items.lastIndex(where: { $0.label == "Submit application" })
        else { throw ScreenError.empty("the test page") }
        return Array(items[first ... last])
    }

    private func number(_ label: String, _ items: [Control.Item]) throws -> Int {
        try #require(items.first { $0.label.hasPrefix(label) }).number
    }

    /// The terminal running the tests comes to the front, as if the user went back to work; Chrome goes behind it.
    private func putChromeBehind() async throws -> NSRunningApplication {
        let terminal = try #require(NSRunningApplication.runningApplications(withBundleIdentifier: "com.mitchellh.ghostty").first)
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(terminal.processIdentifier), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        for _ in 0 ..< 30 where await !Control.isFront(terminal) { try await Task.sleep(for: .milliseconds(100)) }
        // The Space switch finishes, and the keys that started the tests are long enough ago.
        try await Task.sleep(for: .seconds(1.5))
        #expect(await !Control.isFront(chrome))
        return terminal
    }

    /// Where an element of the page with this HTML id is on the screen.
    private func frame(ofID id: String) async throws -> CGRect {
        let window = try await Accessibility.frontWindow(of: chrome)
        var stack = [window.element]
        while let element = stack.popLast() {
            if Accessibility.value(element, "AXDOMIdentifier") as String? == id { return Accessibility.attributes(of: element).frame }
            stack += Accessibility.attributes(of: element).children
        }
        throw ScreenError.empty("#\(id)")
    }

    /// The middle of the page's control with this label, in the picture's pixels.
    private func pixel(of label: String, in picture: Control.Picture) throws -> CGPoint {
        let window = try #require(Accessibility.value(AXUIElementCreateApplication(chrome.processIdentifier), kAXFocusedWindowAttribute) as AXUIElement?)
        var stack = [window]
        while let element = stack.popLast() {
            let info = Accessibility.attributes(of: element)
            if Control.label(of: element, info) == label, Control.kind(ofRole: info.role) != nil {
                let scale = Double(picture.width) / picture.area.width
                return CGPoint(x: (info.frame.midX - picture.area.minX) * scale, y: (info.frame.midY - picture.area.minY) * scale)
            }
            stack += info.children
        }
        throw ScreenError.empty(label)
    }

    private func currentTitle() async throws -> String {
        try await AppleScript.run("Application(\"Google Chrome\").windows[0].activeTab.title()", app: "Chrome")
    }

    /// Waits up to 2 s for the page's title to show what happened.
    private func waitForTitle(_ done: (String) -> Bool) async throws -> Bool {
        for _ in 0 ..< 20 {
            if done(try await currentTitle()) { return true }
            try await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    private func title() async throws -> String {
        try await Task.sleep(for: .milliseconds(400))
        return try await AppleScript.run("Application(\"Google Chrome\").windows[0].activeTab.title()", app: "Chrome")
    }
}

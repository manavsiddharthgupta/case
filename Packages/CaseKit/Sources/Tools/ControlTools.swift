import Brain
import CaseCore
import Hands
import Safety

/// Using an app's window like a person would: seeing what's in it, clicking and typing.
enum ControlTools {
    static func all(confirm: @escaping Confirm) -> [Tool] {
        [listControls, click(confirm: confirm), fill, pressKeys(confirm: confirm)]
    }

    private static let listControls = Tool(
        name: "list_controls",
        description: "Lists the buttons, links, fields, dropdowns, dates, checkboxes and tabs in an app's front window, each "
            + "with a number for click and fill, and what each shows. Controls further down the page are listed too, "
            + "marked out of view; acting on one scrolls to it. List again after anything changes; old numbers stop working.",
        schema: Toolbox.schema(["app": TargetApp.input], optional: ["app"])
    ) { input in
        do {
            let listing = try await Control.controls(in: try await TargetApp.named(input["app"]?.string))
            return Tool.Result(describe(listing))
        } catch {
            return .error(error.localizedDescription)
        }
    }

    private static func click(confirm: @escaping Confirm) -> Tool {
        Tool(
            name: "click",
            description: "Clicks a control by its number from list_controls, without moving the user's pointer. "
                + "Buttons that send, pay, buy, delete, submit or sign out ask the user first.",
            schema: Toolbox.schema(["number": ["type": "integer"]])
        ) { input in
            guard let number = input["number"]?.int, let label = Control.label(of: number) else {
                return .error(ScreenError.staleControl.localizedDescription)
            }
            let verdict = ControlPolicy.check(press: label)
            if let reason = verdict.refusal { return .error(reason) }
            if let question = verdict.question {
                guard await confirm(Confirmation(title: question, action: "Click")) else {
                    return .error("The user said no, so Case didn't click \(label).")
                }
            }
            do {
                try await Control.click(number)
                return Tool.Result("Clicked \(label.isEmpty ? "it" : label). List the controls again to see what changed.")
            } catch {
                return .error(error.localizedDescription)
            }
        }
    }

    private static let fill = Tool(
        name: "fill",
        description: "Puts a value in a field by its number from list_controls, replacing what's there: text for a text field "
            + "or box, the option's name for a dropdown (\"India\"), or a date written 1995-04-12 for a date. It doesn't press "
            + "Return; click the form's button after. Password fields are refused. Use click for checkboxes and options.",
        schema: Toolbox.schema(["number": ["type": "integer"], "value": ["type": "string"]])
    ) { input in
        guard let number = input["number"]?.int, let value = input["value"]?.string else {
            return .error("Give a field number from list_controls and the value to put in it.")
        }
        do {
            let shown = try await Control.fill(value, into: number)
            return Tool.Result(Control.kind(of: number) == "text field" || Control.kind(of: number) == "text box"
                ? "Filled it." : "Done; it shows \u{201C}\(shown)\u{201D}.")
        } catch {
            return .error(error.localizedDescription)
        }
    }

    private static func pressKeys(confirm: @escaping Confirm) -> Tool {
        Tool(
            name: "press_keys",
            description: "Presses keys in an app, in order, without touching the user's keyboard: like \"tab\", \"down down return\", "
                + "\"cmd+s\" or \"shift+cmd+n\". They go to whatever has focus in that app, like the field fill just used. "
                + "Return asks the user first unless it's in a search field, and Space unless it's in a text field; "
                + "so do shortcuts that quit, close, delete or send.",
            schema: Toolbox.schema(["keys": ["type": "string"], "app": TargetApp.input], optional: ["app"])
        ) { input in
            let words = (input["keys"]?.string ?? "").split(separator: " ").map(String.init)
            let combos = words.compactMap(KeyCombo.init)
            guard !combos.isEmpty, combos.count == words.count else {
                return .error("Write keys like \"return\", \"tab tab\" or \"cmd+s\", separated by spaces.")
            }
            do {
                let app = try await TargetApp.named(input["app"]?.string)
                let written = combos.map(\.description).joined(separator: " ")
                let verdict = ControlPolicy.check(keys: combos.map(\.description), focus: Control.focus(in: app))
                if let reason = verdict.refusal { return .error(reason) }
                if let question = verdict.question {
                    let detail = "\(written) in \(app.localizedName ?? "the app")"
                    guard await confirm(Confirmation(title: question, detail: detail, action: "Press")) else {
                        return .error("The user said no, so Case didn't press them.")
                    }
                }
                try await Control.press(combos, in: app)
                return Tool.Result("Pressed \(written). List the controls again to see what changed.")
            } catch {
                return .error(error.localizedDescription)
            }
        }
    }

    // MARK: Describing

    /// "[3] text field “Email” = “riya@example.com”", one control a line, as Claude reads them.
    static func describe(_ listing: Control.Listing) -> String {
        let heading = listing.title.isEmpty ? listing.app : "\(listing.app): \(listing.title)"
        guard !listing.items.isEmpty else { return "\(heading)\nNo controls are showing." }
        let lines = listing.items.map { item in
            let label = item.label.isEmpty ? "" : " \u{201C}\(item.label)\u{201D}"
            let notes = [
                item.isOn.map { $0 ? (item.kind == "checkbox" ? "ticked" : "chosen") : (item.kind == "checkbox" ? "not ticked" : "not chosen") },
                item.isEnabled ? nil : "dimmed",
                item.isOutOfView ? "out of view" : nil,
            ].compactMap(\.self)
            return "[\(item.number)] \(item.kind)\(label)\(shown(item))" + notes.map { " (\($0))" }.joined()
        }
        let more = listing.leftOut > 0 ? "\n(\(listing.leftOut) more left out: past the limit, or with no name.)" : ""
        return heading + "\n" + lines.joined(separator: "\n") + more
    }

    /// A field's text, a dropdown's choice or a date: " = “India”", or " (empty)".
    private static func shown(_ item: Control.Item) -> String {
        guard let value = item.value else { return "" }
        if value.isEmpty { return " (empty)" }
        return " = \u{201C}\(value.prefix(60))\u{201D}"
    }
}

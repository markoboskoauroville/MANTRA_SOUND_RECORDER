// TAKES OF ONE SENTENCE, AND THE KEYBOARD (v29, 29.11.2026, Marko: "We are grouping the same takes under the same icon,
// and I have a drop down menu to choose a different take ... then I can choose the right one ... please update our apps to
// be very keyboard friendly, and that my recorder understands multiple takes.").
// A controller names a take's group (a sentence, e.g. EP00_S1) and number at record.input / record.app. Takes of one
// group are ONE row; the chosen one plays, is normalised, saved and removed, and is the one EXPORT takes for the row.
// The list stays a flat array of takes in which a group's takes stand together.
import SwiftUI
import AppKit

/// a row of the list: one take, or all the takes of a group
struct TakeGroup {
    let key: String
    var takes: [Take]
    var name: String? { takes.first?.group }
}

/// what a record.input / record.app call says about the take it asks for
struct TakeTag {
    let group: String?
    let number: Int?
    /// unknown fields, a wrong type or an empty group: ignored, never an error
    init(_ args: [String: Any]) {
        let g = (args["group"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        group = (g?.isEmpty ?? true) ? nil : g
        number = group == nil ? nil : (args["take"] as? NSNumber)?.intValue
    }
}

extension Recorder {
    func key(_ t: Take) -> String { t.group.map { "g-" + $0 } ?? "t\(t.id)" }
    var rows: [TakeGroup] {
        var out: [TakeGroup] = []
        for t in takes {
            let k = key(t)
            if let i = out.indices.last, out[i].key == k { out[i].takes.append(t) } else { out.append(TakeGroup(key: k, takes: [t])) }
        }
        return out
    }
    /// the take a row shows, plays and exports: the chosen one, else the last
    func shown(_ g: TakeGroup) -> Take {
        if let n = g.name, let id = chosen[n], let t = g.takes.first(where: { $0.id == id }) { return t }
        return g.takes[g.takes.count - 1]
    }
    var focusedRow: TakeGroup? { rows.first { $0.key == focus } }
    var focusedTake: Take? { focusedRow.map { shown($0) } }

    /// a finished take into the list: at the end, or with the other takes of its group (and chosen)
    func add(_ t: Take) {
        if let g = t.group {
            let members = takes.filter { $0.group == g }
            if t.takeNo == nil { t.takeNo = (members.compactMap { $0.takeNo }.max() ?? members.count) + 1 }
            if let last = takes.lastIndex(where: { $0.group == g }) {
                t.collapsed = members[0].collapsed
                takes.insert(t, at: last + 1)
            } else { takes.append(t) }
            chosen[g] = t.id
        } else { takes.append(t) }
        focus = key(t)
    }

    /// a take of a group chosen (the drop-down, left and right, takes.select)
    func choose(_ t: Take) {
        guard let g = t.group else { return }
        if let p = playingID, p != t.id, takes.contains(where: { $0.id == p && $0.group == g }) { pause() }
        chosen[g] = t.id
        objectWillChange.send()
    }
    /// takes.select: the newest take of `group` carrying that number; nil when there is none
    func select(group: String, number: Int) -> Take? {
        guard let t = takes.filter({ $0.group == group && $0.takeNo == number }).max(by: { $0.id < $1.id }) else { return nil }
        choose(t); focus = key(t)
        return t
    }
    func stepTake(_ d: Int) {
        guard let g = focusedRow, g.takes.count > 1, let i = g.takes.firstIndex(where: { $0.id == shown(g).id }) else { return }
        choose(g.takes[min(max(i + d, 0), g.takes.count - 1)])
    }

    // ------------------------------------------------------------ the keyboard
    /// the focus up or down the lines (rows and the export bar)
    func stepFocus(_ d: Int) {
        let a = lines.map { $0.id }
        guard !a.isEmpty else { focus = nil; return }
        guard let f = focus, let i = a.firstIndex(of: f) else { focus = d > 0 ? a[0] : a[a.count - 1]; return }
        focus = a[min(max(i + d, 0), a.count - 1)]
    }

    /// Space: what plays pauses; else the focused take goes on from where it is; else the last one
    func spaceKey() {
        if playingID != nil { pause(); return }
        if let t = focusedTake { play(t) } else { toggleLast() }
    }

    /// a key of the main window; false = not ours. Nothing here starts a recording in remote mode (R asks toggleRecord,
    /// which refuses).
    func keyDown(code: UInt16, chars: String, shift: Bool, option: Bool, command: Bool, control: Bool) -> Bool {
        if control { return false }
        if command {
            if chars == "z" && !shift && !option && !removed.isEmpty { undoRemove(); return true }
            return false
        }
        switch code {
        case 126: if option { if let f = focus { nudgeLine(f, by: -1) } } else { stepFocus(-1) }; return true
        case 125: if option { if let f = focus { nudgeLine(f, by: 1) } } else { stepFocus(1) }; return true
        default: break
        }
        if option { return false }
        switch code {
        case 123: stepTake(-1); return true
        case 124: stepTake(1); return true
        case 49: spaceKey(); return true
        case 36, 76:                                           // Return: export on the bar, fold or unfold on a row
            if focus == "bar" { exportAll() } else if let t = focusedTake { toggleCollapse(t) } else { return false }
            return true
        case 51, 117:                                          // Delete: the X of the focused row's take
            if let t = focusedTake { remove(t); return true }
            return false
        case 53: focus = nil; return true
        default: break
        }
        switch chars {
        case "r": toggleRecord()
        case "a": toggleAutoGain()
        case "n": if let t = focusedTake { if shift { undoNormalize(t) } else { normalize(t) } }
        case "c": if shift { collapseAll() } else if let t = focusedTake { toggleCollapse(t) }
        case "s": if let t = focusedTake { save(t) }
        case "e": exportAll()
        default: return false
        }
        return true
    }
}

// THE KEY LINE (v29, Marko: "Please always write on the screen keyboard shortcuts so I can refresh my memory";
// MANTRA_MANIFEST mantra-design-language.md: only the keys that work now, words go first, keys stay, never cut).
struct KeyHint: Equatable { let key: String, word: String }

extension Recorder {
    /// the keys that do something in the state the window is in
    func keyHints(recording asked: Bool? = nil) -> [KeyHint] {
        let rec = asked ?? recording
        var a: [KeyHint] = []
        func add(_ k: String, _ w: String) { a.append(KeyHint(key: k, word: w)) }
        let t = focusedTake
        if rec {
            if remote == nil { add("R", "stop recording") } else if remoteLost { add("R", "stop recording (controller lost)") }
        } else if playingID != nil { add("Space", "pause") }
        else if !takes.isEmpty { add("Space", t == nil ? "play the last" : (focusedRow?.name != nil ? "play the chosen" : "play")) }
        if !takes.isEmpty { add("↑↓", "row") }
        if let g = focusedRow, g.takes.count > 1 { add("←→", "take") }
        if let t = t {
            add("↩", "fold")
            add(t.normalized ? "⇧N" : "N", t.normalized ? "undo normalize" : "normalize")
            add("⌫", "remove")
            add("⌥↑↓", "move")
            if !rec { add("S", "save") }
        }
        if focus == "bar" && !takes.isEmpty { add("⌥↑↓", "move the bar"); if !rec { add("↩", "export") } }
        if !removed.isEmpty { add("⌘Z", "bring back") }
        if !takes.isEmpty {
            if !rec && focus != "bar" { add("E", "export") }
            add("⇧C", allCollapsed ? "unfold all" : "fold all")
        }
        if remote == nil && !rec { add("R", "record"); add("A", "auto gain") }
        return a
    }
}

/// one quiet line at the bottom edge, always there
struct KeyLine: View {
    @ObservedObject var r: Recorder
    var body: some View {
        let h = r.keyHints()
        let words = h.map { "\($0.key) \($0.word)" }.joined(separator: " · ")
        let keys = h.map { $0.key }.joined(separator: "  ·  ")
        ViewThatFits(in: .horizontal) {
            Text(words).fixedSize()
            Text(keys).fixedSize()
            Text(keys).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 10.5, weight: .light)).foregroundStyle(Ink.dim)
        .frame(maxWidth: .infinity, alignment: .center)
        .accessibilityElement(children: .ignore).accessibilityLabel(words).accessibilityIdentifier("keys")
    }
}

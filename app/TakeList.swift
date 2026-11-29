// THE TAKES LIST (v26, 29.11.2026, Marko: "Please optimize the Sound Recorder for quick work. This export all is actually a
// draggable icon, and it exports everything above it stitched. Also, every take should have an X next to it, so I can
// easily close it ... drag all the takes up and down to reorder them ... they can also be collapsed ... drag and drop one
// line up and down."). The list's logic and its rows. A removed take is never lost: it is written to
// ~/Music/Sound Recorder (Mantra)/Removed takes and can be undone.
import SwiftUI
import AppKit

/// a line of the list: a row (a take, or a group of takes), or the export bar (it exports every row above it)
enum TakeLine: Identifiable {
    case row(TakeGroup), bar
    var id: String { switch self { case .row(let g): return g.key; case .bar: return "bar" } }
}

struct RemovedTake {
    let take: Take
    let index: Int          // its row
    let member: Int         // its place among the row's takes
    let aboveBar: Bool
}

enum Keep {
    /// where removed takes and dragged-out exports are kept (the list test points it elsewhere)
    static var root = URL(fileURLWithPath: NSHomeDirectory() + "/Music/Sound Recorder (Mantra)")
    static let queue = DispatchQueue(label: "keep", qos: .userInitiated)
    /// a name nothing has yet: "x.wav", "x (2).wav" ...
    static func free(_ folder: String, _ name: String) -> URL {
        let dir = root.appendingPathComponent(folder)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var u = dir.appendingPathComponent(name + ".wav"), n = 2
        while FileManager.default.fileExists(atPath: u.path) { u = dir.appendingPathComponent("\(name) (\(n)).wav"); n += 1 }
        return u
    }
    static func stamp(_ d: Date) -> String { let f = DateFormatter(); f.dateFormat = "d.M.yyyy HH.mm.ss"; return f.string(from: d) }
}

extension Recorder {
    /// how many rows stand above the export bar: those it exports. The bar at the bottom follows new rows.
    var barCount: Int { min(max(barAt ?? rows.count, 0), rows.count) }
    /// the chosen take of every row above the bar
    var toExport: [Take] { rows.prefix(barCount).map { shown($0) } }
    var lines: [TakeLine] {
        guard !takes.isEmpty else { return [] }
        var a = rows.map { TakeLine.row($0) }
        a.insert(.bar, at: barCount)
        return a
    }

    /// a line (a row "t3" or "g-<group>", or "bar") to a new place in the list
    func moveLine(_ id: String, to index: Int) {
        var a = lines
        guard let from = a.firstIndex(where: { $0.id == id }) else { return }
        let item = a.remove(at: from)
        a.insert(item, at: min(max(index, 0), a.count))
        let bar = a.firstIndex { $0.id == "bar" } ?? a.count - 1
        let count = a.count - 1
        takes = a.flatMap { line -> [Take] in if case .row(let g) = line { return g.takes } else { return [] } }
        barAt = bar >= count ? nil : bar
    }

    /// one line up or down (the grips' Accessibility actions)
    func nudgeLine(_ id: String, by d: Int) {
        if let i = lines.firstIndex(where: { $0.id == id }) { moveLine(id, to: i + d) }
    }

    /// the drag: the finger at `y`; the dragged line takes a neighbour's place once the finger passes its middle
    func dragLine(_ id: String, y: CGFloat, frames: [String: CGRect]) {
        dragging = id
        let a = lines
        guard let from = a.firstIndex(where: { $0.id == id }) else { return }
        if let f = frames[a[0].id], y < f.minY { if from != 0 { moveLine(id, to: 0) }; return }
        if let f = frames[a[a.count - 1].id], y > f.maxY { if from != a.count - 1 { moveLine(id, to: a.count - 1) }; return }
        for (i, line) in a.enumerated() where i != from {
            guard let f = frames[line.id], y >= f.minY, y <= f.maxY else { continue }
            if (i > from && y > f.midY) || (i < from && y < f.midY) { moveLine(id, to: i) }
            return
        }
    }

    /// the X: this one take out of the list at once (in a group only it, never the others), written to "Removed takes",
    /// Undo puts it back
    func remove(_ t: Take) {
        let before = rows
        guard let ri = before.firstIndex(where: { $0.takes.contains { $0.id == t.id } }),
              let mi = before[ri].takes.firstIndex(where: { $0.id == t.id }), let i = takes.firstIndex(where: { $0.id == t.id }) else { return }
        if playingID == t.id { pause() }
        let row = before[ri], wasShown = shown(row).id == t.id
        let above = ri < barCount
        takes.remove(at: i)
        if row.takes.count == 1 {
            if let b = barAt, above { barAt = b - 1 }
            if let g = t.group { chosen[g] = nil }
            let now = rows
            if focus == row.key { focus = now.isEmpty ? nil : now[min(ri, now.count - 1)].key }
        } else if wasShown, let g = t.group {
            chosen[g] = row.takes[mi > 0 ? mi - 1 : 1].id
        }
        if takes.isEmpty { barAt = nil }
        if let b = barAt, b >= rows.count { barAt = nil }                     // nothing under it: the bar is at the bottom
        if lastID == t.id { lastID = takes.last?.id }
        let gone = RemovedTake(take: t, index: ri, member: mi, aboveBar: above)
        removed.append(gone)
        let what = "Take \(t.id)" + (t.group.map { " \($0.replacingOccurrences(of: "/", with: "-")) take \(t.takeNo ?? 0)" } ?? "")
        let url = Keep.free("Removed takes", "\(what) - \(Keep.stamp(t.made))")
        FileManager.default.createFile(atPath: url.path, contents: nil)       // the name is taken at once
        let now = t.copy()                                                    // written from copies: UNDO may change the take
        var original: Take?, second: URL?
        if let o = t.original {                                               // v27: a normalised take keeps its original too
            let b = t.copy(); b.l = o.l; b.r = o.r; original = b
            second = Keep.free("Removed takes", "\(what) - \(Keep.stamp(t.made)) (original)")
            FileManager.default.createFile(atPath: second!.path, contents: nil)
        }
        let originalCopy = original, secondURL = second
        Keep.queue.async { [weak self] in
            do {
                try Recorder.writeWAV(now, to: url)
                if let b = originalCopy, let u = secondURL { try Recorder.writeWAV(b, to: u) }
            }
            catch {
                try? FileManager.default.removeItem(at: url)
                if let u = secondURL { try? FileManager.default.removeItem(at: u) }
                DispatchQueue.main.async {                                    // not on the disk: back into the list
                    guard let self = self, self.removed.contains(where: { $0.take.id == t.id }) else { return }
                    self.putBack(t.id)
                    self.error = "take \(t.id) was not removed: it could not be written to Removed takes (\(error.localizedDescription))"
                }
            }
        }
    }

    func undoRemove() { if let r = removed.last { putBack(r.take.id) } }

    private func putBack(_ id: Int) {
        guard let k = removed.lastIndex(where: { $0.take.id == id }) else { return }
        let r = removed.remove(at: k)
        let t = r.take
        if let g = t.group, let first = takes.firstIndex(where: { $0.group == g }) {      // its row is still there
            takes.insert(t, at: first + min(r.member, takes.filter { $0.group == g }.count))
        } else {
            let now = rows
            let i = min(r.index, now.count)
            let wasAtBottom = barAt == nil
            let bar = barCount
            takes.insert(t, at: now.prefix(i).reduce(0) { $0 + $1.takes.count })
            if !wasAtBottom { barAt = (r.aboveBar || i < bar) ? bar + 1 : bar }
            else if !r.aboveBar { barAt = min(bar, i) }
            if let b = barAt, b >= rows.count { barAt = nil }
        }
        if let g = t.group { chosen[g] = t.id }
        focus = key(t)
    }

    // ------------------------------------------------------------ collapsing
    var allCollapsed: Bool { !takes.isEmpty && takes.allSatisfy { $0.collapsed } }
    /// a row folds as a whole
    func toggleCollapse(_ t: Take) {
        let to = !t.collapsed, k = key(t)
        takes.filter { key($0) == k }.forEach { $0.collapsed = to }
        t.collapsed = to
        objectWillChange.send()
    }
    func collapseAll() {
        let to = !allCollapsed
        takes.forEach { $0.collapsed = to }
        if live { UserDefaults.standard.set(to, forKey: "takesCollapsed") }       // new takes follow it
        objectWillChange.send()
    }
}

struct LineFrames: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { _, b in b } }
}

/// the list: takes and the export bar, in order, dragged up and down by their lines
struct TakeList: View {
    @ObservedObject var r: Recorder
    @State private var frames: [String: CGRect] = [:]
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(r.lines) { line in
                Group {
                    switch line {
                    case .row(let g): TakeRow(r: r, t: r.shown(g), group: g, drag: drag(line.id))
                    case .bar: ExportBar(r: r, drag: drag(line.id))
                    }
                }
                .opacity(r.dragging == line.id ? 0.6 : 1)
                .padding(3)
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(r.focus == line.id ? Ink.amber : Color.clear, lineWidth: 1.5))   // v29: the keyboard's focus
                .background(GeometryReader { g in Color.clear.preference(key: LineFrames.self, value: [line.id: g.frame(in: .named("takes"))]) })
            }
            if let gone = r.removed.last {
                HStack(spacing: 10) {
                    Text("\(gone.take.group.map { "\($0) take \(gone.take.takeNo ?? gone.take.id)" } ?? "Take \(gone.take.id)") removed (kept in Music, Sound Recorder (Mantra), Removed takes)")
                        .font(.system(size: 11)).foregroundStyle(Ink.dim).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Text("UNDO").font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(Ink.amber)
                        .contentShape(Rectangle()).onTapGesture { r.undoRemove() }
                        .axButton("Undo remove take \(gone.take.id)", id: "undo") { r.undoRemove() }
                        .help("Bring it back · ⌘Z")
                }
            }
        }
        .coordinateSpace(name: "takes")
        .onPreferenceChange(LineFrames.self) { frames = $0 }
    }
    func drag(_ id: String) -> LineDrag {
        LineDrag(gesture: AnyGesture(DragGesture(minimumDistance: 4, coordinateSpace: .named("takes"))
            .onChanged { v in r.dragLine(id, y: v.location.y, frames: frames) }
            .onEnded { _ in r.dragging = nil }.map { _ in () }),
                 up: { r.nudgeLine(id, by: -1) }, down: { r.nudgeLine(id, by: 1) })
    }
}

struct LineDrag {
    let gesture: AnyGesture<Void>
    let up: () -> Void, down: () -> Void
}

/// the three little lines a row is dragged by
struct Grip: View {
    let id: String, label: String
    let drag: LineDrag
    var body: some View {
        Image(systemName: "line.3.horizontal").font(.system(size: 12)).foregroundStyle(Ink.dim)
            .frame(width: 20, height: 20).contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label).accessibilityIdentifier(id)
            .accessibilityAction(named: "Move up") { drag.up() }
            .accessibilityAction(named: "Move down") { drag.down() }
            .help("Drag up or down to reorder · ⌥↑↓")
    }
}

/// a small round-cornered key of a take's line
struct LineKey: View {
    let icon: String, label: String, id: String
    var value: String? = nil
    let action: () -> Void
    var body: some View {
        Image(systemName: icon).font(.system(size: 10, weight: .bold)).foregroundStyle(Ink.text)
            .frame(width: 22, height: 20).background(RoundedRectangle(cornerRadius: 5).fill(Ink.tile))
            .contentShape(Rectangle()).onTapGesture { action() }
            .axButton(label, id: id, value: value, action)
            .help(id.hasPrefix("remove") ? label + " · ⌫" : (id.hasPrefix("collapse") ? label + " · C" : (id.hasPrefix("take") ? label + " · Space" : label)))
    }
}

/// a take: one line (grip, fold, number, time, X) and, unfolded, its waveform, which is the play key
struct TakeRow: View {
    @ObservedObject var r: Recorder
    let t: Take                         // the row's chosen take
    let group: TakeGroup
    let drag: LineDrag
    func label(_ x: Take) -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        return "take \(x.takeNo ?? x.id) · \(clock(x.seconds)) · \(f.string(from: x.made))"
    }
    var body: some View {
        let on = r.playingID == t.id
        let state = "\(on ? "playing" : "paused") \(clock(t.position)) of \(clock(t.seconds))"
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Grip(id: "grip\(t.id)", label: "Reorder take \(t.id)", drag: drag)
                LineKey(icon: t.collapsed ? "chevron.right" : "chevron.down", label: t.collapsed ? "Expand take \(t.id)" : "Collapse take \(t.id)",
                        id: "collapse\(t.id)", value: t.collapsed ? "collapsed" : "expanded") { r.toggleCollapse(t) }
                if t.collapsed {
                    LineKey(icon: on ? "pause.fill" : "play.fill", label: "Take \(t.id)", id: "take\(t.id)", value: state) { r.toggle(t) }
                }
                if let name = group.name {
                    Text(name).font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundStyle(on ? Ink.green : Ink.text).lineLimit(1)
                    Picker("", selection: Binding(get: { t.id }, set: { id in if let x = group.takes.first(where: { $0.id == id }) { r.choose(x); r.focus = group.key } })) {
                        ForEach(group.takes, id: \.id) { x in Text(label(x)).tag(x.id) }
                    }
                    .labelsHidden().pickerStyle(.menu).frame(minWidth: 185, maxWidth: 230)
                    .accessibilityLabel("Takes of \(name)").accessibilityIdentifier("group-\(name)")
                    Text("×\(group.takes.count)").font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(Ink.dim).fixedSize()
                        .accessibilityLabel("\(group.takes.count) takes").help("\(group.takes.count) take\(group.takes.count == 1 ? "" : "s") · ←→")
                } else {
                    Text("\(t.id)").font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundStyle(on ? Ink.green : Ink.text)
                }
                if on && !t.collapsed { Image(systemName: "play.fill").font(.system(size: 9)).foregroundStyle(Ink.green) }
                Spacer(minLength: 0)
                ViewThatFits(in: .horizontal) {                       // v30: a narrow window shows the length only, never a cut text
                    Text("\(clock(t.position)) / \(clock(t.seconds))").fixedSize()
                    Text(clock(t.seconds)).fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
                .font(.system(size: 11, design: .monospaced)).foregroundStyle(Ink.dim)
                if t.collapsed { SaveKey(r: r, t: t) }
                LineKey(icon: "xmark", label: group.takes.count > 1 ? "Remove the chosen take only (take \(t.takeNo ?? t.id) of \(group.name ?? ""))" : "Remove take \(t.id)",
                        id: "remove\(t.id)") { r.remove(t) }
            }
            .frame(height: 24)
            .contentShape(Rectangle())
            .gesture(drag.gesture)                                    // the whole line is dragged
            if !t.collapsed {
                GeometryReader { g in
                    Wave(peaks: t.peaks, span: t.peaks.count, played: t.frames > 0 ? t.cursor / Double(t.frames) : 0,
                         ink: on ? Ink.green : Ink.green.opacity(0.55), rest: Ink.grey, head: on || t.cursor > 0, lit: on)
                        .contentShape(Rectangle())
                        .axButton("Take \(t.id)", id: "take\(t.id)", value: state) { r.toggle(t) }
                        .gesture(DragGesture(minimumDistance: 0).onEnded { v in
                            guard hypot(v.translation.width, v.translation.height) < 6 else { return }     // a drag is not a click
                            r.clickWave(t, Double(v.startLocation.x / max(1, g.size.width)), again: NSEvent.modifierFlags.contains(.command))
                        })
                        .overlay(alignment: .topTrailing) { SaveKey(r: r, t: t).padding(6) }
                }
                .frame(height: 74)
                NormalizeRow(r: r, t: t)
            }
        }
    }
}

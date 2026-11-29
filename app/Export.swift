// EXPORT (v24, 29.11.2026, Marko: "I'm missing in sound recorder export. Export at the end of the takes. Stitch all the
// takes together"). Two ways in: the EXPORT button under the takes (the takes in memory, written as SAVE writes one) and
// the door's takes.export (WAV files on the disk, their sample bytes joined as they are: nothing decoded, nothing
// resampled, nothing re-processed). Takes that differ in rate, channels or sample format are refused, never converted.
import SwiftUI
import AppKit
import AVFoundation

enum Stitch {
    private struct Wav {
        let fmt: Data                   // the fmt chunk's body, copied to the output as it is
        let data: Data
        let tag: Int, channels: Int, rate: Int, bits: Int, align: Int
        var what: String { "\(rate) Hz, \(channels) channel\(channels == 1 ? "" : "s"), \(bits) bit\(tag == 3 ? " float" : "")" }
        var key: [Int] { [tag, channels, rate, bits, align] }
    }
    private struct Bad: Error { let why: String }

    private static func le(_ d: Data, _ at: Int, _ n: Int) -> Int {
        var v = 0
        for i in 0..<n { v |= Int(d[d.startIndex + at + i]) << (8 * i) }
        return v
    }
    private static func tagName(_ d: Data, _ at: Int) -> String {
        String(decoding: d[(d.startIndex + at)..<(d.startIndex + at + 4)], as: UTF8.self)
    }

    private static func read(_ url: URL) throws -> Wav {
        guard let d = try? Data(contentsOf: url, options: .mappedIfSafe) else { throw Bad(why: "cannot read \(url.path)") }
        guard d.count > 12, tagName(d, 0) == "RIFF", tagName(d, 8) == "WAVE" else { throw Bad(why: "not a WAV file: \(url.path)") }
        var at = 12
        var fmt: Data?, body: Data?
        while at + 8 <= d.count {
            let id = tagName(d, at), size = le(d, at + 4, 4)
            let a = at + 8, b = min(d.count, a + size)
            if id == "fmt " { fmt = Data(d[(d.startIndex + a)..<(d.startIndex + b)]) }
            if id == "data" { body = d[(d.startIndex + a)..<(d.startIndex + b)] }
            at = a + size + (size & 1)
        }
        guard let f = fmt, f.count >= 16, let all = body else { throw Bad(why: "no sound in \(url.path)") }
        var tag = le(f, 0, 2)
        if tag == 0xFFFE && f.count >= 40 { tag = le(f, 24, 2) }            // WAVE_FORMAT_EXTENSIBLE: the real format inside
        let ch = le(f, 2, 2), rate = le(f, 4, 4), align = le(f, 12, 2), bits = le(f, 14, 2)
        guard tag == 1 || tag == 3, ch > 0, rate > 0, align > 0 else { throw Bad(why: "only PCM and float WAV can be joined: \(url.path)") }
        return Wav(fmt: f, data: all.prefix(all.count - all.count % align), tag: tag, channels: ch, rate: rate, bits: bits, align: align)
    }

    private static func u32(_ v: Int) -> Data { var x = UInt32(v).littleEndian; return Data(bytes: &x, count: 4) }

    /// the files in the order given, `gapMs` of silence between two, into `out`, which must not exist yet
    static func wav(_ paths: [URL], to out: URL, gapMs: Int) -> [String: Any] {
        let fm = FileManager.default
        do {
            guard !paths.isEmpty else { throw Bad(why: "paths is empty") }
            guard gapMs >= 0, gapMs <= 600_000 else { throw Bad(why: "gap_ms must be between 0 and 600000") }
            guard !fm.fileExists(atPath: out.path) else { throw Bad(why: "out exists already, nothing is overwritten: \(out.path)") }
            let list = try paths.map { try read($0) }
            let first = list[0]
            for (i, w) in list.enumerated() where w.key != first.key {
                throw Bad(why: "the takes differ, nothing is resampled or converted: \(paths[0].lastPathComponent) is \(first.what), \(paths[i].lastPathComponent) is \(w.what)")
            }
            let gapFrames = Int((Double(first.rate) * Double(gapMs) / 1000).rounded())
            let gap = Data(repeating: first.bits == 8 ? 0x80 : 0, count: gapFrames * first.align)
            let bytes = list.reduce(0) { $0 + $1.data.count } + gap.count * (list.count - 1)
            let frames = bytes / first.align
            let fact = first.tag == 3 ? 12 : 0
            var riff: Int = 4                                   // "WAVE"
            riff += 8 + first.fmt.count + (first.fmt.count & 1)
            riff += fact
            riff += 8 + bytes + (bytes & 1)
            guard riff < Int(UInt32.max) else { throw Bad(why: "the result would be over 4 GB, too large for a WAV file") }
            try fm.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
            let part = out.deletingLastPathComponent().appendingPathComponent("." + out.lastPathComponent + "." + UUID().uuidString + ".part")
            guard fm.createFile(atPath: part.path, contents: nil) else { throw Bad(why: "cannot write in \(out.deletingLastPathComponent().path)") }
            defer { try? fm.removeItem(at: part) }
            let h = try FileHandle(forWritingTo: part)
            var head = Data()
            func word(_ s: String) { head.append(contentsOf: Array(s.utf8)) }
            word("RIFF"); head.append(u32(riff)); word("WAVE")
            word("fmt "); head.append(u32(first.fmt.count)); head.append(first.fmt)
            if first.fmt.count & 1 == 1 { head.append(contentsOf: [UInt8(0)]) }
            if fact > 0 { word("fact"); head.append(u32(4)); head.append(u32(frames)) }
            word("data"); head.append(u32(bytes))
            try h.write(contentsOf: head)
            for (i, w) in list.enumerated() {
                if i > 0 && !gap.isEmpty { try h.write(contentsOf: gap) }
                try h.write(contentsOf: w.data)
            }
            if bytes & 1 == 1 { try h.write(contentsOf: Data([0])) }
            try h.close()
            try fm.moveItem(at: part, to: out)                      // fails when something appeared there meanwhile
            return ["ok": true, "file": out.path, "seconds": (Double(frames) / Double(first.rate) * 1000).rounded() / 1000,
                    "takes": list.count, "rate": first.rate, "channels": first.channels, "bits": first.bits, "gap_ms": gapMs]
        } catch let b as Bad { return ["ok": false, "message": b.why] }
        catch { return ["ok": false, "message": "export failed: \(error.localizedDescription)"] }
    }
}

extension Recorder {
    /// what the export bar says of the takes above it; nil = they can be joined
    var exportRefusal: String? {
        let list = toExport
        guard let first = list.first else { return "nothing stands above the export bar" }
        if let other = list.first(where: { $0.rate != first.rate || $0.bits != first.bits || $0.mono != first.mono }) {
            func what(_ t: Take) -> String { "\(rateLabel(t.rate)), \(t.bits) bit, \(t.mono ? "mono" : "stereo")" }
            return "take \(first.id) is \(what(first)), take \(other.id) is \(what(other)). Nothing is resampled; move one under the bar, or SAVE them one by one."
        }
        return nil
    }
    var exportSeconds: Double { toExport.reduce(0) { $0 + $1.seconds } }
    /// "Takes 1, 3, 2"
    private var exportName: String {
        let ids = toExport.map { t in t.group.map { "\($0.replacingOccurrences(of: "/", with: "-")) take \(t.takeNo ?? t.id)" } ?? String(t.id) }
        return ids.count > 8 ? "\(ids.count) takes" : (ids.count == 1 ? "Take " : "Takes ") + ids.joined(separator: ", ")
    }

    /// the takes above the bar, in the shown order, as one take: written the way SAVE writes one
    func writeExport(to url: URL) throws {
        let list = toExport
        guard let first = list.first else { return }
        let all = Take(id: 0, rate: first.rate, bits: first.bits)
        all.mono = first.mono
        all.l = list.flatMap { $0.l }; all.r = list.flatMap { $0.r }
        try Self.writeWAV(all, to: url)
    }

    /// the click on EXPORT: asks where
    func exportAll() {
        guard !recording, !takes.isEmpty else { return }
        if let why = exportRefusal { error = "Not exported: " + why; return }
        let key = exportKey, count = barCount
        let panel = NSSavePanel()
        panel.title = "Export \(count) take\(count == 1 ? "" : "s") as one file"
        panel.allowedContentTypes = [.wav]
        panel.nameFieldStringValue = "\(exportName) - \(Keep.stamp(Date())).wav"
        let d = UserDefaults.standard
        panel.directoryURL = URL(fileURLWithPath: d.string(forKey: "saveFolder") ?? (NSHomeDirectory() + "/Music"))
        let done: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard resp == .OK, let url = panel.url, let self = self else { return }       // an existing name: the panel asks first
            guard key == self.exportKey else { self.error = "Not exported: the list changed while the panel was open."; return }
            do {
                try self.writeExport(to: url)
                self.exportedTo = url; self.exportedKey = key
                d.set(url.deletingLastPathComponent().path, forKey: "saveFolder")
                self.error = nil
            } catch { self.error = "the takes were not exported: \(error.localizedDescription)" }
        }
        if let w = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }) { panel.beginSheetModal(for: w, completionHandler: done) }
        else { done(panel.runModal()) }
    }

    /// which takes, in which order, would be exported now
    var exportKey: String { toExport.map { "\($0.id):\($0.frames)\($0.normalized ? "n" : "")" }.joined(separator: ",") }

    /// the file the dragged icon carries: written into "Exports" (it stays there: an app may only keep its path), the same
    /// one again while the takes above the bar have not changed
    func dragFile() -> URL? {
        guard !recording, !takes.isEmpty else { return nil }
        if let why = exportRefusal { error = "Not exported: " + why; return nil }
        if let d = dragged, d.key == exportKey, FileManager.default.fileExists(atPath: d.url.path) { return d.url }
        let url = Keep.free("Exports", "\(exportName) - \(Keep.stamp(Date()))")
        do { try writeExport(to: url) }
        catch { self.error = "the takes were not exported: \(error.localizedDescription)"; return nil }
        dragged = (exportKey, url)
        return url
    }
}

/// the export bar, a line of the list: it takes everything above it. Drag it up or down; click EXPORT to save; drag its
/// file icon out to Finder or another app.
struct ExportBar: View {
    @ObservedObject var r: Recorder
    let drag: LineDrag
    var body: some View {
        let n = r.barCount
        let ok = r.exportRefusal == nil && !r.recording
        let done = r.exportedTo != nil && r.exportedKey == r.exportKey
        let info = n == 0 ? "nothing above" : "\(n) take\(n == 1 ? "" : "s") above · \(clock(r.exportSeconds))"
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Grip(id: "grip-export", label: "Move the export bar", drag: drag)
                Text(info).font(.system(size: 11, design: .monospaced)).foregroundStyle(Ink.text)
                    .accessibilityIdentifier("export-info")
                Spacer()
            }
            .frame(height: 28).contentShape(Rectangle())
            .gesture(drag.gesture)
            DragOut(enabled: ok) { r.dragFile() }
                .frame(width: 28, height: 28)
                .accessibilityIdentifier("export-drag")
                .help("Drag this file out to Finder or another app: the takes above, joined")
            Text(done ? "EXPORTED" : "EXPORT")
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(!ok ? Ink.dim : (done ? Ink.green : Ink.text))
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 6).fill(Ink.tile))
                .contentShape(Rectangle())
                .onTapGesture { r.exportAll() }
                .axButton("Export \(info)", id: "export", value: done ? r.exportedTo?.lastPathComponent : info) { r.exportAll() }
                .help(done ? "Exported as " + (r.exportedTo?.path ?? "") + " · E" : "The takes above, in this order, joined into one WAV file · E")
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 8).fill(Ink.rowGreen.opacity(0.45)))
    }
}

/// a file icon that is dragged out of the window as a real file (AppKit's own drag, which Finder and other apps take)
struct DragOut: NSViewRepresentable {
    let enabled: Bool
    let file: () -> URL?
    func makeNSView(context: Context) -> DragOutView { DragOutView() }
    func updateNSView(_ v: DragOutView, context: Context) { v.file = file; v.alphaValue = enabled ? 1 : 0.35 }
}

final class DragOutView: NSView, NSDraggingSource {
    var file: (() -> URL?)?
    private var down: NSEvent?
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let c = NSImage.SymbolConfiguration(pointSize: 17, weight: .regular).applying(.init(paletteColors: [.white]))
        guard let i = NSImage(systemSymbolName: "doc.badge.arrow.up", accessibilityDescription: "Drag the exported file")?.withSymbolConfiguration(c) else { return }
        i.draw(in: NSRect(x: (bounds.width - i.size.width) / 2, y: (bounds.height - i.size.height) / 2, width: i.size.width, height: i.size.height))
    }
    override func mouseDown(with event: NSEvent) { down = event }
    override func mouseDragged(with event: NSEvent) {
        guard let start = down, hypot(event.locationInWindow.x - start.locationInWindow.x, event.locationInWindow.y - start.locationInWindow.y) > 4 else { return }
        down = nil
        guard let url = file?() else { return }
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let p = convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(NSRect(x: p.x - 16, y: p.y - 16, width: 32, height: 32), contents: NSWorkspace.shared.icon(forFile: url.path))
        beginDraggingSession(with: [item], event: start, source: self)
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []                     // a copy: the file in Exports is never moved away
    }
}

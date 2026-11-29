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
    /// the window's EXPORT: every take in order, one WAV, written the way SAVE writes one take
    func exportAll() {
        guard !recording, let first = takes.first else { return }
        let list = takes
        if let other = list.first(where: { $0.rate != first.rate || $0.bits != first.bits || $0.mono != first.mono }) {
            func what(_ t: Take) -> String { "\(rateLabel(t.rate)), \(t.bits) bit, \(t.mono ? "mono" : "stereo")" }
            error = "Not exported: take \(first.id) is \(what(first)), take \(other.id) is \(what(other)). Nothing is resampled; SAVE them one by one."
            return
        }
        let panel = NSSavePanel()
        panel.title = "Export all \(list.count) takes as one file"
        panel.allowedContentTypes = [.wav]
        let f = DateFormatter(); f.dateFormat = "d.M.yyyy HH.mm"
        panel.nameFieldStringValue = "Takes \(first.id)-\(list[list.count - 1].id) - \(f.string(from: Date())).wav"
        let d = UserDefaults.standard
        panel.directoryURL = URL(fileURLWithPath: d.string(forKey: "saveFolder") ?? (NSHomeDirectory() + "/Music"))
        let done: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard resp == .OK, let url = panel.url, let self = self else { return }       // an existing name: the panel asks first
            let all = Take(id: 0, rate: first.rate, bits: first.bits)
            all.mono = first.mono
            all.l = list.flatMap { $0.l }; all.r = list.flatMap { $0.r }
            do {
                try Self.writeWAV(all, to: url)
                self.exportedTo = url; self.exportedCount = list.count
                d.set(url.deletingLastPathComponent().path, forKey: "saveFolder")
                self.error = nil
            } catch { self.error = "the takes were not exported: \(error.localizedDescription)" }
        }
        if let w = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }) { panel.beginSheetModal(for: w, completionHandler: done) }
        else { done(panel.runModal()) }
    }
}

/// EXPORT at the end of the takes list
struct ExportKey: View {
    @ObservedObject var r: Recorder
    var body: some View {
        let done = r.exportedTo != nil && r.exportedCount == r.takes.count
        HStack {
            Spacer()
            Text(done ? "EXPORTED" : "EXPORT")
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(r.recording ? Ink.dim : (done ? Ink.green : Ink.text))
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 6).fill(Ink.tile))
                .contentShape(Rectangle())
                .onTapGesture { r.exportAll() }
                .axButton("Export all takes", id: "export", value: done ? r.exportedTo?.lastPathComponent : nil) { r.exportAll() }
                .help(done ? "Exported as " + (r.exportedTo?.path ?? "") : "All takes in order, joined into one WAV file")
        }
    }
}

// NORMALIZE (v27, 29.11.2026, Marko: "below each waveform, add an action button NORMALIZE. And when I click this, it
// normalizes to minus one dB."), and what a click on a waveform does.
// Sample-peak normalising to -1.0 dBFS: one gain for the whole take, both channels alike, on the float samples in memory
// (16 / 24 bit and dither happen only when a file is written, as always). The original samples are kept for one UNDO.
// The true peak (between the samples, 4x oversampled) is measured and shown; it is not what is normalised to.
import SwiftUI
import AppKit

enum Level {
    static let target: Float = Float(pow(10.0, -1.0 / 20.0))          // -1.0 dBFS
    static let silent: Float = Float(pow(10.0, -70.0 / 20.0))         // under -70 dBFS a take counts as silent

    static func db(_ v: Float) -> Float { v > 0 ? 20 * log10(v) : -Float.infinity }
    static func text(_ v: Float, _ unit: String) -> String { v > 0 ? String(format: "%.1f %@", db(v), unit) : "−∞ \(unit)" }

    static func samplePeak(_ l: [Float], _ r: [Float]) -> Float {
        var m: Float = 0
        for v in l { m = max(m, abs(v)) }
        for v in r { m = max(m, abs(v)) }
        return m
    }

    /// the three in-between points of a 4x oversampling: a Hann-windowed sinc over 24 samples, each summing to 1
    private static let phases: [[Float]] = (1...3).map { p -> [Float] in
        let h: [Double] = (-11...12).map { n -> Double in
            let x = Double(n) - Double(p) / 4
            let sinc = x == 0 ? 1 : sin(Double.pi * x) / (Double.pi * x)
            return sinc * (0.5 + 0.5 * cos(Double.pi * x / 12.5))
        }
        let sum = h.reduce(0, +)
        return h.map { Float($0 / sum) }
    }
    private static let reach: Float = phases.map { $0.reduce(0) { $0 + abs($1) } }.max() ?? 1

    /// the largest value of the wave the samples describe; blocks that cannot beat the best so far are skipped
    static func truePeak(_ a: [Float]) -> Float {
        let n = a.count, block = 256
        guard n > 0 else { return 0 }
        let tops: [Float] = stride(from: 0, to: n, by: block).map { s -> Float in
            var m: Float = 0
            for i in s..<min(n, s + block) { m = max(m, abs(a[i])) }
            return m
        }
        var best = tops.max() ?? 0
        for (k, top) in tops.enumerated() {
            let near = max(top, k > 0 ? tops[k - 1] : 0, k + 1 < tops.count ? tops[k + 1] : 0)
            if near * reach <= best { continue }
            for i in (k * block)..<min(n, (k + 1) * block) {
                for h in phases {
                    var v: Float = 0
                    for j in 0..<24 {
                        let at = i + j - 11
                        if at >= 0 && at < n { v += a[at] * h[j] }
                    }
                    best = max(best, abs(v))
                }
            }
        }
        return best
    }

    static func peaks(_ l: [Float], _ r: [Float]) -> [Float] {
        stride(from: 0, to: l.count, by: 256).map { s -> Float in
            var m: Float = 0
            for i in s..<min(l.count, s + 256) { m = max(m, abs(l[i]), abs(r[i])) }
            return m
        }
    }
}

/// a file the take was written to: how it looked then, and whether it holds the normalised sound
struct DiskCopy {
    let size: Int, modified: Date, normalized: Bool
    static func look(_ u: URL) -> (Int, Date)? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: u.path), let s = a[.size] as? Int, let m = a[.modificationDate] as? Date else { return nil }
        return (s, m)
    }
    static func key(_ u: URL) -> String { u.standardizedFileURL.resolvingSymlinksInPath().path }
}

extension Take {
    /// the same sound in a take of its own (for writing on another thread)
    func copy() -> Take {
        let t = Take(id: id, rate: rate, bits: bits)
        t.mono = mono; t.l = l; t.r = r; t.peaks = peaks; t.normalized = normalized; t.group = group; t.takeNo = takeNo
        return t
    }
}

extension Recorder {
    // ---------------------------------------------------------------- the click on a waveform
    /// v27 (Marko: "When I click on any waveform, it plays from that point. When I click again, it's pausing. When I click
    /// again, it again plays from the next click position."): a playing take pauses; otherwise it plays from the click.
    /// Another take that plays is stopped. `again` (⌘-click) moves the playing take there without pausing.
    func clickWave(_ t: Take, _ fraction: Double, again: Bool = false) {
        guard t.frames > 1 else { return }
        focus = key(t)
        if playingID == t.id && !again { pause(); objectWillChange.send(); return }
        pause(restart: false)
        t.cursor = min((min(max(fraction, 0), 1) * Double(t.frames)).rounded(.down), Double(max(0, t.frames - 3)))
        play(t)
        objectWillChange.send()
    }

    // ---------------------------------------------------------------- normalise
    /// the take's peaks; in the app the true peak is worked out off the main thread (a long take takes seconds)
    func measure(_ t: Take) {
        let l = t.l, rr = t.r, mono = t.mono, was = t.normalized
        t.samplePeak = Level.samplePeak(l, rr)
        t.truePeak = nil
        objectWillChange.send()
        let work: () -> Float = { max(Level.truePeak(l), mono ? 0 : Level.truePeak(rr)) }
        guard live else { t.truePeak = work(); return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let v = work()
            DispatchQueue.main.async { if t.normalized == was { t.truePeak = v; self?.objectWillChange.send() } }
        }
    }

    func normalize(_ t: Take) {
        guard !t.normalized, t.frames > 0 else { return }
        let peak = Level.samplePeak(t.l, t.r)
        guard peak >= Level.silent else {
            t.note = "silent (peak \(Level.text(peak, "dBFS"))): nothing changed"
            objectWillChange.send(); return
        }
        if playingID == t.id { pause() }
        let g = Level.target / peak
        t.original = (t.l, t.r, t.peaks)
        // never past the target: the one rounding step of a float product is clamped
        let top = Level.target
        t.l = t.l.map { min(max($0 * g, -top), top) }
        t.r = t.r.map { min(max($0 * g, -top), top) }
        t.peaks = Level.peaks(t.l, t.r)
        t.normalized = true
        t.note = String(format: "gain %+.1f dB", 20 * log10(g))
        measure(t)
    }

    /// the exact samples it had before
    func undoNormalize(_ t: Take) {
        guard t.normalized, let o = t.original else { return }
        if playingID == t.id { pause() }
        t.l = o.l; t.r = o.r; t.peaks = o.peaks
        t.original = nil; t.normalized = false; t.note = nil
        measure(t)
    }

    // ---------------------------------------------------------------- the files a take is in
    /// a take was written to `url` (by the door or SAVE): the file now belongs to this take's sound as it is
    func noteDiskFile(_ t: Take, _ url: URL) {
        guard let (size, date) = DiskCopy.look(url) else { return }
        let k = DiskCopy.key(url)
        for other in takes { other.disk[k] = nil }
        t.disk[k] = DiskCopy(size: size, modified: date, normalized: t.normalized)
    }

    /// takes.export: for each path, the take in the list whose sound has changed since that file was written (and the file
    /// itself has not): its current sound is exported instead. The file on the disk is never rewritten.
    func changedTakes(for paths: [URL]) -> [Int: Take] {
        var out: [Int: Take] = [:]
        for (i, u) in paths.enumerated() {
            let k = DiskCopy.key(u)
            guard let t = takes.first(where: { $0.disk[k] != nil }), let d = t.disk[k], d.normalized != t.normalized,
                  let (size, date) = DiskCopy.look(u), size == d.size, date == d.modified else { continue }
            out[i] = t.copy()
        }
        return out
    }
}

extension Stitch {
    /// `wav`, with the takes in `replacing` (by position) written to temporary files and joined in place of those paths
    static func wav(_ paths: [URL], replacing: [Int: Take], to out: URL, gapMs: Int) -> [String: Any] {
        guard !replacing.isEmpty else { return wav(paths, to: out, gapMs: gapMs) }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mantra-export-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tmp) }
        var list = paths
        do {
            try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
            for (i, t) in replacing {
                let u = tmp.appendingPathComponent("\(i)-" + paths[i].lastPathComponent)
                try Recorder.writeWAV(t, to: u)
                list[i] = u
            }
        } catch { return ["ok": false, "message": "export failed: \(error.localizedDescription)"] }
        var res = wav(list, to: out, gapMs: gapMs)
        if res["ok"] as? Bool == true { res["from_app"] = replacing.keys.sorted().map { paths[$0].path } }
        return res
    }
}

/// under a waveform: NORMALIZE (then NORMALIZED and UNDO) and the take's peaks
struct NormalizeRow: View {
    @ObservedObject var r: Recorder
    let t: Take
    var body: some View {
        HStack(spacing: 8) {
            key(t.normalized ? "NORMALIZED -1.0 dB" : "NORMALIZE", ink: t.normalized ? Ink.green : Ink.text)
                .onTapGesture { r.normalize(t) }
                .axButton(t.normalized ? "Take \(t.id) is normalized" : "Normalize take \(t.id)", id: "normalize\(t.id)", value: t.normalized ? "normalized" : "original") { r.normalize(t) }
                .help("Set this take's loudest sample to -1.0 dBFS · N")
            if t.normalized {
                key("UNDO", ink: Ink.amber)
                    .onTapGesture { r.undoNormalize(t) }
                    .axButton("Undo normalize of take \(t.id)", id: "unnormalize\(t.id)") { r.undoNormalize(t) }
                    .help("The take exactly as it was · ⇧N")
            }
            if let n = t.note { Text(n).font(.system(size: 10, design: .monospaced)).foregroundStyle(Ink.amber).lineLimit(2) }
            Spacer()
            if let p = t.samplePeak {
                Text("peak \(Level.text(p, "dBFS")) · true peak \(t.truePeak.map { Level.text($0, "dBTP") } ?? "…")")
                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(Ink.dim).accessibilityIdentifier("peak\(t.id)")
            }
        }
        .onAppear { if t.samplePeak == nil { DispatchQueue.main.async { r.measure(t) } } }
    }
    private func key(_ s: String, ink: Color) -> some View {
        Text(s).font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(ink)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 5).fill(Ink.tile))
            .contentShape(Rectangle())
    }
}

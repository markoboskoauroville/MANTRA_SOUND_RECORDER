// --list-test <folder> (v26): reorder, the export bar, remove and undo, collapse and the dragged file, on generated takes.
// Everything it writes goes into the folder given. No sound is played, no window, no device is opened.
import Foundation
import CoreGraphics
import AVFoundation

enum ListTest {
    static func run(_ dir: URL) -> Bool {
        Keep.root = dir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let r = Recorder(live: false)
        var good = true
        func check(_ what: String, _ ok: Bool) { print((ok ? "PASS " : "FAIL ") + what); if !ok { good = false } }
        func order() -> String { r.lines.map { $0.id }.joined(separator: " ") }
        func frames(_ u: URL) -> Int { Int((try? AVAudioFile(forReading: u))?.length ?? -1) }
        func files(_ f: String) -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent(f).path))?.sorted() ?? [] }
        for s in [1.0, 2.0, 3.0, 4.0] { r.addTestTake(seconds: s) }
        check("the bar starts at the bottom: \(order())", order() == "t1 t2 t3 t4 bar" && r.barCount == 4)
        r.moveLine("bar", to: 2)
        check("bar moved up: \(order()), exports 2 takes, \(r.exportSeconds) s", order() == "t1 t2 bar t3 t4" && r.barCount == 2 && r.exportSeconds == 3)
        r.moveLine("t4", to: 0)
        check("take 4 to the top: \(order())", order() == "t4 t1 t2 bar t3" && r.barCount == 3)
        let one = dir.appendingPathComponent("export.wav")
        try? r.writeExport(to: one)
        check("export = takes 4, 1, 2: \(frames(one)) frames", frames(one) == 48000 * 7)
        if let f = try? AVAudioFile(forReading: one), let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)), (try? f.read(into: b)) != nil, let p = b.floatChannelData?[0] {
            let a = r.takes[0].l, c = r.takes[1].l
            var off: Float = 0
            for i in stride(from: 0, to: a.count, by: 97) { off = max(off, abs(p[i] - a[i])) }
            for i in stride(from: 0, to: c.count, by: 97) { off = max(off, abs(p[a.count + i] - c[i])) }
            check("export holds the takes in the shown order (largest difference \(off))", off < 0.000001)
        } else { check("export can be read", false) }
        let d1 = r.dragFile(), d2 = r.dragFile()
        check("dragged file written once into Exports: \(files("Exports"))", d1 != nil && d1 == d2 && files("Exports").count == 1 && frames(d1!) == 48000 * 7)
        r.remove(r.takes[1])                                      // take 1, above the bar
        Keep.queue.sync {}
        check("take 1 removed: \(order())", order() == "t4 t2 bar t3" && r.removed.count == 1)
        check("removed take kept on disk: \(files("Removed takes"))", files("Removed takes").count == 1 &&
              frames(dir.appendingPathComponent("Removed takes").appendingPathComponent(files("Removed takes")[0])) == 48000)
        r.undoRemove()
        check("undo: \(order())", order() == "t4 t1 t2 bar t3" && r.removed.isEmpty && files("Removed takes").count == 1)
        r.remove(r.takes[3]); r.undoRemove()                      // under the bar
        check("remove and undo under the bar: \(order())", order() == "t4 t1 t2 bar t3")
        r.moveLine("bar", to: 99)
        check("bar to the bottom follows new takes: \(r.barAt == nil)", r.barAt == nil)
        r.remove(r.takes[3]); r.undoRemove()
        check("remove and undo the last take, bar at the bottom: \(order())", order() == "t4 t1 t2 t3 bar" && r.barAt == nil)
        r.moveLine("bar", to: 0)
        check("bar at the top: nothing to export", r.barCount == 0 && r.exportRefusal != nil && r.dragFile() == nil)
        r.moveLine("bar", to: 99); r.error = nil
        // the drag's geometry: five lines of 100 points, the finger moving
        func boxes() -> [String: CGRect] { Dictionary(uniqueKeysWithValues: r.lines.enumerated().map { ($1.id, CGRect(x: 0, y: Double($0) * 100, width: 500, height: 92)) }) }
        r.dragLine("t4", y: 120, frames: boxes())
        check("drag: not past the neighbour's middle, nothing moves", order() == "t4 t1 t2 t3 bar")
        r.dragLine("t4", y: 160, frames: boxes())
        check("drag: past the middle, one down: \(order())", order() == "t1 t4 t2 t3 bar")
        r.dragLine("t4", y: 900, frames: boxes())
        check("drag: below the list, to the end: \(order())", order() == "t1 t2 t3 bar t4" || r.lines.last?.id == "t4")
        r.dragLine("t4", y: -20, frames: boxes())
        check("drag: above the list, to the top: \(order())", r.lines.first?.id == "t4")
        r.collapseAll()
        check("collapse all", r.allCollapsed)
        r.toggleCollapse(r.takes[0])
        check("one expanded again", !r.allCollapsed && !r.takes[0].collapsed && r.takes[1].collapsed)
        r.takes[1].collapsed = false
        let mono = r.addTestTake(seconds: 1); mono.mono = true
        r.moveLine("bar", to: 99)
        check("takes of different format are refused: \(r.exportRefusal ?? "-")", r.exportRefusal != nil)
        takeTests(dir, check)
        groupTests(dir, check)
        print(good ? "ALL PASSED" : "SOMETHING FAILED")
        return good
    }
}

extension ListTest {
    /// v27: the click on a waveform and NORMALIZE, bit by bit. Muted: nothing is played.
    static func takeTests(_ dir: URL, _ check: (String, Bool) -> Void) {
        Keep.root = dir.appendingPathComponent("v27")
        try? FileManager.default.createDirectory(at: Keep.root, withIntermediateDirectories: true)
        let r = Recorder(live: false)
        r.muted = true
        func bits(_ a: [Float]) -> [UInt32] { a.map { $0.bitPattern } }
        func samples(_ u: URL) -> [Float] {
            guard let f = try? AVAudioFile(forReading: u), let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(max(1, f.length))),
                  (try? f.read(into: b)) != nil, let p = b.floatChannelData?[0] else { return [] }
            return Array(UnsafeBufferPointer(start: p, count: Int(b.frameLength)))
        }
        func bytes(_ u: URL) -> Data { (try? Data(contentsOf: u)) ?? Data() }
        let a = r.addTestTake(seconds: 2), b = r.addTestTake(seconds: 2, hz: 330)
        let n = Double(a.frames)
        r.clickWave(a, 0.5)
        check("click: plays from the clicked point (\(a.cursor))", r.playingID == a.id && a.cursor == (n * 0.5).rounded(.down))
        r.clickWave(a, 0.9)
        check("second click: pauses", r.playingID == nil)
        r.clickWave(a, 0.2)
        check("third click: from the new point, not the old one (\(a.cursor))", r.playingID == a.id && a.cursor == (n * 0.2).rounded(.down))
        r.clickWave(b, 0.75)
        check("click on another take: it plays from there, the first stops", r.playingID == b.id && b.cursor == (Double(b.frames) * 0.75).rounded(.down))
        r.clickWave(b, 0.1, again: true)
        check("command-click moves the playing take", r.playingID == b.id && b.cursor == (Double(b.frames) * 0.1).rounded(.down))
        r.toggleLast()
        check("Space pauses", r.playingID == nil)
        r.toggleLast()
        check("Space goes on from there", r.playingID == b.id && b.cursor == (Double(b.frames) * 0.1).rounded(.down))
        r.pause()
        r.clickWave(a, 1.0)
        check("click at the very end stays at the end, not the start", r.playingID == a.id && a.cursor == n - 3)
        r.pause()
        let al = bits(a.l), ar = bits(a.r), ap = bits(a.peaks)
        let before = Level.samplePeak(a.l, a.r), g = Level.target / before, was = a.l, wasR = a.r
        r.normalize(a)
        let after = Level.samplePeak(a.l, a.r)
        check("normalize up: peak \(Level.db(after)) dBFS", abs(Level.db(after) + 1) < 0.00001 && after <= Level.target && g > 1)
        let top = Level.target
        check("one gain on every sample of both channels, bit for bit", bits(a.l) == bits(was.map { min(max($0 * g, -top), top) }) && bits(a.r) == bits(wasR.map { min(max($0 * g, -top), top) }))
        check("waveform and peak values refreshed", a.peaks == Level.peaks(a.l, a.r) && a.samplePeak == after && (a.truePeak ?? 0) >= after && a.normalized)
        let once = bits(a.l)
        r.normalize(a)
        check("a second press changes nothing", bits(a.l) == once)
        r.undoNormalize(a)
        check("undo: the exact original samples", bits(a.l) == al && bits(a.r) == ar && bits(a.peaks) == ap && !a.normalized && a.original == nil)
        let loud = r.addTestTake(seconds: 1)
        loud.l = loud.l.map { $0 * 6 }; loud.r = loud.r.map { $0 * 6 }                       // over full scale, as a float take may be
        let hot = bits(loud.l)
        r.normalize(loud)
        check("normalize down from over 0 dBFS, nothing above -1", abs(Level.db(Level.samplePeak(loud.l, loud.r)) + 1) < 0.00001 && !loud.l.contains { abs($0) > Level.target })
        r.undoNormalize(loud)
        check("undo of the loud take is exact", bits(loud.l) == hot)
        let quiet = r.addTestTake(seconds: 1)
        quiet.l = quiet.l.map { $0 * 0.0002 }; quiet.r = quiet.r.map { $0 * 0.0002 }          // about -86 dBFS
        let q = bits(quiet.l)
        r.normalize(quiet)
        check("a silent take is left alone and says so: \(quiet.note ?? "-")", bits(quiet.l) == q && !quiet.normalized && quiet.note != nil)
        quiet.l = quiet.l.map { _ in 0 }; quiet.r = quiet.l
        r.normalize(quiet)
        check("digital zero: nothing, no division", !quiet.normalized && quiet.l.allSatisfy { $0 == 0 })
        // true peak: a quarter-rate sine caught at 45 degrees: samples 3 dB under the wave
        let sine: [Float] = (0..<4800).map { i -> Float in
            let fade = min(1.0, Double(i) / 400, Double(4799 - i) / 400)             // no hard start: it would overshoot by itself
            return Float(0.5 * fade * sin(Double.pi / 2 * Double(i) + Double.pi / 4))
        }
        let tp = Level.truePeak(sine), sp = Level.samplePeak(sine, sine)
        check("true peak \(Level.db(tp)) dBTP where the sample peak is \(Level.db(sp)) dBFS", abs(Level.db(tp) - Level.db(0.5)) < 0.25 && Level.db(sp) < Level.db(0.5) - 2.9)
        // files: written in each format after normalising
        for depth in [16, 24, 32] {
            let t = Take(id: 90 + depth, rate: 48000, bits: depth)
            t.l = a.l; t.r = a.r
            r.normalize(t)
            let u = Keep.root.appendingPathComponent("d\(depth).wav")
            try? Recorder.writeWAV(t, to: u)
            let s = samples(u), pk = s.reduce(0) { max($0, abs($1)) }
            let allow: Float = depth == 16 ? 2.5 / 32768 : (depth == 24 ? 1.5 / 8388608 : 0)
            check("\(depth) bit file: peak \(Level.db(pk)) dBFS, not clipped", s.count == t.frames && abs(pk - Level.target) <= allow + 0.0000001)
            if depth == 32 { check("32 float file holds the very samples", bits(s) == bits(t.l)) }
        }
        // the files a take is in, and takes.export
        r.takes = []; r.barAt = nil
        let x = r.addTestTake(seconds: 1), y = r.addTestTake(seconds: 1, hz: 220)
        let fx = Keep.root.appendingPathComponent("x.wav"), fy = Keep.root.appendingPathComponent("y.wav")
        try? Recorder.writeWAV(x, to: fx); r.noteDiskFile(x, fx)
        try? Recorder.writeWAV(y, to: fy); r.noteDiskFile(y, fy)
        let xBytes = bytes(fx), yBytes = bytes(fy)
        func join(_ name: String) -> (URL, [String: Any]) {
            let o = Keep.root.appendingPathComponent(name)
            return (o, Stitch.wav([fx, fy], replacing: r.changedTakes(for: [fx, fy]), to: o, gapMs: 0))
        }
        let plain = join("plain.wav")
        check("door export of unchanged takes uses the files", plain.1["from_app"] == nil && samples(plain.0) == samples(fx) + samples(fy))
        let key = r.exportKey
        r.normalize(x)
        let norm = join("norm.wav"), s = samples(norm.0)
        let half = Array(s.prefix(x.frames))
        check("door export after NORMALIZE holds the normalised take", (norm.1["from_app"] as? [String]) == [fx.path] && half.count == x.frames && abs(Level.db(half.reduce(0) { max($0, abs($1)) }) + 1) < 0.001 && Array(s.suffix(y.frames)) == samples(fy))
        check("the files on the disk were not touched", bytes(fx) == xBytes && bytes(fy) == yBytes && r.exportKey != key)
        let win = Keep.root.appendingPathComponent("window.wav")
        try? r.writeExport(to: win)
        check("the window's export holds what the takes hold now", samples(win) == s)
        let drag = r.dragFile()
        check("the dragged file too", drag.map { samples($0) == s } ?? false)
        r.undoNormalize(x)
        let back = join("back.wav")
        check("after undo the export is the original again", back.1["from_app"] == nil && bytes(back.0) == bytes(plain.0))
        r.normalize(x)
        try? Data(yBytes).write(to: fx)                                     // someone else rewrote the file
        try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: fx.path)
        check("a file changed by someone else is used as it is", r.changedTakes(for: [fx, fy]).isEmpty)
        let nl = bits(x.l)
        r.remove(x); Keep.queue.sync {}
        let kept = ((try? FileManager.default.contentsOfDirectory(atPath: Keep.root.appendingPathComponent("Removed takes").path)) ?? []).sorted()
        check("removing a normalised take keeps both sounds: \(kept)", kept.count == 2 && kept.contains { $0.hasSuffix("(original).wav") })
        r.undoRemove(); r.undoNormalize(x)
        check("and both undos give the original back", r.takes.first?.id == x.id && bits(x.l) != nl && Level.samplePeak(x.l, x.r) < Level.target)
    }
}

extension ListTest {
    /// v29: takes of one group under one row, and the keyboard. Muted: nothing is played, nothing recorded.
    static func groupTests(_ dir: URL, _ check: (String, Bool) -> Void) {
        Keep.root = dir.appendingPathComponent("v29")
        let r = Recorder(live: false)
        r.muted = true
        func ids() -> [Int] { r.takes.map { $0.id } }
        func out() -> [Int] { r.toExport.map { $0.id } }
        func order() -> String { r.lines.map { $0.id }.joined(separator: " ") }
        let a = r.addTestTake(seconds: 1), b = r.addTestTake(seconds: 1.1, group: "S1"), c = r.addTestTake(seconds: 1.2, group: "S2"),
            d = r.addTestTake(seconds: 1.3, group: "S1")
        check("takes of a group are one row, numbered: \(order())", order() == "t1 g-S1 g-S2 bar" && ids() == [a.id, b.id, d.id, c.id] && b.takeNo == 1 && d.takeNo == 2)
        check("the newest take is the chosen one; export takes one per row", out() == [a.id, d.id, c.id] && abs(r.exportSeconds - 3.5) < 0.001)
        check("takes.select chooses", r.select(group: "S1", number: 1)?.id == b.id && out() == [a.id, b.id, c.id])
        check("takes.select of an unknown take changes nothing", r.select(group: "S1", number: 9) == nil && r.select(group: "nope", number: 1) == nil && out() == [a.id, b.id, c.id])
        let joined = Keep.root.appendingPathComponent("g.wav")
        try? FileManager.default.createDirectory(at: Keep.root, withIntermediateDirectories: true)
        try? r.writeExport(to: joined)
        check("the export file holds the chosen takes", Int((try? AVAudioFile(forReading: joined))?.length ?? -1) == a.frames + b.frames + c.frames)
        r.moveLine("g-S1", to: 0)
        check("a group row moves as a whole: \(order())", order() == "g-S1 t1 g-S2 bar" && ids() == [b.id, d.id, a.id, c.id])
        r.moveLine("bar", to: 1)
        check("the bar counts rows", out() == [b.id])
        r.remove(b); Keep.queue.sync {}
        check("X on a group row removes the chosen take only", order() == "g-S1 bar t1 g-S2" && ids() == [d.id, a.id, c.id] && out() == [d.id] && r.removed.count == 1)
        r.undoRemove()
        check("undo puts it back into the group, chosen", ids() == [b.id, d.id, a.id, c.id] && out() == [b.id] && order() == "g-S1 bar t1 g-S2")
        r.remove(b); r.remove(d); Keep.queue.sync {}
        check("the last take of a group takes the row with it: \(order())", order() == "bar t1 g-S2")
        r.undoRemove(); r.undoRemove()
        check("two undos give the row back: \(order())", order() == "g-S1 bar t1 g-S2" && ids() == [b.id, d.id, a.id, c.id])
        r.moveLine("bar", to: 99)
        r.toggleCollapse(r.shown(r.rows[0]))
        check("a group row folds as a whole", b.collapsed && d.collapsed && !a.collapsed)
        // the keyboard
        func press(_ code: UInt16, _ ch: String = "", shift: Bool = false, option: Bool = false, command: Bool = false) -> Bool {
            r.keyDown(code: code, chars: ch, shift: shift, option: option, command: command, control: false)
        }
        r.focus = nil
        _ = press(125)
        check("down arrow focuses the first row", r.focus == "g-S1")
        _ = press(125); _ = press(126)
        check("down and up move the focus", r.focus == "g-S1")
        _ = press(123); let left = r.focusedTake?.id
        _ = press(124)
        check("left and right change the take of the group", left == b.id && r.focusedTake?.id == d.id)
        _ = press(49)
        check("Space plays the focused take", r.playingID == d.id)
        _ = press(49)
        check("Space pauses", r.playingID == nil)
        _ = press(45, "n")
        check("N normalizes the focused take only", d.normalized && !b.normalized && !a.normalized)
        _ = press(45, "n", shift: true)
        check("shift N undoes it", !d.normalized)
        _ = press(51)
        check("Delete removes the focused take", !ids().contains(d.id) && ids().contains(b.id))
        _ = press(6, "z", command: true)
        check("command Z brings it back", ids().contains(d.id) && r.focusedTake?.id == d.id)
        _ = press(125, option: true)
        check("option down moves the row: \(order())", order() == "t1 g-S1 g-S2 bar")
        _ = press(8, "c")
        check("C unfolds the row", !d.collapsed && !b.collapsed)
        check("a letter that is not ours is passed on", !press(12, "q") && !press(12, "q", command: true))
        r.remote = "Teleprompter"
        _ = press(15, "r"); _ = press(49); _ = press(49); _ = press(36); r.toggleRecord()
        check("remote mode: no key records", r.keyRecords == 0 && !r.recording)
        r.remote = nil
        _ = press(15, "r")
        check("outside remote mode R records", r.keyRecords == 1)
        // the key line says what works now
        func keys(_ rec: Bool = false) -> String { r.keyHints(recording: rec).map { $0.key }.joined(separator: " ") }
        let grouped = r.rows.first { $0.takes.count > 1 }!, single = r.rows.first { $0.takes.count == 1 }!
        r.removed = []; r.pause()
        r.focus = grouped.key
        check("keys on a grouped row: \(keys())", keys() == "Space ↑↓ ←→ ↩ N ⌫ ⌥↑↓ S E ⇧C R A")
        r.focus = single.key
        check("keys on a single take: \(keys())", keys() == "Space ↑↓ ↩ N ⌫ ⌥↑↓ S E ⇧C R A")
        r.focus = "bar"
        check("keys on the export bar: \(keys())", keys() == "Space ↑↓ ⌥↑↓ ↩ ⇧C R A")
        r.focus = single.key; r.play(r.shown(single))
        check("keys while playing start with Space pause", r.keyHints().first == KeyHint(key: "Space", word: "pause"))
        r.pause()
        check("keys while recording: \(keys(true))", keys(true) == "R ↑↓ ↩ N ⌫ ⌥↑↓ ⇧C")
        r.remote = "Teleprompter"
        check("keys in remote mode offer no recording: \(keys())", !r.keyHints().contains { $0.key == "R" || $0.key == "A" } && !r.keyHints(recording: true).contains { $0.key == "R" })
        r.remote = nil
        let held = r.takes; r.takes = []; r.focus = nil
        check("keys with no takes: \(keys())", keys() == "R A")
        r.takes = held
        // what the door reads
        let tag = TakeTag(["group": " EP00_S1 ", "take": 3, "something_new": ["x": 1]])
        check("record.input reads group and take and ignores the rest", tag.group == "EP00_S1" && tag.number == 3)
        let none = TakeTag(["group": "", "take": 3]), wrong = TakeTag(["group": 7, "take": "x"])
        check("an empty or wrong group is no group", none.group == nil && none.number == nil && wrong.group == nil)
        r.nextTag = TakeTag(["group": "S1", "take": 7])
        let e = r.addTestTake(seconds: 1, group: r.nextTag?.group); e.takeNo = r.nextTag?.number
        check("a new take of a group joins its row and is chosen", r.rows.first { $0.name == "S1" }?.takes.count == 3 && r.shown(r.rows.first { $0.name == "S1" }!).id == e.id && r.select(group: "S1", number: 7)?.id == e.id)
    }
}

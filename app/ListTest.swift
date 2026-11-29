// --list-test <folder> (v26): reorder, the export bar, remove and undo, collapse and the dragged file, on generated takes.
// Everything it writes goes into the folder given. No sound is played, no window, no device is opened.
import Foundation
import CoreGraphics
import AVFoundation

enum ListTest {
    static func run(_ dir: URL) -> Bool {
        Keep.root = dir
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
        print(good ? "ALL PASSED" : "SOMETHING FAILED")
        return good
    }
}

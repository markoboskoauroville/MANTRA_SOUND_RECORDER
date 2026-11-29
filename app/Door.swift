// THE DOOR: the Star API functions of Sound Recorder (Mantra), JSON over HTTP on 127.0.0.1:8869, reached through
// STAR_API (`star fn "sound recorder" record.suno '{"out":"..."}'` or POST :8863/apps/sound recorder/fn/record.suno).
// Task 89, 10.11.2026 (Marko: "We are developing API always for my Star app, which include new functions to record sound
// from browser or whatever is happening"). Functions: record.app, record.suno, record.status, record.stop, permissions.
// v13 (10.11.2026, task 99): the Chrome channel. The extension Chrome Suno Controller (repo CHROME_SUNO_CONTROLLER) polls
// chrome.poll once a second; sunoctl / Claude put commands in with chrome.send and read them back with chrome.result.
// v20 (29.11.2026, Teleprompter (Mantra) rig): record.input (an input device by name), hold_voice, and record.app of a
// process-tap app (Blue Cat's PatchWork) no longer asks for Screen Recording.
import Foundation
import Network
import AppKit

final class Door {
    static let shared = Door()
    static let port: UInt16 = 8869
    private var listener: NWListener?
    private let q = DispatchQueue(label: "door")
    // the job in progress or the last one
    private var job: [String: Any] = ["state": "idle"]
    private let lock = NSLock()
    private func setJob(_ k: String, _ v: Any) { lock.lock(); job[k] = v; lock.unlock() }
    private func getJob() -> [String: Any] { lock.lock(); defer { lock.unlock() }; return job }
    private var session: SunoSession?
    /// v24: a take of the door is running (from the answer to record.* until its file is written)
    var busy: Bool { (getJob()["state"] as? String) == "recording" }
    func cancelJob() { session?.cancel = true }
    /// v24: the calls that say the remote controller is alive (the Chrome extension's chrome.* polls are not)
    private static let signs: Set<String> = ["remote.on", "record.input", "record.app", "record.suno", "record.status", "record.stop", "takes.export", "takes.select", "takes.list"]
    // v13: the Chrome channel (commands for the extension, its replies, its last heartbeat)
    private var cq: [[String: Any]] = []
    private var results: [String: [String: Any]] = [:]
    private var chromeState: [String: Any] = [:]
    private var chromeSeen: Date?
    private var nextId = 1

    func start() {
        guard listener == nil, let l = try? NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: Door.port)!) else { return }
        l.newConnectionHandler = { [weak self] c in self?.handle(c) }
        l.start(queue: q); listener = l
        // the registry the Star API reads
        let dir = NSHomeDirectory() + "/.config/star-fns"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let reg: [String: Any] = ["app": "Sound Recorder (Mantra)", "port": Int(Door.port),
            "functions": ["record.app": "{bundle, out, gain_db?, seconds?, hold_voice?, group?, take?} record one app's sound (process tap, or ScreenCaptureKit for Firefox); stops at seconds or record.stop",
                          "record.suno": "{out, url?} record the song playing in Suno in Firefox, from its start to its end, one WAV; returns at once, see record.status",
                          "record.input": "{device, out, seconds?, hold_voice? (default true), group?, take? (v29: takes of one group are one row)} (v20) one take from an input device chosen by a part of its name; the input chosen before comes back afterwards",
                          "record.status": "{} recording?, elapsed, left, title, duration, file, last result, remote (v24), controller",
                          "remote.on": "{controller, bundle?, device?} (v24) remote mode: compact window, local record off, his input comes back at the end; ends by remote.off, the controller quitting, or 60 s without a record.* / takes.export / remote.on call",
                          "remote.off": "{} (v24) ends remote mode",
                          "takes.export": "{paths, out, gap_ms?} (v24) joins WAV files in order, bytes unchanged; same rate/channels/format required; out must not exist. v27: a take in the list normalised since its file was written is exported as it is now (reply from_app), the file untouched",
                          "record.stop": "{} stop and save the take now",
                          "takes.select": "{group, take} (v29) the take of a group the window shows, plays and exports",
                          "takes.list": "{group?} (v29) the takes in the list in order: id, group, take, seconds, selected, normalized, files; export: the ids EXPORT would join", "permissions": "{} granted / missing permissions",
                          "chrome.send": "{cmd, args} a command for the Chrome Suno Controller extension (state, list, open, play, pause, record, create); returns id",
                          "chrome.result": "{id} the extension's answer, or pending",
                          "chrome.state": "{} the extension's last heartbeat (page, player) and its age",
                          "chrome.poll": "{state} (the extension) heartbeat; returns the waiting commands",
                          "chrome.reply": "{id, result} (the extension) the answer to a command"]]
        if let d = try? JSONSerialization.data(withJSONObject: reg, options: [.prettyPrinted]) { try? d.write(to: URL(fileURLWithPath: dir + "/sound-recorder.json")) }
    }

    private func handle(_ c: NWConnection) {
        c.start(queue: q)
        read(c, Data())
    }
    /// reads until the head is in and the body has its Content-Length (lyrics can be longer than one packet)
    private func read(_ c: NWConnection, _ acc: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 262144) { [weak self] data, _, done, err in
            guard let self = self else { c.cancel(); return }
            var buf = acc; if let d = data { buf.append(d) }
            if let r = buf.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buf[..<r.lowerBound], as: UTF8.self)
                let len = head.components(separatedBy: "\r\n").first(where: { $0.lowercased().hasPrefix("content-length:") })
                    .flatMap { Int($0.split(separator: ":")[1].trimmingCharacters(in: .whitespaces)) } ?? 0
                if buf.count - r.upperBound >= len || done || err != nil { self.answer(c, head, Data(buf[r.upperBound...])); return }
            } else if done || err != nil || buf.count > 1_000_000 { c.cancel(); return }
            self.read(c, buf)
        }
    }
    private func answer(_ c: NWConnection, _ head: String, _ body: Data) {
        let first = head.components(separatedBy: "\r\n").first ?? ""
        let parts = first.split(separator: " ")
        let method = parts.first.map(String.init) ?? "GET"
        let path = parts.dropFirst().first.map(String.init) ?? "/"
        let cors = "Access-Control-Allow-Origin: *\r\nAccess-Control-Allow-Methods: POST, GET, OPTIONS\r\nAccess-Control-Allow-Headers: Content-Type\r\nAccess-Control-Allow-Private-Network: true\r\n"
        if method == "OPTIONS" {
            let h = "HTTP/1.1 204 No Content\r\n\(cors)Content-Length: 0\r\nConnection: close\r\n\r\n"
            c.send(content: Data(h.utf8), completion: .contentProcessed { _ in c.cancel() }); return
        }
        let args = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        let fn = path.hasPrefix("/fn/") ? String(path.dropFirst(4)) : String(path.dropFirst())
        let out = self.call(fn, args)
        let json = (try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted])) ?? Data("{}".utf8)
        let h = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n\(cors)Content-Length: \(json.count)\r\nConnection: close\r\n\r\n"
        c.send(content: Data(h.utf8) + json, completion: .contentProcessed { _ in c.cancel() })
    }

    private func expand(_ p: String) -> URL { URL(fileURLWithPath: (p as NSString).expandingTildeInPath) }
    private func main<T>(_ f: () -> T) -> T { DispatchQueue.main.sync(execute: f) }

    func call(_ fn: String, _ a: [String: Any]) -> [String: Any] {
        if Door.signs.contains(fn) { main { REC.remoteCalled() } }
        switch fn {
        case "remote.on":
            guard let who = a["controller"] as? String, !who.trimmingCharacters(in: .whitespaces).isEmpty else { return ["ok": false, "message": "controller (the controlling app's name) is required"] }
            let device = a["device"] as? String ?? ""
            return main { () -> [String: Any] in
                if let why = REC.remoteOn(controller: who, bundle: a["bundle"] as? String) { return ["ok": false, "remote": REC.remote != nil, "message": why] }
                var out: [String: Any] = ["ok": true, "remote": true, "controller": who, "timeout_s": Int(Recorder.remoteTimeout), "watching_app": REC.remoteHadApp]
                if !device.isEmpty && !REC.recording { out["device_found"] = REC.chooseInput(named: device) }
                out["input"] = REC.inputName
                return out
            }
        case "remote.off":
            main { REC.remoteOff() }
            return ["ok": true, "remote": false]
        case "takes.select":
            guard let g = a["group"] as? String, let n = (a["take"] as? NSNumber)?.intValue else { return ["ok": false, "message": "group (string) and take (whole number) are required"] }
            return main { () -> [String: Any] in
                guard let t = REC.select(group: g, number: n) else { return ["ok": false, "message": "no take \(n) of group \(g) in the list"] }
                return ["ok": true, "group": g, "take": n, "id": t.id, "takes": REC.takes.filter { $0.group == g }.count, "seconds": (t.seconds * 100).rounded() / 100]
            }
        case "takes.list":
            let only = a["group"] as? String
            return main { () -> [String: Any] in
                let list: [[String: Any]] = REC.rows.flatMap { row -> [[String: Any]] in
                    let chosenID = REC.shown(row).id
                    return row.takes.filter { only == nil || $0.group == only }.map { t -> [String: Any] in
                        var d: [String: Any] = ["id": t.id, "seconds": (t.seconds * 100).rounded() / 100, "selected": t.id == chosenID,
                                                "normalized": t.normalized, "files": t.disk.keys.sorted()]
                        if let g = t.group { d["group"] = g; d["take"] = t.takeNo ?? t.id }
                        return d
                    }
                }
                return ["ok": true, "takes": list, "export": REC.toExport.map { $0.id }]
            }
        case "takes.export":
            guard let paths = a["paths"] as? [String], !paths.isEmpty else { return ["ok": false, "message": "paths (WAV files, in order) is required"] }
            guard let out = a["out"] as? String, !out.isEmpty else { return ["ok": false, "message": "out (file path) is required"] }
            if a["gap_ms"] != nil && !(a["gap_ms"] is NSNumber) { return ["ok": false, "message": "gap_ms must be a whole number"] }
            let files = paths.map { expand($0) }
            let changed = main { REC.changedTakes(for: files) }           // v27: a take normalised since its file was written
            return Stitch.wav(files, replacing: changed, to: expand(out), gapMs: (a["gap_ms"] as? NSNumber)?.intValue ?? 0)
        case "permissions":
            var granted: [String] = [], missing: [String] = []
            for p in ["Screen Recording", "Microphone"] { (Permissions.allowed(p) ? { granted.append(p) } : { missing.append(p) })() }
            return ["ok": true, "granted": granted, "missing": missing]
        case "chrome.send":
            guard let cmd = a["cmd"] as? String else { return ["ok": false, "message": "cmd is required"] }
            lock.lock(); let id = "c\(nextId)"; nextId += 1
            cq.append(["id": id, "cmd": cmd, "args": a["args"] ?? [String: Any]()]); lock.unlock()
            let age = chromeSeen.map { Date().timeIntervalSince($0) } ?? 9999
            return ["ok": true, "id": id, "extension_seen_s": (age * 10).rounded() / 10,
                    "message": age < 5 ? "queued" : "queued, but the extension has not polled for \(Int(age)) s (is Chrome open with Chrome Suno Controller?)"]
        case "chrome.poll":
            lock.lock(); chromeSeen = Date(); if let st = a["state"] as? [String: Any] { chromeState = st }
            let out = cq; cq = []; lock.unlock()
            return ["ok": true, "commands": out]
        case "chrome.reply":
            guard let id = a["id"] as? String else { return ["ok": false, "message": "id is required"] }
            lock.lock(); results[id] = (a["result"] as? [String: Any]) ?? ["value": a["result"] ?? NSNull()]; lock.unlock()
            return ["ok": true]
        case "chrome.result":
            guard let id = a["id"] as? String else { return ["ok": false, "message": "id is required"] }
            lock.lock(); let r = results[id]; lock.unlock()
            return r.map { ["ok": true, "done": true, "result": $0] } ?? ["ok": true, "done": false, "message": "pending"]
        case "chrome.state":
            lock.lock(); defer { lock.unlock() }
            let age = chromeSeen.map { Date().timeIntervalSince($0) } ?? -1
            return ["ok": true, "connected": age >= 0 && age < 5, "seen_s": (age * 10).rounded() / 10, "state": chromeState]
        case "record.status":
            let j = getJob()
            let rec = main { REC.recording }, el = main { REC.elapsedNow }
            let who = main { REC.remote }
            var r: [String: Any] = ["ok": true, "recording": rec, "elapsed": (el * 10).rounded() / 10, "job": j, "remote": who != nil]
            if let w = who { r["controller"] = w }
            if let s = session, s.lastDuration > 0 { r["duration"] = s.lastDuration; r["left"] = max(0, s.lastDuration - el) }
            return r
        case "record.stop":
            guard main({ REC.recording }) else { return ["ok": false, "message": "not recording"] }
            session?.cancel = true
            return ["ok": true, "message": "stopping; see record.status"]
        case "record.app", "record.suno", "record.input":
            guard !main({ REC.recording }), (getJob()["state"] as? String) != "recording" else { return ["ok": false, "message": "already recording"] }
            let bundle = (a["bundle"] as? String) ?? "org.mozilla.firefox"
            // v20: a process tap (any app CoreAudio sees, e.g. Blue Cat's PatchWork) needs System Audio Recording, not Screen Recording
            let needsScreen = fn == "record.suno" || (fn == "record.app" && !ProcTap.preferred(bundle))
            guard !needsScreen || Permissions.allowed("Screen Recording") else { return ["ok": false, "message": "Screen Recording is not allowed for Sound Recorder (Mantra)", "missing": ["Screen Recording"]] }
            if fn == "record.input" && (a["device"] as? String ?? "").isEmpty { return ["ok": false, "message": "device (a part of the input device's name) is required"] }
            guard let out = a["out"] as? String else { return ["ok": false, "message": "out (file path) is required"] }
            // v20: hold_voice writes ~/.voice/recording.flag for the whole take, so the voice engine keeps quiet (a microphone take)
            let holdVoice = (a["hold_voice"] as? Bool) ?? (fn == "record.input")
            let gain = (a["gain_db"] as? Double) ?? -3
            main { REC.appGain = Float(pow(10, gain / 20)) }
            let url = expand(out)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let started = Date()
            lock.lock(); job = [:]; lock.unlock()          // v13: a fresh job, no notes or errors left from the last take
            setJob("state", "recording"); setJob("file", url.path); setJob("kind", fn); setJob("started", ISO8601DateFormatter().string(from: started))
            let sess = SunoSession(REC); session = sess
            let secs = a["seconds"] as? Double
            let song = a["url"] as? String
            let trim = (a["trim"] as? Bool) ?? false
            let tag = TakeTag(a)                                  // v29: group and take, for record.input and record.app
            if fn != "record.suno" {
                main { REC.nextTag = tag }
                if let g = tag.group { setJob("group", g); if let n = tag.number { setJob("take", n) } }
            }
            DispatchQueue.global().async {
                var take: Take?
                if fn == "record.suno" {
                    if let u = song { _ = Firefox.run(["-t", "suno", "open", u], timeout: 60); Thread.sleep(forTimeInterval: 2) }
                    take = (a["wait_for_play"] as? Bool == true ? sess.recordWhenPressed : { sess.recordSong(log: $0) })({ [weak self] m in self?.setJob("note", m) })
                    _ = 0 // { [weak self] m in self?.setJob("note", m) })
                    self.setJob("title", Firefox.probe().title)
                } else if fn == "record.input" {
                    if holdVoice { RecordingFlag.set(true) }
                    take = sess.recordInput(device: a["device"] as? String ?? "", seconds: secs)
                    if holdVoice { RecordingFlag.set(false) }
                } else {
                    if holdVoice { RecordingFlag.set(true) }
                    take = sess.recordApp(bundle: bundle, seconds: secs)
                    if holdVoice { RecordingFlag.set(false) }
                }
                self.main { REC.nextTag = nil }                    // a take that never started leaves no tag behind
                if trim, let t0 = take { take = Door.trimmed(t0) }
                guard let t = take else {
                    self.setJob("state", "failed"); self.setJob("error", sess.failure ?? self.main { REC.error ?? REC.appNote ?? "no take" })
                    self.setJob("action", "record again: the partial take was deleted")
                    try? FileManager.default.removeItem(at: url); return }
                do {
                    try Recorder.writeWAV(t, to: url)
                    self.main { REC.noteDiskFile(t, url) }
                    var peak: Float = 0
                    for i in 0..<t.frames { peak = max(peak, abs(t.l[i]), abs(t.r[i])) }
                    if let g = t.group { self.setJob("group", g); self.setJob("take", t.takeNo ?? t.id) }
                    self.setJob("id", t.id)
                    self.setJob("state", "done"); self.setJob("seconds", (t.seconds * 100).rounded() / 100)
                    self.setJob("peak_dbfs", (20 * log10(Double(max(peak, 0.00001))) * 10).rounded() / 10)
                    self.setJob("suno_duration", sess.lastDuration)
                } catch { self.setJob("state", "failed"); self.setJob("error", "save failed: \(error)") }
            }
            return ["ok": true, "message": "recording started; poll record.status", "file": url.path]
        default:
            return ["ok": false, "message": "functions: record.app record.suno record.input record.status record.stop remote.on remote.off takes.export takes.select takes.list permissions chrome.send chrome.result chrome.state chrome.poll chrome.reply"]
        }
    }
}

extension Door {
    /// v13: the digital silence before the first sound and after the last one cut off (below -70 dBFS), 50 ms kept each side
    static func trimmed(_ t: Take) -> Take {
        let th: Float = 0.000316, n = t.frames
        var a = 0; while a < n && abs(t.l[a]) < th && abs(t.r[a]) < th { a += 1 }
        var b = n - 1; while b > a && abs(t.l[b]) < th && abs(t.r[b]) < th { b -= 1 }
        if a >= b { return t }
        let pad = Int(t.rate * 0.05)
        let s = max(0, a - pad), e = min(n, b + 1 + pad)
        t.l = Array(t.l[s..<e]); t.r = Array(t.r[s..<e])
        t.peaks = Level.peaks(t.l, t.r)          // v27: the waveform (and a click on it) matches the trimmed sound
        return t
    }
}

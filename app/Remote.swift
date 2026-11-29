// REMOTE MODE (v24, 29.11.2026, Marko: "Since this application is in the remote mode, then the record button, local one,
// is disabled. Everything is recorded and triggered from the remote app ... When I'm in remote controlling mode, I don't
// see app recorder. I don't see Suno. I see only what I need.").
// A controller (Teleprompter) calls remote.on at the door. The window turns compact (input, output, level, takes, EXPORT),
// the local record key and auto gain are off, the controller's record.input / record.app choose the input without
// saving it, and his own input comes back when remote mode ends: remote.off, the controller's app quit, or no call from
// it for 60 s. A running recording is never cut by this; if the controller is lost during one, the record key stops it.
import AppKit

extension Recorder {
    static let remoteTimeout: TimeInterval = 60

    /// the controller's app: by bundle id when given, else any other app whose name contains the controller's name
    private func controllerRunning(_ name: String) -> Bool {
        let me = ProcessInfo.processInfo.processIdentifier
        return NSWorkspace.shared.runningApplications.contains { a in
            if a.isTerminated || a.processIdentifier == me { return false }
            if let b = remoteBundle { return a.bundleIdentifier == b }
            return a.localizedName?.localizedCaseInsensitiveContains(name) ?? false
        }
    }

    /// nil: remote mode is on; otherwise why not
    func remoteOn(controller: String, bundle: String?) -> String? {
        if recording && !Door.shared.busy { return "a recording started in the window is running" }
        stopAutoGain()
        remoteBundle = bundle
        remoteHadApp = controllerRunning(controller)
        remoteCall = Date(); remoteIdle = Date(); restorePending = false
        remoteLost = false
        remote = controller
        if remoteActivity == nil {
            remoteActivity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "remote mode")
        }
        return nil
    }

    func remoteCalled() { if remote != nil { remoteCall = Date(); remoteLost = false } }

    func remoteOff() {
        guard remote != nil else { return }
        remote = nil; remoteLost = false
        if let a = remoteActivity { ProcessInfo.processInfo.endActivity(a); remoteActivity = nil }
        restorePending = true
        restoreInput()
    }

    /// his own input and app choice again, once nothing records
    func restoreInput() {
        guard restorePending, remote == nil, !recording, !Door.shared.busy else { return }
        restorePending = false
        let d = UserDefaults.standard
        let choice = d.string(forKey: "appChoice")
        if let s = d.string(forKey: "input") { chooseInput(pick(s, inputs.filter { $0.id != 0 }, Devices.defaultDevice(input: true)), save: false) }
        if let c = choice { setAppChoice(c) }
    }

    /// once a second
    func remoteCheck() {
        guard let c = remote else { restoreInput(); return }
        let now = Date()
        let gone = remoteHadApp && !controllerRunning(c)
        let lost = gone || now.timeIntervalSince(remoteCall) > Self.remoteTimeout
        if recording || Door.shared.busy {                       // never cut; the clock starts again after the take
            remoteIdle = now
            if lost != remoteLost { remoteLost = lost }
            return
        }
        if gone || now.timeIntervalSince(max(remoteCall, remoteIdle)) > Self.remoteTimeout { remoteOff() }
    }
}

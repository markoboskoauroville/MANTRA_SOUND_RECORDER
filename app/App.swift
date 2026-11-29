// Sound Recorder (Mantra): record, play, see the waveform; the take is gone when the app quits.
//
// Marko, 31.10.2026: "SoundSource which is now open on the screen should be user interface for audio input and audio
// output and audio input and audio output VU meters. And overall look." So the window is SoundSource's: a dark
// ground, rounded panels, an Output row and a green Input row, each with its meter and its device menu.
import SwiftUI
import AppKit

let VERSION = 29
let RELEASES = URL(string: "https://github.com/markoboskoauroville/MANTRA_SOUND_RECORDER/releases/latest")!

enum Ink {
    static func hex(_ v: UInt32) -> Color {
        Color(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }
    static let ground = hex(0x1F1F20)     // SoundSource's window
    static let panel = hex(0x2A2A2B)      // its rounded sections
    static let line = hex(0x3A3A3C)
    static let rowGrey = hex(0x353536)    // the Output row
    static let rowGreen = hex(0x346A47)   // the Input row, green as SoundSource's
    static let tile = hex(0x48484A)
    static let well = hex(0x161617)       // under the meters and the waveform
    static let text = hex(0xECECEC)
    static let dim = hex(0x9A9A9E)
    static let green = hex(0x33D17A)      // CAMERA: on
    static let grey = hex(0x7A8087)       // off
    static let amber = hex(0xE8A33D)      // warning
    static let dark = hex(0x33383E)       // cannot act
    static let red = hex(0xFF3B30)        // recording
    static let ring = hex(0xC8CDD2)
}

func clock(_ s: Double) -> String {
    let t = max(0, s)
    return String(format: "%d:%04.1f", Int(t) / 60, t.truncatingRemainder(dividingBy: 60))
}

// ---------------------------------------------------------------- the window
struct Root: View {
    @ObservedObject var r: Recorder
    @State private var missing = Permissions.missing
    @State private var contentHeight: CGFloat = 0
    let margin: CGFloat = 14

    func checkPermissions() {
        let m = Permissions.missing
        if m != missing {
            let screen = missing.contains("Screen Recording") && Permissions.allowed("Screen Recording")
            missing = m; r.permissionsChanged()
            if screen { r.screenGranted() }
        }
    }

    var body: some View {
        // v25: the top row (and the remote line) stay put; only the page under them scrolls, never under the traffic lights
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                TopRow(missing: missing)
                if let c = r.remote {
                    Text("REMOTE: \(c) records. " + (r.remoteLost ? "It is not answering: the record key stops the take." : "The record key here is off."))
                        .font(.system(size: 12, weight: .bold)).foregroundStyle(Ink.amber)
                        .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("remote")
                }
            }
            .padding(.horizontal, margin)
            GeometryReader { g in
                ScrollViewReader { sv in
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 12) {
                            DevicesPanel(r: r)
                            if r.remote == nil { AppRecorderPanel(r: r) }          // v24: remote mode shows only what is needed
                            TakesPanel(r: r)
                            Footer()
                        }
                        // v6: the page leaves room for the scroll bar while there is one, so nothing goes under it
                        .frame(width: max(0, g.size.width - 2 * margin - (contentHeight > g.size.height + 0.5 ? Scroller.width : 0)),
                               alignment: .leading)
                        .padding(.horizontal, margin).padding(.bottom, margin)
                        .background(GeometryReader { c in Color.clear.preference(key: ContentHeight.self, value: c.size.height) })
                        .background(Scroller())
                    }
                    .onPreferenceChange(ContentHeight.self) { contentHeight = $0 }
                    .onChange(of: r.takes.count) { withAnimation { sv.scrollTo(r.remote == nil ? "next" : "export-row", anchor: .bottom) } }
                    .onChange(of: r.recording) { if r.recording { withAnimation { sv.scrollTo("next", anchor: .bottom) } } }
                    .onChange(of: r.focus) { if let f = r.focus, r.dragging == nil { sv.scrollTo(f) } }
                }
            }
            KeyLine(r: r).padding(.horizontal, margin).padding(.bottom, 7)       // v29: the working keys, always on screen
        }
        .ignoresSafeArea(.container, edges: .top)          // the top row sits in the hidden title bar, beside the traffic lights
        .background(Ink.ground)
        .frame(minWidth: 600, idealWidth: 720, maxWidth: .infinity, minHeight: r.remote == nil ? 520 : Compact.height, idealHeight: 540, maxHeight: .infinity)
        .onChange(of: r.remote != nil) { Compact.set(r.remote != nil) }
        .environment(\.colorScheme, .dark)
        // v18: a permission granted while the app runs is used at once: checked every second, and when the app is brought to the front
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in checkPermissions() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in checkPermissions() }
        .onAppear { Permissions.askAtStart() }
    }
}

// v6 (Marko, 31.10.2026: "build in a scrolling bar for this application if waveforms or other user interface parts are
// going out of the user interface"): the window's scroll view gets a real, always-drawn scroll bar (the legacy style,
// not the overlay one that macOS hides until a trackpad scrolls), shown only while the page is taller than the window.
struct Scroller: NSViewRepresentable {
    static let width = NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
    func makeNSView(context: Context) -> NSView { let v = NSView(); DispatchQueue.main.async { Self.apply(v) }; return v }
    func updateNSView(_ v: NSView, context: Context) { DispatchQueue.main.async { Self.apply(v) } }
    static func apply(_ v: NSView) {
        guard let s = v.enclosingScrollView else { return }
        s.hasVerticalScroller = true
        s.autohidesScrollers = true
        if s.scrollerStyle != .legacy { s.scrollerStyle = .legacy }
        s.verticalScroller?.knobStyle = .light
    }
}

struct ContentHeight: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// v24: the window made short for remote mode (its top edge stays), and its height given back afterwards
enum Compact {
    static let height: CGFloat = 440
    private static var before: CGFloat?
    static func set(_ on: Bool) {
        DispatchQueue.main.async {
            guard let w = NSApp.windows.first(where: { $0.isVisible && $0.title.hasPrefix("Sound Recorder (Mantra)") }) else { return }
            var f = w.frame
            let h: CGFloat
            if on { if before == nil { before = f.height }; h = min(f.height, 580) }
            else { guard let b = before else { return }; before = nil; h = b }
            f.origin.y += f.height - h; f.size.height = h
            w.setFrame(f, display: true, animate: false)
        }
    }
}

/// the name, TOP, PERMISSIONS while one is missing, ✕ quits (v20; MANTRA_MANIFEST swift-apps.md, no-on-off-button.md)
struct TopRow: View {
    let missing: [String]
    // v2 (Marko, 31.10.2026: "add a toggle button always on top in the main user interface"): green = above every window
    @AppStorage("onTop") private var onTop = false
    var body: some View {
        ZStack {
            (Text("Sound Recorder").fontWeight(.bold) + Text(" (Mantra)").fontWeight(.regular))
                .font(.system(size: 15)).foregroundStyle(Ink.text)
            HStack(spacing: 10) {
                Spacer().frame(width: 64)                   // the traffic lights
                // v20 (no-on-off-button.md, Marko 16.11.2026): no ON / OFF any more; the ✕ (and the window's red light) quits
                Spacer()
                // v3: "Just put top" (Marko, 31.10.2026)
                Text("TOP").foregroundStyle(onTop ? Ink.green : Ink.grey)
                    .contentShape(Rectangle()).onTapGesture { onTop.toggle(); TopRow.float(onTop) }
                    .axButton("Top", id: "top", value: onTop ? "on" : "off") { onTop.toggle(); TopRow.float(onTop) }
                    .help("Always on top: green, the window stays above every other window")
                // v12: one amber button per missing permission, checked at every run; it opens exactly that pane and disappears once granted
                ForEach(missing, id: \.self) { m in
                    Text(m.uppercased()).foregroundStyle(Ink.amber)
                        .contentShape(Rectangle()).onTapGesture { Permissions.open(m) }
                        .axButton("Permission " + m, id: "permission-" + m) { Permissions.open(m) }
                        .help("\(m) is not allowed yet: a click opens its page in System Settings")
                }
                Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.grey)
                    .frame(width: 28, height: 28).contentShape(Rectangle())
                    .onTapGesture { NSApp.terminate(nil) }
                    .axButton("Quit", id: "close") { DispatchQueue.main.async { NSApp.terminate(nil) } }
                    .help("Quit Sound Recorder (Mantra): the takes in memory are gone, as always")
            }
            .font(.system(size: 12, weight: .bold, design: .monospaced))
        }
        .frame(height: 30)
        .onAppear { DispatchQueue.main.async { TopRow.float(onTop) } }
    }

    static func float(_ on: Bool) {
        for w in NSApp.windows where w.contentView is NSHostingView<Root> || w.title.hasPrefix("Sound Recorder (Mantra)") {
            w.level = on ? .floating : .normal
        }
    }
}

struct Panel<Content: View>: View {
    let title: String
    var right: AnyView = AnyView(EmptyView())
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).font(.system(size: 14, weight: .bold)).foregroundStyle(Ink.text)
                Spacer()
                right
            }
            .padding(.horizontal, 14).frame(height: 36)
            content
        }
        .background(RoundedRectangle(cornerRadius: 12).fill(Ink.panel))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Ink.line, lineWidth: 1))
    }
}

// ---------------------------------------------------------------- devices
struct DevicesPanel: View {
    @ObservedObject var r: Recorder
    var body: some View {
        Panel(title: "Devices", right: AnyView(HStack(spacing: 0) {
            Text("Level").frame(maxWidth: .infinity)
            Text("Device").frame(width: 230)
        }.font(.system(size: 11)).foregroundStyle(Ink.dim).padding(.leading, 160))) {
            DeviceRow(icon: "speaker.wave.2.fill", name: "Output", meter: r.outMeter, mono: r.recMono,
                      volume: r.sliderPos(input: false), gain: r.gainDB(input: false), onDevice: r.outOnDevice, setVolume: { r.setSlider(input: false, $0) },
                      devices: r.outputs, uid: r.outUID, enabled: true, fill: Ink.rowGrey,
                      extra: AnyView(Color.clear.frame(width: 30, height: 30))) { r.chooseOutput($0) }
            DeviceRow(icon: "mic.fill", name: "Input", meter: r.inMeter, mono: r.recMono,
                      volume: r.sliderPos(input: true), boost: r.inBoost, gain: r.gainDB(input: true), zeroAt: r.inZeroAt, onDevice: r.inOnDevice, setVolume: { r.setSlider(input: true, $0) },
                      devices: r.inputs, uid: r.menuInUID, enabled: !r.recording && r.remote == nil, fill: Ink.rowGreen,
                      extra: r.remote == nil ? AnyView(AutoGainKey(r: r)) : AnyView(Color.clear.frame(width: 30, height: 30)), iconOn: r.monitorOn,
                      iconToggle: (r.remote == nil || r.monitorOn) ? ({ withAnimation(.easeOut(duration: 0.2)) { r.toggleMonitor() } } as () -> Void) : nil) { uid in
                r.chooseInput(uid)
                if uid == Recorder.appEntryUID { UserDefaults.standard.set(true, forKey: "apprecOpen") }   // v22: show where the app is picked
            }
            if r.remote == nil {
                if r.monitorOn { MonitorRow(r: r).transition(.opacity.combined(with: .move(edge: .top))) }
                FormatRow(r: r)
            }
            if let n = r.gainNote {
                Text(n).font(.system(size: 11, design: .monospaced)).foregroundStyle(r.gain == .failed ? Ink.amber : Ink.text)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 14).padding(.top, 6)
            }
            if let n = r.restartNote {
                Text(n).font(.system(size: 11)).foregroundStyle(Ink.amber)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 14).padding(.vertical, 6)
            }
            if let n = r.appNote {
                Text(n).font(.system(size: 11)).foregroundStyle(Ink.amber).accessibilityIdentifier("app-note")
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 14).padding(.vertical, 6)
            }
            if let e = r.error {
                Text(e).font(.system(size: 11)).foregroundStyle(Ink.amber)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 14).padding(.vertical, 6)
            }
            Spacer().frame(height: 6)
        }
    }
}

/// v16: opens below the Input row while monitoring is on: the buffer (frames and ms at the input's rate), the real estimate
struct MonitorRow: View {
    @ObservedObject var r: Recorder
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                Spacer().frame(width: 28)
                Text("Monitoring buffer").font(.system(size: 13)).foregroundStyle(Ink.text)
                Spacer()
                Picker("", selection: Binding(get: { r.monitorBuf }, set: { r.setMonitorBuf($0) })) {
                    ForEach(Recorder.monitorSizes, id: \.self) { f in Text(r.bufferLabel(f)).tag(f) }
                }
                .labelsHidden().pickerStyle(.menu).frame(minWidth: 196, maxWidth: 240)
                .accessibilityLabel("Monitoring buffer")
            }
            if let i = r.monitorInfo {
                Text(i).font(.system(size: 11, design: .monospaced)).foregroundStyle(Ink.dim).padding(.leading, 40)
            }
            Text("feedback risk: use headphones").font(.system(size: 11)).foregroundStyle(Ink.amber).padding(.leading, 40)
            if let n = r.monitorNote {
                Text(n).font(.system(size: 11)).foregroundStyle(Ink.amber).fixedSize(horizontal: false, vertical: true).padding(.leading, 40)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Ink.rowGreen.opacity(0.45))
    }
}

/// v17 (Marko, 24.11.2026: "options of Sound Recorder quality, number of bits, and sample rate"): the recording format under
/// the Input row: a quality preset, the bits of the saved WAV, the input's sample rate; locked while recording.
struct FormatRow: View {
    @ObservedObject var r: Recorder
    var rates: [Double] {
        var l = r.availRates
        if r.recRate > 0 && !l.contains(r.recRate) { l.append(r.recRate); l.sort() }
        return l
    }
    func bitsLabel(_ b: Int) -> String { b == 32 ? "32 bit float" : "\(b) bit" }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Spacer().frame(width: 28)
                Text("Format").font(.system(size: 13)).foregroundStyle(Ink.text).frame(width: 62, alignment: .leading)
                Picker("", selection: Binding(get: { r.recQuality }, set: { r.setQuality($0) })) {
                    ForEach(Recorder.presets, id: \.id) { p in Text(p.name).tag(p.id) }
                    Text("Custom").tag("custom")
                }
                .labelsHidden().pickerStyle(.menu).disabled(r.recording)
                .accessibilityLabel("Quality").accessibilityIdentifier("quality")
                Picker("", selection: Binding(get: { r.recBits }, set: { r.setBits($0) })) {
                    ForEach(Recorder.bitOptions, id: \.self) { b in Text(bitsLabel(b)).tag(b) }
                }
                .labelsHidden().pickerStyle(.menu).disabled(r.recording).frame(width: 110)
                .accessibilityLabel("Bits").accessibilityIdentifier("bits")
                Picker("", selection: Binding(get: { r.recRate }, set: { r.setRate($0) })) {
                    Text("Auto (\(r.rateLabel(r.inRate)))").tag(0.0)
                    ForEach(rates, id: \.self) { x in Text(r.rateLabel(x)).tag(x) }
                }
                .labelsHidden().pickerStyle(.menu).disabled(r.recording || r.rateLocked).frame(width: 130)
                .accessibilityLabel("Sample rate").accessibilityIdentifier("rate")
                Picker("", selection: Binding(get: { r.recMono }, set: { r.setMono($0) })) {
                    Text("Stereo").tag(false)
                    Text("Mono").tag(true)
                }
                .labelsHidden().pickerStyle(.menu).disabled(r.recording).frame(width: 90)
                .accessibilityLabel("Channels").accessibilityIdentifier("channels")
            }
            Text(r.sizeText).font(.system(size: 11, design: .monospaced)).foregroundStyle(Ink.dim).padding(.leading, 40)
            if r.rateLocked {
                Text("App audio runs at its own fixed rate (\(r.rateLabel(r.inRate))): the rate menu is off.")
                    .font(.system(size: 11)).foregroundStyle(Ink.dim).padding(.leading, 40)
            }
            if let n = r.rateNote {
                Text(n).font(.system(size: 11)).foregroundStyle(Ink.amber).fixedSize(horizontal: false, vertical: true).padding(.leading, 40)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Ink.rowGreen.opacity(0.3))
    }
}

struct DeviceRow: View {
    let icon: String, name: String
    let meter: Meter
    var mono = false                                    // v19: Mono selected: one meter bar, not two
    let volume: Float
    var boost: Float = 1
    var gain: Float? = nil
    var zeroAt: Float? = nil
    let onDevice: Bool
    let setVolume: (Float) -> Void
    let devices: [Device]
    let uid: String
    let enabled: Bool
    let fill: Color
    var extra: AnyView = AnyView(EmptyView())
    var iconOn = false                                  // v16: the Input row's mic is the input-monitoring switch
    var iconToggle: (() -> Void)? = nil
    let choose: (String) -> Void

    @ViewBuilder var iconTile: some View {
        let tile = Image(systemName: icon).font(.system(size: 13)).foregroundStyle(iconOn ? Ink.ground : Ink.text)
            .frame(width: 28, height: 28).background(RoundedRectangle(cornerRadius: 7).fill(iconOn ? Ink.green : Ink.tile))
        if let t = iconToggle {
            tile.contentShape(Rectangle()).onTapGesture { t() }
                .axButton("Input monitoring", id: "monitor", value: iconOn ? "on" : "off") { t() }
                .help("Input monitoring: hear the input through the output while you record (use headphones)")
        } else { tile }
    }

    var body: some View {
        HStack(spacing: 12) {
            iconTile
            Text(name).font(.system(size: 14)).foregroundStyle(Ink.text).frame(width: 62, alignment: .leading)
            extra
            VStack(spacing: 6) {
                VolumeSlider(label: name + " volume", value: volume, zeroAt: zeroAt, set: setVolume).frame(height: 16)
                    .help(onDevice ? "The device's own volume (the volume keys move it too)" : "This device has no volume of its own: the app's gain")
                MeterView(m: meter, mono: mono).frame(height: 11)
            }
            .frame(minWidth: 80)
            VStack(alignment: .trailing, spacing: 5) {
                Text(Recorder.dbText(gain)).font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(boost > 1.001 ? Ink.amber : Ink.text)
                    .help(boost > 1.001 ? String(format: "The gain: +%.1f dB of boost on top of the volume (the slider right of the 0 dB mark, up to +32 dB)", 20 * log10(boost)) : "The gain in dB")
                Text(readout).font(.system(size: 10, design: .monospaced)).foregroundStyle(Ink.dim)
            }
            .foregroundStyle(Ink.text).frame(width: 64, alignment: .trailing)
            Picker("", selection: Binding(get: { uid }, set: { choose($0) })) {
                ForEach(devices, id: \.uid) { d in Text(d.name).tag(d.uid) }   // v22: by uid (the entries with no device share id 0)
            }
            .labelsHidden().pickerStyle(.menu).disabled(!enabled)
            .frame(minWidth: 196, maxWidth: 240)
        }
        .padding(.horizontal, 14).frame(height: 56)
        .background(fill)
    }

    var readout: String {
        let p = mono ? meter.holdM : max(meter.holdL, meter.holdR)
        return p <= -60 ? "−∞ dB" : String(format: "%.1f dB", p)
    }
}

/// SoundSource's slider: a green track up to the value, a white knob; a click or drag sets it.
struct VolumeSlider: View {
    var label = "Volume"
    let value: Float
    var zeroAt: Float? = nil                     // v11: the 0 dB mark; right of it the boost, in amber
    let set: (Float) -> Void
    var body: some View {
        GeometryReader { g in
            let knobW: CGFloat = 20, w = max(1, g.size.width - knobW)
            let x = w * CGFloat(min(max(value, 0), 1))
            ZStack(alignment: .leading) {
                Capsule().fill(Ink.well).frame(height: 5).padding(.horizontal, knobW / 2)
                if let z = zeroAt, value > z {
                    Capsule().fill(Ink.amber).frame(width: x + knobW / 2, height: 5)
                    Capsule().fill(Ink.green).frame(width: w * CGFloat(z) + knobW / 2, height: 5)
                } else {
                    Capsule().fill(Ink.green).frame(width: x + knobW / 2, height: 5)
                }
                if let z = zeroAt {
                    Rectangle().fill(Ink.text.opacity(0.7)).frame(width: 1.5, height: 13).offset(x: w * CGFloat(z) + knobW / 2)
                }
                RoundedRectangle(cornerRadius: 5).fill(Color.white).frame(width: knobW, height: 14)
                    .shadow(color: .black.opacity(0.4), radius: 1, y: 1).offset(x: x)
            }
            .frame(height: g.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in set(Float((v.location.x - knobW / 2) / w)) })
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(String(format: "%.0f %%  of the scale", value * 100))
        .accessibilityAdjustableAction { d in set(value + (d == .increment ? 0.05 : -0.05)) }
    }
}

/// Two bars, left over right (v19: one bar, the L+R mix, while Mono is selected): green to -12 dBFS, amber to -3, red above; the white tick is the held peak.
struct MeterView: View {
    let m: Meter
    var mono = false
    static func x(_ db: Float) -> CGFloat { CGFloat(min(max((db + 60) / 60, 0), 1)) }

    var body: some View {
        Canvas { c, size in
            let bars: [(Float, Float)] = mono ? [(m.m, m.holdM)] : [(m.l, m.holdL), (m.r, m.holdR)]
            let h = mono ? size.height : (size.height - 3) / 2
            for (i, (lvl, hold)) in bars.enumerated() {
                let y = CGFloat(i) * (h + 3)
                let track = CGRect(x: 0, y: y, width: size.width, height: h)
                c.fill(Path(roundedRect: track, cornerRadius: 2), with: .color(Ink.well))
                let w = size.width * Self.x(lvl)
                let zones: [(Float, Float, Color)] = [(-60, -12, Ink.green), (-12, -3, Ink.amber), (-3, 0, Ink.red)]
                for (a, b, col) in zones {
                    let x0 = size.width * Self.x(a), x1 = min(size.width * Self.x(b), w)
                    if x1 > x0 { c.fill(Path(CGRect(x: x0, y: y, width: x1 - x0, height: h)), with: .color(col)) }
                }
                if hold > -60 {
                    let hx = min(size.width - 2, size.width * Self.x(hold))
                    c.fill(Path(CGRect(x: hx, y: y, width: 2, height: h)), with: .color(.white))
                }
            }
            // the scale's marks: -48 -36 -24 -12 -6 -3, faint
            for db: Float in [-48, -36, -24, -12, -6, -3] {
                let x = size.width * Self.x(db)
                c.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)), with: .color(Ink.ground.opacity(0.6)))
            }
        }
    }
}

// ---------------------------------------------------------------- the takes
// v3 (Marko, 31.10.2026): "every time I record the new waveform is opening up ... and the next one is for new recording
// automatically opening ... play button is actually pressing on the waveform itself ... I can click on to play and
// pause. And if I want to jump on different parts of the waveform, I press command and then I click on that part."
struct TakesPanel: View {
    @ObservedObject var r: Recorder
    var body: some View {
        // v8 (Marko, 31.10.2026): with SAVE on every take, "in memory only · gone when the app quits" was text too many
        Panel(title: "Takes", right: AnyView(Group {
            if !r.takes.isEmpty {
                Text(r.allCollapsed ? "EXPAND ALL" : "COLLAPSE ALL").font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(Ink.dim)
                    .contentShape(Rectangle()).onTapGesture { r.collapseAll() }
                    .axButton(r.allCollapsed ? "Expand all takes" : "Collapse all takes", id: "collapse-all", value: r.allCollapsed ? "collapsed" : "expanded") { r.collapseAll() }
            }
        })) {
            VStack(alignment: .leading, spacing: 10) {
                TakeList(r: r).id("export-row")
                if r.remote == nil || r.recording { NextRow(r: r).id("next") }
                HStack(spacing: 16) {
                    RecordKey(r: r)
                    VStack(alignment: .leading, spacing: 3) {
                        if r.recording {
                            (Text("REC  ").foregroundStyle(Ink.red) + Text(clock(r.current?.seconds ?? 0)).foregroundStyle(Ink.text))
                                .font(.system(size: 16, weight: .bold, design: .monospaced))
                        } else {
                            Text("take \(r.nextNumber)").font(.system(size: 16, weight: .bold, design: .monospaced)).foregroundStyle(Ink.text)
                        }
                        Text(r.remote.map { "\($0) records · click a waveform: play from there / pause" } ?? "click a waveform: play from there / pause · drag a line: reorder")
                            .font(.system(size: 10, design: .monospaced)).foregroundStyle(Ink.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 14).padding(.bottom, 14)
        }
    }
}

/// SAVE in the waveform's upper right corner (v5); SAVED in green once written, the file's name on hover; again saves again
struct SaveKey: View {
    @ObservedObject var r: Recorder
    let t: Take
    var body: some View {
        let saved = t.savedTo != nil && t.savedNormalized == t.normalized
        Text(saved ? "SAVED" : "SAVE")
            .font(.system(size: 11, weight: .bold, design: .monospaced))
            .foregroundStyle(saved ? Ink.green : Ink.text)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.55)))
            .contentShape(Rectangle())
            .onTapGesture { r.save(t) }
            .axButton("Save take \(t.id)", id: "save\(t.id)", value: t.savedTo?.lastPathComponent) { r.save(t) }
            .help(t.savedTo.map { "Saved as " + $0.path + " · S" } ?? "Save take \(t.id) as a WAV file · S")
    }
}

/// the empty row that waits for the next take; red and growing while it records
struct NextRow: View {
    @ObservedObject var r: Recorder
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("\(r.nextNumber)").font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(r.recording ? Ink.red : Ink.dim)
                Spacer()
            }
            ZStack {
                let p = r.current?.peaks ?? []
                Wave(peaks: p, span: max(p.count, Int(10 * r.inRate) / Recorder.block), played: 0,
                     ink: Ink.red, rest: Ink.red, head: false, lit: r.recording)
                if !r.recording {
                    Text(r.canRecord ? "● or R records take \(r.nextNumber)" : (r.inUID.hasPrefix("app:") ? "App audio has no sound yet: see App recorder" : "the microphone is not allowed yet: PERMISSIONS, top right"))
                        .font(.system(size: 12, design: .monospaced)).foregroundStyle(Ink.dim)
                        .multilineTextAlignment(.center).padding()
                }
            }
            .frame(height: 74)
        }
    }
}

/// The loudest sample of each column, mirrored round the middle line: `ink` up to `played`, `rest` after it.
struct Wave: View {
    let peaks: [Float]
    let span: Int
    let played: Double
    let ink: Color, rest: Color
    let head: Bool
    let lit: Bool
    var body: some View {
        Canvas { c, size in
            c.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 8), with: .color(Ink.well))
            if lit { c.stroke(Path(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5), cornerRadius: 8), with: .color(ink.opacity(0.5)), lineWidth: 1) }
            let mid = size.height / 2
            c.fill(Path(CGRect(x: 0, y: mid - 0.5, width: size.width, height: 1)), with: .color(Ink.line))
            guard !peaks.isEmpty, span > 0 else { return }
            let step: CGFloat = 2
            let cols = Int(size.width / step)
            let playX = size.width * CGFloat(played)
            let usable = mid - 5
            for col in 0..<cols {
                let a = col * span / cols, b = max(a + 1, (col + 1) * span / cols)
                if a >= peaks.count { break }
                var m: Float = 0
                for i in a..<min(b, peaks.count) { m = max(m, peaks[i]) }
                let h = max(1, CGFloat(min(m, 1)) * usable)
                let x = CGFloat(col) * step
                c.fill(Path(CGRect(x: x, y: mid - h, width: step * 0.7, height: 2 * h)), with: .color(x < playX ? ink : rest))
            }
            if head {
                c.fill(Path(CGRect(x: min(playX, size.width - 1.5), y: 0, width: 1.5, height: size.height)), with: .color(.white))
            }
        }
    }
}

/// CAMERA's record circle: a ring round a red dot; recording, filled red with the time in white.
struct RecordKey: View {
    @ObservedObject var r: Recorder
    var body: some View {
        let off = r.remote != nil && !(r.remoteLost && r.recording)
        let able = r.remote == nil && (r.canRecord || Permissions.missing.contains("Microphone"))
        ZStack {
            if r.recording {
                let s = r.current?.seconds ?? 0
                Circle().fill(Ink.red)
                Text(String(format: "%02d:%02d", Int(s) / 60, Int(s) % 60))
                    .font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(.white)
            } else {
                Circle().stroke(able ? Ink.ring : Ink.dark, lineWidth: 2)
                Circle().fill(able ? Ink.red : Ink.dark).frame(width: 20, height: 20)
            }
        }
        .frame(width: 48, height: 48).contentShape(Circle())
        .opacity(off ? 0.4 : 1)
        .onTapGesture { r.toggleRecord() }
        .axButton("Record", id: "record", value: off ? "disabled, remote" : (r.recording ? "recording" : "stopped")) { r.toggleRecord() }
        .help(r.remote == nil ? "Record (R)" : "Remote mode: the controlling app records")
    }
}

/// CQ's Gain Assistant key, drawn as CQ MixPad draws its steps: a knob's arc open at the bottom, and inside it the
/// orange gear (press me; turning while it adjusts), ? listening for sound, a green ✓ done, ! on a dark disc failed.
struct AutoGainKey: View {
    @ObservedObject var r: Recorder
    static let orange = Ink.hex(0xFF5A00)
    var body: some View {
        ZStack {
            Circle().trim(from: 0, to: 0.75).rotation(.degrees(135))
                .stroke(r.gain == .idle ? Ink.ring : Ink.text, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            switch r.gain {
            case .idle:
                Image(systemName: "gearshape.fill").font(.system(size: 12)).foregroundStyle(Self.orange)
            case .listening:
                Text("?").font(.system(size: 15, weight: .heavy)).foregroundStyle(Self.orange)
            case .adjusting:
                TimelineView(.animation) { tl in
                    Image(systemName: "gearshape.fill").font(.system(size: 12)).foregroundStyle(Self.orange)
                        .rotationEffect(.degrees(tl.date.timeIntervalSinceReferenceDate * 180))
                }
            case .done:
                Image(systemName: "checkmark").font(.system(size: 13, weight: .heavy)).foregroundStyle(Ink.green)
            case .failed:
                Circle().fill(Ink.dark).padding(5)
                Text("!").font(.system(size: 13, weight: .heavy)).foregroundStyle(Self.orange)
            }
        }
        .frame(width: 30, height: 30).contentShape(Circle())
        .opacity(r.recording ? 0.35 : 1)
        .onTapGesture { r.toggleAutoGain() }
        .axButton("Auto gain", id: "autogain", value: "\(r.gain)") { r.toggleAutoGain() }
        .help("Auto gain (A): sing or play as loud as you will; the input is set so the loudest peak sits at -12 dB, then it stops")
    }
}

/// vN, plain and dim, a hidden link to the latest build (version-visible.md). v7: no QUIT (Marko, 31.10.2026: "keep the
/// on off and remove quit"); OFF on the first row quits.
struct Footer: View {
    @ObservedObject var up = Updater.shared
    var body: some View {
        HStack {
            Text("v\(VERSION)").font(.system(size: 11, design: .monospaced)).foregroundStyle(Ink.dim)
                .onTapGesture { NSWorkspace.shared.open(RELEASES) }
                .axButton("Version \(VERSION)", id: "version") { NSWorkspace.shared.open(RELEASES) }
            if !up.status.isEmpty {
                Text(up.status).font(.system(size: 11)).foregroundStyle(Ink.dim)
                    .accessibilityIdentifier("update-status")
            }
            Spacer()
        }
    }
}

// v4 (Marko, 31.10.2026: "Make this application accessibility compatible and close it through accessibility"): every
// word that acts is an Accessibility button with a label and an identifier, so AXPress works on it (tools/relaunch.swift
// presses "off"); a tap gesture alone is invisible to Accessibility.
extension View {
    func axButton(_ label: String, id: String, value: String? = nil, _ action: @escaping () -> Void) -> some View {
        accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityIdentifier(id)
            .accessibilityValue(value ?? "")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, action)
    }
}

// ---------------------------------------------------------------- the app
let REC = Recorder()

final class Delegate: NSObject, NSApplicationDelegate {
    private var keys: Any?
    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        if CommandLine.arguments.count == 1 { Updater.shared.checkAtStart() }     // v17: the app replaces itself (not in the test modes)
        Door.shared.start()          // v12: the Star API functions on 127.0.0.1:8869
        // v29: the whole list by keyboard (app/Groups.swift). Only keys of the main window with no panel or text field open:
        // in the save panel letters and Delete stay the panel's.
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            guard let w = e.window, w.title.hasPrefix("Sound Recorder"), w.attachedSheet == nil, !(w is NSPanel), !(w.firstResponder is NSText) else { return e }
            let f = e.modifierFlags
            return REC.keyDown(code: e.keyCode, chars: e.charactersIgnoringModifiers?.lowercased() ?? "",
                               shift: f.contains(.shift), option: f.contains(.option), command: f.contains(.command), control: f.contains(.control)) ? nil : e
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }   // v20: the window X quits
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows flag: Bool) -> Bool { true }
    func applicationWillTerminate(_ n: Notification) {
        Keep.queue.sync {}                                         // v26: a removed take still being written is finished first
        Updater.shared.installOnQuit(); REC.forget()
    }
}

struct RecorderApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    var body: some Scene {
        WindowGroup("Sound Recorder (Mantra)") { Root(r: REC) }
            .windowStyle(.hiddenTitleBar)
            .windowResizability(.contentMinSize)
            .defaultSize(width: 720, height: 540)
            .commands { CommandGroup(replacing: .newItem) {} }
    }
}

// ---------------------------------------------------------------- the ways in
@main
enum Main {
    static func main() {
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "--list-test"), i + 1 < a.count {
            // v26: the takes list on generated takes, files only in the folder given; no sound, no window
            exit(ListTest.run(URL(fileURLWithPath: a[i + 1])) ? 0 : 1)
        }
        if let i = a.firstIndex(of: "--shot"), i + 1 < a.count {
            // the window drawn off screen into a PNG, never shown (screenshots-without-his-screen):
            // --shot <png> [width] [height]
            // v26: --collapsed (all folded), --mixed (one folded, the bar after two takes), --remote
            let w = i + 2 < a.count ? Double(a[i + 2]) ?? 720 : 720, h = i + 3 < a.count ? Double(a[i + 3]) ?? 540 : 540
            exit(shot(a[i + 1], w, h) ? 0 : 1)
        }
        if let i = a.firstIndex(of: "--suno-record"), i + 2 < a.count {
            // --suno-record <outdir> <name>=<song url> ...  one whole WAV per song, stops by itself at the song's end.
            // Start it with `open -n -a "Sound Recorder (Mantra)" --stdout log --args ...` (Screen Recording belongs to the app).
            sunoCLI(Array(a[(i + 1)...])); return
        }
        if a.contains("--inputs") {
            // v15: the Input menu's entries, one per line, as the window lists them
            let r = Recorder(live: false)
            for d in r.inputs { print(d.name) }
            exit(0)
        }
        if a.contains("--apps") {
            // v22: the App recorder's list as it is now (name, bundle id)
            _ = NSApplication.shared
            for d in Recorder(live: false).apps { print("\(d.name)\t\(d.uid.dropFirst(4))") }
            exit(0)
        }
        if let i = a.firstIndex(of: "--play-test"), i + 1 < a.count {
            // the test take played to an output whose name contains the word: --play-test BlackHole
            exit(playTest(a[i + 1]) ? 0 : 1)
        }
        if let i = a.firstIndex(of: "--save-test"), i + 1 < a.count {
            // the WAV writer on a 3 s test take: --save-test <file.wav>
            let r = Recorder(live: false)
            do { try Recorder.writeWAV(r.addTestTake(seconds: 3), to: URL(fileURLWithPath: a[i + 1])); exit(0) }
            catch { print(error); exit(1) }
        }
        if let i = a.firstIndex(of: "--slider-test"), i + 1 < a.count {
            // the Input slider as a dB indicator: position → dB → position, the volume and boost put back
            let d = UserDefaults.standard, savedIn = d.string(forKey: "input"), soft = d.object(forKey: "inGain")
            let r = Recorder(live: true)
            guard r.chooseInput(named: a[i + 1]) else { exit(1) }
            let before = r.inputVolumeOnDevice, boost = r.inBoost
            for p: Float in [0.2, 0.5, r.inZeroAt, 0.8, 1.0] {
                r.setSlider(input: true, p)
                print(String(format: "set %.3f → %@ → slider %.3f", p, r.inGainText, r.sliderPos(input: true)))
            }
            if let v = before { r.setInputVolumeOnDevice(v) }; r.setBoost(boost)
            if let v = savedIn { d.set(v, forKey: "input") } else { d.removeObject(forKey: "input") }
            if let v = soft { d.set(v, forKey: "inGain") } else { d.removeObject(forKey: "inGain") }
            r.forget(); exit(0)
        }
        if let i = a.firstIndex(of: "--gain-test"), i + 1 < a.count {
            // the auto gain on an input whose name contains the word, its volume put back afterwards: --gain-test BlackHole
            exit(gainTest(a[i + 1]) ? 0 : 1)
        }
        RecorderApp.main()
    }

    static func sunoCLI(_ args: [String]) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        setvbuf(stdout, nil, _IOLBF, 0)
        let dir = URL(fileURLWithPath: (args[0] as NSString).expandingTildeInPath)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let r = Recorder(live: true)
        let sess = SunoSession(r)
        DispatchQueue.global().async {
            for item in args.dropFirst() {
                let parts = item.split(separator: "=", maxSplits: 1).map(String.init)
                guard parts.count == 2 else { continue }
                print("== \(parts[0]): opening \(parts[1])")
                _ = Firefox.run(["-t", "suno", "open", parts[1]], timeout: 60)
                var s = SunoState(); var n = 0
                while n < 40 { s = Firefox.probe(); if s.onSong { break }; Thread.sleep(forTimeInterval: 0.5); n += 1 }
                guard s.onSong else { print("   not a song page"); continue }
                print("   \(s.title)")
                guard let t = sess.recordSong(log: { print("   \($0)") }) else { print("   FAILED"); continue }
                let out = dir.appendingPathComponent(parts[0] + ".wav")
                do { try Recorder.writeWAV(t, to: out); t.savedTo = out } catch { print("   save failed: \(error)"); continue }
                var peak: Float = 0
                for i in stride(from: 0, to: t.frames, by: 1) { peak = max(peak, abs(t.l[i]), abs(t.r[i])) }
                print(String(format: "   SAVED %@  %.2f s (Suno says %.2f s, off by %.2f)  peak %.1f dBFS", out.path, t.seconds, sess.lastDuration, t.seconds - sess.lastDuration, 20 * log10(Double(max(peak, 0.00001)))))
            }
            print("ALL DONE"); DispatchQueue.main.async { r.forget(); exit(0) }
        }
        NSApp.run()
    }

    static func shot(_ path: String, _ w: Double, _ h: Double) -> Bool {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let r = Recorder(live: false)
        r.addTestTake(seconds: 6)
        r.addTestTake(seconds: 4.5, hz: 330, shape: 2.6)
        r.addTestTake(seconds: 7, hz: 520, shape: 1.1)
        if CommandLine.arguments.contains("--collapsed") { r.collapseAll() }
        if CommandLine.arguments.contains("--mixed") { r.takes[0].collapsed = true; r.barAt = 2 }
        if CommandLine.arguments.contains("--remote") { r.remote = "Teleprompter" }
        if CommandLine.arguments.contains("--groups") {
            r.takes = []
            r.addTestTake(seconds: 4, group: "EP00_S1"); r.addTestTake(seconds: 5, hz: 300, shape: 2.2, group: "EP00_S1")
            r.addTestTake(seconds: 4.6, hz: 360, shape: 1.3, group: "EP00_S1"); r.addTestTake(seconds: 3, hz: 500, group: "EP00_S2")
            r.addTestTake(seconds: 3.5, hz: 250)
            r.takes[4].collapsed = true; r.focus = "g-EP00_S1"
        }
        r.takes.forEach { r.measure($0) }
        if CommandLine.arguments.contains("--normalized") { r.normalize(r.takes[1]) }
        r.pose(playing: 2, at: 0.42, inDB: (-21, -24), outDB: (-13, -15), gain: .adjusting, boost: 2.51)
        let v = NSHostingView(rootView: Root(r: r))
        v.frame = NSRect(x: 0, y: 0, width: w, height: h)
        let win = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView = v                                  // never ordered in
        v.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        // v6: the scroll bar, as the scroll view says it is
        func scrolls(_ x: NSView) -> [NSScrollView] { (x as? NSScrollView).map { [$0] } ?? x.subviews.flatMap(scrolls) }
        for sc in scrolls(v) {
            let doc = sc.documentView?.frame.height ?? 0
            print(String(format: "scroll view: page %.0f in %.0f, style %@, bar %@", doc, sc.contentSize.height,
                         sc.scrollerStyle == .legacy ? "legacy (always drawn)" : "overlay",
                         sc.verticalScroller.map { $0.isHidden ? "hidden" : "shown, \(Int($0.frame.width)) wide" } ?? "none"))
        }
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return false }
        v.cacheDisplay(in: v.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: URL(fileURLWithPath: path))) != nil
    }

    static func gainTest(_ name: String) -> Bool {
        let d = UserDefaults.standard, savedIn = d.string(forKey: "input")
        let r = Recorder(live: true)
        defer { if let v = savedIn { d.set(v, forKey: "input") } else { d.removeObject(forKey: "input") } }
        guard r.chooseInput(named: name) else { print("no input named \(name)"); return false }
        let before = r.inputVolumeOnDevice, boostBefore = r.inBoost, softBefore = d.object(forKey: "inGain")
        defer {
            if let v = before { r.setInputVolumeOnDevice(v) }
            r.setBoost(boostBefore)
            if let v = softBefore { d.set(v, forKey: "inGain") } else { d.removeObject(forKey: "inGain") }
            r.forget()
        }
        print("input \(r.inputName), volume before \(before.map { String(format: "%.3f", $0) } ?? "none (app gain)")")
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        r.toggleAutoGain()
        var last = ""
        let end = Date().addingTimeInterval(40)
        while Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            let line = "\(r.gain) \(String(format: "%.3f", r.inVolume)) \(r.inGainText) \(r.gainNote ?? "")"
            if line != last { print(String(format: "%5.1f dB  ", r.inMeter.holdL) + line); last = line }
            if r.gain == .done || r.gain == .failed { break }
        }
        return r.gain == .done
    }

    static func playTest(_ name: String) -> Bool {
        let r = Recorder(live: false)
        guard r.chooseOutput(named: name) else { print("no output named \(name)"); return false }
        let t = r.addTestTake(seconds: 3)
        r.play(t)
        guard r.playing else { print("did not play: \(r.error ?? "?")"); return false }
        var loudest: Float = -90
        let end = Date().addingTimeInterval(6)
        while r.playing && Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            loudest = max(loudest, r.outMeter.l)
        }
        print(String(format: "played %.1f s of the test take to %@, the output meter's loudest %.1f dBFS", t.seconds, r.outputName, loudest))
        return !r.playing && loudest > -20
    }
}

// ---------------------------------------------------------------- APP RECORDER (v18; was the Suno panel since v12)
/// v18 (Marko, 24.11.2026: "make this window ... collapsible and call it this app recorder, not Suno, so any app can be
/// basically recorded by choosing its window"): choose any running app, its own sound becomes the Input. Suno is a small
/// sub-section. The panel and the Suno part open and close; both states are kept (UserDefaults).
struct AppRecorderPanel: View {
    @ObservedObject var r: Recorder
    @AppStorage("apprecOpen") private var isOpen = true
    @AppStorage("apprecSuno") private var sunoOpen = false
    @StateObject private var watch = SunoWatch()
    @State private var session: SunoSession?
    @State private var note = ""
    @State private var armed = false
    @State private var failed = false

    /// the chosen app, only while it is active: a closed one is remembered but never shown (v22)
    var chosen: Device? { r.apps.first { $0.uid == "app:" + r.appChoice } }
    var headline: String { chosen?.name ?? (r.appChoice.isEmpty ? "no app selected" : "nothing selected is running") }
    var hint: String {
        if r.apps.isEmpty { return "No app is using sound right now. An app appears here as soon as it opens sound." }
        if chosen != nil { return "This app's own sound feeds the App audio input. Then press record (R). The Mac's output and input are never touched." }
        if r.appChoice.isEmpty { return "No app is selected. Pick the app whose sound feeds the App audio input: only apps that are running and using sound are listed." }
        return "Nothing selected is running. Your choice is kept and comes back by itself; or pick another app."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: isOpen ? "chevron.down" : "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.dim).frame(width: 12)
                Text("App recorder").font(.system(size: 14, weight: .bold)).foregroundStyle(Ink.text)
                Spacer()
                Text(headline)
                    .font(.system(size: 11)).foregroundStyle(Ink.dim).lineLimit(1)
            }
            .padding(.horizontal, 14).frame(height: 36)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { isOpen.toggle() } }
            .axButton("App recorder", id: "apprec", value: isOpen ? "expanded" : "collapsed") { withAnimation(.easeOut(duration: 0.15)) { isOpen.toggle() } }
            if isOpen {
                HStack(spacing: 10) {
                    Text("App").font(.system(size: 13)).foregroundStyle(Ink.text).frame(width: 62, alignment: .leading)
                    Picker("", selection: Binding(get: { chosen?.uid ?? "" }, set: { if !$0.isEmpty { r.chooseInput($0) } })) {
                        if chosen == nil { Text(r.apps.isEmpty ? "No active app" : "Choose an active app").tag("") }
                        ForEach(r.apps, id: \.uid) { d in Text(d.name).tag(d.uid) }
                    }
                    .labelsHidden().pickerStyle(.menu).disabled(r.recording)
                    .frame(maxWidth: 320)
                    .accessibilityLabel("App audio").accessibilityIdentifier("apprec-menu")
                    Spacer()
                }
                .padding(.horizontal, 14).padding(.vertical, 6)
                Text(hint)
                    .font(.system(size: 11)).foregroundStyle(Ink.dim).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14).padding(.bottom, 8)
                sunoSection
            }
        }
        .background(RoundedRectangle(cornerRadius: 12).fill(Ink.panel))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Ink.line, lineWidth: 1))
        .onAppear { if isOpen && sunoOpen { watch.start() } }
        .onDisappear { watch.stop() }
        .onChange(of: isOpen) { if isOpen && sunoOpen { watch.start() } else { watch.stop() } }
        .onChange(of: sunoOpen) { if isOpen && sunoOpen { watch.start() } else { watch.stop() } }
    }

    @ViewBuilder var sunoSection: some View {
        let s = watch.state
        Divider().overlay(Ink.line)
        HStack(spacing: 8) {
            Image(systemName: sunoOpen ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Ink.dim).frame(width: 12)
            Text("Suno").font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.dim)
            Spacer()
            if sunoOpen { Text(s.onSong ? s.title : "no song in Firefox").font(.system(size: 11)).foregroundStyle(Ink.dim).lineLimit(1) }
        }
        .padding(.horizontal, 14).frame(height: 28)
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { sunoOpen.toggle() } }
        .axButton("Suno helper", id: "apprec-suno", value: sunoOpen ? "expanded" : "collapsed") { withAnimation(.easeOut(duration: 0.15)) { sunoOpen.toggle() } }
        if sunoOpen {
            HStack(spacing: 18) {
                clock("ELAPSED", s.ok ? Clock.mmss(s.t) : "-:--")
                clock("LEFT", s.ok ? Clock.mmss(s.remaining) : "-:--")
                clock("SONG", s.ok ? Clock.mmss(s.d) : "-:--")
                Spacer()
                Button(r.recording ? "RECORDING" : (armed ? "WAITING FOR PLAY" : (failed ? "Record again" : "Record Suno song"))) {
                    guard !r.recording, s.onSong else { return }
                    let ss = SunoSession(r); session = ss; armed = true
                    DispatchQueue.global().async {
                        let t = ss.recordWhenPressed(log: { n in DispatchQueue.main.async { note = n } })
                        DispatchQueue.main.async {
                            armed = false; failed = (t == nil)
                            if t == nil { note = "FAILED, take deleted: " + (ss.failure ?? "unknown") + ". Press Record again."; return }
                            guard let t = t else { return }
                            let dir = URL(fileURLWithPath: NSHomeDirectory() + "/Music/Suno"); try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                            let name = s.title.replacingOccurrences(of: "/", with: "-") + ".wav"
                            do { try Recorder.writeWAV(t, to: dir.appendingPathComponent(name)); note = "saved ~/Music/Suno/\(name)" } catch { note = "save failed" }
                        }
                    }
                }
                .disabled(r.recording || armed || !s.onSong).accessibilityIdentifier("sunorec")
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            Text(note.isEmpty ? "Press the button, then press play in Suno: it records Firefox's sound by itself and stops at the song's end, so the next song never starts." : note)
                .font(.system(size: 11)).foregroundStyle(Ink.dim).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 14).padding(.bottom, 8)
        }
    }
    func clock(_ label: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 10)).foregroundStyle(Ink.dim)
            Text(v).font(.system(size: 22, weight: .semibold, design: .monospaced)).foregroundStyle(Ink.text)
        }
    }
}

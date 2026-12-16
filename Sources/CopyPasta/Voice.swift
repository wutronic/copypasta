import AppKit
import AVFoundation
import SwiftUI

// MARK: - Voice controller (hold shortcut → record → transcribe → paste)

final class Voice: ObservableObject {
    static let shared = Voice()

    enum Phase: Equatable { case idle, listening, transcribing }
    enum ModelState: Equatable { case loading, ready, missing, failed }

    @Published var phase: Phase = .idle
    @Published var levels: [CGFloat] = Array(repeating: 0, count: 18)
    @Published var model: ModelState = .loading

    @Published var shortcut: Shortcut? {
        didSet { save(); registerHotKey() }
    }
    @Published var language: String {
        didSet { UserDefaults.standard.set(language, forKey: "voiceLanguage"); loadModel() }
    }

    /// Safety cap in case a key-up is ever missed: stop recording on its own after 5 minutes.
    static let maxSamples = 16000 * 60 * 5

    static let defaultShortcut = Shortcut(keyCode: 49, modifiers: NSEvent.ModifierFlags.option.rawValue, key: "Space")

    private var transcriber: Transcriber?
    private let queue = DispatchQueue(label: "copypasta.transcribe", qos: .userInitiated)
    private var engine: AVAudioEngine?
    private var samples: [Float] = []
    private let lock = NSLock()
    private let overlay = Overlay()

    private init() {
        let d = UserDefaults.standard
        language = d.string(forKey: "voiceLanguage") ?? "en"
        if let data = d.data(forKey: "voiceShortcut") {
            shortcut = try? JSONDecoder().decode(Shortcut?.self, from: data)
        } else {
            shortcut = Self.defaultShortcut
        }
        registerHotKey()
        loadModel()
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(shortcut), forKey: "voiceShortcut")
    }

    func registerHotKey() {
        HotKeys.shared.setVoice(shortcut, down: { [weak self] in self?.start() },
                                          up: { [weak self] in self?.stop() })
    }

    private func loadModel() {
        model = .loading
        let lang = language
        queue.async { [weak self] in
            let t = Transcriber(language: lang)
            let exists = FileManager.default.fileExists(atPath: Transcriber.modelDir.appendingPathComponent("tokens.txt").path)
            DispatchQueue.main.async {
                self?.transcriber = t
                self?.model = t != nil ? .ready : (exists ? .failed : .missing)
            }
        }
    }

    // MARK: Recording

    private func start() {
        guard phase == .idle, model == .ready else { NSSound.beep(); return }

        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: break
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
            return
        default:
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
            return
        }

        lock.lock(); samples.removeAll(keepingCapacity: true); lock.unlock()
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { NSSound.beep(); return }
        let resampler = Resampler(from: format)

        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buf, _ in
            guard let self else { return }
            let chunk = resampler.convert(buf)
            self.lock.lock(); self.samples += chunk; let total = self.samples.count; self.lock.unlock()
            if total > Self.maxSamples { DispatchQueue.main.async { self.stop() } }
            let rms = sqrt(chunk.reduce(0) { $0 + $1 * $1 } / Float(max(chunk.count, 1)))
            let level = CGFloat(min(1, pow(rms * 12, 0.7)))   // perceptual boost
            DispatchQueue.main.async {
                self.levels.removeFirst()
                self.levels.append(level)
            }
        }
        do {
            engine.prepare()
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            NSSound.beep()
            return
        }
        self.engine = engine
        levels = Array(repeating: 0, count: levels.count)
        phase = .listening
        overlay.show(near: Caret.location())
    }

    private func stop() {
        guard phase == .listening, let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil

        lock.lock(); let audio = samples; samples.removeAll(); lock.unlock()

        guard audio.count > 16000 / 4, let transcriber else {   // < 0.25 s: treat as accidental tap
            phase = .idle
            overlay.hide()
            return
        }
        phase = .transcribing
        queue.async { [weak self] in
            let text = transcriber.transcribe(audio)
            DispatchQueue.main.async {
                guard let self else { return }
                self.phase = .idle
                self.overlay.hide()
                guard !text.isEmpty else { return }
                Store.shared.remember(text)
                Store.shared.paste(text)
            }
        }
    }
}

// MARK: - Locate the text cursor in the frontmost app (Accessibility API)

enum Caret {
    /// Returns a point in Cocoa screen coordinates (bottom-left origin) next to the text caret,
    /// falling back to the focused field, then to the mouse.
    static func location() -> NSRect {
        if let r = axRect() { return r }
        let m = NSEvent.mouseLocation
        return NSRect(x: m.x, y: m.y - 10, width: 0, height: 20)
    }

    private static func axRect() -> NSRect? {
        let system = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focusedRef, CFGetTypeID(focusedRef) == AXUIElementGetTypeID() else { return nil }
        let el = focusedRef as! AXUIElement

        // 1. Exact caret bounds
        var rangeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success, let rangeRef {
            var boundsRef: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(el, kAXBoundsForRangeParameterizedAttribute as CFString,
                                                          rangeRef, &boundsRef) == .success,
               let boundsRef, CFGetTypeID(boundsRef) == AXValueGetTypeID() {
                var rect = CGRect.zero
                AXValueGetValue(boundsRef as! AXValue, .cgRect, &rect)
                if rect.origin != .zero && rect.height > 0 { return toCocoa(rect) }
            }
        }

        // 2. Focused element frame → anchor at its right edge
        var posRef: CFTypeRef?, sizeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &posRef) == .success,
           AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &sizeRef) == .success,
           let posRef, let sizeRef {
            var p = CGPoint.zero, s = CGSize.zero
            AXValueGetValue(posRef as! AXValue, .cgPoint, &p)
            AXValueGetValue(sizeRef as! AXValue, .cgSize, &s)
            if s.width > 0 && s.height > 0 {
                let h = min(s.height, 28)
                return toCocoa(CGRect(x: p.x + s.width - 4, y: p.y + (min(s.height, 60) - h) / 2, width: 0, height: h))
            }
        }
        return nil
    }

    /// AX uses top-left origin of the primary screen; Cocoa uses bottom-left.
    private static func toCocoa(_ r: CGRect) -> NSRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return NSRect(x: r.origin.x, y: primaryHeight - r.origin.y - r.height, width: r.width, height: r.height)
    }
}

// MARK: - Floating waveform overlay (never takes focus)

final class Overlay {
    private var panel: NSPanel?
    private var visible = false
    private let size = NSSize(width: 132, height: 34)

    func show(near caret: NSRect) {
        let panel = self.panel ?? makePanel()
        self.panel = panel

        var origin = NSPoint(x: caret.maxX + 10, y: caret.midY - size.height / 2)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: caret.midX, y: caret.midY)) }) ?? NSScreen.main {
            let f = screen.visibleFrame
            if origin.x + size.width > f.maxX { origin.x = caret.minX - size.width - 10 }   // flip to left side
            origin.x = min(max(origin.x, f.minX + 4), f.maxX - size.width - 4)
            origin.y = min(max(origin.y, f.minY + 4), f.maxY - size.height - 4)
        }
        visible = true
        panel.setFrameOrigin(origin)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.12; panel.animator().alphaValue = 1 }
    }

    func hide() {
        guard let panel else { return }
        visible = false
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.15; panel.animator().alphaValue = 0 }) { [weak self] in
            // Shown again while fading out (quick second press): keep it on screen.
            if self?.visible == false { panel.orderOut(nil) }
        }
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.contentView = NSHostingView(rootView: WaveformView().environmentObject(Voice.shared))
        return p
    }
}

struct WaveformView: View {
    @EnvironmentObject var voice: Voice
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(voice.phase == .transcribing ? Color.secondary : Color.pink)
                .frame(width: 8, height: 8)
                .opacity(pulse ? 0.35 : 1)
                .animation(.easeInOut(duration: 0.6).repeatForever(), value: pulse)
                .onAppear { pulse = true }

            if voice.phase == .transcribing {
                ProgressView().controlSize(.small).scaleEffect(0.7)
                Text("Transcribing").font(.caption2).foregroundStyle(.secondary)
            } else {
                HStack(alignment: .center, spacing: 2.5) {
                    ForEach(voice.levels.indices, id: \.self) { i in
                        Capsule()
                            .fill(Color.pink)
                            .frame(width: 3, height: 3 + voice.levels[i] * 18)
                    }
                }
                .animation(.easeOut(duration: 0.08), value: voice.levels)
            }
        }
        .padding(.horizontal, 12)
        .frame(width: 132, height: 34)
        .background(Capsule().fill(.ultraThickMaterial))
        .overlay(Capsule().stroke(Color.pink.opacity(0.35), lineWidth: 1))
        .clipShape(Capsule())
    }
}

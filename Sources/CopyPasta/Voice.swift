import AppKit
import AVFoundation
import SwiftUI

// MARK: - Voice controller (hold shortcut → record → transcribe → paste)

final class Voice: ObservableObject {
    static let shared = Voice()

    enum Phase: Equatable { case idle, listening, transcribing }
    enum ModelState: Equatable { case loading, ready, missing, failed, downloading(Double) }

    @Published var phase: Phase = .idle
    @Published var levels: [CGFloat] = Array(repeating: 0, count: 18)
    @Published var model: ModelState = .loading
    @Published var downloadError: String?

    @Published var shortcut: Shortcut? {
        didSet {
            guard !Store.demo else { return }
            save()
            registerHotKey()
        }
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
    private var download: ModelDownload?

    private init() {
        if Store.demo {
            language = "en"
            shortcut = Self.defaultShortcut
            return
        }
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

    // MARK: Model download (from the popover)

    func downloadModel() {
        guard download == nil, phase == .idle else { return }
        downloadError = nil
        transcriber = nil
        model = .downloading(0)
        let d = ModelDownload(progress: { [weak self] p in
            if case .downloading = self?.model { self?.model = .downloading(p) }
        }, done: { [weak self] result in
            guard let self else { return }
            self.download = nil
            if case .failure(let error) = result { self.downloadError = error.localizedDescription }
            self.loadModel()
        })
        download = d
        d.start()
    }

    func cancelDownload() {
        download?.cancel()
        download = nil
        loadModel()
    }

    private func loadModel() {
        if download != nil { return }   // reloaded when the download finishes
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

        // Permission is granted from the popover; a key press never opens a dialog or Settings.
        guard Microphone.status == .authorized else {
            Toast.show("Voice needs the microphone. Allow it in the CopyPasta menu.")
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

// MARK: - Microphone permission

enum Microphone {
    static var status: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .audio) }

    /// macOS requires its own one-time confirmation; it is only ever triggered by the popover button.
    static func request(_ done: @escaping () -> Void) {
        AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async(execute: done) }
    }

    static func openSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
    }
}

// MARK: - Short message next to the text cursor (never takes focus)

enum Toast {
    private static var panel: NSPanel?
    private static var token = 0

    static func show(_ message: String, success: Bool = false) {
        let view = NSHostingView(rootView: ToastView(message: message, success: success))
        let size = view.fittingSize
        let panel = self.panel ?? Overlay.makePanel(size: size)
        self.panel = panel
        panel.contentView = view
        panel.setFrame(NSRect(origin: Overlay.origin(for: size, near: Caret.location()), size: size), display: true)
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        token += 1
        let mine = token
        DispatchQueue.main.asyncAfter(deadline: .now() + (success ? 1.5 : 4)) {
            guard mine == token else { return }   // a newer message replaced this one
            panel.orderOut(nil)
        }
    }
}

struct ToastView: View {
    let message: String
    let success: Bool
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(success ? PanelStyle.success : PanelStyle.orange)
            Text(message).font(.caption).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(width: success ? nil : 260, alignment: .leading)
        .background(PanelStyle.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(PanelStyle.hairline))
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
    private let size = NSSize(width: 146, height: 38)

    func show(near caret: NSRect) {
        let panel = self.panel ?? {
            let p = Self.makePanel(size: size)
            p.contentView = NSHostingView(rootView: WaveformView(size: size).environmentObject(Voice.shared))
            return p
        }()
        self.panel = panel

        visible = true
        panel.setFrameOrigin(Self.origin(for: size, near: caret))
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

    /// Places a panel of `size` beside the caret, kept on that caret's screen.
    static func origin(for size: NSSize, near caret: NSRect) -> NSPoint {
        var origin = NSPoint(x: caret.maxX + 10, y: caret.midY - size.height / 2)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: caret.midX, y: caret.midY)) }) ?? NSScreen.main {
            let f = screen.visibleFrame
            if origin.x + size.width > f.maxX { origin.x = caret.minX - size.width - 10 }   // flip to left side
            origin.x = min(max(origin.x, f.minX + 4), f.maxX - size.width - 4)
            origin.y = min(max(origin.y, f.minY + 4), f.maxY - size.height - 4)
        }
        return origin
    }

    static func makePanel(size: NSSize) -> NSPanel {
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        return p
    }
}

struct VoiceMeter: View {
    let levels: [CGFloat]
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        HStack(spacing: 2) {
            ForEach(levels.indices, id: \.self) { index in
                Capsule()
                    .fill(index < levels.count - 4 ? PanelStyle.violet : PanelStyle.orange)
                    .frame(width: 3, height: 3 + levels[index] * 17)
            }
        }
        .frame(height: 20)
        .animation(reduced ? nil : .easeOut(duration: 0.08), value: levels)
        .accessibilityHidden(true)
    }
}

struct WaveformView: View {
    @EnvironmentObject var voice: Voice
    @Environment(\.accessibilityReduceMotion) private var reduced
    let size: NSSize

    var body: some View {
        HStack(spacing: 9) {
            if voice.phase == .transcribing {
                ProgressView().controlSize(.small)
                Text("Transcribing").font(.callout)
            } else {
                Image(systemName: "mic.fill").foregroundStyle(PanelStyle.orange)
                if reduced {
                    Text("Listening").font(.callout)
                } else {
                    VoiceMeter(levels: voice.levels)
                }
            }
        }
        .animation(PanelStyle.change(reduced), value: voice.phase)
        .frame(width: size.width, height: size.height)
        .background(PanelStyle.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(PanelStyle.hairline))
    }
}

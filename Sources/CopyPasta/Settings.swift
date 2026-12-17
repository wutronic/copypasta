import SwiftUI
import AppKit

// MARK: - Voice settings in the popover

struct VoiceSection: View {
    @EnvironmentObject var voice: Voice

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SectionTitle("Voice to text")
                Spacer()
                status
            }
            HStack(spacing: 6) {
                Text("Hold to talk").font(.caption)
                ShortcutRecorder(shortcut: $voice.shortcut, owner: nil)
                Spacer()
                Picker("", selection: $voice.language) {
                    ForEach(Transcriber.languages, id: \.code) { Text($0.name).tag($0.code) }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 90)
            }
            modelControls
            Text("Canary 180M Flash · runs on this Mac, audio never leaves it.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var status: some View {
        switch voice.model {
        case .loading: Label("Loading", systemImage: "hourglass").font(.caption2).foregroundStyle(.secondary)
        case .ready: Label("Ready", systemImage: "checkmark.circle.fill").font(.caption2).foregroundStyle(.purple)
        case .missing: Label("Model not downloaded", systemImage: "arrow.down.circle").font(.caption2).foregroundStyle(.secondary)
        case .downloading: Label("Downloading", systemImage: "arrow.down.circle").font(.caption2).foregroundStyle(.purple)
        case .failed: Label("Model failed to load", systemImage: "xmark.octagon.fill").font(.caption2).foregroundStyle(.red)
        }
    }

    /// Download, progress and retry, inline under the voice settings.
    @ViewBuilder private var modelControls: some View {
        switch voice.model {
        case .downloading(let p):
            HStack(spacing: 6) {
                ProgressView(value: p).tint(.purple)
                Text("\(Int(p * 100))%").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    .frame(width: 32, alignment: .trailing)
                Button("Cancel") { voice.cancelDownload() }.controlSize(.small)
            }
        case .missing, .failed:
            VStack(alignment: .leading, spacing: 4) {
                if let error = voice.downloadError {
                    Text(error).font(.caption2).foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Text(voice.model == .failed ? "The model files look damaged."
                                                : "Voice needs the speech model, downloaded once.")
                        .font(.caption2).foregroundStyle(.secondary)
                    Spacer()
                    Button(voice.downloadError != nil ? "Try again" : "Download \(ModelDownload.sizeLabel)") {
                        voice.downloadModel()
                    }
                    .controlSize(.small).tint(.purple).buttonStyle(.borderedProminent)
                }
            }
        default:
            EmptyView()
        }
    }
}

// MARK: - Shortcut recorder (shared by snippets and voice)

struct ShortcutRecorder: View {
    @Binding var shortcut: Shortcut?
    /// Snippet id being edited, or nil for the voice shortcut (used for conflict checks).
    let owner: UUID?

    @State private var recording = false
    @State private var monitor: Any?
    @State private var warning: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Button(action: { recording ? stop() : start() }) {
                    Text(recording ? "Press keys…" : (shortcut?.display ?? "Record"))
                        .frame(minWidth: 80)
                }
                .controlSize(.small)
                if shortcut != nil && !recording {
                    Button { shortcut = nil } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless).foregroundStyle(.secondary)
                }
            }
            if let warning {
                Text(warning).font(.caption2).foregroundStyle(.orange)
            } else if recording && owner == nil {
                Text("Or tap Right Control").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        recording = true
        warning = nil
        HotKeys.shared.pause()
        let events: NSEvent.EventTypeMask = owner == nil ? [.flagsChanged, .keyDown, .keyUp] : .keyDown
        var controlWasDown = NSEvent.modifierFlags.contains(.control)
        var rightControlAlone = false
        monitor = NSEvent.addLocalMonitorForEvents(matching: events) { event in
            if event.type == .flagsChanged {
                let flags = event.modifierFlags.intersection([.command, .option, .control, .shift, .function])
                let controlIsDown = flags.contains(.control)
                if let rightIsDown = Shortcut.rightControlState(for: event) {
                    if rightControlAlone && !rightIsDown && flags.isEmpty {
                        finish(with: .rightControl)
                    }
                    rightControlAlone = rightIsDown && !controlWasDown && flags == .control
                } else {
                    rightControlAlone = false
                }
                controlWasDown = controlIsDown
                return event
            }
            rightControlAlone = false
            if event.type == .keyUp { return event }
            if event.keyCode == 53 { stop(); return nil }   // Esc cancels
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let isFKey = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113].contains(Int(event.keyCode))
            guard !mods.intersection([.command, .option, .control]).isEmpty || isFKey else {
                warning = "Use at least one of ⌘ ⌥ ⌃ (or an F-key)."
                return nil
            }
            let sc = Shortcut(keyCode: UInt32(event.keyCode), modifiers: mods.rawValue, key: Self.keyName(event))
            finish(with: sc)
            return nil
        }
    }

    private func finish(with newShortcut: Shortcut) {
        if let other = Store.shared.conflict(for: newShortcut, excluding: owner) {
            warning = "\(newShortcut.display) is already used by “\(other)”."
        } else {
            warning = nil
            shortcut = newShortcut
        }
        stop()
    }

    private func stop() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        if recording { HotKeys.shared.resume() }
        recording = false
    }

    static func keyName(_ e: NSEvent) -> String {
        let special: [UInt16: String] = [
            36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 117: "⌦", 123: "←", 124: "→", 125: "↓", 126: "↑",
            122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
            101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15",
        ]
        if let s = special[e.keyCode] { return s }
        return (e.charactersIgnoringModifiers ?? "?").uppercased()
    }
}

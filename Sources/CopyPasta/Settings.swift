import SwiftUI
import AppKit

// MARK: - Voice settings in the popover

struct VoiceSection: View {
    @EnvironmentObject var voice: Voice

    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                SectionTitle("Voice to text", symbol: "waveform")
                Spacer()
                status
                    .font(.system(size: 12, weight: .medium))
                    .animation(PanelStyle.change(reduced), value: voice.phase)
                    .animation(PanelStyle.change(reduced), value: voice.model == .ready)
            }
            HStack(spacing: 8) {
                Text("Hold to talk").fixedSize()
                ShortcutRecorder(shortcut: $voice.shortcut, owner: .voice)
                Spacer(minLength: 2)
                Picker("Language", selection: $voice.language) {
                    ForEach(Transcriber.languages, id: \.code) { Text($0.name).tag($0.code) }
                }
                .labelsHidden()
                .frame(width: 102)
            }
            modelControls
            Label("Canary 180M Flash · Audio stays on this Mac", systemImage: "lock")
                .font(.system(size: 11))
                .foregroundStyle(PanelStyle.secondary)
        }
    }

    @ViewBuilder private var status: some View {
        switch voice.model {
        case .loading:
            Label("Loading", systemImage: "hourglass").foregroundStyle(PanelStyle.secondary)
        case .ready:
            switch voice.phase {
            case .idle:
                Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(PanelStyle.success)
            case .listening:
                HStack(spacing: 7) {
                    if !reduced { VoiceMeter(levels: voice.levels) }
                    Text("Listening").foregroundStyle(PanelStyle.orange)
                }
            case .transcribing:
                Label("Transcribing", systemImage: "ellipsis.circle").foregroundStyle(PanelStyle.violet)
            }
        case .missing: Label("Model needed", systemImage: "arrow.down.circle").foregroundStyle(PanelStyle.secondary)
        case .downloading: Label("Downloading", systemImage: "arrow.down.circle").foregroundStyle(PanelStyle.violet)
        case .failed: Label("Model failed to load", systemImage: "xmark.octagon.fill").foregroundStyle(.red)
        }
    }

    /// Download, progress and retry, inline under the voice settings.
    @ViewBuilder private var modelControls: some View {
        switch voice.model {
        case .downloading(let p):
            HStack(spacing: 6) {
                ProgressView(value: p).tint(PanelStyle.violet)
                Text("\(Int(p * 100))%").font(.caption2.monospacedDigit()).foregroundStyle(PanelStyle.secondary)
                    .frame(width: 32, alignment: .trailing)
                Button("Cancel") { voice.cancelDownload() }.controlSize(.small)
            }
        case .missing, .failed:
            VStack(alignment: .leading, spacing: 4) {
                if let error = voice.downloadError {
                    Text(error).font(.callout).foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Text(voice.model == .failed ? "The model files look damaged."
                                                : "Voice needs the speech model, downloaded once.")
                        .font(.callout).foregroundStyle(PanelStyle.secondary)
                    Spacer()
                    Button(voice.downloadError != nil ? "Try again" : "Download \(ModelDownload.sizeLabel)") {
                        voice.downloadModel()
                    }
                    .controlSize(.small).buttonStyle(.borderedProminent)
                }
            }
        default:
            EmptyView()
        }
    }
}

// MARK: - Recent copies

extension Shortcut {
    var panelShortcut: KeyboardShortcut? {
        guard let key = character?.first else { return nil }
        var modifiers: EventModifiers = []
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        return KeyboardShortcut(KeyEquivalent(key), modifiers: modifiers)
    }
}

struct HistoryActionPicker: View {
    @EnvironmentObject private var store: Store

    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        HStack {
            Text("In other apps").font(.callout).foregroundStyle(PanelStyle.secondary)
            Spacer()
            HStack(spacing: 0) {
                ForEach(HistoryAction.allCases, id: \.self) { action in
                    let selected = store.historyAction == action
                    Button { store.historyAction = action } label: {
                        Text(action.title)
                            .font(.system(size: 12, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? PanelStyle.violet : PanelStyle.secondary)
                            .frame(width: 54, height: 24)
                            .background {
                                if selected {
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(PanelStyle.key)
                                        .shadow(color: .black.opacity(0.09), radius: 1, y: 1)
                                        .matchedGeometryEffect(id: "mode", in: selection)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(2)
            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
            .opacity(enabled ? 1 : 0.45)
            .animation(reduced ? nil : PanelStyle.change(reduced), value: store.historyAction)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Shortcut behavior in other apps")
            .help("Copy or paste recent items while the panel is closed. These keys will replace other apps’ shortcuts.")
        }
    }
}

struct HistoryShortcutEditor: View {
    @EnvironmentObject private var store: Store
    let done: () -> Void
    @State private var recordingIndex: Int?
    @State private var resetWarning: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Recent copy shortcuts", symbol: "keyboard")
            Text("When the panel is open, these shortcuts copy a row. Use ⌘V to paste it.")
                .font(.callout).foregroundStyle(PanelStyle.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(store.historyShortcuts.indices, id: \.self) { index in
                HStack {
                    Text("Recent copy \(index + 1)")
                    Spacer()
                    ShortcutRecorder(shortcut: $store.historyShortcuts[index], owner: .history(index)) { recording in
                        recordingIndex = recording ? index : nil
                        resetWarning = nil
                    }
                    .frame(maxWidth: 185, alignment: .trailing)
                    .disabled(recordingIndex != nil && recordingIndex != index)
                }
            }
            PanelDivider()
            HistoryActionPicker().disabled(recordingIndex != nil)
            Text("Copy and Paste override other apps’ shortcuts, including browser tab switching. Empty rows leave the keys free.")
                .font(.callout).foregroundStyle(PanelStyle.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let resetWarning {
                Text(resetWarning).font(.caption).foregroundStyle(.orange)
            }
            HStack {
                Button("Reset to Defaults", action: reset)
                    .disabled(recordingIndex != nil || (store.historyShortcuts == Store.defaultHistoryShortcuts && store.historyAction == .off))
                    .help("Restore ⌘1, ⌘2, and ⌘3 for the panel only")
                Spacer()
                Button("Done", action: done).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
    }

    private func reset() {
        for (index, shortcut) in Store.defaultHistoryShortcuts.enumerated() {
            if let shortcut, let conflict = store.globalConflict(for: shortcut, excluding: .history(index)) {
                resetWarning = "Change \(shortcut.display) in “\(conflict)” before resetting."
                return
            }
        }
        store.historyAction = .off
        store.historyShortcuts = Store.defaultHistoryShortcuts
    }
}

// MARK: - Shortcut recorder

struct ShortcutRecorder: View {
    @Binding var shortcut: Shortcut?
    let owner: ShortcutOwner
    var recordingChanged: ((Bool) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var recording = false
    @State private var monitor: Any?
    @State private var warning: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 1) {
                Button(action: { recording ? stop() : start() }) {
                    Group {
                        if let shortcut, !recording {
                            KeyLabel(shortcut: shortcut)
                        } else {
                            Text(recording ? "Press keys…" : "Record")
                                .font(.system(size: 12, weight: .medium))
                        }
                    }
                    .frame(minWidth: 68, minHeight: 26)
                    .modifier(KeySurface(active: recording))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(recording ? "Cancel recording" : "Record a shortcut")
                if shortcut != nil && !recording {
                    Button { shortcut = nil; warning = nil } label: {
                        Label("Clear shortcut", systemImage: "xmark.circle").labelStyle(.iconOnly)
                    }
                    .buttonStyle(PanelButtonStyle())
                    .help("Clear shortcut")
                }
            }
            .animation(PanelStyle.change(reduced), value: recording)
            if let warning {
                Text(warning).font(.callout).foregroundStyle(PanelStyle.orange).fixedSize(horizontal: false, vertical: true)
            } else if recording && owner == .voice {
                Text("Or tap Right Control").font(.callout).foregroundStyle(PanelStyle.secondary)
            }
        }
        .onChange(of: shortcut) { warning = nil }
        .onDisappear(perform: stop)
    }

    private func start() {
        recording = true
        recordingChanged?(true)
        warning = nil
        HotKeys.shared.pause()
        let events: NSEvent.EventTypeMask = owner == .voice ? [.flagsChanged, .keyDown, .keyUp] : .keyDown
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
            var sc = Shortcut(keyCode: UInt32(event.keyCode), modifiers: mods.rawValue, key: Self.keyName(event))
            if case .history = owner {
                guard let character = event.characters(byApplyingModifiers: []), character.count == 1 else {
                    warning = "Try a different key."
                    return nil
                }
                sc.character = character
            }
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
        if recording {
            HotKeys.shared.resume()
            recordingChanged?(false)
        }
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

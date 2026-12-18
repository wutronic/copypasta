import SwiftUI
import AppKit
import ServiceManagement

@main
struct CopyPastaApp: App {
    @StateObject private var store = Store.shared
    @StateObject private var voice = Voice.shared

    init() {
        // Self-test: CopyPasta --transcribe file.wav
        let args = CommandLine.arguments
        // README screenshot with sample data: CopyPasta --screenshot out.png
        if let i = args.firstIndex(of: "--screenshot"), i + 1 < args.count {
            Screenshot.render(to: URL(fileURLWithPath: args[i + 1]))
        }
        // Headless model download (same code path as the popover button): CopyPasta --download-model
        if args.contains("--download-model") {
            var last = -1
            let d = ModelDownload(progress: { p in
                let pct = Int(p * 100)
                if pct / 10 != last / 10 { print("\(pct)%"); last = pct }
            }, done: { result in
                switch result {
                case .success: print("Model installed at \(Transcriber.modelDir.path)"); exit(0)
                case .failure(let e): print(e.localizedDescription); exit(1)
                }
            })
            d.start()
            RunLoop.main.run()
        }
        if let i = args.firstIndex(of: "--transcribe"), i + 1 < args.count {
            let start = Date()
            guard let t = Transcriber() else { print("model not found at \(Transcriber.modelDir.path)"); exit(1) }
            let loaded = Date()
            let audio = (try? Transcriber.loadAudio(URL(fileURLWithPath: args[i + 1]))) ?? []
            let text = t.transcribe(audio)
            print(String(format: "load %.2fs, transcribe %.2fs for %.1fs audio", loaded.timeIntervalSince(start),
                         Date().timeIntervalSince(loaded), Double(audio.count) / 16000))
            print(text)
            exit(0)
        }
    }

    var body: some Scene {
        MenuBarExtra {
            ContentView()
                .environmentObject(store)
                .environmentObject(voice)
        } label: {
            if voice.phase == .idle {
                Image(nsImage: MenuIcon.image)
            } else {
                Image(systemName: "waveform")
            }
        }
        .menuBarExtraStyle(.window)
    }
}

// MARK: - Main popover

struct ContentView: View {
    @EnvironmentObject var store: Store
    @State private var editing: Snippet?
    @State private var trusted = Accessibility.isTrusted
    @State private var mic = Microphone.status
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let snippet = editing {
                SnippetEditor(snippet: snippet) { editing = nil }
            } else {
                if !trusted || mic != .authorized {
                    permissionSection
                    Divider()
                }
                historySection
                Divider()
                snippetSection
                Divider()
                VoiceSection()
                Divider()
                footer
            }
        }
        .padding(12)
        .frame(width: 320)
        .onAppear { refreshPermissions() }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            refreshPermissions()
        }
    }

    private func refreshPermissions() {
        if Store.demo { trusted = true; mic = .authorized; return }
        trusted = Accessibility.isTrusted
        mic = Microphone.status
    }

    /// Permissions are asked for here, inside the popover, never by a pop-up out of nowhere.
    private var permissionSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle("Permissions")
            if !trusted {
                PermissionRow(icon: "keyboard", title: "Accessibility",
                              detail: "Lets shortcuts and voice paste for you. Turn on CopyPasta in the list (use + if it is not there).",
                              button: "Open Settings") { Accessibility.openSettings() }
            }
            if mic == .notDetermined {
                PermissionRow(icon: "mic", title: "Microphone",
                              detail: "Needed for voice to text. macOS asks once to confirm.",
                              button: "Allow") { Microphone.request { refreshPermissions() } }
            } else if mic != .authorized {
                PermissionRow(icon: "mic.slash", title: "Microphone",
                              detail: "Turned off for CopyPasta. Turn it back on in System Settings.",
                              button: "Open Settings") { Microphone.openSettings() }
            }
        }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                SectionTitle("Recent copies")
                Spacer()
                if !store.history.isEmpty {
                    Button("Clear") { store.clearHistory() }
                        .buttonStyle(.link).font(.caption)
                }
            }
            if store.history.isEmpty {
                Text("Copy something — the last \(Store.maxHistory) show up here.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(store.history.enumerated()), id: \.offset) { _, text in
                Row(title: text.singleLine) { store.copy(text); close() }
            }
        }
    }

    private var snippetSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                SectionTitle("Snippets")
                Spacer()
                Button { editing = Snippet(name: "", text: "") } label: { Image(systemName: "plus") }
                    .buttonStyle(.borderless)
                    .help("Add snippet")
            }
            if store.snippets.isEmpty {
                Text("Save text you paste often and give it a shortcut.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(store.snippets) { s in
                Row(title: s.name.isEmpty ? s.text.singleLine : s.name,
                    badge: s.shortcut?.display,
                    onEdit: { editing = s }) {
                    store.copy(s.text); close()
                }
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .toggleStyle(.checkbox).font(.caption)
                    .onChange(of: launchAtLogin) { _, on in
                        do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
                        catch { launchAtLogin = SMAppService.mainApp.status == .enabled }
                    }
                Spacer()
                Link(destination: URL(string: "https://lukasz-wieczorek.kit.com/bc7f6efd42")!) {
                    Label("Email updates", systemImage: "envelope")
                }
                .font(.caption)
                .help("Sign up for CopyPasta release notes in your browser")
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.controlSize(.small)
            }
        }
    }

    private func close() {
        NSApp.keyWindow?.close()
    }
}

// MARK: - Snippet editor

struct SnippetEditor: View {
    @EnvironmentObject var store: Store
    @State var snippet: Snippet
    var done: () -> Void

    @State private var confirmingDelete = false

    private var isNew: Bool { !store.snippets.contains { $0.id == snippet.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(isNew ? "New snippet" : "Edit snippet")

            TextField("Name (optional)", text: $snippet.name)
                .textFieldStyle(.roundedBorder)

            TextEditor(text: $snippet.text)
                .font(.system(.body, design: .monospaced))
                .frame(height: 100)
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(.quaternary))

            HStack {
                Text("Shortcut").font(.caption)
                ShortcutRecorder(shortcut: $snippet.shortcut, owner: snippet.id)
            }

            if confirmingDelete {
                HStack {
                    Text("Delete this snippet?").font(.caption)
                    Spacer()
                    Button("Keep") { confirmingDelete = false }
                        .keyboardShortcut(.cancelAction)
                    Button("Delete", role: .destructive) { store.delete(snippet); finish() }
                }
            } else {
                HStack {
                    if !isNew {
                        Button("Delete", role: .destructive) { confirmingDelete = true }
                    }
                    Spacer()
                    Button("Cancel") { finish() }
                    Button("Save") { store.upsert(snippet); finish() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(snippet.text.isEmpty)
                }
            }
        }
    }

    private func finish() { done() }
}

// MARK: - Small pieces

struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
    }
}

struct PermissionRow: View {
    let icon: String
    let title: String
    let detail: String
    let button: String
    let action: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).foregroundStyle(.orange).frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption.weight(.semibold))
                Text(detail).font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button(button, action: action).controlSize(.small)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.orange.opacity(0.12)))
    }
}

struct Row: View {
    let title: String
    var badge: String? = nil
    var onEdit: (() -> Void)? = nil
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 6) {
            Button(action: action) {
                HStack {
                    Text(title).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 4)
                    if let badge {
                        Text(badge)
                            .font(.caption.monospaced())
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 4).fill(.quaternary))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let onEdit {
                Button(action: onEdit) { Image(systemName: "pencil") }
                    .buttonStyle(.borderless)
                    .opacity(hover ? 1 : 0.4)
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 5).fill(hover ? Color.accentColor.opacity(0.15) : .clear))
        .onHover { hover = $0 }
    }
}

extension String {
    var singleLine: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ⏎ ")
    }
}

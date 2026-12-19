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
    private enum CopySource: Equatable {
        case recent(String)
        case snippet(UUID)
    }

    @EnvironmentObject var store: Store
    @State private var confirmation: (source: CopySource, id: UUID)?
    @State private var pinnedHistory: [String]?
    private static let snippetsPerPage = 6
    @State private var snippetPage = 0
    @State private var pageForward = true
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var editing: Snippet?
    @State private var editingHistoryShortcuts = false
    @State private var trusted = Accessibility.isTrusted
    @State private var mic = Microphone.status
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    private var isEditing: Bool { editing != nil || editingHistoryShortcuts }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if editingHistoryShortcuts {
                HistoryShortcutEditor { editingHistoryShortcuts = false }
                    .padding(18)
                    .transition(PanelStyle.slide(16, reduced: reduced))
            } else if let snippet = editing {
                SnippetEditor(snippet: snippet) { editing = nil }
                    .padding(18)
                    .transition(PanelStyle.slide(16, reduced: reduced))
            } else {
                // Allow long permission or download messages to fit on smaller screens.
                let available = (NSScreen.main?.visibleFrame.height ?? 800) - 50
                ViewThatFits(in: .vertical) {
                    overview.fixedSize(horizontal: false, vertical: true)
                    ScrollView { overview }.frame(height: available)
                }
                .frame(maxHeight: available)
                .transition(PanelStyle.slide(-12, reduced: reduced))
            }
        }
        .frame(width: 376)
        .fixedSize(horizontal: false, vertical: true)
        .background(PanelStyle.surface)
        .clipped()
        .animation(PanelStyle.change(reduced), value: isEditing)
        .onAppear {
            refreshPermissions()
            store.historyPanelAction = { index in
                guard editing == nil, !editingHistoryShortcuts else { return }
                let rows = pinnedHistory ?? store.history
                guard rows.indices.contains(index) else { return }
                copy(rows[index], from: .recent(rows[index]))
            }
        }
        .onChange(of: Set(store.history)) { pinnedHistory = nil }
        .onChange(of: store.snippets.count) { oldCount, newCount in
            // New snippets are appended. Deleting the last row can remove a page.
            snippetPage = newCount > oldCount ? lastSnippetPage : min(snippetPage, lastSnippetPage)
        }
        .onDisappear {
            store.historyPanelAction = nil
            pinnedHistory = nil
            confirmation = nil
            editingHistoryShortcuts = false
        }
        .task(id: confirmation?.id) {
            guard confirmation != nil else { return }
            try? await Task.sleep(for: .milliseconds(1500))
            if !Task.isCancelled { confirmation = nil }
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            refreshPermissions()
        }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !trusted || mic != .authorized {
                permissionSection.padding(14)
                PanelDivider()
            }
            historySection.padding(.vertical, 12)
            PanelDivider().padding(.horizontal, 18)
            snippetSection.padding(.vertical, 12)
            PanelDivider().padding(.horizontal, 18)
            VoiceSection().padding(.horizontal, 18).padding(.vertical, 13)
            PanelDivider()
            footer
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
            SectionTitle("Permissions", symbol: "lock.shield", tint: PanelStyle.orange)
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
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 3) {
                SectionTitle("Recent copies", symbol: "doc.on.clipboard")
                Spacer()
                Button { editingHistoryShortcuts = true } label: {
                    Label("Shortcuts", systemImage: "keyboard")
                }
                .buttonStyle(PanelButtonStyle())
                if !store.history.isEmpty {
                    Button { store.clearHistory() } label: {
                        Label("Clear recent copies", systemImage: "trash").labelStyle(.iconOnly)
                    }
                    .buttonStyle(PanelButtonStyle())
                    .help("Clear recent copies")
                }
            }
            .padding(.leading, 18).padding(.trailing, 13)
            if store.history.isEmpty {
                Text("Copy text to see your last \(Store.maxHistory) items here.")
                    .font(.callout).foregroundStyle(PanelStyle.secondary)
                    .padding(.horizontal, 18).padding(.vertical, 5)
            }
            let history = pinnedHistory ?? store.history
            VStack(spacing: 0) {
                ForEach(Array(history.enumerated()), id: \.element) { index, text in
                    let shortcut = store.historyShortcuts[index]
                    Row(title: text.singleLine,
                        copied: confirmation?.source == .recent(text),
                        badge: shortcut,
                        shortcut: shortcut?.panelShortcut) {
                        copy(text, from: .recent(text))
                    }
                    .transition(reduced ? .opacity : .offset(y: -5).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 10)
            .animation(PanelStyle.change(reduced), value: history)
            HistoryActionPicker()
                .padding(.horizontal, 18)
                .padding(.top, 3)
        }
    }

    private var lastSnippetPage: Int {
        max(0, store.snippets.count - 1) / Self.snippetsPerPage
    }

    private var snippetSection: some View {
        let page = min(snippetPage, lastSnippetPage)
        let rows = store.snippets.dropFirst(page * Self.snippetsPerPage).prefix(Self.snippetsPerPage)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                SectionTitle("Snippets", symbol: "bookmark.fill", tint: PanelStyle.orange)
                Spacer()
                if lastSnippetPage > 0 {
                    HStack(spacing: 1) {
                        pageButton(forward: false, page: page)
                        Text("\(page + 1) of \(lastSnippetPage + 1)")
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(PanelStyle.secondary)
                            .contentTransition(reduced ? .opacity : .numericText(value: Double(page)))
                            .animation(PanelStyle.change(reduced), value: page)
                        pageButton(forward: true, page: page)
                    }
                }
                Button { editing = Snippet(name: "", text: "") } label: {
                    Label("Add snippet", systemImage: "plus").labelStyle(.iconOnly)
                }
                .buttonStyle(PanelButtonStyle(tint: PanelStyle.orange, filled: true))
                .help("Add snippet")
            }
            .padding(.leading, 18).padding(.trailing, 16)
            if store.snippets.isEmpty {
                Text("Use + to save text you paste often.")
                    .font(.callout).foregroundStyle(PanelStyle.secondary)
                    .padding(.horizontal, 18).padding(.vertical, 5)
            }
            VStack(spacing: 0) {
                ForEach(rows) { s in
                    Row(title: s.name.isEmpty ? s.text.singleLine : s.name,
                        copied: confirmation?.source == .snippet(s.id),
                        badge: s.shortcut,
                        onEdit: { editing = s }) {
                        copy(s.text, from: .snippet(s.id))
                    }
                }
            }
            .padding(.horizontal, 10)
            .id(page)
            .transition(.asymmetric(
                insertion: PanelStyle.slide(pageForward ? 24 : -24, reduced: reduced),
                removal: PanelStyle.slide(pageForward ? -24 : 24, reduced: reduced)))
        }
        .clipped()
    }

    private func pageButton(forward: Bool, page: Int) -> some View {
        let label = forward ? "Next snippet page" : "Previous snippet page"
        return Button {
            pageForward = forward
            withAnimation(PanelStyle.change(reduced)) { snippetPage = page + (forward ? 1 : -1) }
        } label: {
            Label(label, systemImage: forward ? "chevron.right" : "chevron.left").labelStyle(.iconOnly)
        }
        .buttonStyle(PanelButtonStyle())
        .disabled(forward ? page == lastSnippetPage : page == 0)
        .help(label)
    }

    private var footer: some View {
        HStack {
            Toggle("Launch at login", isOn: $launchAtLogin)
                .toggleStyle(.switch).controlSize(.mini)
                .font(.system(size: 12))
                .tint(PanelStyle.violet)
                .onChange(of: launchAtLogin) { _, on in
                    do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
                    catch { launchAtLogin = SMAppService.mainApp.status == .enabled }
                }
            Spacer()
            Link(destination: URL(string: "https://premiumshit.com/#updates")!) {
                Label("Email updates", systemImage: "envelope")
            }
            .buttonStyle(PanelButtonStyle())
            .help("Sign up for CopyPasta release notes in your browser")
            Spacer()
            Button { NSApp.terminate(nil) } label: { Label("Quit", systemImage: "power") }
                .buttonStyle(PanelButtonStyle())
        }
        .foregroundStyle(PanelStyle.secondary)
        .padding(.leading, 18).padding(.trailing, 13).padding(.vertical, 7)
        .background(Color.primary.opacity(0.03))
    }

    private func copy(_ text: String, from source: CopySource) {
        // Re-copying moves an item to the top of history. Keep it under the pointer for this visit.
        if pinnedHistory == nil { pinnedHistory = store.history }
        confirmation = store.copy(text) ? (source, UUID()) : nil
    }
}

// MARK: - Snippet editor

struct SnippetEditor: View {
    @EnvironmentObject var store: Store
    @State var snippet: Snippet
    var done: () -> Void

    @State private var confirmingDelete = false
    private enum Field { case name, text }
    @FocusState private var focus: Field?

    private var isNew: Bool { !store.snippets.contains { $0.id == snippet.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(isNew ? "New snippet" : "Edit snippet", symbol: "bookmark.fill", tint: PanelStyle.orange)
            VStack(alignment: .leading, spacing: 6) {
                Text("Name").font(.callout.weight(.medium))
                TextField("Optional", text: $snippet.name)
                    .accessibilityLabel("Snippet name")
                    .focused($focus, equals: .name)
                    .textFieldStyle(.plain).padding(9)
                    .modifier(EditorField(focused: focus == .name))
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Snippet text").font(.callout.weight(.medium))
                TextEditor(text: $snippet.text)
                    .accessibilityLabel("Snippet text")
                    .focused($focus, equals: .text)
                    .font(.body).scrollContentBackground(.hidden)
                    .padding(.vertical, 9).padding(.horizontal, 5)
                    .frame(height: 120)
                    .modifier(EditorField(focused: focus == .text))
            }
            HStack {
                Text("Shortcut").font(.callout.weight(.medium))
                Spacer()
                ShortcutRecorder(shortcut: $snippet.shortcut, owner: .snippet(snippet.id))
            }
            PanelDivider()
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
                            .buttonStyle(PanelButtonStyle(tint: .red))
                    }
                    Spacer()
                    Button("Cancel") { finish() }.keyboardShortcut(.cancelAction)
                    Button("Save") { store.upsert(snippet); finish() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(snippet.text.isEmpty)
                }
            }
        }
    }

    private func finish() { done() }
}

// MARK: - Small pieces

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
                Text(detail).font(.callout).foregroundStyle(PanelStyle.secondary)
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
    let copied: Bool
    var badge: Shortcut? = nil
    var shortcut: KeyboardShortcut? = nil
    var onEdit: (() -> Void)? = nil
    let action: () -> Void
    @State private var hover = false

    @Environment(\.accessibilityReduceMotion) private var reduced

    private var symbol: String {
        if hover { return "doc.on.doc" }
        if onEdit != nil { return "text.quote" }
        if title.hasPrefix("https://") || title.hasPrefix("http://") { return "link" }
        if title.hasPrefix("git ") { return "terminal" }
        if title.contains("@") && !title.contains(" ") { return "envelope" }
        return "text.alignleft"
    }

    var body: some View {
        HStack(spacing: 3) {
            Button(action: action) {
                HStack(spacing: 9) {
                    ZStack {
                        if copied {
                            CopyCheck()
                        } else {
                            Image(systemName: symbol)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(hover ? PanelStyle.violet : PanelStyle.secondary)
                                .contentTransition(.opacity)
                        }
                    }
                    .frame(width: 18, height: 18)
                    .accessibilityHidden(true)
                    Text(title).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                    if copied {
                        Text("Copied")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(PanelStyle.success)
                            .fixedSize()
                            .transition(PanelStyle.slide(5, reduced: reduced))
                    } else if let badge {
                        KeyLabel(shortcut: badge)
                            .modifier(KeySurface(active: hover))
                            .transition(.opacity)
                    }
                }
                .frame(height: 34)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(shortcut)
            .help("Copy to clipboard")
            if let onEdit {
                Button(action: onEdit) {
                    Label("Edit snippet", systemImage: "pencil").labelStyle(.iconOnly)
                }
                .buttonStyle(PanelButtonStyle())
                .help("Edit snippet")
            }
        }
        .padding(.leading, 8).padding(.trailing, onEdit == nil ? 8 : 3)
        .background {
            RoundedRectangle(cornerRadius: 8)
                .fill(copied ? PanelStyle.success.opacity(0.12) : hover ? PanelStyle.violet.opacity(0.10) : .clear)
        }
        .animation(.easeOut(duration: 0.12), value: hover)
        .animation(PanelStyle.change(reduced), value: copied)
        .onHover { hover = $0 }
    }
}

extension String {
    var singleLine: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ⏎ ")
    }
}

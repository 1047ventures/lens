import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The Ask Lens panel (⌘J): a conversation with Claude that can look things up across Lens,
/// propose changes the user approves with one tap, and learn how she likes to work.
struct AskLensView: View {
    @EnvironmentObject private var ai: LensAI
    @EnvironmentObject private var gmail: GmailSync
    @EnvironmentObject private var navigator: Navigator
    @State private var draft = ""
    @State private var voiceBase = ""
    @State private var attached: [URL] = []
    @StateObject private var voice = VoiceInput()
    @State private var showLearned = false
    /// Showing the app change requests she's saving up.
    @State private var showWaiting = false
    @State private var confirmSend = false
    @State private var sending = false
    @EnvironmentObject private var logins: ConnectionStore
    @AppStorage("askLens.approvals") private var approvals = "smart"
    /// Which drafts went into Gmail (by item), and any problem doing it.
    @State private var filedDrafts: Set<UUID> = []
    @State private var draftProblem: String?
    @FocusState private var focused: Bool
    /// A file or picture is being dragged over the panel (and over the drop sheet once it shows).
    @State private var dragOver = false
    @State private var dragOverSheet = false
    @State private var dropSheet = false
    /// Set by the floating box (`AskLensFloat`): dragging the title bar moves it (by how far the mouse has
    /// gone since the press), a double-click puts it back.
    var onMove: ((CGSize) -> Void)? = nil
    var onMoveEnd: (() -> Void)? = nil
    var onReset: (() -> Void)? = nil

    private let suggestions = [
        "What needs my attention this week?",
        "Turn this DM into an inquiry: ",
        "Draft a follow-up for my latest proposal",
        "What do I clear per hour on each option of my latest quote?",
    ]

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Theme.line)
            if showWaiting {
                waitingList
            } else if showLearned {
                learned
            } else {
                conversation
            }
            Divider().overlay(Theme.line)
            composer
        }
        .background(Theme.ground)
        // Drop anywhere on the panel. Once a drag is over it, a sheet covers everything (the text box
        // included, which would otherwise take the drop as text) so the drop always attaches.
        .onDrop(of: Self.dropTypes, isTargeted: $dragOver) { take($0) }
        .overlay {
            if dropSheet {
                ZStack {
                    RoundedRectangle(cornerRadius: 14).fill(Theme.ground.opacity(0.92))
                    RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.violet, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                    VStack(spacing: 8) {
                        Image(systemName: "paperclip.circle.fill").font(Theme.font(size: 34)).foregroundStyle(Palette.violet)
                        Text("Drop to attach").font(Theme.font(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                        Text("Photos, screenshots, PDFs or files").font(Theme.font(size: 12)).foregroundStyle(Theme.text2)
                    }
                }
                .padding(8)
                .onDrop(of: Self.dropTypes, isTargeted: $dragOverSheet) { take($0) }
            }
        }
        .onChange(of: dragOver || dragOverSheet) { _, on in
            // The panel hands the drag to the sheet as it appears: wait a moment before hiding so it doesn't flicker.
            if on { dropSheet = true; return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(150))
                if !dragOver && !dragOverSheet { dropSheet = false }
            }
        }
        .onAppear { takeDraft(); focused = true }
        .onChange(of: navigator.askDraft) { _, _ in takeDraft() }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            // Not clickable, so a drag that starts on the title still moves the box.
            Group {
                Image(systemName: "sparkles").foregroundStyle(Palette.violet)
                Text("Ask Lens").font(Theme.font(size: 15, weight: .bold)).foregroundStyle(Theme.text)
            }
            .allowsHitTesting(false)
            Spacer()
            Menu {
                Picker("Ask before changes", selection: $approvals) {
                    Text("Only big changes (rates, rules, app requests)").tag("smart")
                    Text("Every change").tag("always")
                }
                .pickerStyle(.inline)
            } label: {
                Image(systemName: approvals == "always" ? "hand.raised.fill" : "hand.raised")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .foregroundStyle(Theme.text3)
            .help("When Ask Lens asks before making a change. Small changes come with Undo.")
            if !ai.waiting.isEmpty || showWaiting {
                Button(showWaiting ? "Chat" : "Requests waiting · \(ai.waiting.count)") {
                    showWaiting.toggle()
                    showLearned = false
                }
                .buttonStyle(.plain)
                .font(Theme.font(size: 12, weight: .semibold))
                .foregroundStyle(showWaiting ? Theme.text3 : Palette.gold)
                .help("App changes you've asked for and haven't sent yet. They stay here between chats.")
            }
            Button(showLearned ? "Chat" : "Learned · \(ai.notes.count)") {
                showLearned.toggle()
                showWaiting = false
            }
                .buttonStyle(.plain)
                .font(Theme.font(size: 12, weight: .semibold))
                .foregroundStyle(Theme.text3)
            Button {
                ai.newConversation()
                showLearned = false
                showWaiting = false
            } label: {
                Image(systemName: "square.and.pencil")
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.text3)
            .help("New conversation")
            .disabled(ai.busy)
            Button {
                navigator.askOpen = false
            } label: {
                Image(systemName: "xmark")
                    .font(Theme.font(size: 11, weight: .bold))
                    .foregroundStyle(Theme.text3)
                    .frame(width: 26, height: 26)
                    .background(Theme.panel)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(Theme.line))
            }
            .buttonStyle(.plain)
            .help("Close Ask Lens (⌘J)")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        // The title bar moves the box; a double-click puts it back in its corner.
        .background {
            if let onMove {
                GripArea(cursor: .openHand, dragCursor: .closedHand, onDrag: onMove,
                         onEnd: { onMoveEnd?() }, onDoubleClick: onReset)
            }
        }
    }

    // MARK: Conversation

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if ai.items.isEmpty {
                        intro
                    }
                    ForEach(ai.items) { item in
                        row(item).id(item.id)
                    }
                    if ai.busy {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(ai.status ?? "Thinking…").font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                        }
                        .id("busy")
                    }
                }
                .padding(16)
            }
            .onChange(of: ai.items.count) { _, _ in
                withAnimation { proxy.scrollTo(ai.items.last?.id, anchor: .bottom) }
            }
            .onChange(of: ai.busy) { _, busy in
                if busy { withAnimation { proxy.scrollTo("busy", anchor: .bottom) } }
            }
            // Resizing the box (or the window): the newest message stays in view.
            .onGeometryChange(for: CGSize.self) { $0.size } action: { _ in
                if ai.busy { proxy.scrollTo("busy", anchor: .bottom) }
                else if let last = ai.items.last?.id { proxy.scrollTo(last, anchor: .bottom) }
            }
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ask about anything in Lens, paste in a message, or tell it how you like to work. It asks before changing anything.")
                .font(Theme.font(size: 13)).foregroundStyle(Theme.text3)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(suggestions, id: \.self) { s in
                Button {
                    if s.hasSuffix(": ") { draft = s; focused = true }
                    else { Task { await ai.send(s) } }
                } label: {
                    Text(s).font(Theme.font(size: 12, weight: .semibold))
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.panel)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line))
                        .foregroundStyle(Theme.text2)
                }
                .buttonStyle(.plain)
                .disabled(!ai.hasKey)
            }
        }
    }

    @ViewBuilder
    private func row(_ item: LensAI.Item) -> some View {
        switch item.kind {
        case .user:
            HStack {
                Spacer(minLength: 40)
                Text(item.text).font(Theme.font(size: 13)).foregroundStyle(Theme.text)
                    .padding(10)
                    .background(Palette.violet.opacity(0.16))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .textSelection(.enabled)
            }
        case .assistant:
            Text(markdown(item.text)).font(Theme.font(size: 13)).foregroundStyle(Theme.text2)
                .lineSpacing(3)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        case .action:
            if let action = item.action { actionCard(action) }
        case .draft:
            if let d = item.draft { draftCard(d, item: item.id) }
        case .done:
            HStack(spacing: 8) {
                Image(systemName: item.undone ? "arrow.uturn.backward.circle" : "checkmark.circle.fill")
                    .foregroundStyle(item.undone ? Theme.muted : Theme.teal)
                Text((item.undone ? "Undone: " : "Done: ") + item.text)
                    .font(Theme.font(size: 12)).foregroundStyle(item.undone ? Theme.muted : Theme.text2)
                    .strikethrough(item.undone)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if item.canUndo && !item.undone {
                    Button("Undo") { ai.undo(item.id) }.buttonStyle(.link).font(Theme.font(size: 12))
                }
            }
        case .info:
            Text(item.text).font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
        case .error:
            Label(item.text, systemImage: "exclamationmark.triangle.fill")
                .font(Theme.font(size: 12)).foregroundStyle(Theme.coral)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func actionCard(_ action: LensAI.Action) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(action.summary).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            switch action.state {
            case .waiting:
                HStack(spacing: 8) {
                    Button("Approve") { ai.decide(action.id, approve: true) }.buttonStyle(PrimaryButtonStyle())
                    Button("Skip") { ai.decide(action.id, approve: false) }.buttonStyle(SecondaryButtonStyle())
                }
            case .approved:
                Label("Approved", systemImage: "checkmark.circle.fill").font(Theme.font(size: 12)).foregroundStyle(Theme.teal)
            case .skipped:
                Label("Skipped", systemImage: "xmark.circle").font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel)
        .accentBar(action.state == .waiting ? Theme.amber : Theme.line, cornerRadius: 10)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
    }

    private func draftCard(_ d: LensAI.Draft, item: UUID) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                ColorLabel("Draft email", Palette.blue)
                Spacer()
            }
            if !d.to.isEmpty { Text("To: \(d.to)").font(Theme.font(size: 12)).foregroundStyle(Theme.muted) }
            Text(d.subject).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
            Text(d.body).font(Theme.font(size: 13)).foregroundStyle(Theme.text2).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if let draftProblem { Text(draftProblem).font(Theme.font(size: 12)).foregroundStyle(Theme.amber) }
            HStack(spacing: 8) {
                if logins.gmailReady {
                    if filedDrafts.contains(item) {
                        Label("In Gmail drafts", systemImage: "checkmark.circle.fill").font(Theme.font(size: 12)).foregroundStyle(Theme.teal)
                        Button("Open Gmail drafts") { BackOffice.openGmailDrafts() }.buttonStyle(SecondaryButtonStyle())
                    } else {
                        Button(d.threadID == nil ? "Put in Gmail drafts" : "Put in Gmail drafts (as a reply)") {
                            Task {
                                do {
                                    let token = try await logins.googleAccessToken()
                                    _ = try await GmailAPI.createDraft(to: d.to, subject: d.subject, body: d.body, threadID: d.threadID, token: token)
                                    filedDrafts.insert(item)
                                    draftProblem = nil
                                } catch {
                                    draftProblem = (error as? LocalizedError)?.errorDescription ?? "Gmail didn't take the draft just now."
                                }
                            }
                        }
                        .buttonStyle(PrimaryButtonStyle())
                    }
                }
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString("\(d.subject)\n\n\(d.body)", forType: .string)
                }
                .buttonStyle(SecondaryButtonStyle())
                Button("Open in Mail") {
                    var c = URLComponents()
                    c.scheme = "mailto"
                    c.path = d.to
                    c.queryItems = [URLQueryItem(name: "subject", value: d.subject), URLQueryItem(name: "body", value: d.body)]
                    if let url = c.url { NSWorkspace.shared.open(url) }
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel)
        .accentBar(Palette.blue, cornerRadius: 10)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
    }

    // MARK: Requests waiting

    private var waitingList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ColorLabel("Requests waiting · \(ai.waiting.count)", Palette.gold)
                Text("App changes you've asked for and haven't sent yet. They stay here when you close a chat or update Lens. Ask Lens to add more, or send them all as one request when you're ready.")
                    .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if ai.waiting.isEmpty {
                    Text("Nothing waiting.").font(Theme.font(size: 13)).foregroundStyle(Theme.text3)
                }
                ForEach(Array(ai.waiting.enumerated()), id: \.element.id) { i, r in
                    HStack(alignment: .top, spacing: 8) {
                        Text("\(i + 1).").font(Theme.font(size: 13, weight: .bold)).foregroundStyle(Palette.gold)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(r.title).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                            Text(r.details).font(Theme.font(size: 12)).foregroundStyle(Theme.text2)
                                .lineLimit(4)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("Saved " + r.created.formatted(date: .abbreviated, time: .omitted))
                                .font(Theme.font(size: 11)).foregroundStyle(Theme.muted)
                        }
                        Spacer(minLength: 4)
                        Button { ai.removeWaiting(r) } label: { Image(systemName: "trash") }
                            .buttonStyle(.plain).foregroundStyle(Theme.muted).help("Take this one off the list")
                    }
                    .padding(10)
                    .background(Theme.panel)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                if !ai.waiting.isEmpty {
                    Button(sending ? "Sending…" : ai.waiting.count == 1 ? "Send it" : "Send all \(ai.waiting.count) as one request") {
                        confirmSend = true
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(sending)
                    .padding(.top, 4)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .confirmationDialog("Send to the developer?", isPresented: $confirmSend) {
            Button(ai.waiting.count == 1 ? "Send it" : "Send all \(ai.waiting.count)") {
                sending = true
                Task {
                    await ai.sendWaiting()
                    sending = false
                    showWaiting = false
                    showLearned = true
                }
            }
            Button("Not yet", role: .cancel) {}
        } message: {
            Text("It's posted on GitHub as one request, where anyone can read it. The update usually shows up within an hour.")
        }
    }

    // MARK: Learned

    private func ignoredRow(_ text: String, remove: @escaping () -> Void) -> some View {
        HStack {
            Text(text).font(Theme.font(size: 13)).foregroundStyle(Theme.text2)
            Spacer()
            Button("Remove", action: remove).buttonStyle(.plain).font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
        }
        .padding(10)
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var learned: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ColorLabel("What Lens has learned", Palette.violet)
                Text("Lens follows these in every conversation. Tell it \"remember that…\" to add one, or edit and delete them here.")
                    .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if ai.notes.isEmpty {
                    Text("Nothing yet.").font(Theme.font(size: 13)).foregroundStyle(Theme.text3)
                }
                ForEach(ai.notes) { note in
                    HStack(alignment: .top, spacing: 8) {
                        TextField("", text: Binding(get: { note.text }, set: { ai.editNote(note, text: $0) }), axis: .vertical)
                            .textFieldStyle(.plain)
                            .font(Theme.font(size: 13))
                            .foregroundStyle(Theme.text2)
                        Button { ai.forget(note) } label: { Image(systemName: "trash") }
                            .buttonStyle(.plain).foregroundStyle(Theme.muted).help("Forget this")
                    }
                    .padding(10)
                    .background(Theme.panel)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                if !gmail.blockedSenders.isEmpty || !gmail.blockedDomains.isEmpty {
                    ColorLabel("Lens ignores", Palette.violet).padding(.top, 10)
                    Text("Email and messages from these never show up as suggestions.")
                        .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                    ForEach(gmail.blockedDomains, id: \.self) { d in
                        ignoredRow("Everyone at \(d)") { gmail.unblockDomain(d) }
                    }
                    ForEach(gmail.blockedSenders, id: \.self) { e in
                        ignoredRow(e) { gmail.unblockSender(e) }
                    }
                }
                if !ai.requests.isEmpty {
                    ColorLabel("Change requests sent", Palette.gold).padding(.top, 10)
                    ForEach(ai.requests.reversed()) { r in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(r.title).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                            HStack {
                                Text(r.created.formatted(date: .abbreviated, time: .omitted)).font(Theme.font(size: 11)).foregroundStyle(Theme.muted)
                                if let link = r.link, let url = URL(string: link) {
                                    Link("View on GitHub ↗", destination: url).font(Theme.font(size: 11))
                                } else {
                                    Text("sent by email").font(Theme.font(size: 11)).foregroundStyle(Theme.muted)
                                }
                            }
                        }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Composer

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !ai.hasKey {
                Button {
                    navigator.open(.logins)
                } label: {
                    Label("Connect Claude in Log-ins to start", systemImage: "key.fill")
                        .font(Theme.font(size: 12, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.amber)
            }
            if !attached.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(attached, id: \.self) { url in
                            HStack(spacing: 4) {
                                Image(systemName: "paperclip").font(Theme.font(size: 10))
                                Text(url.lastPathComponent).font(Theme.font(size: 11)).lineLimit(1)
                                Button { attached.removeAll { $0 == url } } label: {
                                    Image(systemName: "xmark").font(Theme.font(size: 9, weight: .bold))
                                }.buttonStyle(.plain).help("Remove")
                            }
                            .foregroundStyle(Theme.text2)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Theme.raised).clipShape(Capsule())
                        }
                    }
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                Button { pickFiles() } label: {
                    Image(systemName: "paperclip.circle.fill").font(Theme.font(size: 24))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.text3)
                .help("Attach photos, PDFs or files")
                TextField("Ask Lens…", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(Theme.font(size: 13))
                    .lineLimit(1...10)
                    .focused($focused)
                    .padding(10)
                    .background(Theme.panel)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
                    .onSubmit(send)
                    .newLineOnShiftReturn()
                    .onChange(of: voice.text) { _, spoken in
                        guard !spoken.isEmpty else { return }
                        draft = voiceBase.isEmpty ? spoken : voiceBase + " " + spoken
                    }
                Button {
                    if !voice.listening { voiceBase = draft.trimmingCharacters(in: .whitespacesAndNewlines) }
                    voice.toggle()
                } label: {
                    Image(systemName: voice.listening ? "stop.circle.fill" : "mic.circle.fill").font(Theme.font(size: 24))
                        .symbolEffect(.pulse, isActive: voice.listening)
                }
                .buttonStyle(.plain)
                .foregroundStyle(voice.listening ? Theme.coral : Theme.text3)
                .help(voice.listening ? "Stop listening" : "Talk instead of typing")
                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill").font(Theme.font(size: 24))
                }
                .buttonStyle(.plain)
                .foregroundStyle(canSend ? Palette.violet : Theme.track)
                .disabled(!canSend)
                .keyboardShortcut(.return, modifiers: .command)
            }
            if voice.listening {
                HStack(spacing: 6) {
                    Image(systemName: "waveform").font(Theme.font(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.coral)
                        .symbolEffect(.variableColor.iterative, isActive: true)
                    Text("Listening. Pause as long as you like, then tap stop when you're done.")
                        .font(Theme.font(size: 11)).foregroundStyle(Theme.text2)
                }
            } else if let problem = voice.problem {
                Text(problem).font(Theme.font(size: 11)).foregroundStyle(Theme.amber).fixedSize(horizontal: false, vertical: true)
            }
            Text(ai.monthSpend > 0 ? "About \(String(format: "$%.2f", ai.monthSpend)) used this month" : "Uses Claude Opus 5.5 · charged to the connected Anthropic account")
                .font(Theme.font(size: 10)).foregroundStyle(Theme.muted)
        }
        .padding(12)
    }

    // MARK: Drag and drop

    private static let dropTypes: [UTType] = [.fileURL, .image]

    /// Files come in as they are. Pictures with no file behind them (from Photos or a web page)
    /// are saved as a PNG in a temporary folder and attached from there.
    private func take(_ providers: [NSItemProvider]) -> Bool {
        var took = false
        for p in providers {
            if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                took = true
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    if let url { Task { @MainActor in attach(url) } }
                }
            } else if p.canLoadObject(ofClass: NSImage.self) {
                took = true
                let name = p.suggestedName
                _ = p.loadObject(ofClass: NSImage.self) { image, _ in
                    guard let image = image as? NSImage, let url = Self.savePicture(image, name: name) else { return }
                    Task { @MainActor in attach(url) }
                }
            }
        }
        if took { focused = true }
        return took
    }

    private func attach(_ url: URL) {
        if !attached.contains(url) { attached.append(url) }
    }

    nonisolated private static func savePicture(_ image: NSImage, name: String?) -> URL? {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Lens drops", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var base = (name ?? "").trimmingCharacters(in: .whitespaces)
        if base.isEmpty { base = "Picture" }
        base = URL(fileURLWithPath: base).deletingPathExtension().lastPathComponent
        let url = folder.appendingPathComponent("\(base) \(UUID().uuidString.prefix(4)).png")
        do { try png.write(to: url); return url } catch { return nil }
    }

    private var canSend: Bool {
        ai.hasKey && !ai.busy && (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attached.isEmpty)
    }

    private func pickFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "Attach"
        panel.message = "Photos, PDFs or text files for Lens to look at."
        if panel.runModal() == .OK { attached.append(contentsOf: panel.urls.filter { !attached.contains($0) }) }
    }

    private func takeDraft() {
        guard let text = navigator.askDraft else { return }
        draft = text
        navigator.askDraft = nil
        focused = true
    }


    private func send() {
        guard canSend else { return }
        voice.cancel()
        let text = draft, files = attached
        draft = ""
        voiceBase = ""
        attached = []
        Task { await ai.send(text, attachments: files) }
    }

    private func markdown(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}

/// Chat boxes: Return sends (through `.onSubmit`), Shift+Return starts a new line where the cursor is.
/// While an input method is still composing (accents, Japanese, Chinese…), keys are left alone so
/// Return confirms the character instead of sending.
private struct NewLineOnShiftReturn: ViewModifier {
    func body(content: Content) -> some View {
        content.onKeyPress(.return, phases: .down) { press in
            guard press.modifiers.contains(.shift) else { return .ignored }
            guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView,
                  !editor.hasMarkedText() else { return .ignored }
            editor.insertNewlineIgnoringFieldEditor(nil)
            return .handled
        }
    }
}

extension View {
    /// Use on a vertical `TextField` that sends with `.onSubmit`: Shift+Return adds a line break instead.
    func newLineOnShiftReturn() -> some View { modifier(NewLineOnShiftReturn()) }
}

// MARK: - Floating box

/// Ask Lens as a box floating over the page, which stays usable behind it. It opens in the
/// bottom-right corner; drag the title bar to move it, any edge or corner to resize it, and
/// double-click the title bar to put it back. Where it sits and its size are remembered on this Mac.
struct AskLensFloat: View {
    @State private var saved: CGRect? = AskLensFloat.load()
    /// The box while a move or resize is under way, and where it was when that began.
    @State private var live: CGRect?
    @State private var start: CGRect?

    static let minSize = CGSize(width: 260, height: 180)
    private static let key = "askLens.box"

    var body: some View {
        GeometryReader { geo in
            let box = live ?? fit(saved, in: geo.size)
            AskLensView(
                onMove: { t in
                    let r = begin(box)
                    live = CGRect(x: min(max(r.minX + t.width, 8), max(8, geo.size.width - r.width - 8)),
                                  y: min(max(r.minY + t.height, 8), max(8, geo.size.height - r.height - 8)),
                                  width: r.width, height: r.height)
                },
                onMoveEnd: end,
                onReset: {
                    live = nil; start = nil; saved = nil
                    UserDefaults.standard.removeObject(forKey: Self.key)
                }
            )
            .background(Theme.ground)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Theme.line))
            .overlay { grips(box, in: geo.size) }
            .opacity(live != nil ? 0.94 : 1)
            .shadow(color: .black.opacity(0.4), radius: 30, y: 14)
            .frame(width: box.width, height: box.height)
            .offset(x: box.minX, y: box.minY)
        }
    }

    /// Where the box goes in an area this size: the corner until it's been moved, and always fully inside.
    private func fit(_ p: CGRect?, in area: CGSize) -> CGRect {
        guard let p else {
            let w = max(min(440, area.width - 32), 0), h = max(min(640, area.height - 32), 0)
            return CGRect(x: area.width - w - 16, y: area.height - h - 16, width: w, height: h)
        }
        let w = min(max(p.width, Self.minSize.width), area.width - 16)
        let h = min(max(p.height, Self.minSize.height), area.height - 16)
        let x = min(max(p.minX, 8), area.width - w - 8)
        let y = min(max(p.minY, 8), area.height - h - 8)
        return CGRect(x: x, y: y, width: max(w, 0), height: max(h, 0))
    }

    private func begin(_ box: CGRect) -> CGRect {
        if let start { return start }
        start = box
        return box
    }

    private func end() {
        if let live {
            saved = live
            UserDefaults.standard.set([live.minX, live.minY, live.width, live.height].map { Double($0.rounded()) }, forKey: Self.key)
        }
        live = nil; start = nil
    }

    private static func load() -> CGRect? {
        guard let a = UserDefaults.standard.array(forKey: key) as? [Double], a.count == 4 else { return nil }
        return CGRect(x: a[0], y: a[1], width: a[2], height: a[3])
    }

    // MARK: Resizing

    /// Resize from any edge or corner. The top edge makes it shorter without moving the bottom.
    private func resize(_ edge: Edge.Set, _ t: CGSize, box: CGRect, area: CGSize) {
        let r = begin(box), mw = Self.minSize.width, mh = Self.minSize.height
        var n = r
        if edge.contains(.trailing) { n.size.width = min(max(r.width + t.width, mw), area.width - r.minX - 8) }
        if edge.contains(.bottom) { n.size.height = min(max(r.height + t.height, mh), area.height - r.minY - 8) }
        if edge.contains(.leading) {
            let w = min(max(r.width - t.width, mw), r.maxX - 8)
            n.size.width = w; n.origin.x = r.maxX - w
        }
        if edge.contains(.top) {
            let h = min(max(r.height - t.height, mh), r.maxY - 8)
            n.size.height = h; n.origin.y = r.maxY - h
        }
        live = n
    }

    @ViewBuilder
    private func grips(_ box: CGRect, in area: CGSize) -> some View {
        ZStack {
            // Edges: 8pt strips, kept clear of the corners.
            grip([.top], .upDown, box: box, area: area)
                .frame(height: 8).padding(.horizontal, 14)
                .overlay(alignment: .top) {
                    Capsule().fill(Theme.line).frame(width: 36, height: 4).padding(.top, 3).allowsHitTesting(false)
                }
                .frame(maxHeight: .infinity, alignment: .top)
            grip([.bottom], .upDown, box: box, area: area)
                .frame(height: 8).padding(.horizontal, 14)
                .frame(maxHeight: .infinity, alignment: .bottom)
            grip([.leading], .leftRight, box: box, area: area)
                .frame(width: 8).padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            grip([.trailing], .leftRight, box: box, area: area)
                .frame(width: 8).padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .trailing)
            // Corners: 18pt squares.
            grip([.top, .leading], .diagonalDown, box: box, area: area)
                .frame(width: 18, height: 18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            grip([.top, .trailing], .diagonalUp, box: box, area: area)
                .frame(width: 18, height: 18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            grip([.bottom, .leading], .diagonalUp, box: box, area: area)
                .frame(width: 18, height: 18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            grip([.bottom, .trailing], .diagonalDown, box: box, area: area)
                .frame(width: 18, height: 18)
                .overlay(alignment: .bottomTrailing) {
                    // The small corner mark, like Ask Yo's.
                    Path { p in
                        p.move(to: CGPoint(x: 9, y: 0))
                        p.addLine(to: CGPoint(x: 9, y: 5))
                        p.addQuadCurve(to: CGPoint(x: 5, y: 9), control: CGPoint(x: 9, y: 9))
                        p.addLine(to: CGPoint(x: 0, y: 9))
                    }
                    .stroke(Theme.muted, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .frame(width: 9, height: 9)
                    .opacity(0.7)
                    .padding(8)
                    .allowsHitTesting(false)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
    }

    private func grip(_ edge: Edge.Set, _ cursor: GripCursor, box: CGRect, area: CGSize) -> some View {
        GripArea(cursor: cursor.ns, onDrag: { resize(edge, $0, box: box, area: area) }, onEnd: end)
    }
}

/// The resize cursors: left/right, up/down, and the two diagonals.
enum GripCursor {
    case leftRight, upDown, diagonalDown, diagonalUp

    var ns: NSCursor {
        switch self {
        case .leftRight: return .resizeLeftRight
        case .upDown: return .resizeUpDown
        case .diagonalDown, .diagonalUp:
            if #available(macOS 15, *) {
                return .frameResize(position: self == .diagonalDown ? .bottomRight : .topRight, directions: .all)
            }
            return .crosshair
        }
    }
}

/// A part of the box that moves or resizes it. Plain AppKit, so the Mac shows the right cursor over it
/// and the drag keeps following the mouse even when it runs past the box.
struct GripArea: NSViewRepresentable {
    var cursor: NSCursor
    var dragCursor: NSCursor? = nil
    /// How far the mouse has gone since the press (right and down are positive).
    var onDrag: (CGSize) -> Void
    var onEnd: () -> Void
    var onDoubleClick: (() -> Void)? = nil

    func makeNSView(context: Context) -> GripView { GripView() }

    func updateNSView(_ view: GripView, context: Context) {
        view.cursor = cursor
        view.dragCursor = dragCursor ?? cursor
        view.onDrag = onDrag
        view.onEnd = onEnd
        view.onDoubleClick = onDoubleClick
        view.window?.invalidateCursorRects(for: view)
    }

    final class GripView: NSView {
        var cursor = NSCursor.arrow
        var dragCursor = NSCursor.arrow
        var onDrag: (CGSize) -> Void = { _ in }
        var onEnd: () -> Void = {}
        var onDoubleClick: (() -> Void)?
        private var pressedAt: NSPoint?

        override func resetCursorRects() { addCursorRect(bounds, cursor: cursor) }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2, let onDoubleClick {
                pressedAt = nil
                onDoubleClick()
                return
            }
            pressedAt = event.locationInWindow
            dragCursor.set()
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start = pressedAt else { return }
            let p = event.locationInWindow
            dragCursor.set()
            onDrag(CGSize(width: p.x - start.x, height: start.y - p.y))
        }

        override func mouseUp(with event: NSEvent) {
            guard pressedAt != nil else { return }
            pressedAt = nil
            onEnd()
            window?.invalidateCursorRects(for: self)
        }
    }
}

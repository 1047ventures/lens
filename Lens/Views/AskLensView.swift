import SwiftUI
import AppKit
import ImageIO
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
    /// A file was dragged over the panel: show the drop area.
    @State private var dropTargeted = false
    /// Why a dropped, pasted or picked file couldn't be attached.
    @State private var attachProblem: String?
    @State private var pasteMonitor: Any?
    @StateObject private var voice = VoiceInput()
    @State private var showLearned = false
    @EnvironmentObject private var logins: ConnectionStore
    @AppStorage("askLens.approvals") private var approvals = "smart"
    /// Which drafts went into Gmail (by item), and any problem doing it.
    @State private var filedDrafts: Set<UUID> = []
    @State private var draftProblem: String?
    @FocusState private var focused: Bool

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
            if showLearned {
                learned
            } else {
                conversation
            }
            Divider().overlay(Theme.line)
            composer
        }
        .background(Theme.ground)
        .overlay { if dropTargeted { dropArea } }
        .onDrop(of: [.fileURL, .image, .pdf, .url], isTargeted: $dropTargeted) { take($0) }
        .onAppear { takeDraft(); focused = true; watchPaste() }
        .onDisappear {
            if let pasteMonitor { NSEvent.removeMonitor(pasteMonitor) }
            pasteMonitor = nil
        }
        .onChange(of: navigator.askDraft) { _, _ in takeDraft() }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles").foregroundStyle(Palette.violet)
            Text("Ask Lens").font(Theme.font(size: 15, weight: .bold)).foregroundStyle(Theme.text)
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
            Button(showLearned ? "Chat" : "Learned · \(ai.notes.count)") { showLearned.toggle() }
                .buttonStyle(.plain)
                .font(Theme.font(size: 12, weight: .semibold))
                .foregroundStyle(Theme.text3)
            Button {
                ai.newConversation()
                showLearned = false
            } label: {
                Image(systemName: "square.and.pencil")
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.text3)
            .help("New conversation")
            .disabled(ai.busy)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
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
                            AttachmentChip(url: url) { attached.removeAll { $0 == url } }
                        }
                    }
                    .padding(.top, 4)
                }
            }
            if let attachProblem {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.circle").font(Theme.font(size: 11))
                    Text(attachProblem).font(Theme.font(size: 11)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button { self.attachProblem = nil } label: {
                        Image(systemName: "xmark").font(Theme.font(size: 9, weight: .bold))
                    }.buttonStyle(.plain).help("Dismiss")
                }
                .foregroundStyle(Theme.amber)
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
                    .lineLimit(1...8)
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
                Text("Listening… tap stop when you're done, then send.")
                    .font(Theme.font(size: 11)).foregroundStyle(Theme.text2)
            } else if let problem = voice.problem {
                Text(problem).font(Theme.font(size: 11)).foregroundStyle(Theme.amber).fixedSize(horizontal: false, vertical: true)
            }
            Text(ai.monthSpend > 0 ? "About \(String(format: "$%.2f", ai.monthSpend)) used this month" : "Uses Claude Opus 5.5 · charged to the connected Anthropic account")
                .font(Theme.font(size: 10)).foregroundStyle(Theme.muted)
        }
        .padding(12)
    }

    // MARK: Attaching files

    /// Shown over the whole panel while files are dragged over it.
    private var dropArea: some View {
        ZStack {
            Theme.ground.opacity(0.9)
            VStack(spacing: 8) {
                Image(systemName: "paperclip").font(Theme.font(size: 28, weight: .semibold))
                Text("Drop to attach").font(Theme.font(size: 15, weight: .bold))
                Text("Photos, PDFs and documents").font(Theme.font(size: 11)).foregroundStyle(Theme.text2)
            }
            .foregroundStyle(Palette.violet)
        }
        .overlay(RoundedRectangle(cornerRadius: 12)
            .strokeBorder(Palette.violet, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            .padding(8))
        .allowsHitTesting(false)
    }

    /// Adds files to the message being written, the same way the paperclip does, and says why any can't go.
    private func add(_ urls: [URL]) {
        var problems: [String] = []
        for url in urls where !attached.contains(url) {
            if let problem = Attachments.problem(with: url) {
                problems.append(problem)
            } else {
                attached.append(url)
            }
        }
        attachProblem = problems.isEmpty ? nil : problems.joined(separator: " ")
        focused = true
    }

    /// Files dropped on the panel: from Finder or the desktop, pictures from Photos, or images from a web page.
    private func take(_ providers: [NSItemProvider]) -> Bool {
        var handled = false
        for p in providers {
            if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                handled = true
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in add([url]) }
                }
            } else if let typeID = p.registeredTypeIdentifiers.first(where: {
                guard let t = UTType($0) else { return false }
                return t.conforms(to: .image) || t.conforms(to: .pdf)
            }) {
                // Photos and browsers hand over a copy that only lasts a moment, so keep our own.
                handled = true
                let name = p.suggestedName
                _ = p.loadFileRepresentation(forTypeIdentifier: typeID) { file, _ in
                    let kept = file.flatMap { Attachments.keep($0, name: name, type: UTType(typeID)) }
                    Task { @MainActor in
                        if let kept { add([kept]) } else { attachProblem = "That picture couldn't be attached. Save it to your desktop, then drag it in from there." }
                    }
                }
            } else if p.canLoadObject(ofClass: URL.self) {
                // A link: attach what it points to when it's a picture or PDF, otherwise put the link in the message.
                handled = true
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in
                        if let file = await Attachments.download(url) {
                            add([file])
                        } else {
                            let link = url.absoluteString
                            draft = draft.isEmpty ? link : draft + " " + link
                            focused = true
                        }
                    }
                }
            }
        }
        return handled
    }

    /// Cmd+V in the chat box with a picture or files copied: attach them. Text pastes as usual.
    private func watchPaste() {
        guard pasteMonitor == nil else { return }
        pasteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard focused,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  event.charactersIgnoringModifiers?.lowercased() == "v",
                  pasteAttachments() else { return event }
            return nil
        }
    }

    /// Attaches copied files or a copied picture. False when there's only text to paste.
    private func pasteAttachments() -> Bool {
        let board = NSPasteboard.general
        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            add(urls)
            return true
        }
        // Copied text (which can carry a picture of itself) pastes as text.
        if let text = board.string(forType: .string), !text.isEmpty { return false }
        let png = board.data(forType: .png)
            ?? board.data(forType: .tiff).flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }
        guard let png else { return false }
        let count = attached.filter { $0.lastPathComponent.hasPrefix("Pasted picture") }.count
        let name = count == 0 ? "Pasted picture" : "Pasted picture \(count + 1)"
        if let file = Attachments.save(png, name: name, type: .png) {
            add([file])
        } else {
            attachProblem = "That picture couldn't be attached. Save it to your desktop, then drag it in from there."
        }
        return true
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
        if panel.runModal() == .OK { add(panel.urls) }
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
        attachProblem = nil
        Task { await ai.send(text, attachments: files) }
    }

    private func markdown(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}

/// One attachment above the chat box: a small picture for photos, a chip with the name for other files.
private struct AttachmentChip: View {
    let url: URL
    let remove: () -> Void
    @State private var thumbnail: CGImage?

    private var type: UTType? { UTType(filenameExtension: url.pathExtension.lowercased()) }

    var body: some View {
        if type?.conforms(to: .image) == true {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let thumbnail {
                        Image(decorative: thumbnail, scale: 2).resizable().scaledToFill()
                    } else {
                        Theme.raised.overlay(Image(systemName: "photo").foregroundStyle(Theme.text3))
                    }
                }
                .frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line))
                Button(action: remove) {
                    Image(systemName: "xmark.circle.fill").font(Theme.font(size: 15))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.6))
                }
                .buttonStyle(.plain).help("Remove")
                .offset(x: 5, y: -5)
            }
            .help(url.lastPathComponent)
            .task(id: url) {
                let url = url
                thumbnail = await Task.detached { Self.smallImage(url) }.value
            }
        } else {
            HStack(spacing: 4) {
                Image(systemName: type?.conforms(to: .pdf) == true ? "doc.richtext" : "doc.text").font(Theme.font(size: 11))
                Text(url.lastPathComponent).font(Theme.font(size: 11)).lineLimit(1).truncationMode(.middle)
                Button(action: remove) {
                    Image(systemName: "xmark").font(Theme.font(size: 9, weight: .bold))
                }.buttonStyle(.plain).help("Remove")
            }
            .foregroundStyle(Theme.text2)
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(Theme.raised).clipShape(Capsule())
            .frame(maxWidth: 220)
        }
    }

    /// A small copy of a photo for the preview, without loading the whole thing.
    private static func smallImage(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 120]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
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

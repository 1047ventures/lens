import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The quotes and proposals on one project or deal, with an Upload button. Uploaded files are read by
/// Claude so the price and what it covered go into Emma's quote history.
struct QuotesPanel: View {
    var projectID: UUID?
    var dealID: UUID?
    var client: String
    @EnvironmentObject private var quotes: QuoteStore
    @EnvironmentObject private var ai: LensAI
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var deals: DealStore
    @EnvironmentObject private var navigator: Navigator
    @State private var drafting = false
    @State private var draftNote: String?
    @State private var typing: Quote?
    @State private var pricing = false

    private var list: [Quote] {
        quotes.quotes.filter { q in
            (projectID != nil && q.projectID == projectID) || (dealID != nil && q.dealID == dealID)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel("Proposals and quotes · \(list.count)")
            if list.isEmpty {
                Text(dealID == nil
                     ? "Upload the proposal or quote you sent. Lens keeps the file here, reads the price and what it covered, and remembers it for pricing future jobs."
                     : "Upload your own proposal or quote, type one in, or let Lens make one for you from your usual prices. You can change anything before it goes out.")
                    .font(Theme.font(size: 13)).foregroundStyle(Theme.text3).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(list) { q in QuoteRow(quote: q) }
            HStack(spacing: 10) {
                Button("Upload a proposal or quote…") {
                    quotes.upload(projectID: projectID, dealID: dealID, client: client, ai: ai, projects: projects, deals: deals)
                }
                .buttonStyle(PrimaryButtonStyle())
                Button("Type in my own quote") {
                    var q = Quote(date: Date(), client: client, title: "")
                    q.source = "Typed in"
                    q.projectID = projectID ?? dealID.flatMap { deals.deal(id: $0)?.projectID }
                    q.dealID = dealID
                    typing = q
                }
                .buttonStyle(SecondaryButtonStyle())
                .help("Enter the price, lines and options of a quote yourself")
                if dealID != nil {
                    Button("Work out a price with Lens") { pricing = true }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(!ai.hasKey)
                        .help(ai.hasKey ? "Lens asks what it needs one question at a time, checks what others nearby publish for similar work, and suggests low, fair and high. You pick." : "Connect Claude in Log-ins first")
                    Button(drafting ? "Lens is writing it…" : "Have Lens make one") { draft() }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(drafting || !ai.hasKey)
                        .help(ai.hasKey
                              ? "Lens drafts the proposal from the emails, calls and notes on this job, starting from your own offers. It never fills in prices: you pick each one. Anything you already wrote stays."
                              : "Connect Claude in Log-ins first")
                }
                if drafting { ProgressView().controlSize(.small) }
                if let reading = quotes.reading {
                    ProgressView().controlSize(.small)
                    Text(reading).font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                }
            }
            if let draftNote {
                Text(draftNote + " Change anything in the proposal before you send it.")
                    .font(Theme.font(size: 12)).foregroundStyle(Theme.text3).fixedSize(horizontal: false, vertical: true)
            }
            if let problem = quotes.problem {
                Text(problem).font(Theme.font(size: 12)).foregroundStyle(Theme.amber).fixedSize(horizontal: false, vertical: true)
            }
        }
        .panel(padding: 22)
        .sheet(item: $typing) { QuoteEditor(initial: $0) }
        .sheet(isPresented: $pricing) { if let dealID { PricingChatSheet(dealID: dealID) } }
    }

    /// Lens writes the proposal, then opens it so she can look it over.
    private func draft() {
        guard let id = dealID, let deal = deals.deal(id: id) else { return }
        drafting = true
        quotes.problem = nil
        draftNote = nil
        Task {
            do {
                let result = try await ai.draftProposal(deal, history: quotes.history(deals: deals))
                deals.update(result.deal)
                draftNote = result.priceNote
                navigator.builderDealID = id
            } catch {
                quotes.problem = error.localizedDescription
            }
            drafting = false
        }
    }
}

/// One quote: who, when, how much, and whether it went ahead.
struct QuoteRow: View {
    let quote: Quote
    var showClient = false
    @EnvironmentObject private var quotes: QuoteStore
    @EnvironmentObject private var ai: LensAI
    @State private var confirmRemove = false
    @State private var editing = false
    @EnvironmentObject private var deals: DealStore
    @EnvironmentObject private var projects: ProjectStore

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            if !quote.packages.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(quote.packages, id: \.self) { p in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: quote.chosen == p.name ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(quote.chosen == p.name ? Theme.teal : Theme.muted)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(p.name).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text2)
                                if !p.includes.isEmpty {
                                    Text(p.includes).font(Theme.font(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            Spacer()
                            Text(p.amount.map { Money.string($0) } ?? "").font(Theme.font(size: 13)).foregroundStyle(Theme.text2)
                        }
                    }
                    if quote.packages.count > 1 {
                        Menu {
                            ForEach(quote.packages, id: \.self) { p in
                                Button(p.name + (p.amount.map { " · " + Money.string($0) } ?? "")) {
                                    quotes.choose(p.name, in: quote, deals: deals, projects: projects)
                                }
                            }
                        } label: {
                            Text(quote.chosen == nil ? "Which one did they choose?" : "They chose \(quote.chosen ?? "")")
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                }
                .padding(.leading, 30)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: quote.source == "Lens proposal" ? "doc.richtext" : quote.source == "Email" ? "envelope" : "doc.text")
                .foregroundStyle(Theme.muted).frame(width: 18)
            VStack(alignment: .leading, spacing: 3) {
                Text(showClient && !quote.client.isEmpty ? "\(quote.client) · \(quote.title)" : quote.title)
                    .font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Text(details).font(Theme.font(size: 12)).foregroundStyle(Theme.muted).lineLimit(2)
            }
            Spacer()
            if quote.source == "Lens proposal" {
                Text(quote.amount.map { Money.string($0) } ?? "")
                    .font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
            } else {
                // Emma can type the price herself, or correct what Lens read.
                TextField("Price", text: Binding(
                    get: { quote.amount.map { String(Int($0.rounded())) } ?? "" },
                    set: { text in
                        let digits = text.filter(\.isNumber)
                        quotes.setPrice(quote, digits.isEmpty ? nil : Double(digits), deals: deals, projects: projects)
                    }))
                    .textFieldStyle(.roundedBorder).frame(width: 84).multilineTextAlignment(.trailing)
                    .help("The price. Type it in if Lens couldn't read it.")
            }
            if quote.source != "Lens proposal" {
                Button("Edit details") { editing = true }
                    .buttonStyle(SecondaryButtonStyle())
                    .help("Change the price, lines and options on this quote")
                if quote.isFile {
                    Button("Open") { open() }.buttonStyle(SecondaryButtonStyle())
                    Button("Read again") {
                        Task { await quotes.reread(quote, ai: ai, projects: projects, deals: deals) }
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(quotes.reading != nil)
                }
                Button {
                    if confirmRemove { quotes.remove(quote) } else { confirmRemove = true }
                } label: {
                    if confirmRemove { Text("Remove?").font(Theme.font(size: 12, weight: .semibold)).foregroundStyle(Theme.coral) }
                    else { Image(systemName: "trash").foregroundStyle(Theme.muted) }
                }
                .buttonStyle(.plain)
                .help("Remove this quote from Lens. Your file isn't touched.")
                Menu {
                    ForEach(["Sent", "Accepted", "Declined"], id: \.self) { s in
                        Button(s) { var q = quote; q.status = s; quotes.update(q) }
                    }
                    if !quote.location.isEmpty {
                        Button("Open") { open() }
                    }
                    Button("Remove from history") { quotes.remove(quote) }
                } label: {
                    Text(quote.status.isEmpty ? "Status" : quote.status)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            } else if !quote.status.isEmpty {
                Text(quote.status).font(Theme.font(size: 12)).foregroundStyle(Theme.text3)
            }
        }
        .padding(.vertical, 4)
        .sheet(isPresented: $editing) { QuoteEditor(initial: quote) }
    }

    private var details: String {
        var parts = [quote.date.formatted(date: .abbreviated, time: .omitted)]
        if !quote.kind.isEmpty { parts.append(quote.kind) }
        if let days = quote.shootDays { parts.append(days == 1 ? "1 shoot day" : "\(days.formatted()) shoot days") }
        if !quote.deliverables.isEmpty { parts.append(quote.deliverables) }
        return parts.joined(separator: " · ")
    }

    private func open() {
        let url = quote.location.lowercased().hasPrefix("http") ? URL(string: quote.location) : URL(fileURLWithPath: quote.location)
        if let url { NSWorkspace.shared.open(url) }
    }
}

/// Everything Emma has quoted, to look back on and to price new work from.
struct QuoteHistoryView: View {
    @EnvironmentObject private var quotes: QuoteStore
    @EnvironmentObject private var deals: DealStore
    @EnvironmentObject private var navigator: Navigator
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    private var list: [Quote] {
        let all = quotes.history(deals: deals)
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return all }
        return all.filter { [$0.client, $0.title, $0.kind, $0.deliverables].joined(separator: " ").lowercased().contains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Past quotes").font(Theme.font(size: 22, weight: .semibold)).foregroundStyle(Theme.text)
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(SecondaryButtonStyle())
            }
            summary
            TextField("Search by client, kind of work or deliverable", text: $search).textFieldStyle(.roundedBorder)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if list.isEmpty {
                        Text("No quotes yet. Upload past proposals on a project or deal, and Lens also finds the ones you sent by email.")
                            .font(Theme.font(size: 13)).foregroundStyle(Theme.text3).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(list) { q in QuoteRow(quote: q, showClient: true) }
                }
            }
            HStack(spacing: 10) {
                Button("Help me price a new job") {
                    dismiss()
                    navigator.askDraft = "Help me price a new job. Ask me what it is, then compare it with my past quotes and suggest a price."
                    navigator.askOpen = true
                }
                .buttonStyle(PrimaryButtonStyle())
                Text("Ask Lens compares it with what you charged before.").font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
            }
        }
        .padding(24)
        .frame(minWidth: 640, minHeight: 520)
        .background(Theme.ground)
    }

    @ViewBuilder private var summary: some View {
        let priced = list.filter { $0.amount != nil }
        let accepted = priced.filter { $0.status == "Accepted" }
        let decided = priced.filter { $0.status == "Accepted" || $0.status == "Declined" }
        HStack(spacing: 28) {
            figure("Quotes", "\(list.count)")
            if !priced.isEmpty {
                figure("Average quote", Money.string(priced.compactMap(\.amount).reduce(0, +) / Double(priced.count)))
            }
            if !accepted.isEmpty {
                figure("Average accepted", Money.string(accepted.compactMap(\.amount).reduce(0, +) / Double(accepted.count)))
            }
            if !decided.isEmpty {
                figure("Accepted", "\(Int((Double(accepted.count) / Double(decided.count) * 100).rounded()))%")
            }
        }
    }

    private func figure(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(Theme.font(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
            Text(value).font(Theme.font(size: 18, weight: .semibold)).foregroundStyle(Theme.text)
        }
    }
}

/// Type in a quote by hand, or fix the details Lens read from an uploaded one: what it's for, the date,
/// each line with its price, the options offered, and the total.
struct QuoteEditor: View {
    let initial: Quote
    @EnvironmentObject private var quotes: QuoteStore
    @EnvironmentObject private var deals: DealStore
    @EnvironmentObject private var projects: ProjectStore
    @Environment(\.dismiss) private var dismiss
    @State private var q: Quote
    @State private var lines: [Line] = []
    @State private var options: [Option] = []
    @State private var totalText = ""

    struct Line: Identifiable { let id = UUID(); var name: String; var amount: String }
    struct Option: Identifiable { let id = UUID(); var name: String; var amount: String; var includes: String }

    init(initial: Quote) {
        self.initial = initial
        _q = State(initialValue: initial)
        _lines = State(initialValue: initial.items.map { Line(name: $0.name, amount: $0.amount.map { Self.text($0) } ?? "") })
        _options = State(initialValue: initial.packages.map { Option(name: $0.name, amount: $0.amount.map { Self.text($0) } ?? "", includes: $0.includes) })
        _totalText = State(initialValue: initial.amount.map { Self.text($0) } ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(quotes.quotes.contains { $0.id == initial.id } ? "Quote details" : "Your quote")
                    .font(Theme.font(size: 22, weight: .bold)).foregroundStyle(Theme.text)
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle())
                Button("Save") { save() }.buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
                    .disabled(q.title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(24)
            Divider().overlay(Theme.line)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 12) {
                        field("What it's for", TextField("Brand film, two shoot days", text: $q.title))
                        field("Client", TextField("Client", text: $q.client))
                    }
                    HStack(spacing: 12) {
                        field("Date", DatePicker("", selection: $q.date, displayedComponents: .date).labelsHidden())
                        field("Kind of work", Picker("", selection: $q.kind) {
                            ForEach(["", "Wedding", "Documentary", "Brand film", "Event", "Music video", "Commercial", "Photos", "Other"], id: \.self) {
                                Text($0.isEmpty ? "Choose" : $0)
                            }
                        }.labelsHidden())
                        field("Shoot days", TextField("2", text: Binding(
                            get: { q.shootDays.map { Self.text($0) } ?? "" },
                            set: { q.shootDays = Double($0.filter { $0.isNumber || $0 == "." }) })).frame(width: 70))
                    }
                    field("What's included", TextField("A 3 minute film, 2 social cuts, 20 edited photos", text: $q.deliverables))

                    SectionLabel("Line items")
                    ForEach($lines) { $line in
                        HStack(spacing: 8) {
                            TextField("What", text: $line.name).textFieldStyle(.roundedBorder)
                            TextField("$", text: $line.amount).textFieldStyle(.roundedBorder).frame(width: 100)
                            Button { lines.removeAll { $0.id == line.id } } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain)
                        }
                    }
                    Button("Add a line") { lines.append(Line(name: "", amount: "")) }.buttonStyle(SecondaryButtonStyle())

                    SectionLabel("Options (if you offered more than one)")
                    ForEach($options) { $o in
                        HStack(spacing: 8) {
                            TextField("Option A", text: $o.name).textFieldStyle(.roundedBorder).frame(width: 140)
                            TextField("What it includes", text: $o.includes).textFieldStyle(.roundedBorder)
                            TextField("$", text: $o.amount).textFieldStyle(.roundedBorder).frame(width: 100)
                            Button { options.removeAll { $0.id == o.id } } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain)
                        }
                    }
                    Button("Add an option") { options.append(Option(name: "Option \(Character(UnicodeScalar(UInt8(65 + min(options.count, 25)))))", amount: "", includes: "")) }
                        .buttonStyle(SecondaryButtonStyle())

                    HStack(spacing: 12) {
                        field("Total", TextField(lineTotal.map { Self.text($0) } ?? "$", text: $totalText).frame(width: 120))
                        if let lineTotal, totalText.isEmpty {
                            Text("Lines add up to \(Money.string(lineTotal)).").font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        field("Status", Picker("", selection: $q.status) {
                            ForEach(["", "Sent", "Accepted", "Declined"], id: \.self) { Text($0.isEmpty ? "Not sent yet" : $0) }
                        }.labelsHidden().frame(width: 150))
                    }
                    field("Notes", TextField("Anything else about this quote", text: $q.notes))
                }
                .padding(24)
                .textFieldStyle(.roundedBorder)
            }
        }
        .frame(minWidth: 620, idealWidth: 720, minHeight: 560, idealHeight: 700)
        .background(Theme.ground)
    }

    private var lineTotal: Double? {
        let sum = lines.compactMap { Self.number($0.amount) }.reduce(0, +)
        return sum > 0 ? sum : nil
    }

    private func save() {
        q.items = lines.filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { QuoteItem(name: $0.name, amount: Self.number($0.amount)) }
        q.packages = options.filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { QuotePackage(name: $0.name, amount: Self.number($0.amount), includes: $0.includes) }
        let total = Self.number(totalText) ?? lineTotal
        quotes.update(q)
        // The price she typed is the real number: the deal and project use it too.
        quotes.setPrice(q, total, deals: deals, projects: projects)
        dismiss()
    }

    private func field<Content: View>(_ label: String, _ content: Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(Theme.font(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
            content
        }
    }

    static func number(_ s: String) -> Double? {
        let v = Double(s.filter { $0.isNumber || $0 == "." })
        return (v ?? 0) > 0 ? v : nil
    }

    static func text(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(v) }
}

/// Talk pricing with Lens: ask what a job is worth, what the going rate is where it's happening, or for
/// three options. Lens checks the market, her rates and her past quotes, and its Low, Medium and High
/// options can go straight onto the proposal.
struct PricingChatSheet: View {
    let dealID: UUID
    /// The option she opened this from: a price she picks goes there.
    var optionID: UUID? = nil
    @EnvironmentObject private var ai: LensAI
    @EnvironmentObject private var deals: DealStore
    @EnvironmentObject private var quotes: QuoteStore
    @Environment(\.dismiss) private var dismiss

    struct Turn: Identifiable {
        let id = UUID()
        let fromHer: Bool
        var text: String
        var options: [LensAI.PriceOption] = []
        var sources: [LensAI.Source] = []
        var files: [URL] = []
    }

    @State private var turns: [Turn] = []
    @State private var draft = ""
    @State private var thinking = false
    @State private var problem: String?
    /// Prices she put on the proposal, by price option id.
    @State private var used: Set<UUID> = []
    @State private var attached: [URL] = []
    @State private var status: String?
    @StateObject private var voice = VoiceInput()
    @State private var voiceBase = ""

    private var deal: Deal? { deals.deal(id: dealID) }

    private let starters = [
        "Ask me what you need to know about this job, one question at a time, then suggest a price.",
        "Price it now: low, fair and high, with what I'd keep per hour.",
        "What do skilled photographers and videographers near this job charge for work like this?",
        "Am I charging enough compared to my past quotes?",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Work out a price with Lens").font(Theme.font(size: 22, weight: .bold)).foregroundStyle(Theme.text)
                    Text(deal.map { "\($0.client)\($0.title.isEmpty ? "" : " · \($0.title)")\($0.location.isEmpty ? "" : " · \($0.location)")" } ?? "")
                        .font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
                }
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
            }
            .padding(24)
            Divider().overlay(Theme.line)
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if turns.isEmpty {
                            Text("Tell Lens about the job in your own words, like \"a nonprofit wants a 2-minute film and 30 photos in Boulder.\" It asks what it still needs, one question at a time, looks up what skilled photographers and videographers there publish for similar work, shows its sources, compares them with your offers and past quotes, and suggests low, fair and high prices with what you'd keep per hour. Nothing goes on the proposal until you pick a number.")
                                .font(Theme.font(size: 14)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
                            ForEach(starters, id: \.self) { s in
                                Button(s) { send(s) }.buttonStyle(SecondaryButtonStyle())
                            }
                        }
                        ForEach(turns.filter { $0.fromHer || !$0.text.isEmpty }) { turn in bubble(turn).id(turn.id) }
                        if thinking {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(status ?? "Thinking…").font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
                            }
                        }
                        if let problem {
                            Text(problem).font(Theme.font(size: 13)).foregroundStyle(Theme.coral)
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: turns.count) { _, _ in
                    if let last = turns.last { withAnimation { scroller.scrollTo(last.id, anchor: .bottom) } }
                }
            }
            Divider().overlay(Theme.line)
            VStack(alignment: .leading, spacing: 6) {
                if !attached.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(attached, id: \.self) { url in
                            HStack(spacing: 4) {
                                Image(systemName: "paperclip")
                                Text(url.lastPathComponent).lineLimit(1)
                                Button { attached.removeAll { $0 == url } } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                            }
                            .font(Theme.font(size: 11)).foregroundStyle(Theme.text2)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Theme.raised).clipShape(Capsule())
                        }
                    }
                }
                HStack(alignment: .bottom, spacing: 8) {
                    Button { pickFiles() } label: { Image(systemName: "paperclip.circle.fill").font(Theme.font(size: 24)) }
                        .buttonStyle(.plain).foregroundStyle(Theme.text3)
                        .help("Attach photos, screenshots, PDFs or files")
                    TextField("Describe the job, paste a link, answer its questions, or ask about the price…", text: $draft, axis: .vertical)
                        .textFieldStyle(.roundedBorder).lineLimit(1...10)
                        .onSubmit { send(draft) }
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
                    Button("Send") { send(draft) }.buttonStyle(PrimaryButtonStyle())
                        .disabled(thinking || (draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attached.isEmpty))
                }
                if voice.listening {
                    Text("Listening… tap stop when you're done, then Send.").font(Theme.font(size: 11)).foregroundStyle(Theme.text2)
                } else if let problem = voice.problem {
                    Text(problem).font(Theme.font(size: 11)).foregroundStyle(Theme.amber)
                }
            }
            .padding(16)
            .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                for p in providers {
                    _ = p.loadObject(ofClass: URL.self) { url, _ in
                        if let url { Task { @MainActor in if !attached.contains(url) { attached.append(url) } } }
                    }
                }
                return true
            }
        }
        .frame(minWidth: 640, idealWidth: 760, minHeight: 560, idealHeight: 720)
        .background(Theme.ground)
    }

    @ViewBuilder private func bubble(_ turn: Turn) -> some View {
        VStack(alignment: turn.fromHer ? .trailing : .leading, spacing: 10) {
            Text(.init(turn.text))
                .font(Theme.font(size: 14)).foregroundStyle(Theme.text)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(12)
                .background(turn.fromHer ? Palette.violet.opacity(0.18) : Theme.raised)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            if !turn.sources.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("WHERE THE NUMBERS CAME FROM").font(Theme.font(size: 10, weight: .bold)).foregroundStyle(Theme.muted)
                    ForEach(turn.sources, id: \.url) { s in
                        if let url = URL(string: s.url) {
                            Link(s.title, destination: url).font(Theme.font(size: 12)).lineLimit(1)
                        }
                    }
                }
            }
            if !turn.options.isEmpty {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(turn.options) { o in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(o.tier.uppercased()).font(Theme.font(size: 11, weight: .bold)).foregroundStyle(Palette.violet)
                            Text(Money.string(o.price)).font(Theme.font(size: 20, weight: .bold)).foregroundStyle(Theme.text)
                            Text(o.includes).font(Theme.font(size: 13)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
                            Text(o.why).font(Theme.font(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                            if let perHour = o.keepPerHour {
                                let goal = deals.rates.targetHourly
                                Text("You'd keep about \(Money.string(perHour))/hr over \(Int(o.hours.rounded())) hours\(o.costs > 0 ? ", after \(Money.string(o.costs)) in costs" : "")")
                                    .font(Theme.font(size: 12, weight: .semibold))
                                    .foregroundStyle(perHour >= goal ? Theme.teal : Theme.amber)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(perHour >= goal ? "At or above your \(Money.string(goal))/hr goal" : "Under your \(Money.string(goal))/hr goal")
                                    .font(Theme.font(size: 11)).foregroundStyle(Theme.muted)
                            }
                            pickButton(o)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .panel(padding: 14)
                    }
                }
                Text("Pick the number you want. It goes on the proposal option you choose, and you can still change it there.")
                    .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: turn.fromHer ? .trailing : .leading)
    }

    private func send(_ raw: String) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty && !attached.isEmpty { text = "Take a look at this." }
        guard !text.isEmpty, !thinking, let deal else { return }
        if voice.listening { voice.stop() }
        let files = attached
        turns.append(Turn(fromHer: true, text: files.isEmpty ? text : text + "\n" + files.map { "📎 " + $0.lastPathComponent }.joined(separator: "\n"), files: files))
        // What Claude gets: her words without the 📎 lines, and the files themselves.
        var sofar = turns.map { LensAI.PricingTurn(fromHer: $0.fromHer, text: $0.text, files: $0.files) }
        sofar[sofar.count - 1] = LensAI.PricingTurn(fromHer: true, text: text, files: files)
        draft = ""
        attached = []
        problem = nil
        thinking = true
        status = "Thinking…"
        // Her answer appears word by word as Claude writes it.
        let live = Turn(fromHer: false, text: "")
        turns.append(live)
        Task {
            do {
                let answer = try await ai.pricingTalk(deal, history: quotes.history(deals: deals), turns: sofar,
                    onText: { partial in
                        if let i = turns.firstIndex(where: { $0.id == live.id }) { turns[i].text = partial }
                    },
                    onStatus: { status = $0 })
                if let i = turns.firstIndex(where: { $0.id == live.id }) {
                    turns[i].text = answer.reply
                    turns[i].options = answer.options
                    turns[i].sources = answer.sources
                }
            } catch {
                turns.removeAll { $0.id == live.id }
                problem = error.localizedDescription
            }
            thinking = false
            status = nil
        }
    }

    private func pickFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "Attach"
        panel.message = "Photos, screenshots, PDFs or files about this job."
        if panel.runModal() == .OK { attached.append(contentsOf: panel.urls.filter { !attached.contains($0) }) }
    }

    /// Puts the price she picked on one option: the one she opened this from, one she chooses, or a new one.
    @ViewBuilder private func pickButton(_ o: LensAI.PriceOption) -> some View {
        let options = deal?.options ?? []
        if used.contains(o.id) {
            Text("On your proposal").font(Theme.font(size: 12, weight: .semibold)).foregroundStyle(Theme.teal)
        } else if let optionID, let target = options.first(where: { $0.id == optionID }) {
            Button("Use \(Money.string(o.price)) for \(target.name)") { put(o, on: optionID) }
                .buttonStyle(PrimaryButtonStyle())
        } else if options.isEmpty {
            Button("Use \(Money.string(o.price))") { put(o, on: nil) }
                .buttonStyle(PrimaryButtonStyle())
        } else {
            Menu("Use \(Money.string(o.price))") {
                ForEach(options) { option in
                    Button(option.name + (option.tagline.isEmpty ? "" : " · " + option.tagline)) { put(o, on: option.id) }
                }
                Divider()
                Button("As a new option") { put(o, on: nil) }
            }
            .menuStyle(.button)
            .fixedSize()
        }
    }

    private func put(_ o: LensAI.PriceOption, on optionID: UUID?) {
        guard var d = deal else { return }
        if let optionID, let i = d.options.firstIndex(where: { $0.id == optionID }) {
            d.options[i].quote = o.price
            d.options[i].priceFrom = "calculator"
        } else {
            var opt = ScopeOption.sized(.halfDay, name: ScopeOption.nextName(after: d.options))
            opt.tagline = o.tier
            opt.pitch = o.includes
            opt.includes = [o.includes]
            opt.quote = o.price
            opt.priceFrom = "calculator"
            d.options.append(opt)
        }
        deals.update(d)
        used.insert(o.id)
    }
}

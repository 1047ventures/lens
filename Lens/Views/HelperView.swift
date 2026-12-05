import SwiftUI

/// Helper: the one home for every sales and marketing message Emma sends. Replies to new inquiries, quote
/// follow-ups, check-ins with quiet leads, thank-yous with a review request, hellos to past clients and pitches
/// to new prospects, each written in her voice and ready to check. What's ready to send comes first.
/// Nothing is sent: "Put in Gmail drafts" is as far as Lens goes. (Zelle payments are in Money.)
struct HelperView: View {
    @ObservedObject private var office = BackOffice.shared
    @EnvironmentObject private var navigator: Navigator
    @State private var showDone = false
    @State private var editingBrief = false
    @State private var filter: Filter = .all
    @State private var width: CGFloat = 1000

    /// The kinds she can narrow the list to.
    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", replies = "Replies", followUps = "Follow-ups", thanks = "Thank-yous", pastClients = "Past clients", pitches = "Pitches"
        var id: String { rawValue }

        func includes(_ m: HelperMessage) -> Bool {
            switch (self, m.source) {
            case (.all, _): return true
            case (.replies, .reply): return true
            case (.followUps, .outreach(let o)): return o.kind == .proposalFollowUp || o.kind == .quietLead
            case (.thanks, .outreach(let o)): return o.kind == .thankYou
            case (.pastClients, .outreach(let o)): return o.kind == .pastClient
            case (.pitches, .prospect): return true
            default: return false
            }
        }
    }

    private var narrow: Bool { width < 760 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header
                if let problem = office.problem { problemBox(problem) }
                if let name = office.justPut { putBanner(name) }
                setupNotes
                readySection
                laterSection
                prospectsSection
                doneSection
            }
            .padding(narrow ? 20 : 40)
            .frame(maxWidth: 980, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(GeometryReader { g in
            Color.clear
                .onAppear { width = g.size.width }
                .onChange(of: g.size.width) { _, w in width = w }
        })
    }

    // MARK: Top

    private var header: some View {
        let count = office.readyMessages.count
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Outreach").font(Theme.display(size: 34)).foregroundStyle(Theme.text)
                    Text(count == 0
                         ? "Every message to clients and leads is written here. Nothing is waiting right now."
                         : "\(count) message\(count == 1 ? "" : "s") ready to send. Read each one, then put it in your Gmail drafts. Lens never sends anything.")
                        .font(Theme.font(size: 15)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Button(office.drafting ? "Writing…" : "Check now") { Task { await office.runOnce() } }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(office.drafting)
            }
            if count > 0 { filterRow }
        }
    }

    private var filterRow: some View {
        let ready = office.readyMessages
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Filter.allCases) { f in
                    let n = ready.filter(f.includes).count
                    if f == .all || n > 0 {
                        TagChip(text: f == .all ? "All \(ready.count)" : "\(f.rawValue) \(n)", color: Theme.teal, selected: filter == f) {
                            filter = f
                        }
                    }
                }
            }
        }
    }

    private func problemBox(_ text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.circle").foregroundStyle(Theme.amber)
            Text(text).font(Theme.font(size: 14)).foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            if text.contains("Log-ins") {
                Button("Open Log-ins") { navigator.open(.logins) }.buttonStyle(SecondaryButtonStyle())
            }
        }
        .panel(padding: 16)
    }

    /// Said once after a message goes to Gmail, with the way to get there.
    private func putBanner(_ name: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.teal)
            Text("Your message to \(name) is in your Gmail drafts. Read it once more there and send it when you're happy.")
                .font(Theme.font(size: 14)).foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Open Gmail drafts") { BackOffice.openGmailDrafts() }.buttonStyle(SecondaryButtonStyle())
            Button { office.justPut = nil } label: { Image(systemName: "xmark").foregroundStyle(Theme.muted) }
                .buttonStyle(.plain).help("Hide")
        }
        .panel(padding: 16)
    }

    @ViewBuilder
    private var setupNotes: some View {
        let missing: [String] = [
            office.hasClaude ? nil : "Connect Claude in Log-ins so Lens can write and research.",
            office.gmailReady ? nil : "Sign in with Google in Log-ins so Lens can read your email.",
            (office.gmailReady && !office.canDraft) ? "Sign in with Google once more in Log-ins so Lens can put drafts in Gmail." : nil,
        ].compactMap { $0 }
        if !missing.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("A couple of things first").font(Theme.display(size: 18)).foregroundStyle(Theme.text)
                ForEach(missing, id: \.self) { line in
                    Label(line, systemImage: "key").font(Theme.font(size: 14)).foregroundStyle(Theme.text2)
                }
                Button("Open Log-ins") { navigator.open(.logins) }.buttonStyle(PrimaryButtonStyle()).padding(.top, 4)
            }
            .panel(padding: 20)
        }
    }

    private func sectionTitle(_ title: String, _ line: String, busy: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(title).font(Theme.display(size: 22)).foregroundStyle(Theme.text)
                if busy { ProgressView().controlSize(.small) }
            }
            Text(line).font(Theme.font(size: 14)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Ready to send

    private var readySection: some View {
        let list = office.readyMessages.filter(filter.includes)
        return VStack(alignment: .leading, spacing: 14) {
            sectionTitle("Ready to send",
                         "Most pressing first: people waiting on you, then follow-ups, thank-yous, past clients and new pitches.",
                         busy: office.drafting)
            if list.isEmpty {
                emptyLine(filter == .all
                          ? "Nothing to send right now. Lens looks every hour for new inquiries, quotes with no answer, quiet leads, wrapped projects and past clients worth a hello."
                          : "Nothing of this kind right now.")
            }
            ForEach(list) { m in
                MessageCard(message: m, narrow: narrow).id(m.id + statusKey(m))
            }
        }
    }

    // MARK: Not now

    @ViewBuilder private var laterSection: some View {
        let list = office.laterMessages
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionTitle("Set aside", "You said not now. Each one comes back to the top on its day.")
                VStack(spacing: 0) {
                    ForEach(list) { m in
                        HStack(spacing: 10) {
                            KindChip(message: m)
                            Text(MessageCard.who(m)).font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                            Spacer()
                            if let back = MessageCard.later(m) {
                                Text("Back \(back.formatted(.dateTime.month(.abbreviated).day()))")
                                    .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                            }
                            Button("Bring back") { office.bringBack(m) }.buttonStyle(SecondaryButtonStyle())
                        }
                        .padding(.vertical, 8)
                        if m.id != list.last?.id { Divider().overlay(Theme.lineSoft) }
                    }
                }
                .panel(padding: 16)
            }
        }
    }

    // MARK: Finding new clients

    private var prospectsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .bottom) {
                sectionTitle("Finding new clients",
                             office.findingProspects
                                ? "Lens is reading websites and writing pitches. This takes a few minutes, and you can keep working."
                                : office.lastProspectRun.map { "Lens last looked \($0.formatted(.relative(presentation: .named))). \(office.weekly ? "It looks again each week for \(office.perWeek)." : "It only looks when you ask.")" }
                                    ?? "Each week Lens finds a few organizations that fit your work and writes a pitch for each.",
                             busy: office.findingProspects)
                Spacer(minLength: 12)
            }
            HStack(spacing: 10) {
                Button(editingBrief ? "Done" : "Who to look for") { editingBrief.toggle() }
                    .buttonStyle(SecondaryButtonStyle())
                Button(office.findingProspects ? "Looking…" : "Find prospects now") {
                    Task { await office.findProspects() }
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(office.findingProspects || !office.hasClaude)
            }
            if editingBrief { briefEditor }
        }
    }

    private var briefEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Who Lens looks for, in your words").font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text2)
            TextEditor(text: $office.brief)
                .font(Theme.font(size: 14))
                .frame(minHeight: 110)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(Theme.raised)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { briefControls }
                VStack(alignment: .leading, spacing: 10) { briefControls }
            }
            .font(Theme.font(size: 13))
        }
        .panel(padding: 18)
    }

    @ViewBuilder private var briefControls: some View {
        Stepper("\(office.perWeek) prospects each time", value: $office.perWeek, in: 1...10)
        Toggle("Look on its own each week", isOn: $office.weekly).toggleStyle(.switch)
        Spacer()
        Button("Back to the usual") { office.brief = BackOffice.defaultBrief }.buttonStyle(.link)
    }

    // MARK: Done

    private var doneSection: some View {
        let list = office.doneMessages
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Put in Gmail or skipped").font(Theme.display(size: 18)).foregroundStyle(Theme.text)
                Text("\(list.count)").font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
                Spacer()
                if !list.isEmpty {
                    Button(showDone ? "Hide" : "Show") { showDone.toggle() }.buttonStyle(SecondaryButtonStyle())
                }
            }
            if showDone {
                VStack(spacing: 0) {
                    ForEach(list.prefix(60)) { m in
                        DoneRow(message: m)
                        if m.id != list.prefix(60).last?.id { Divider().overlay(Theme.lineSoft) }
                    }
                }
                .panel(padding: 16)
            }
        }
    }

    private func statusKey(_ m: HelperMessage) -> String {
        switch m.source {
        case .reply(let r): return r.status.rawValue
        case .prospect(let p): return p.status.rawValue
        case .outreach(let o): return o.status.rawValue
        }
    }

    private func emptyLine(_ text: String) -> some View {
        Text(text).font(Theme.font(size: 14)).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .panel(padding: 16)
    }
}

// MARK: - Pieces

/// What kind of message it is, as a small coloured label.
private struct KindChip: View {
    let message: HelperMessage

    var body: some View {
        let (text, color) = Self.look(message)
        Text(text)
            .font(Theme.font(size: 11, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(color.opacity(0.13))
            .clipShape(Capsule())
            .fixedSize()
    }

    static func look(_ m: HelperMessage) -> (String, Color) {
        switch m.source {
        case .reply: return ("Reply to inquiry", Theme.teal)
        case .prospect: return ("New prospect", Palette.lime)
        case .outreach(let o):
            switch o.kind {
            case .proposalFollowUp: return (o.kind.label, Theme.amber)
            case .quietLead: return (o.kind.label, Palette.gold)
            case .thankYou: return (o.kind.label, Palette.violet)
            case .pastClient: return (o.kind.label, Palette.blue)
            }
        }
    }
}

/// One line for something already in Gmail or skipped.
private struct DoneRow: View {
    let message: HelperMessage

    var body: some View {
        HStack(spacing: 10) {
            KindChip(message: message)
            Text(MessageCard.who(message)).font(Theme.font(size: 14)).foregroundStyle(Theme.text).lineLimit(1)
            Spacer()
            if MessageCard.status(message) == .inGmail {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.teal)
                Text("In Gmail drafts").font(Theme.font(size: 12)).foregroundStyle(Theme.text2)
            } else {
                Text("Skipped").font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
            }
        }
        .padding(.vertical, 8)
    }
}

/// One message, whatever kind: who it's for, what it's about, why now, and the draft. Read it, change it if
/// you like, then put it in Gmail drafts, set it aside for a week, or skip it.
private struct MessageCard: View {
    let message: HelperMessage
    var narrow = false
    @ObservedObject private var office = BackOffice.shared
    @EnvironmentObject private var navigator: Navigator
    @State private var to: String
    @State private var subject: String
    @State private var text: String
    @State private var editing = false
    @State private var working = false

    init(message: HelperMessage, narrow: Bool = false) {
        self.message = message
        self.narrow = narrow
        switch message.source {
        case .reply(let r):
            _to = State(initialValue: r.to); _subject = State(initialValue: r.subject); _text = State(initialValue: r.body)
        case .prospect(let p):
            _to = State(initialValue: p.contactEmail); _subject = State(initialValue: p.subject); _text = State(initialValue: p.body)
        case .outreach(let o):
            _to = State(initialValue: o.to); _subject = State(initialValue: o.subject); _text = State(initialValue: o.body)
        }
    }

    static func who(_ m: HelperMessage) -> String {
        switch m.source {
        case .reply(let r): return r.person
        case .prospect(let p): return p.contactName.isEmpty ? p.organization : "\(p.contactName), \(p.organization)"
        case .outreach(let o): return o.person
        }
    }

    static func status(_ m: HelperMessage) -> Prospect.Status {
        switch m.source {
        case .reply(let r): return r.status
        case .prospect(let p): return p.status
        case .outreach(let o): return o.status
        }
    }

    static func later(_ m: HelperMessage) -> Date? {
        switch m.source {
        case .reply(let r): return r.later
        case .prospect(let p): return p.later
        case .outreach(let o): return o.later
        }
    }

    /// The project, quote or organization it's about.
    private var about: String {
        switch message.source {
        case .reply(let r): return r.title
        case .prospect(let p): return p.organization
        case .outreach(let o): return o.title
        }
    }

    /// Why now, in a line.
    private var why: String {
        switch message.source {
        case .reply: return "A new inquiry. They're waiting on your first reply."
        case .prospect(let p): return p.why
        case .outreach(let o): return o.why
        }
    }

    private var projectID: UUID? {
        if case .outreach(let o) = message.source { return o.projectID }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            top
            Label { Text(why).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "clock") }
                .font(Theme.font(size: 14)).foregroundStyle(Theme.text2)
            if case .prospect(let p) = message.source { prospectExtras(p) }
            if editing || to.trimmingCharacters(in: .whitespaces).isEmpty {
                TextField("Their email (add it if you have it)", text: $to)
                    .textFieldStyle(.roundedBorder)
                    .font(Theme.font(size: 14))
            }
            if editing {
                EmailEditor(subject: $subject, bodyText: $text)
            } else {
                draft
            }
            actions
        }
        .panel(padding: 20)
        .accentBar(KindChip.look(message).1)
    }

    private var top: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                KindChip(message: message)
                Text(Self.who(message)).font(Theme.font(size: 17, weight: .semibold)).foregroundStyle(Theme.text)
                Text([about, to].filter { !$0.isEmpty && $0 != Self.who(message) }.joined(separator: " · "))
                    .font(Theme.font(size: 13)).foregroundStyle(Theme.muted).lineLimit(2)
            }
            Spacer()
            if let id = projectID {
                Button("Open project") { navigator.openProject(id) }.buttonStyle(.link).font(Theme.font(size: 13))
            }
            if case .prospect(let p) = message.source, let url = URL(string: p.website), !p.website.isEmpty {
                Link("Website", destination: url).font(Theme.font(size: 13))
            }
        }
    }

    @ViewBuilder private func prospectExtras(_ p: Prospect) -> some View {
        if !p.idea.isEmpty {
            Label { Text(p.idea).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "lightbulb") }
                .font(Theme.font(size: 14)).foregroundStyle(Theme.text2)
        }
        if !p.sources.isEmpty {
            HStack(spacing: 10) {
                Text("Read:").font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                ForEach(Array(p.sources.prefix(narrow ? 2 : 4).enumerated()), id: \.offset) { _, source in
                    if let url = URL(string: source) {
                        Link(url.host ?? source, destination: url).font(Theme.font(size: 12)).lineLimit(1)
                    }
                }
            }
        }
    }

    /// The draft as it will read.
    private var draft: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(subject).font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
            Text(text).font(Theme.font(size: 14)).foregroundStyle(Theme.text2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.raised)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { send; edit; notNow; skip; Spacer() }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) { send; edit }
                HStack(spacing: 10) { notNow; skip }
            }
        }
    }

    private var send: some View {
        Button(working ? "Putting it in Gmail…" : "Put in Gmail drafts") {
            working = true
            Task {
                switch message.source {
                case .reply(let r): await office.putInGmail(r, subject: subject, body: text)
                case .prospect(let p): await office.putInGmail(p, to: to, subject: subject, body: text)
                case .outreach(let o): await office.putInGmail(o, to: to, subject: subject, body: text)
                }
                working = false
            }
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(working || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private var edit: some View {
        Button(editing ? "Done editing" : "Edit") { editing.toggle() }.buttonStyle(SecondaryButtonStyle())
    }

    private var notNow: some View {
        Button("Not now") { office.notNow(message) }
            .buttonStyle(SecondaryButtonStyle())
            .help("Set it aside for a week. It comes back to the top then.")
    }

    private var skip: some View {
        Button("Skip") {
            switch message.source {
            case .reply(let r): office.skip(r)
            case .prospect(let p): office.skip(p)
            case .outreach(let o): office.skip(o)
            }
        }
        .buttonStyle(SecondaryButtonStyle())
        .help("Lens won't write this one again.")
    }
}

private struct EmailEditor: View {
    @Binding var subject: String
    @Binding var bodyText: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Subject", text: $subject)
                .textFieldStyle(.roundedBorder)
                .font(Theme.font(size: 14, weight: .semibold))
            TextEditor(text: $bodyText)
                .font(Theme.font(size: 14))
                .frame(minHeight: 170)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(Theme.raised)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }
}

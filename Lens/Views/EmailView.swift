import SwiftUI

/// Email: one home for everything people write to her, sorted by what needs her. New inquiries, Waiting on
/// you (someone wrote and she hasn't answered), Waiting on them (she wrote last), Filed, and Set aside
/// (what Lens judged not work, with one-click rescue). Each row says which project it's for. Reply puts a
/// draft in Gmail; Lens never sends. A project's own Emails tab still lists that project's mail.
struct EmailView: View {
    @EnvironmentObject private var gmail: GmailSync
    @EnvironmentObject private var logins: ConnectionStore
    @EnvironmentObject private var navigator: Navigator
    // Observed so the groups redraw when emails are filed on projects and deals.
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var deals: DealStore
    @State private var expanded: Set<String> = []
    // Remembered on this Mac, so Set aside stays open (or shut) the way she left it.
    @AppStorage("email.showSetAside") private var showSetAside = false
    @State private var replying: EmailItem?
    @State private var drafting: ProjectDraft?
    /// Narrow every group to one project or one sender. Nil shows everything.
    @State private var projectFilter: UUID?
    @State private var senderFilter: String?

    init(project: UUID? = nil, sender: String? = nil) {
        _projectFilter = State(initialValue: project)
        _senderFilter = State(initialValue: sender)
    }
    @State private var pickingSender = false
    @State private var senderSearch = ""

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.width < 940
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header(compact: compact)
                    if !logins.gmailReady {
                        signIn
                    } else {
                        status
                        if let offer = gmail.ruleOffer { ruleOfferNote(offer) }
                        let box = gmail.inbox()
                        filters(box)
                        let narrowing = projectFilter != nil || senderFilter != nil
                        group("New inquiries", Palette.blue, narrowed(box.inquiries), key: "new", show: 10, compact: compact,
                              empty: narrowing ? "None for this." : "No new inquiries right now.")
                        group("Waiting on you", Theme.amber, narrowed(box.waitingOnYou), key: "you", show: 12, compact: compact,
                              empty: narrowing ? "None for this." : "Nobody is waiting on you. Nice.")
                        group("Waiting on them", Palette.violet, narrowed(box.waitingOnThem), key: "them", show: 6, compact: compact,
                              empty: narrowing ? "None for this." : "You're not waiting on anyone.")
                        group("Filed", Palette.mint, narrowed(box.filed), key: "filed", show: 5, compact: compact,
                              empty: narrowing ? "None for this." : "Emails on your projects show here once they're answered.")
                        setAsideSection(compact: compact)
                    }
                }
                .padding(.horizontal, compact ? 24 : 48)
                .padding(.vertical, 36)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .sheet(item: $replying) { ReplySheet(item: $0) }
        .sheet(item: $drafting) { ProjectDraftSheet(draft: $0) }
    }

    // MARK: Top

    private func header(compact: Bool) -> some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Email").font(Theme.display(size: 34)).foregroundStyle(Theme.text)
                Text("What people wrote to you, sorted by what needs you and which project it's for.")
                    .font(Theme.font(size: 15)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if logins.gmailReady {
                if gmail.checking { ProgressView().controlSize(.small) }
                Button("Check now") { Task { await gmail.check() } }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(gmail.checking)
            }
        }
    }

    private var signIn: some View {
        HStack(spacing: 12) {
            Image(systemName: "envelope").foregroundStyle(Palette.blue)
            Text("Sign in with Google in Log-ins and Lens will sort your email here: new inquiries, who's waiting on you, and which project each one is for.")
                .font(Theme.font(size: 13)).foregroundStyle(Theme.text3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Open Log-ins") { navigator.open(.logins) }.buttonStyle(SecondaryButtonStyle())
        }
        .panel(padding: 14)
        .accentBar(Palette.blue)
    }

    @ViewBuilder private var status: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(statusText).font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
            if let problem = gmail.problem {
                Text(problem).font(Theme.font(size: 13)).foregroundStyle(Theme.amber)
            }
            if !gmail.canSortWithClaude {
                Text("Lens is only picking up website form and directory emails for now. Connect Claude in Log-ins and it will read the rest too.")
                    .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var statusText: String {
        if let progress = gmail.progress { return progress }
        if gmail.checking { return "Checking your email…" }
        if let last = gmail.lastChecked {
            return "Checked \(last.formatted(.relative(presentation: .named))). Lens looks every hour and never sends anything."
        }
        return "Lens looks every hour and never sends anything."
    }

    // MARK: Filters

    /// Everyone who wrote in these conversations, by address, busiest first.
    private func senders(_ box: GmailSync.Inbox) -> [(email: String, name: String)] {
        var names: [String: String] = [:], counts: [String: Int] = [:]
        let items = box.inquiries + box.waitingOnYou + box.waitingOnThem + box.filed
        for item in items {
            for raw in item.thread.people ?? [] {
                let a = GmailAPI.parseAddress(raw)
                let e = a.email.lowercased()
                guard e.contains("@") else { continue }
                counts[e, default: 0] += 1
                if names[e] == nil || names[e] == e { names[e] = a.name.isEmpty ? e : a.name }
            }
        }
        for item in gmail.setAside where item.senderEmail.contains("@") {
            let e = item.senderEmail.lowercased()
            counts[e, default: 0] += 1
            if names[e] == nil { names[e] = item.senderName.isEmpty ? e : item.senderName }
        }
        return counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .map { (email: $0.key, name: names[$0.key] ?? $0.key) }
    }

    private func addresses(_ item: EmailItem) -> Set<String> {
        var all = Set((item.thread.people ?? []).map { GmailAPI.parseAddress($0).email.lowercased() })
        if let e = item.suggestion?.senderEmail { all.insert(e.lowercased()) }
        return all
    }

    private func narrowed(_ items: [EmailItem]) -> [EmailItem] {
        items.filter { item in
            (projectFilter == nil || item.projectID == projectFilter) && (senderFilter.map { addresses(item).contains($0) } ?? true)
        }
    }

    private func filters(_ box: GmailSync.Inbox) -> some View {
        let all = box.inquiries + box.waitingOnYou + box.waitingOnThem + box.filed
        let withMail = Set(all.compactMap(\.projectID))
        let projectList = projects.projects.filter { withMail.contains($0.id) }.sorted { $0.name < $1.name }
        let people = senders(box)
        let projectName = projectFilter.flatMap { projects.project(id: $0)?.name }
        let senderName = senderFilter.map { e in people.first { $0.email == e }?.name ?? e }
        return HStack(spacing: 10) {
            Menu {
                Button("All projects") { projectFilter = nil }
                if !projectList.isEmpty {
                    Divider()
                    ForEach(projectList) { p in
                        Button("\(p.name) · \(all.filter { $0.projectID == p.id }.count)") { projectFilter = p.id }
                    }
                }
            } label: {
                Label(projectName ?? "All projects", systemImage: "folder")
            }
            .menuStyle(.button).buttonStyle(SecondaryButtonStyle()).menuIndicator(.visible).fixedSize()
            .help("Show only the email filed on one project")

            Button { senderSearch = ""; pickingSender = true } label: {
                Label(senderName ?? "Everyone", systemImage: "person")
            }
            .buttonStyle(SecondaryButtonStyle())
            .help("Show only email from or to one person")
            .popover(isPresented: $pickingSender, arrowEdge: .bottom) { senderPicker(people) }

            if projectFilter != nil || senderFilter != nil {
                Button("Show all") { projectFilter = nil; senderFilter = nil }
                    .buttonStyle(.plain).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.teal)
            }
            Spacer()
        }
    }

    private func senderPicker(_ people: [(email: String, name: String)]) -> some View {
        let q = senderSearch.trimmingCharacters(in: .whitespaces)
        let shown = q.isEmpty ? people : people.filter { $0.name.localizedCaseInsensitiveContains(q) || $0.email.localizedCaseInsensitiveContains(q) }
        return VStack(alignment: .leading, spacing: 8) {
            TextField("Search people", text: $senderSearch).textFieldStyle(.roundedBorder)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    Button { senderFilter = nil; pickingSender = false } label: {
                        Text("Everyone").frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
                    }.buttonStyle(.plain)
                    ForEach(shown.prefix(200), id: \.email) { person in
                        Button { senderFilter = person.email; pickingSender = false } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(person.name).font(Theme.font(size: 13)).foregroundStyle(Theme.text)
                                if person.name != person.email {
                                    Text(person.email).font(Theme.font(size: 11)).foregroundStyle(Theme.muted)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 3)
                        }
                        .buttonStyle(.plain)
                    }
                    if shown.isEmpty {
                        Text("No one by that name.").font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                    }
                }
            }
            .frame(height: 280)
        }
        .padding(14)
        .frame(width: 300)
    }

    /// After she moves or rescues an email: their mail goes there from now on, and she can bring in their
    /// past mail too, or everyone at their organisation.
    private func ruleOfferNote(_ offer: GmailSync.RuleOffer) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "arrow.triangle.branch").foregroundStyle(Theme.teal)
            VStack(alignment: .leading, spacing: 8) {
                if let filed = offer.filed {
                    Text(filed == 0
                         ? "Done. Lens is also looking through your older Gmail for more of it."
                         : "Done. \(filed) more \(filed == 1 ? "email" : "emails") filed on \(offer.projectName), and Lens is looking through your older Gmail too.")
                        .font(Theme.font(size: 13)).foregroundStyle(Theme.text2)
                } else {
                    Text("Filed on \(offer.projectName). New mail from \(offer.senderName) goes there too.")
                        .font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                    HStack(spacing: 8) {
                        Button("Always file mail from \(offer.senderName) here") { gmail.acceptRule(everyone: false) }
                            .buttonStyle(PrimaryButtonStyle())
                            .help("Their past emails go on \(offer.projectName) too")
                        if let domain = offer.domain {
                            Button("Everyone at \(domain)") { gmail.acceptRule(everyone: true) }
                                .buttonStyle(SecondaryButtonStyle())
                                .help("Mail from anyone at \(domain), past and future, goes on \(offer.projectName)")
                        }
                    }
                    Text("You can change this on the project's Emails tab.")
                        .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                }
            }
            Spacer()
            Button { gmail.ruleOffer = nil } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain).foregroundStyle(Theme.muted).help("Close")
        }
        .panel(padding: 14)
        .accentBar(Theme.teal)
    }

    // MARK: Groups

    private func group(_ title: String, _ color: Color, _ items: [EmailItem], key: String, show: Int, compact: Bool,
                       empty: String) -> some View {
        let open = expanded.contains(key)
        let shown = open ? items : Array(items.prefix(show))
        return VStack(alignment: .leading, spacing: 12) {
            ColorLabel(items.isEmpty ? title : "\(title) · \(items.count)", color)
            if items.isEmpty {
                Text(empty).font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
            }
            ForEach(shown) { item in
                EmailRow(item: item, waitingOnYou: key == "you", compact: compact,
                         onReply: { replying = item },
                         onAddProject: { s in drafting = ProjectDraft(project: gmail.draft(for: s), email: s) })
            }
            if items.count > show {
                Button(open ? "Show fewer" : "Show all \(items.count)") {
                    if open { expanded.remove(key) } else { expanded.insert(key) }
                }
                .buttonStyle(.plain).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.teal)
            }
        }
        .panel(padding: 18)
        .accentBar(color)
    }

    private func setAsideSection(compact: Bool) -> some View {
        let items = gmail.setAside
        let open = expanded.contains("aside")
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                ColorLabel(items.isEmpty ? "Set aside" : "Set aside · \(items.count)", Palette.slate)
                Spacer()
                if !items.isEmpty {
                    Button(showSetAside ? "Hide" : "Look through") { withAnimation(.easeOut(duration: 0.15)) { showSetAside.toggle() } }
                        .buttonStyle(SecondaryButtonStyle())
                }
            }
            Text(items.isEmpty
                 ? "Emails Lens decides aren't work (receipts, newsletters, app alerts) wait here, so nothing goes missing."
                 : "Emails Lens decided aren't work. If one is, click It's work and say where it goes. Lens remembers.")
                .font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if showSetAside {
                ForEach(open ? items : Array(items.prefix(30))) { SetAsideRow(item: $0, compact: compact) }
                if items.count > 30 {
                    Button(open ? "Show fewer" : "Show all \(items.count)") {
                        if open { expanded.remove("aside") } else { expanded.insert("aside") }
                    }
                    .buttonStyle(.plain).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.teal)
                }
            }
        }
        .panel(padding: 18)
        .accentBar(Palette.slate)
    }
}

// MARK: - One conversation

private struct EmailRow: View {
    let item: EmailItem
    let waitingOnYou: Bool
    let compact: Bool
    let onReply: () -> Void
    let onAddProject: (EmailSuggestion) -> Void
    @EnvironmentObject private var gmail: GmailSync
    @EnvironmentObject private var history: EmailHistory
    @EnvironmentObject private var navigator: Navigator
    @ObservedObject private var office = BackOffice.shared

    /// Helper writes inquiry replies and follow-ups. When it already has one for this conversation, Email
    /// points there instead of starting a second message.
    private var helperReply: InquiryReply? { item.fromYou ? nil : office.readyReply(thread: item.id) }
    private var helperFollowUp: Outreach? {
        item.fromYou ? office.readyFollowUp(thread: item.id, project: item.projectID, deal: item.dealID) : nil
    }

    var body: some View {
        Group {
            if compact {
                VStack(alignment: .leading, spacing: 10) { info; actions }
            } else {
                HStack(alignment: .top, spacing: 14) {
                    info
                    Spacer(minLength: 8)
                    actions
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.raised.opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var info: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                placeChip
                Text(byline).font(Theme.font(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Text(subject)
                .font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            let line = gmail.line(for: item, history: history)
            if !line.isEmpty {
                Text(line).font(Theme.font(size: 13)).foregroundStyle(Theme.text3).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 14) {
                if let url = URL(string: item.thread.link) {
                    Link(gmail.isSocialMessage(item) ? "Open the message ↗" : "Open in Gmail ↗", destination: url)
                        .font(Theme.font(size: 12))
                }
                if let hint = gmail.ruleHint(for: item) {
                    Text(hint).font(Theme.font(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
                }
                if waitingOnYou {
                    Button("No reply needed") { gmail.noReplyNeeded(item) }
                        .buttonStyle(.plain).font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                        .help("You've dealt with this. It moves to Filed until someone writes again.")
                }
            }
        }
    }

    private var subject: String {
        if let s = item.suggestion, s.kind != .attach { return s.displayTitle }
        return item.thread.subject.isEmpty ? "(no subject)" : item.thread.subject
    }

    private var byline: String {
        var parts: [String] = []
        // A new inquiry names the person asking, not the form or directory that passed it on.
        let person = item.suggestion.map { $0.kind != .attach ? $0.person : "" } ?? ""
        let who = item.fromYou ? "You wrote last" : (person.isEmpty ? item.thread.from : person)
        if !who.isEmpty { parts.append(who) }
        if let s = item.suggestion, s.kind != .attach {
            if s.source != "Email" { parts.append("via \(s.source)") }
            if let date = s.eventDate { parts.append("for \(date.formatted(date: .abbreviated, time: .omitted))") }
        }
        parts.append(item.thread.lastDate.formatted(.relative(presentation: .named)))
        return parts.joined(separator: " · ")
    }

    /// Which project or lead it's for (click to open it), or what kind of new thing it is.
    @ViewBuilder private var placeChip: some View {
        if let s = item.suggestion, s.kind == .inquiry {
            chip("New inquiry", "sparkles", Palette.blue)
        } else if let s = item.suggestion, s.kind == .project {
            chip("Booked work", "checkmark.seal", Palette.blue)
        } else if let place = item.place {
            Button {
                if let id = item.projectID { navigator.openProject(id) } else if let id = item.dealID { navigator.openDeal(id) }
            } label: {
                chip(place, "folder", Theme.teal)
            }
            .buttonStyle(.plain)
            .help("Open \(place)")
        } else {
            chip("Which project?", "folder.badge.questionmark", Theme.amber)
        }
    }

    private func chip(_ text: String, _ icon: String, _ color: Color) -> some View {
        Label(text, systemImage: icon)
            .font(Theme.font(size: 11, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(color.opacity(0.16))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }

    private var actions: some View {
        HStack(spacing: 8) {
            if let s = item.suggestion, s.kind == .inquiry {
                Button("Add as lead") { gmail.newLead(from: item) }
                    .buttonStyle(PrimaryButtonStyle())
                    .help("Make a lead (a project at Quoting) from this, with the person and what they asked for")
            } else if let s = item.suggestion, s.kind == .project {
                Button("Add project") { onAddProject(s) }
                    .buttonStyle(PrimaryButtonStyle())
                    .help("Make a project for this, filled in from the email. You can check it before it's saved.")
            }
            if helperReply != nil {
                Button("Reply ready in Outreach") { navigator.open(.helper) }
                    .buttonStyle(PrimaryButtonStyle())
                    .help("Outreach already wrote a reply to this. Check it there and put it in Gmail drafts.")
            } else if let o = helperFollowUp {
                Button(o.kind == .proposalFollowUp || o.kind == .quietLead ? "Follow-up ready in Outreach" : "Message ready in Outreach") {
                    navigator.open(.helper)
                }
                .buttonStyle(SecondaryButtonStyle())
                .help("Outreach already wrote this: \(o.why)")
            } else if !gmail.isSocialMessage(item) {
                if waitingOnYou {
                    Button("Reply") { onReply() }.buttonStyle(PrimaryButtonStyle())
                } else {
                    Button("Reply") { onReply() }.buttonStyle(SecondaryButtonStyle())
                }
            }
            MoveMenu(item: item)
            NotWorkMenu(item: item)
        }
        .fixedSize()
    }
}

/// Move: pick the project (or lead) a conversation belongs to, Lens's guess first, or make it a new lead.
private struct MoveMenu: View {
    let item: EmailItem
    @EnvironmentObject private var gmail: GmailSync
    @EnvironmentObject private var projects: ProjectStore

    var body: some View {
        Menu {
            let guess = item.suggestion?.targetProjectID
            let tied = (item.suggestion?.candidates ?? []).compactMap { projects.project(id: $0) }
            if !tied.isEmpty {
                // The sender works on several projects: those first, Lens's guess on top.
                Section("This sender's projects") {
                    ForEach(tied.sorted { a, _ in a.id == guess }) { p in Button(label(p)) { gmail.move(item, to: p.id) } }
                }
                let rest = projects.active.filter { p in p.id != item.projectID && !tied.contains { $0.id == p.id } }
                if !rest.isEmpty {
                    Menu("Another project") { ForEach(rest) { p in Button(label(p)) { gmail.move(item, to: p.id) } } }
                }
            } else {
                if let guess, let p = projects.project(id: guess), p.id != item.projectID {
                    Section("Lens's best guess") { Button(label(p)) { gmail.move(item, to: p.id) } }
                }
                let others = projects.active.filter { $0.id != item.projectID && $0.id != guess }
                if !others.isEmpty {
                    Section("Projects and leads") {
                        ForEach(others) { p in Button(label(p)) { gmail.move(item, to: p.id) } }
                    }
                }
            }
            Divider()
            if item.suggestion?.kind != .inquiry {
                Button("New lead from this") { gmail.newLead(from: item) }
            }
        } label: {
            Text(item.place == nil && item.suggestion?.kind == .attach ? "Pick a project" : "Move")
        }
        .menuStyle(.button)
        .buttonStyle(SecondaryButtonStyle())
        .menuIndicator(.visible)
        .fixedSize()
        .help("Choose which project or lead this email is for. Lens remembers the people for next time.")
    }

    private func label(_ p: Project) -> String {
        let name = p.client.isEmpty || p.client == p.name ? p.name : "\(p.client) · \(p.name)"
        return p.stage == .lead ? "\(name) (lead)" : name
    }
}

/// Not work, with a reason Lens learns from, or "always ignore" for a sender or domain. It goes under Set aside.
private struct NotWorkMenu: View {
    let item: EmailItem
    @EnvironmentObject private var gmail: GmailSync

    var body: some View {
        let s = gmail.suggestion(for: item)
        Menu {
            Button("Not work") { gmail.notWork(item) }
            Divider()
            ForEach([GmailSync.IgnoreReason.spam, .notForMe], id: \.self) { reason in
                Button(reason.rawValue) { gmail.notWork(item, reason: reason) }
            }
            if gmail.canBlockSender(s), let email = gmail.senderAddress(of: s) {
                Divider()
                Button("Always set aside \(email)") { gmail.notWork(item, blockSender: true) }
                if let domain = gmail.blockableDomain(s) {
                    Button("Always set aside everyone at \(domain)") { gmail.notWork(item, blockDomain: true) }
                }
            }
        } label: {
            Text("Not work")
        } primaryAction: {
            gmail.notWork(item)
        }
        .menuStyle(.button)
        .buttonStyle(SecondaryButtonStyle())
        .menuIndicator(.visible)
        .fixedSize()
        .help("Not about your work. It goes under Set aside, and Lens learns from it.")
    }
}

// MARK: - Set aside

private struct SetAsideRow: View {
    let item: SetAsideEmail
    let compact: Bool
    @EnvironmentObject private var gmail: GmailSync
    @EnvironmentObject private var projects: ProjectStore

    var body: some View {
        Group {
            if compact {
                VStack(alignment: .leading, spacing: 10) { info; rescue }
            } else {
                HStack(alignment: .top, spacing: 14) { info; Spacer(minLength: 8); rescue }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.raised.opacity(0.35))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var info: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(item.senderName.isEmpty ? item.senderEmail : item.senderName) · \(item.thread.lastDate.formatted(.relative(presentation: .named)))")
                .font(Theme.font(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
            Text(item.thread.subject.isEmpty ? "(no subject)" : item.thread.subject)
                .font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text2).lineLimit(2)
            let line = gmail.lines[item.id] ?? item.thread.snippet
            Text(line.isEmpty ? item.why : "\(item.why). \(line)")
                .font(Theme.font(size: 12)).foregroundStyle(Theme.text3).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if let url = URL(string: item.thread.link) {
                Link("Open in Gmail ↗", destination: url).font(Theme.font(size: 12))
            }
        }
    }

    private var rescue: some View {
        Menu {
            Button("It's a new inquiry") { gmail.rescue(item, to: .newInquiry) }
            let open = projects.active
            if !open.isEmpty {
                Section("It's for a project") {
                    ForEach(open) { p in Button(p.client.isEmpty || p.client == p.name ? p.name : "\(p.client) · \(p.name)") {
                        gmail.rescue(item, to: .project(p.id))
                    } }
                }
            }
        } label: {
            Text("It's work")
        }
        .menuStyle(.button)
        .buttonStyle(SecondaryButtonStyle())
        .menuIndicator(.visible)
        .fixedSize()
        .help("Bring it back and say where it goes. Lens won't set this sender aside again.")
    }
}

// MARK: - Reply

/// A reply, written here and put in Gmail drafts in the same conversation. Lens never sends it.
struct ReplySheet: View {
    let item: EmailItem
    @EnvironmentObject private var gmail: GmailSync
    @EnvironmentObject private var logins: ConnectionStore
    @EnvironmentObject private var navigator: Navigator
    @Environment(\.dismiss) private var dismiss
    @State private var to = ""
    @State private var subject = ""
    @State private var message = ""
    @State private var working = false
    @State private var done = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Reply").font(Theme.display(size: 24)).foregroundStyle(Theme.text)
            Text("Lens puts this in your Gmail drafts, in the same conversation. You read it once more and send it from Gmail.")
                .font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            field("To", $to)
            field("Subject", $subject)
            TextEditor(text: $message)
                .font(Theme.font(size: 14))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: 200)
                .background(Theme.raised)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            if !logins.gmailCanDraft {
                HStack(spacing: 10) {
                    Text("To put replies in Gmail drafts, Lens needs one more permission. In Log-ins, click Sign in with Google again and allow it.")
                        .font(Theme.font(size: 12)).foregroundStyle(Theme.amber)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Open Log-ins") { dismiss(); navigator.open(.logins) }.buttonStyle(SecondaryButtonStyle())
                }
            }
            if let problem {
                Text(problem).font(Theme.font(size: 12)).foregroundStyle(Theme.amber)
            }
            if done {
                Label("In your Gmail drafts. Send it from Gmail when you're happy.", systemImage: "checkmark.circle.fill")
                    .font(Theme.font(size: 13)).foregroundStyle(Theme.teal)
            }
            HStack(spacing: 10) {
                Button("Ask Lens to write it") {
                    navigator.askDraft = "Write a reply to the email \"\(item.thread.subject)\" from \(item.thread.from) (Gmail thread \(item.id)). Read the conversation first."
                    navigator.askOpen = true
                    dismiss()
                }
                .buttonStyle(SecondaryButtonStyle())
                .help("Ask Lens reads the conversation and writes a reply for you to check")
                Spacer()
                Button(done ? "Close" : "Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle())
                if done {
                    Button("Open Gmail drafts") { BackOffice.openGmailDrafts() }.buttonStyle(PrimaryButtonStyle())
                } else {
                    Button(working ? "Putting it in Gmail…" : "Put in Gmail drafts") { Task { await putInDrafts() } }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(working || !logins.gmailCanDraft || message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .padding(24)
        .frame(width: 560)
        .background(Theme.ground)
        .onAppear {
            to = gmail.replyAddress(for: item)
            let s = item.thread.subject
            subject = s.lowercased().hasPrefix("re:") ? s : "Re: \(s)"
        }
    }

    private func field(_ label: String, _ text: Binding<String>) -> some View {
        HStack(spacing: 10) {
            Text(label).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text2).frame(width: 60, alignment: .leading)
            TextField(label, text: text).textFieldStyle(.roundedBorder)
        }
    }

    private func putInDrafts() async {
        working = true
        defer { working = false }
        do {
            let token = try await logins.googleAccessToken()
            _ = try await GmailAPI.createDraft(to: to, subject: subject, body: message,
                                               threadID: item.id.contains(":") ? nil : item.id, token: token)
            if let s = item.suggestion, s.kind == .inquiry {
                BackOffice.shared.noteReplyFromEmail(thread: item.id, person: s.person.isEmpty ? to : s.person, to: to,
                                                     title: s.displayTitle, subject: subject, body: message)
            }
            problem = nil
            done = true
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Gmail didn't take the draft just now. Try again in a moment."
        }
    }
}

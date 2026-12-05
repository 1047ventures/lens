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

    /// Opens on one project, one person or one conversation (from elsewhere in Lens); nil shows everything.
    init(project: UUID? = nil, sender: String? = nil, open: String? = nil) {
        _projectFilter = State(initialValue: project)
        _senderFilter = State(initialValue: sender)
        _openRow = State(initialValue: open)
    }
    @State private var pickingSender = false
    @State private var senderSearch = ""
    /// The one conversation opened in place, if any.
    @State private var openRow: String?

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.width < 940
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    VStack(alignment: .leading, spacing: 16) {
                        header(compact: compact)
                        if logins.gmailReady {
                            let box = gmail.inbox()
                            filters(box)
                            status
                        }
                    }
                    if !logins.gmailReady {
                        signIn
                    } else {
                        if let offer = gmail.ruleOffer { ruleOfferNote(offer) }
                        let box = gmail.inbox()
                        let narrowing = projectFilter != nil || senderFilter != nil
                        group("New inquiries", Palette.blue, narrowed(box.inquiries), place: .newInquiry, key: "new", show: 10,
                              compact: compact, empty: narrowing ? "None for this." : "No new inquiries right now.")
                        group("Waiting on you", Theme.amber, narrowed(box.waitingOnYou), place: .waitingOnYou, key: "you", show: 12,
                              compact: compact, empty: narrowing ? "None for this." : "Nobody is waiting on you. Nice.")
                        group("Waiting on them", Palette.violet, narrowed(box.waitingOnThem), place: .waitingOnThem, key: "them", show: 6,
                              compact: compact, empty: narrowing ? "None for this." : "You're not waiting on anyone.")
                        group("Filed", Palette.mint, narrowed(box.filed), place: .filed, key: "filed", show: 5,
                              compact: compact, empty: narrowing ? "None for this." : "Emails on your projects show here once they're answered.")
                        setAsideSection(compact: compact)
                    }
                }
                .frame(maxWidth: 1100, alignment: .leading)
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
                Text("Who needs what from you, and for which project.")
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

    /// Only what's unusual: a problem, a check in progress, or Claude not connected. "Checked" sits in the filter bar.
    @ViewBuilder private var status: some View {
        if gmail.problem != nil || gmail.progress != nil || !gmail.canSortWithClaude {
            VStack(alignment: .leading, spacing: 4) {
                if let progress = gmail.progress {
                    Text(progress).font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                }
                if let problem = gmail.problem {
                    Text(problem).font(Theme.font(size: 13)).foregroundStyle(Theme.amber)
                }
                if !gmail.canSortWithClaude {
                    Text("Connect Claude in Log-ins so Lens can read every email, not just website forms.")
                        .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var checkedText: String {
        if gmail.checking { return "Checking…" }
        if let last = gmail.lastChecked { return "Checked \(last.formatted(.relative(presentation: .named)))" }
        return ""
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
            Text(checkedText).font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                .help("Lens looks every hour and never sends anything.")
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

    private func groupHeader(_ title: String, _ color: Color, count: Int) -> some View {
        HStack(alignment: .center, spacing: 9) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title).font(Theme.display(size: 19)).foregroundStyle(Theme.text)
            if count > 0 {
                Text("\(count)").font(Theme.font(size: 12, weight: .semibold)).foregroundStyle(Theme.muted)
            }
        }
    }

    private func group(_ title: String, _ color: Color, _ items: [EmailItem], place: MailRowPlace, key: String, show: Int,
                       compact: Bool, empty: String) -> some View {
        let open = expanded.contains(key)
        let shown = open ? items : Array(items.prefix(show))
        return VStack(alignment: .leading, spacing: 10) {
            groupHeader(title, color, count: items.count)
            if items.isEmpty {
                Text(empty).font(Theme.font(size: 13)).foregroundStyle(Theme.muted).padding(.leading, 17)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { n, item in
                        if n > 0 { Divider().padding(.horizontal, 14) }
                        MailRow(item: item, place: place, compact: compact, open: openRow == item.id,
                                toggle: { openRow = openRow == item.id ? nil : item.id },
                                onReply: { replying = item },
                                onAddProject: { s in drafting = ProjectDraft(project: gmail.draft(for: s), email: s) })
                    }
                }
                .panel(padding: 4)
                if items.count > show {
                    Button(open ? "Show fewer" : "Show all \(items.count)") {
                        if open { expanded.remove(key) } else { expanded.insert(key) }
                    }
                    .buttonStyle(.plain).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.teal)
                    .padding(.leading, 17)
                }
            }
        }
    }

    /// Kept out of the way: one quiet line until she wants to look through it.
    private func setAsideSection(compact: Bool) -> some View {
        let items = gmail.setAside.filter { senderFilter == nil || $0.senderEmail.lowercased() == senderFilter }
        let open = expanded.contains("aside")
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                groupHeader("Set aside", Palette.slate, count: items.count)
                Text(items.isEmpty ? "Emails Lens decides aren't work wait here." : "Emails Lens decided aren't work.")
                    .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                    .lineLimit(1)
                Spacer()
                if !items.isEmpty {
                    Button(showSetAside ? "Hide" : "Look through") { withAnimation(.easeOut(duration: 0.15)) { showSetAside.toggle() } }
                        .buttonStyle(SecondaryButtonStyle())
                }
            }
            if showSetAside && !items.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array((open ? items : Array(items.prefix(30))).enumerated()), id: \.element.id) { n, item in
                        if n > 0 { Divider().padding(.horizontal, 14) }
                        SetAsideRow(item: item, compact: compact)
                    }
                }
                .panel(padding: 4)
                if items.count > 30 {
                    Button(open ? "Show fewer" : "Show all \(items.count)") {
                        if open { expanded.remove("aside") } else { expanded.insert("aside") }
                    }
                    .buttonStyle(.plain).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.teal)
                }
            }
        }
    }
}

// MARK: - One conversation

/// Where a conversation is shown: a group on the Email page, or a project's own Emails tab. It decides the one
/// main action on the row.
enum MailRowPlace: Equatable { case newInquiry, waitingOnYou, waitingOnThem, filed, project(UUID) }

/// One email conversation, the same everywhere Lens shows mail. It leads with what the person wants, then who and
/// which project, then the details that matter (dates, money, place, deadline, attachments) as quiet tags, and
/// how long it has waited. One main action; the rest sit in the "…" menu. Click to open it in place: the latest
/// message, every detail and every action.
struct MailRow: View {
    let item: EmailItem
    let place: MailRowPlace
    var compact = false
    var open = false
    var toggle: () -> Void = {}
    var onReply: () -> Void = {}
    var onAddProject: (EmailSuggestion) -> Void = { _ in }
    @EnvironmentObject private var gmail: GmailSync
    @EnvironmentObject private var history: EmailHistory
    @EnvironmentObject private var navigator: Navigator
    @EnvironmentObject private var projects: ProjectStore
    @ObservedObject private var office = BackOffice.shared
    @State private var hovering = false

    private var kind: EmailSuggestion.Kind? { item.suggestion?.kind }
    private var social: Bool { gmail.isSocialMessage(item) }
    private var unsure: Bool { item.place == nil && kind == .attach }
    private var inProject: Bool { if case .project = place { return true } else { return false } }
    private var details: MailDetails? { gmail.details[item.id] }

    /// Outreach writes inquiry replies and follow-ups. When it has one ready, the row points there.
    private var outreachReply: InquiryReply? { item.fromYou ? nil : office.readyReply(thread: item.id) }
    private var outreachFollowUp: Outreach? {
        item.fromYou ? office.readyFollowUp(thread: item.id, project: item.projectID, deal: item.dealID) : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                MailAvatar(name: person)
                summary
                if !compact {
                    Spacer(minLength: 12)
                    trailing
                }
            }
            if compact {
                HStack(spacing: 8) { waited; Spacer(); primary; more }
                    .padding(.leading, 44).padding(.top, 10)
            }
            if open {
                expanded.padding(.leading, 44).padding(.top, 12)
            }
        }
        .padding(.vertical, 12).padding(.horizontal, 14)
        .background(open ? Theme.raised.opacity(0.55) : (hovering ? Theme.raised.opacity(0.3) : Color.clear))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { toggle() } }
        .onHover { hovering = $0 }
        .help(open ? "" : "Click to see the latest message and everything you can do")
    }

    // MARK: What it says

    private var ask: String {
        let line = gmail.line(for: item, history: history).trimmingCharacters(in: .whitespacesAndNewlines)
        return line.isEmpty ? subject : line
    }

    private var subject: String {
        if let s = item.suggestion, s.kind != .attach, !s.title.isEmpty, item.thread.subject.isEmpty { return s.title }
        return item.thread.subject.isEmpty ? "(no subject)" : item.thread.subject
    }

    /// The other person: whoever wrote last, or who she wrote to. For a form or directory lead, the client in it.
    private var person: String {
        if let s = item.suggestion, s.kind != .attach, !s.person.isEmpty { return s.person }
        if item.fromYou {
            let other = item.thread.people?.first.map { GmailAPI.parseAddress($0).name } ?? ""
            return other.isEmpty ? "Someone" : other
        }
        return item.thread.from.isEmpty ? "Someone" : item.thread.from
    }

    /// Their organisation, or where a lead came from.
    private var org: String? {
        if let s = item.suggestion, s.kind != .attach {
            if s.source != "Email", !s.source.isEmpty { return "via \(s.source)" }
            if !s.client.isEmpty, s.client != s.person { return s.client }
        }
        if let id = item.projectID, let p = projects.project(id: id), !p.client.isEmpty, p.client != p.name, p.client != person {
            return p.client
        }
        return nil
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(ask)
                .font(Theme.font(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                .lineLimit(open ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                (Text(person).font(Theme.font(size: 12, weight: .semibold)).foregroundColor(Theme.text2)
                 + Text(org.map { " · \($0)" } ?? "").font(Theme.font(size: 12)).foregroundColor(Theme.muted))
                    .lineLimit(1)
                if !inProject { placeChip }
            }
            Text(subject).font(Theme.font(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
            let tags = self.tags
            if !tags.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(tags, id: \.text) { MailTag(icon: $0.icon, text: $0.text, warm: $0.warm, full: open) }
                }
                .padding(.top, 3)
            }
        }
    }

    /// The details that matter, only when the email has them.
    private var tags: [(icon: String, text: String, warm: Bool)] {
        let d = details, s = item.suggestion
        var out: [(icon: String, text: String, warm: Bool)] = []
        if let t = d?.deadline { out.append(("clock", t, true)) }
        if let t = d?.dates ?? s?.eventDate.map({ $0.formatted(.dateTime.month(.abbreviated).day()) }) { out.append(("calendar", t, false)) }
        if let t = d?.money ?? s.flatMap({ $0.budget.isEmpty ? nil : "Budget \($0.budget)" }) { out.append(("dollarsign.circle", t, false)) }
        if let t = d?.place ?? s.flatMap({ $0.location.isEmpty ? nil : $0.location }) { out.append(("mappin", t, false)) }
        if let t = d?.attachmentText { out.append(("paperclip", t, false)) }
        return out
    }

    /// Which project or lead it's for, in the project's own colour (click to open it), or what kind of new thing it is.
    @ViewBuilder private var placeChip: some View {
        if kind == .inquiry {
            MailChip(text: "New inquiry", color: Palette.blue)
        } else if kind == .project {
            MailChip(text: "Booked work", color: Palette.blue)
        } else if let name = item.place {
            Button {
                if let id = item.projectID { navigator.openProject(id) } else if let id = item.dealID { navigator.openDeal(id) }
            } label: {
                MailChip(text: name, color: item.projectID.map(ProjectColor.of) ?? Palette.slate)
            }
            .buttonStyle(.plain)
            .help("Open \(name)")
        } else {
            MailChip(text: "Which project?", color: Theme.amber)
        }
    }

    // MARK: How long and what to do

    private var trailing: some View {
        HStack(alignment: .center, spacing: 8) { waited; primary; more }
            .fixedSize()
    }

    /// How long it has waited on her, warming as it ages; or when she wrote; or just the day.
    @ViewBuilder private var waited: some View {
        let date = item.thread.lastDate
        switch place {
        case .newInquiry, .waitingOnYou:
            let hours = max(0, Date().timeIntervalSince(date) / 3600)
            let days = Int(hours / 24)
            let text = hours < 1 ? "Just now" : hours < 24 ? "\(Int(hours)) \(Int(hours) == 1 ? "hour" : "hours")" : "\(days) \(days == 1 ? "day" : "days")"
            let color: Color = days >= 7 ? Palette.rose : days >= 3 ? Theme.amber : days >= 1 ? Palette.gold : Theme.muted
            Text(text)
                .font(Theme.font(size: 11, weight: .semibold))
                .foregroundStyle(days >= 1 ? color : Theme.text3)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background((days >= 1 ? color : Theme.track).opacity(days >= 1 ? 0.16 : 0.6))
                .clipShape(Capsule())
                .help("Waiting on you since \(date.formatted(date: .abbreviated, time: .shortened))")
        case .waitingOnThem:
            Text(item.fromYou ? "You wrote \(date.formatted(.relative(presentation: .named)))" : date.formatted(.relative(presentation: .named)))
                .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
        default:
            Text(date.formatted(.dateTime.month(.abbreviated).day()))
                .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
        }
    }

    /// The one main action for this row's group.
    @ViewBuilder private var primary: some View {
        if outreachReply != nil {
            Button("Reply ready in Outreach") { navigator.open(.helper) }
                .buttonStyle(PrimaryButtonStyle())
                .help("Outreach already wrote a reply. Check it there and put it in Gmail drafts.")
        } else if kind == .inquiry {
            Button("Add as lead") { gmail.newLead(from: item) }
                .buttonStyle(PrimaryButtonStyle())
                .help("Make a lead from this, with the person and what they asked for")
        } else if kind == .project, let s = item.suggestion {
            Button("Add project") { onAddProject(s) }
                .buttonStyle(PrimaryButtonStyle())
                .help("Make a project for this, filled in from the email. You can check it before it's saved.")
        } else if unsure {
            MoveMenu(item: item, primary: true)
        } else if place == .waitingOnYou, !social {
            Button("Reply") { onReply() }.buttonStyle(PrimaryButtonStyle())
        } else if place == .waitingOnThem, let o = outreachFollowUp {
            Button(o.kind == .proposalFollowUp || o.kind == .quietLead ? "Follow-up ready in Outreach" : "Message ready in Outreach") {
                navigator.open(.helper)
            }
            .buttonStyle(SecondaryButtonStyle())
            .help("Outreach already wrote this: \(o.why)")
        }
    }

    /// Everything else, kept quiet until she wants it.
    private var more: some View {
        Menu {
            actionItems
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Theme.text3)
                .frame(width: 30, height: 30)
                .background(Circle().fill(hovering || open ? Theme.track.opacity(0.8) : Color.clear))
                .contentShape(Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More: reply, move, not work, open in Gmail")
    }

    @ViewBuilder private var actionItems: some View {
        if !social, place != .waitingOnYou || outreachReply != nil { Button("Reply") { onReply() } }
        if outreachReply != nil, kind == .inquiry { Button("Add as lead") { gmail.newLead(from: item) } }
        if case .project(let id) = place {
            if let url = URL(string: item.thread.link) { Link(social ? "Open the message" : "Open in Gmail", destination: url) }
            Divider()
            Button("Not this project") { gmail.removeFromProject(item.id, projectID: id) }
        } else {
            Menu(unsure ? "Pick a project" : "Move to") { MoveItems(item: item) }
            Menu("Not work") { NotWorkItems(item: item) }
            if place == .waitingOnYou { Button("No reply needed") { gmail.noReplyNeeded(item) } }
            Divider()
            if let url = URL(string: item.thread.link) { Link(social ? "Open the message" : "Open in Gmail", destination: url) }
        }
    }

    // MARK: Opened

    private var expanded: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let text = details?.excerpt ?? (item.thread.snippet.isEmpty ? nil : item.thread.snippet) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.fromYou ? "You wrote" : "\(person) wrote")
                        .font(Theme.font(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                    Text(text)
                        .font(Theme.font(size: 13)).foregroundStyle(Theme.text2)
                        .lineLimit(10)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.panel)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            if let hint = gmail.ruleHint(for: item) {
                Label(hint, systemImage: "arrow.triangle.branch")
                    .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
            }
            FlowLayout(spacing: 8) {
                if !social, place != .waitingOnYou || outreachReply != nil {
                    Button("Reply") { onReply() }.buttonStyle(SecondaryButtonStyle())
                }
                if case .project(let id) = place {
                    Button("Not this project") { gmail.removeFromProject(item.id, projectID: id) }.buttonStyle(SecondaryButtonStyle())
                } else {
                    if !unsure { MoveMenu(item: item, primary: false) }
                    NotWorkMenu(item: item)
                    if place == .waitingOnYou {
                        Button("No reply needed") { gmail.noReplyNeeded(item) }
                            .buttonStyle(SecondaryButtonStyle())
                            .help("You've dealt with this. It moves to Filed until someone writes again.")
                    }
                }
                if let url = URL(string: item.thread.link) {
                    Link(social ? "Open the message ↗" : "Open in Gmail ↗", destination: url)
                        .font(Theme.font(size: 13, weight: .semibold))
                        .padding(.horizontal, 6).frame(minHeight: 36)
                }
            }
        }
    }
}

/// A small round badge with someone's initials, in a colour that stays the same for them.
struct MailAvatar: View {
    let name: String
    var body: some View {
        let words = name.split(whereSeparator: { !$0.isLetter }).prefix(2)
        let initials = words.compactMap(\.first).map(String.init).joined().uppercased()
        let color = ProjectColor.person(name)
        Text(initials.isEmpty ? "?" : initials)
            .font(Theme.font(size: 12, weight: .bold))
            .foregroundStyle(Theme.text)
            .frame(width: 32, height: 32)
            .background(Circle().fill(color.opacity(0.32)))
    }
}

/// A project (or kind) chip: a dot in its colour and the name.
struct MailChip: View {
    let text: String
    let color: Color
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).lineLimit(1)
        }
        .font(Theme.font(size: 11, weight: .semibold))
        .foregroundStyle(Theme.text2)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(color.opacity(0.13))
        .clipShape(Capsule())
    }
}

/// One detail pulled from an email: a date, money, a place, a deadline, attachments.
struct MailTag: View {
    let icon: String
    let text: String
    var warm = false
    var full = false
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 10, weight: .semibold))
            Text(text).lineLimit(full ? 3 : 1)
        }
        .font(Theme.font(size: 11.5))
        .foregroundStyle(warm ? Theme.amber : Theme.text3)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .frame(maxWidth: full ? 420 : 240, alignment: .leading)
        .fixedSize(horizontal: !full, vertical: false)
        .background((warm ? Theme.amber.opacity(0.12) : Theme.track.opacity(0.55)))
        .clipShape(Capsule())
    }
}

/// A colour that stays the same for a project (or a person), from Lens's palette.
enum ProjectColor {
    private static var palette: [Color] { [Palette.blue, Palette.violet, Palette.orchid, Palette.mint, Palette.gold, Palette.rose, Palette.lime, Palette.slate] }
    static func of(_ id: UUID) -> Color { of(id.uuidString) }
    /// For people: the brighter colours only, so every avatar reads as a colour, not grey.
    static func person(_ name: String) -> Color {
        let bright = [Palette.blue, Palette.violet, Palette.orchid, Palette.mint, Palette.gold, Palette.rose]
        var h: UInt32 = 5381
        for b in name.lowercased().utf8 { h = (h &* 33) &+ UInt32(b) }
        return bright[Int(h % UInt32(bright.count))]
    }
    static func of(_ key: String) -> Color {
        var h: UInt32 = 5381
        for b in key.lowercased().utf8 { h = (h &* 33) &+ UInt32(b) }
        return palette[Int(h % UInt32(palette.count))]
    }
}

/// Move: pick the project (or lead) a conversation belongs to, Lens's guess first, or make it a new lead.
private struct MoveItems: View {
    let item: EmailItem
    @EnvironmentObject private var gmail: GmailSync
    @EnvironmentObject private var projects: ProjectStore

    var body: some View {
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
    }

    private func label(_ p: Project) -> String {
        let name = p.client.isEmpty || p.client == p.name ? p.name : "\(p.client) · \(p.name)"
        return p.stage == .lead ? "\(name) (lead)" : name
    }
}

private struct MoveMenu: View {
    let item: EmailItem
    var primary = false

    var body: some View {
        let unsure = item.place == nil && item.suggestion?.kind == .attach
        let menu = Menu { MoveItems(item: item) } label: { Text(unsure ? "Pick a project" : "Move") }
            .menuStyle(.button).menuIndicator(.visible).fixedSize()
            .help("Choose which project or lead this email is for. Lens files that sender's mail there from then on.")
        if primary { menu.buttonStyle(PrimaryButtonStyle()) } else { menu.buttonStyle(SecondaryButtonStyle()) }
    }
}

/// Not work, with a reason Lens learns from, or "always ignore" for a sender or domain. It goes under Set aside.
private struct NotWorkItems: View {
    let item: EmailItem
    @EnvironmentObject private var gmail: GmailSync

    var body: some View {
        let s = gmail.suggestion(for: item)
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
    }
}

private struct NotWorkMenu: View {
    let item: EmailItem
    @EnvironmentObject private var gmail: GmailSync

    var body: some View {
        Menu { NotWorkItems(item: item) } label: { Text("Not work") } primaryAction: { gmail.notWork(item) }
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
        HStack(alignment: .top, spacing: 12) {
            MailAvatar(name: who)
            if compact {
                VStack(alignment: .leading, spacing: 10) { info; rescue }
            } else {
                info; Spacer(minLength: 8); rescue
            }
        }
        .padding(.vertical, 12).padding(.horizontal, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var who: String { item.senderName.isEmpty ? item.senderEmail : item.senderName }

    private var info: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.thread.subject.isEmpty ? "(no subject)" : item.thread.subject)
                .font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text2).lineLimit(2)
            Text("\(who) · \(item.thread.lastDate.formatted(.relative(presentation: .named)))")
                .font(Theme.font(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
            HStack(spacing: 10) {
                Text(item.why).font(Theme.font(size: 12)).foregroundStyle(Theme.text3).lineLimit(1)
                if let url = URL(string: item.thread.link) {
                    Link("Open in Gmail ↗", destination: url).font(Theme.font(size: 12))
                }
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

import SwiftUI

// MARK: - One person

/// Everything about one person and how they connect to the user's work: who they are and how to reach them
/// on the left; money, last contact and keeping in touch at the top; then the year together, projects
/// together, the people around them and every dated moment. Sections with nothing in them stay out.
struct PersonDetailView: View {
    let person: Person
    @EnvironmentObject private var people: PeopleStore
    @EnvironmentObject private var projectStore: ProjectStore
    @EnvironmentObject private var deals: DealStore
    @EnvironmentObject private var money: MoneyStore
    @EnvironmentObject private var navigator: Navigator
    @State private var editing = false
    @State private var settingFollowUp = false
    @State private var logging = false
    @State private var merging = false
    @State private var linking = false
    @State private var startingProject = false
    @State private var confirmDelete = false
    @State private var showAllMoments = false

    var body: some View {
        let facts = PersonFacts(person: person, people: people, projects: projectStore, deals: deals, money: money)
        ScrollView {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 24) {
                    profile(facts).frame(width: 340)
                    main(facts, wide: true).frame(minWidth: 560)
                }
                VStack(alignment: .leading, spacing: 24) {
                    profile(facts)
                    main(facts, wide: false)
                }
            }
            .padding(.horizontal, 40)
            .padding(.vertical, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(isPresented: $editing) {
            PersonEditor(initial: person) { people.update($0) }
        }
        .sheet(isPresented: $settingFollowUp) { PersonFollowUpSheet(person: person) }
        .sheet(isPresented: $logging) { LogTouchSheet(person: person) }
        .sheet(isPresented: $merging) {
            PersonPicker(title: "Merge \(person.name) with…",
                         note: "Pick the same person. Their emails, tags, notes, deals and projects all end up here.",
                         excluding: [person.id]) { other in
                people.merge(other, into: person)
            }
        }
        .sheet(isPresented: $linking) { ProjectPickerSheet(person: person) }
        .sheet(isPresented: $startingProject) { PersonNewProjectSheet(person: person) }
        .confirmationDialog("Remove \(person.name) from People?", isPresented: $confirmDelete) {
            Button("Remove", role: .destructive) {
                navigator.personID = nil
                people.delete(person)
            }
        } message: {
            Text("Their deals, projects and emails stay where they are. Lens won't add them back by itself.")
        }
    }

    // MARK: Profile column

    private func profile(_ f: PersonFacts) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            BackLink(fallback: "All people") { navigator.personID = nil }
            identity(f)
            quickActions
            moreActions
            connections(f)
            details(f)
            notesAndCard
        }
        .panel(padding: 24)
        .accentBar(PersonTag.color(for: person.tags.first ?? ""))
    }

    private func identity(_ f: PersonFacts) -> some View {
        let color = person.tags.first.map(PersonTag.color(for:)) ?? Palette.slate
        return VStack(spacing: 8) {
            Text(person.initials)
                .font(Theme.display(size: 36))
                .foregroundStyle(color)
                .frame(width: 96, height: 96)
                .background(color.opacity(0.2))
                .clipShape(Circle())
            Text(person.name)
                .font(Theme.display(size: 28))
                .foregroundStyle(Theme.text)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
                .padding(.top, 4)
            if !person.subtitle.isEmpty, person.subtitle != person.primaryEmail {
                Text(person.role.isEmpty || person.company.isEmpty ? person.subtitle : "\(person.role), \(person.company)")
                    .font(Theme.font(size: 14)).foregroundStyle(Theme.text2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            let chips = person.tags + (f.introduced.isEmpty ? [] : ["Sends referrals"])
            if !chips.isEmpty {
                PersonChipFlow(spacing: 6) {
                    ForEach(chips, id: \.self) { tag in
                        let c = tag == "Sends referrals" ? Palette.gold : PersonTag.color(for: tag)
                        Text(tag)
                            .font(Theme.font(size: 12, weight: .bold))
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(c.opacity(0.18))
                            .foregroundStyle(c)
                            .clipShape(Capsule())
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// Email, call, start a project, note a chat: the things she does from a person's page.
    private var quickActions: some View {
        let email = person.primaryEmail
        let phone = person.phone.filter { $0.isNumber || $0 == "+" }
        return HStack(spacing: 8) {
            if !email.isEmpty {
                PersonActionTile(icon: "envelope.fill", label: "Email", tint: Palette.blue) {
                    if let url = URL(string: "mailto:\(email)") { NSWorkspace.shared.open(url) }
                }
                .help("Write to \(email)")
            }
            if !phone.isEmpty {
                PersonActionTile(icon: "phone.fill", label: "Call", tint: Palette.violet) {
                    if let url = URL(string: "tel:\(phone)") { NSWorkspace.shared.open(url) }
                }
                .help("Call \(person.phone)")
            }
            RecordCallMenu(personID: person.id) {
                PersonRecordTile()
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            PersonActionTile(icon: "plus", label: "New project", tint: Palette.mint) { startingProject = true }
                .help("Start a project with \(person.name)")
            PersonActionTile(icon: "square.and.pencil", label: "Note", tint: Palette.gold) { logging = true }
                .help("Note a call, a coffee or a chat")
        }
    }

    private var moreActions: some View {
        HStack(spacing: 8) {
            Button(person.followUp == nil ? "Follow up on…" : "Change follow-up") { settingFollowUp = true }
                .buttonStyle(PrimaryButtonStyle())
            Button("Edit") { editing = true }.buttonStyle(SecondaryButtonStyle())
            Menu {
                Button("Add to a project…") { linking = true }
                Button("Merge with someone…") { merging = true }
                if person.emails.count > 1 {
                    Menu("Split off an email") {
                        ForEach(person.emails, id: \.self) { email in
                            Button(email) {
                                if let id = people.split(person, email: email) { navigator.personID = id }
                            }
                        }
                    }
                }
                Button("Ask Lens about \(person.name)") {
                    navigator.askDraft = "What's going on with \(person.name)? Anything I should follow up on?"
                    navigator.askOpen = true
                }
                Divider()
                Button(PeopleStore.companyDomain(person).map { "Junk: block everyone from @\($0)" } ?? "Junk: not a real contact") {
                    people.markJunk(person)
                    navigator.personID = nil
                }
                Button("Remove from People", role: .destructive) { confirmDelete = true }
            } label: {
                Label("More", systemImage: "ellipsis.circle")
                    .font(Theme.font(size: 13, weight: .bold))
                    .foregroundStyle(Theme.text)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .frame(maxWidth: .infinity)
    }

    private func connections(_ f: PersonFacts) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PersonHeading("How you're connected", size: 16).padding(.bottom, 6)
            if f.links.isEmpty {
                Text("Nothing ties \(f.first) to your work yet. Add them to a project, or say who introduced them in Edit.")
                    .font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
            ForEach(f.links) { link in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Circle().fill(link.color).frame(width: 8, height: 8)
                    if let open = link.personID {
                        Button { navigator.openPerson(open) } label: {
                            Text(link.text).font(Theme.font(size: 14)).foregroundStyle(Theme.text).multilineTextAlignment(.leading)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Text(link.text).font(Theme.font(size: 14)).foregroundStyle(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 8)
                .overlay(alignment: .top) { Rectangle().fill(Theme.lineSoft).frame(height: 1) }
            }
        }
    }

    private func details(_ f: PersonFacts) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
            ForEach(person.emails, id: \.self) { email in
                detailRow("Email", email, url: URL(string: "mailto:\(email)"))
            }
            if !person.phone.isEmpty {
                detailRow("Phone", person.phone, url: URL(string: "tel:\(person.phone.filter { $0.isNumber || $0 == "+" })"))
            }
            if !person.link.isEmpty {
                detailRow(person.link.contains("instagram") || person.link.hasPrefix("@") ? "Instagram" : "Website", person.link, url: linkURL)
            }
            if !person.met.isEmpty { detailRow("How you met", person.met) }
            if let on = person.connectedOn { detailRow("LinkedIn", "Connected \(on.formatted(date: .abbreviated, time: .omitted))") }
            if let from = person.addedFrom { detailRow("Found in", from.prefix(1).uppercased() + from.dropFirst()) }
            detailRow("Since", f.since.formatted(.dateTime.month(.wide).year()))
        }
    }

    private func detailRow(_ label: String, _ value: String, url: URL? = nil) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(label).font(Theme.font(size: 13)).foregroundStyle(Theme.muted).gridColumnAlignment(.leading)
            Group {
                if let url {
                    Link(value, destination: url).font(Theme.font(size: 14)).lineLimit(1).truncationMode(.middle)
                } else {
                    Text(value).font(Theme.font(size: 14)).foregroundStyle(Theme.text2).textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var linkURL: URL? {
        let l = person.link.trimmingCharacters(in: .whitespaces)
        if l.hasPrefix("@") { return URL(string: "https://instagram.com/\(l.dropFirst())") }
        if l.hasPrefix("http") { return URL(string: l) }
        return URL(string: "https://\(l)")
    }

    @ViewBuilder private var notesAndCard: some View {
        if !person.notes.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                PersonHeading("Notes", size: 16)
                Text(person.notes).font(Theme.font(size: 13)).foregroundStyle(Theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        let photos = (person.cardPhotos ?? []).filter { FileManager.default.fileExists(atPath: CardReader.photoURL($0).path) }
        if !photos.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                PersonHeading("Their card", size: 16)
                ForEach(photos, id: \.self) { file in
                    if let image = NSImage(contentsOf: CardReader.photoURL(file)) {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .onTapGesture { NSWorkspace.shared.open(CardReader.photoURL(file)) }
                            .help("Open the photo")
                    }
                }
            }
        }
    }

    // MARK: Main column

    private func main(_ f: PersonFacts, wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            tiles(f)
            if f.hasYear { yearTogether(f) }
            if wide {
                HStack(alignment: .top, spacing: 22) {
                    VStack(alignment: .leading, spacing: 22) { projectsTogether(f); circle(f) }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    everything(f).frame(maxWidth: .infinity, alignment: .topLeading)
                }
            } else {
                projectsTogether(f)
                circle(f)
                everything(f)
            }
        }
    }

    // MARK: Tiles

    private func tiles(_ f: PersonFacts) -> some View {
        HStack(alignment: .top, spacing: 14) {
            PersonTintTile(label: "Work together", big: f.workBig, sub: f.workSub, tint: Palette.mint)
            PersonTintTile(label: "Last talked", big: f.lastBig, sub: f.lastSub, tint: Palette.blue)
            Button { settingFollowUp = true } label: {
                PersonTintTile(label: "Keep in touch", big: f.keep.big, sub: f.keep.sub,
                               tint: f.keep.due ? Theme.amber : Palette.gold) {
                    if person.followUp != nil, f.keep.due {
                        Button("Done") {
                            people.logTouch(person.followUpNote.isEmpty ? "Followed up" : "Followed up: \(person.followUpNote)", for: person)
                            if let p = people.person(id: person.id) { people.setFollowUp(nil, for: p) }
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .padding(.top, 4)
                    }
                }
            }
            .buttonStyle(.plain)
            .help(person.followUp == nil ? "Pick a day to follow up" : "Change the follow-up")
        }
    }

    // MARK: Your year together

    private func yearTogether(_ f: PersonFacts) -> some View {
        let peak = max(1, f.months.map(\.total).max() ?? 1)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                PersonHeading("Your year together")
                Spacer()
                HStack(spacing: 14) {
                    legend("Emails", Palette.blue)
                    legend("Calls and chats", Palette.violet)
                    legend("Payments", Palette.lime)
                }
            }
            HStack(alignment: .bottom, spacing: 10) {
                ForEach(f.months) { m in
                    VStack(spacing: 6) {
                        PersonMonthBar(emails: m.emails, calls: m.calls, payments: m.payments, peak: peak, height: 120)
                        Text(m.label).font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                    }
                    .frame(maxWidth: .infinity)
                    .help(m.help)
                }
            }
        }
        .panel()
    }

    private func legend(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 9, height: 9)
            Text(text).font(Theme.font(size: 12, weight: .semibold)).foregroundStyle(Theme.text2)
        }
    }

    // MARK: Projects together

    private func projectsTogether(_ f: PersonFacts) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                PersonHeading("Projects together")
                Spacer()
                Button("Add to a project") { linking = true }
                    .buttonStyle(.plain)
                    .font(Theme.font(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.teal)
            }
            if f.projects.isEmpty && f.openDeals.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("No projects with \(f.first) yet.")
                        .font(Theme.font(size: 14)).foregroundStyle(Theme.text2)
                    Button("Start a project") { startingProject = true }.buttonStyle(SecondaryButtonStyle())
                }
                .panel(padding: 16)
            }
            ForEach(f.projects) { p in projectCard(p, f) }
            ForEach(f.openDeals) { d in dealCard(d) }
        }
    }

    private func projectCard(_ p: Project, _ f: PersonFacts) -> some View {
        let books = ProjectBooks.make(p, money: money, deals: deals)
        let lost = p.didntHappen == true || deals.didntBook(p)
        let pill = lost ? "Didn't go ahead" : p.stage == .archived ? "Finished" : p.stage.label
        let color = lost ? Theme.muted : p.stage == .archived ? Palette.lime : p.stage.color
        let next = p.dates.first(where: \.isAhead).map { "\($0.title) \($0.when)" }
            ?? f.role(on: p).map { "\($0) · \(ClientBook.when(p).formatted(.dateTime.month(.abbreviated).year()))" }
            ?? ClientBook.when(p).formatted(.dateTime.month(.abbreviated).year())
        return Button { navigator.openProject(p.id) } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(p.name).font(Theme.font(size: 15, weight: .bold)).foregroundStyle(Theme.text).lineLimit(1)
                    Spacer(minLength: 6)
                    Text(pill)
                        .font(Theme.font(size: 12, weight: .bold))
                        .padding(.horizontal, 9).padding(.vertical, 3)
                        .background(color.opacity(0.16)).foregroundStyle(color)
                        .clipShape(Capsule())
                }
                StepBar(stage: p.stage, fill: color, height: 6)
                HStack(alignment: .firstTextBaseline) {
                    Text(next).font(Theme.font(size: 13)).foregroundStyle(Theme.text2).lineLimit(1)
                    Spacer(minLength: 6)
                    if let line = moneyLine(books, stage: p.stage) {
                        Text(line).font(Theme.font(size: 13)).monospacedDigit().foregroundStyle(Theme.text2)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .panel(padding: 16)
        .contextMenu {
            Button("Open project") { navigator.openProject(p.id) }
            Button("Take \(person.name) off this project") { people.unlink(person, from: p.id) }
        }
    }

    private func moneyLine(_ b: ProjectBooks, stage: ProjectStage) -> String? {
        switch (b.price, b.received) {
        case let (price?, got) where got > 0: return got >= price ? "\(Money.string(price)) paid" : "\(Money.string(got)) of \(Money.string(price)) paid"
        case let (price?, _): return stage == .lead ? "\(Money.string(price)) quoted" : Money.string(price)
        case let (nil, got) where got > 0: return "\(Money.string(got)) paid"
        default: return nil
        }
    }

    /// A quote in Pipeline that isn't a project yet.
    private func dealCard(_ d: Deal) -> some View {
        Button { navigator.openDeal(d.id) } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(d.title).font(Theme.font(size: 15, weight: .bold)).foregroundStyle(Theme.text).lineLimit(1)
                    Spacer(minLength: 6)
                    Text(d.stage.label)
                        .font(Theme.font(size: 12, weight: .bold))
                        .padding(.horizontal, 9).padding(.vertical, 3)
                        .background(Palette.slate.opacity(0.16)).foregroundStyle(Palette.slate)
                        .clipShape(Capsule())
                }
                StepBar(stage: .lead, fill: Palette.slate, height: 6)
                HStack {
                    Text("Last touched \(d.lastTouch.formatted(.dateTime.month(.abbreviated).day()))")
                        .font(Theme.font(size: 13)).foregroundStyle(Theme.text2)
                    Spacer()
                    Text(deals.valueText(of: d)).font(Theme.font(size: 13)).foregroundStyle(Theme.text2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .panel(padding: 16)
        .contextMenu {
            Button("Take \(person.name) off this quote") { people.unlink(person, from: d.id) }
        }
    }

    // MARK: Their circle

    @ViewBuilder private func circle(_ f: PersonFacts) -> some View {
        if !f.circle.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                PersonHeading("\(f.first)'s circle")
                ForEach(f.circle.prefix(8)) { c in
                    Button { navigator.openPerson(c.person.id) } label: {
                        HStack(spacing: 12) {
                            PersonBadge(person: c.person, size: 36)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(c.person.name).font(Theme.font(size: 14, weight: .bold)).foregroundStyle(Theme.text)
                                Text(c.how).font(Theme.font(size: 13)).foregroundStyle(Theme.text3).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(Theme.font(size: 10, weight: .semibold)).foregroundStyle(Theme.muted)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .panel(padding: 12)
                }
                if f.circle.count > 8 {
                    Text("and \(f.circle.count - 8) more on your projects together")
                        .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                }
            }
        }
    }

    // MARK: Everything together

    private func everything(_ f: PersonFacts) -> some View {
        let shown = showAllMoments ? f.moments : Array(f.moments.prefix(25))
        return VStack(alignment: .leading, spacing: 0) {
            PersonHeading("Everything together").padding(.bottom, 10)
            if f.moments.isEmpty {
                Text("Nothing yet. Emails, calls, quotes, payments and projects with \(f.first) show up here as they happen.")
                    .font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(shown) { m in PersonMomentLine(moment: m) }
            if f.moments.count > shown.count {
                Button("Show all \(f.moments.count)") { showAllMoments = true }
                    .buttonStyle(.plain)
                    .font(Theme.font(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.teal)
                    .padding(.top, 10)
            }
        }
    }
}

// MARK: - What the page shows, worked out once

/// The numbers and lists on a person's page, worked out from their projects, deals, emails, calls and payments.
@MainActor
private struct PersonFacts {
    struct Link: Identifiable {
        let id: String
        let text: String
        let color: Color
        var personID: UUID?
    }

    struct CircleEntry: Identifiable {
        let person: Person
        let how: String
        var id: UUID { person.id }
    }

    struct Month: Identifiable {
        let id: Int
        let label: String
        var emails = 0
        var calls = 0
        var payments = 0
        var paid = 0.0
        var total: Int { emails + calls + payments }
        var help: String {
            var parts: [String] = []
            if emails > 0 { parts.append("\(emails) email\(emails == 1 ? "" : "s")") }
            if calls > 0 { parts.append("\(calls) call\(calls == 1 ? "" : "s") or chat\(calls == 1 ? "" : "s")") }
            if payments > 0 { parts.append("\(Money.string(paid)) paid") }
            return parts.isEmpty ? "\(label): nothing" : "\(label): " + parts.joined(separator: ", ")
        }
    }

    struct Keep {
        let big: String
        let sub: String
        let due: Bool
    }

    let person: Person
    let first: String
    let projects: [Project]
    let openDeals: [Deal]
    let introducer: Person?
    let introduced: [Person]
    let links: [Link]
    let circle: [CircleEntry]
    let months: [Month]
    let moments: [PersonMoment]
    let since: Date
    let workBig: String
    let workSub: String
    let lastBig: String
    let lastSub: String
    let keep: Keep
    private let roles: [UUID: String]

    var hasYear: Bool { months.contains { $0.total > 0 } }
    func role(on p: Project) -> String? { roles[p.id] }

    init(person: Person, people: PeopleStore, projects projectStore: ProjectStore, deals: DealStore, money: MoneyStore) {
        self.person = person
        let first = person.name.split(separator: " ").first.map(String.init) ?? person.name
        self.first = first
        let now = Date()
        let cal = Calendar.current

        // Projects (read from the projects themselves) and quotes that aren't projects yet.
        let projects = people.projects(for: person)
        self.projects = projects
        let theirDeals = people.deals(for: person)
        openDeals = theirDeals.filter { $0.projectID == nil && $0.stage.isOpen }
        var roles: [UUID: String] = [:]
        for p in projects {
            // Not on the project's own list means they're on it as its client.
            let listed = (p.people ?? []).first { PeopleStore.matches(person, $0) }
            let role = listed.map(\.role) ?? "Client"
            if !role.isEmpty { roles[p.id] = role }
        }
        self.roles = roles

        // Introductions.
        let introducer = people.person(id: person.introducedBy)
        self.introducer = introducer
        let introduced = people.people.filter { $0.introducedBy == person.id && $0.id != person.id }
            .sorted { $0.name < $1.name }
        self.introduced = introduced

        // How you're connected.
        var links: [Link] = []
        let booked = projects.filter { p in p.didntHappen != true && !deals.didntBook(p) }
        let asClient = booked.filter { roles[$0.id] == "Client" }
        if !asClient.isEmpty {
            let orgs = Array(Set(asClient.map { $0.client.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && Person.nameKey($0) != Person.nameKey(person.name) })).sorted()
            var text = "Client on \(asClient.count) project\(asClient.count == 1 ? "" : "s")"
            if orgs.count == 1 { text += asClient.count == 1 ? " with \(orgs[0])" : ", all with \(orgs[0])" }
            else if orgs.count > 1 { text += " with \(orgs.prefix(2).joined(separator: " and "))" }
            links.append(Link(id: "client", text: text, color: Palette.blue))
        }
        let otherRoles = booked.filter { roles[$0.id] != "Client" }
        for p in otherRoles.prefix(2) {
            let role = roles[p.id]
            links.append(Link(id: "role-\(p.id)", text: role.map { "\($0) on \(p.name)" } ?? "On \(p.name)", color: Palette.violet))
        }
        if otherRoles.count > 2 {
            links.append(Link(id: "roles-more", text: "On \(otherRoles.count - 2) more of your projects", color: Palette.violet))
        }
        if let introducer {
            let of = introducer.company.isEmpty ? "" : " of \(introducer.company)"
            links.append(Link(id: "by", text: "Introduced by \(introducer.name)\(of)", color: Palette.mint, personID: introducer.id))
        }
        if let firstIntro = introduced.first {
            let more = introduced.count > 1 ? " and \(introduced.count - 1) other\(introduced.count == 2 ? "" : "s")" : ""
            links.append(Link(id: "to", text: "Introduced you to \(firstIntro.name)\(more)", color: Palette.rose,
                              personID: introduced.count == 1 ? firstIntro.id : nil))
        }
        if let earliest = projects.min(by: { ClientBook.when($0) < ClientBook.when($1) }), projects.count > 1 {
            links.append(Link(id: "first", text: "First project together: \(earliest.name), \(ClientBook.when(earliest).formatted(.dateTime.month(.wide).year()))",
                              color: Palette.gold))
        }
        if !person.met.isEmpty || person.metOn != nil {
            var text = "First met"
            if !person.met.isEmpty { text += ": \(person.met)" }
            if let on = person.metOn { text += (person.met.isEmpty ? " in " : ", ") + on.formatted(.dateTime.month(.wide).year()) }
            links.append(Link(id: "met", text: text, color: Palette.sand))
        }
        self.links = links

        // Their circle: who introduced who, then everyone on projects together.
        var circle: [CircleEntry] = []
        var seen: Set<UUID> = [person.id]
        if let introducer, seen.insert(introducer.id).inserted {
            circle.append(CircleEntry(person: introducer, how: "Introduced you to \(first)"))
        }
        for p in introduced where seen.insert(p.id).inserted {
            circle.append(CircleEntry(person: p, how: "\(first) introduced them to you"))
        }
        let company = Person.nameKey(person.company)
        var shared: [UUID: (person: Person, projects: [Project])] = [:]
        var order: [UUID] = []
        for p in projects {
            for other in people.people(onProject: p.id) where !seen.contains(other.id)
                && (company.isEmpty || Person.nameKey(other.name) != company) {
                if shared[other.id] == nil { order.append(other.id); shared[other.id] = (other, []) }
                shared[other.id]?.projects.append(p)
            }
        }
        for id in order {
            guard let entry = shared[id] else { continue }
            let how: String
            if entry.projects.count > 1 {
                how = "On \(entry.projects.count) projects with \(first)"
            } else {
                let p = entry.projects[0]
                // Not on the project's own list means they're on it as its client.
                let role = (p.people ?? []).first { PeopleStore.matches(entry.person, $0) }.map(\.role) ?? "Client"
                how = role.isEmpty ? "Also on \(p.name)" : "\(role) on \(p.name)"
            }
            circle.append(CircleEntry(person: entry.person, how: how))
        }
        self.circle = circle

        // Everything together.
        var moments = people.timeline(for: person).map(PersonMoment.init)
        if let met = person.metOn {
            moments.append(PersonMoment(id: "met", date: met, kind: "First met", title: person.met.isEmpty ? "You met \(first)" : person.met,
                                        tint: Palette.sand))
        }
        moments.sort { $0.date > $1.date }
        self.moments = moments

        // Since: the earliest thing on record with them.
        since = ([person.createdAt, person.metOn].compactMap { $0 } + moments.map(\.date).filter { $0 <= now }).min() ?? person.createdAt

        // Your year together: the last twelve months, oldest first.
        let thisMonth = cal.date(from: cal.dateComponents([.year, .month], from: now)) ?? now
        var months: [Month] = (0..<12).reversed().compactMap { back in
            guard let start = cal.date(byAdding: .month, value: -back, to: thisMonth) else { return nil }
            return Month(id: 11 - back, label: start.formatted(.dateTime.month(.abbreviated)))
        }
        func slot(_ d: Date) -> Int? {
            guard d <= now, let n = cal.dateComponents([.month], from: thisMonth, to: cal.date(from: cal.dateComponents([.year, .month], from: d)) ?? d).month,
                  n <= 0, n > -12 else { return nil }
            return 11 + n
        }
        // Only emails and calls they were on count as talking to them (not every email on a shared project).
        let threads = people.emails(for: person).filter { Self.involves(person, $0) }
        let calls = people.meetingNotes(for: person).filter { Self.involves(person, $0) }
        let payments = people.payments(for: person)
        for t in threads { if let i = slot(t.lastDate) { months[i].emails += 1 } }
        for n in calls { if let i = slot(n.date) { months[i].calls += 1 } }
        for t in person.touches { if let i = slot(t.date) { months[i].calls += 1 } }
        for p in payments { if let i = slot(p.date) { months[i].payments += 1; months[i].paid += p.amount } }
        self.months = months

        // Work together: what the projects are worth, else what they've paid.
        let clientSide = booked.filter { !PeopleStore.isTeam(person, on: $0) }
        let books = clientSide.map { ProjectBooks.make($0, money: money, deals: deals) }
        let worth = books.compactMap(\.base).reduce(0, +)
        let paid = payments.reduce(0) { $0 + $1.amount }
        let underWay = booked.filter { $0.stage != .archived && $0.stage != .lead }.count
        let quoting = booked.filter { $0.stage == .lead }.count + openDeals.count
        var counts = ["\(booked.count) project\(booked.count == 1 ? "" : "s")"]
        if underWay > 0 { counts.append("\(underWay) under way") }
        if quoting > 0 { counts.append("\(quoting) being quoted") }
        if clientSide.isEmpty, let p = booked.first {
            // Crew, editors and directors: the work they did with her, not the client's money.
            workBig = "\(booked.count) project\(booked.count == 1 ? "" : "s")"
            workSub = booked.count == 1 ? "\(roles[p.id] ?? "On the team") on \(p.name)" : "On your team, \(underWay) under way"
        } else if booked.isEmpty && openDeals.isEmpty {
            workBig = paid > 0 ? Money.string(paid) : "Nothing yet"
            workSub = paid > 0 ? "Paid you, not on a project" : "Start a project and it adds up here"
        } else if max(worth, paid) > 0 {
            workBig = Money.string(max(worth, paid))
            workSub = counts.joined(separator: ", ")
        } else {
            workBig = booked.isEmpty ? "\(openDeals.count) quote\(openDeals.count == 1 ? "" : "s")" : "\(booked.count) project\(booked.count == 1 ? "" : "s")"
            workSub = "No prices on them yet"
        }

        // Last talked.
        let contacts: [(date: Date, what: String)] =
            threads.map { ($0.lastDate, "Email: \($0.subject.isEmpty ? "(no subject)" : $0.subject)") }
            + calls.map { ($0.date, "Call: \($0.title)") }
            + person.touches.map { ($0.date, "You noted: \($0.text)") }
        let past = contacts.filter { $0.date <= now }.sorted { $0.date > $1.date }
        if let last = past.first {
            lastBig = Self.ago(last.date, now: now)
            lastSub = last.what
        } else {
            lastBig = "Not yet"
            lastSub = "No emails, calls or chats on file"
        }

        // Keep in touch: her own follow-up first, then their usual rhythm.
        let days = past.first.flatMap { cal.dateComponents([.day], from: cal.startOfDay(for: $0.date), to: cal.startOfDay(for: now)).day }
        let dayStarts = Array(Set(past.map { cal.startOfDay(for: $0.date) })).sorted()
        let gaps = zip(dayStarts.dropFirst(), dayStarts).compactMap { cal.dateComponents([.day], from: $1, to: $0).day }.sorted()
        let rhythm: Int? = gaps.count >= 2 ? max(1, gaps[gaps.count / 2]) : nil
        let liveWork = !openDeals.isEmpty || booked.contains { $0.stage != .archived }
        if let f = person.followUp {
            let note = person.followUpNote.isEmpty ? "" : ": \(person.followUpNote)"
            if person.isFollowUpDue(now: now) {
                keep = Keep(big: "Due", sub: "Follow up\(note)", due: true)
            } else {
                keep = Keep(big: "On track", sub: "Follow up \(f.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))\(note)", due: false)
            }
        } else if let rhythm, let days {
            let usual = "You usually talk \(Self.every(rhythm))"
            keep = days > max(rhythm * 3 / 2, rhythm + 7)
                ? Keep(big: "Due", sub: "\(usual). It's been \(Self.span(days)).", due: true)
                : Keep(big: "On track", sub: usual, due: false)
        } else if let days, liveWork, days >= PeopleStore.quietAfterDays {
            keep = Keep(big: "Due", sub: "Quiet for \(Self.span(days)) with work under way", due: true)
        } else if days != nil {
            keep = Keep(big: "On track", sub: "Pick a day and Lens will remind you", due: false)
        } else {
            keep = Keep(big: "Say hello", sub: "Pick a day and Lens will remind you", due: false)
        }
    }

    /// They're on this conversation: it's one of their own, or they're on it or wrote the latest message.
    static func involves(_ p: Person, _ t: EmailThread) -> Bool {
        if p.threads.contains(where: { $0.id == t.id }) { return true }
        if !p.name.isEmpty, Person.nameKey(t.from).contains(Person.nameKey(p.name)) { return true }
        let on = (t.people ?? []).joined(separator: " ").lowercased()
        return p.emails.contains { on.contains($0) }
    }

    /// They were on this call: listed on it, or the summary names them. A call with no one listed counts.
    static func involves(_ p: Person, _ n: MeetingNote) -> Bool {
        let listed = (n.people ?? []).map { "\($0.name) \($0.email)" } + (n.attendees ?? [])
        guard !listed.isEmpty else { return true }
        let on = listed.joined(separator: " ").lowercased()
        if p.emails.contains(where: { on.contains($0) }) { return true }
        if p.name.split(separator: " ").count >= 2, on.contains(p.name.lowercased()) || n.summary.localizedCaseInsensitiveContains(p.name) { return true }
        return false
    }

    static func ago(_ date: Date, now: Date) -> String {
        let cal = Calendar.current
        let d = cal.dateComponents([.day], from: cal.startOfDay(for: date), to: cal.startOfDay(for: now)).day ?? 0
        switch d {
        case ..<1: return "Today"
        case 1: return "Yesterday"
        default: return "\(span(d)) ago"
        }
    }

    /// "3 days", "2 weeks", "4 months", "a year".
    static func span(_ days: Int) -> String {
        switch days {
        case ..<14: return "\(days) day\(days == 1 ? "" : "s")"
        case ..<60: return "\(days / 7) weeks"
        case ..<365: return "\(days / 30) months"
        default: return days < 730 ? "a year" : "\(days / 365) years"
        }
    }

    /// "every few days", "every 2 weeks", "every month".
    static func every(_ days: Int) -> String {
        switch days {
        case ..<4: return "every few days"
        case ..<10: return "every week or so"
        case ..<25: return "every \(Int((Double(days) / 7).rounded())) weeks"
        case ..<45: return "about once a month"
        default: return "every \(Int((Double(days) / 30).rounded())) months"
        }
    }
}

// MARK: - Moments

/// One dated line on "Everything together".
private struct PersonMoment: Identifiable {
    let id: String
    let date: Date
    let kind: String
    let title: String
    let tint: Color
    var dealID: UUID?
    var projectID: UUID?
    var link: String?

    init(id: String, date: Date, kind: String, title: String, tint: Color) {
        self.id = id
        self.date = date
        self.kind = kind
        self.title = title
        self.tint = tint
    }

    @MainActor
    init(_ m: PeopleStore.Moment) {
        id = m.id
        date = m.date
        dealID = m.dealID
        projectID = m.projectID
        link = m.link
        switch m.kind {
        case .email:
            kind = "Email"; title = m.title; tint = Palette.blue
        case .meeting:
            kind = "Call"; title = m.title; tint = Palette.violet
        case .money:
            kind = "Payment"; title = "\(m.title), \(m.detail)"; tint = Palette.lime
        case .touch:
            kind = "You noted"; title = m.title; tint = Palette.rose
        case .deal:
            kind = "Quote · \(m.title)"; title = m.detail; tint = Palette.gold
        case .project:
            kind = m.title; title = m.detail; tint = ProjectStage.mentioned(in: m.detail)?.color ?? Palette.mint
        }
    }
}

private struct PersonMomentLine: View {
    let moment: PersonMoment
    @EnvironmentObject private var navigator: Navigator

    var body: some View {
        let sameYear = Calendar.current.isDate(moment.date, equalTo: Date(), toGranularity: .year)
        HStack(alignment: .top, spacing: 12) {
            Text(sameYear ? moment.date.formatted(.dateTime.month(.abbreviated).day())
                          : moment.date.formatted(.dateTime.month(.abbreviated).day().year(.twoDigits)))
                .font(Theme.font(size: 13, weight: .bold)).foregroundStyle(Theme.text3)
                .frame(width: 70, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(moment.kind).font(Theme.font(size: 12, weight: .bold)).foregroundStyle(moment.tint).lineLimit(1)
                Text(moment.title).font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .help(hasTarget ? "Open" : "")
    }

    private var hasTarget: Bool { moment.dealID != nil || moment.projectID != nil || moment.link != nil }

    private func open() {
        if let id = moment.dealID { navigator.openDeal(id) }
        else if let id = moment.projectID { navigator.openProject(id) }
        else if let link = moment.link, let url = URL(string: link) { NSWorkspace.shared.open(url) }
    }
}

// MARK: - Pieces (private to this page; can move to shared components later)

private struct PersonHeading: View {
    let text: String
    var size: CGFloat = 22
    init(_ text: String, size: CGFloat = 22) {
        self.text = text
        self.size = size
    }

    var body: some View {
        if Theme.isStudio {
            Text(text.uppercased()).font(.system(size: 11, weight: .bold)).tracking(0.9).foregroundStyle(Theme.muted)
        } else {
            Text(text).font(Theme.display(size: size)).foregroundStyle(Theme.text)
        }
    }
}

/// A tinted square button with an icon over its label.
/// The Record call tile, drawn like the other tiles (it opens a menu, so it isn't a button itself).
private struct PersonRecordTile: View {
    @ObservedObject private var recorder = CallRecorder.shared

    var body: some View {
        let tint = Theme.coral
        VStack(spacing: 5) {
            Image(systemName: recorder.isActive ? "record.circle.fill" : "record.circle").font(.system(size: 15, weight: .semibold))
            Text(recorder.isActive ? "Recording" : "Record").font(Theme.font(size: 12, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(tint)
        .frame(maxWidth: .infinity, minHeight: 60)
        .background(tint.opacity(0.16))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .contentShape(RoundedRectangle(cornerRadius: 14))
    }
}

private struct PersonActionTile: View {
    let icon: String
    let label: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                Text(label).font(Theme.font(size: 12, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(tint.opacity(0.16))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }
}

/// A tinted tile with a label, one big line and a small line under it.
private struct PersonTintTile<Extra: View>: View {
    let label: String
    let big: String
    let sub: String
    let tint: Color
    let extra: Extra

    init(label: String, big: String, sub: String, tint: Color, @ViewBuilder extra: () -> Extra) {
        self.label = label
        self.big = big
        self.sub = sub
        self.tint = tint
        self.extra = extra()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(Theme.font(size: 14, weight: .bold)).foregroundStyle(Theme.text)
            Text(big)
                .font(Theme.isStudio ? .system(size: 30, weight: .light) : Theme.display(size: 32))
                .foregroundStyle(tint)
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(sub).font(Theme.font(size: 13)).foregroundStyle(Theme.text2).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            extra
        }
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: 124, alignment: .topLeading)
        .background(tint.opacity(0.16))
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius + 4))
    }
}

extension PersonTintTile where Extra == EmptyView {
    init(label: String, big: String, sub: String, tint: Color) {
        self.init(label: label, big: big, sub: sub, tint: tint) { EmptyView() }
    }
}

/// One month's stacked bar: emails at the bottom, then calls and chats, then payments.
private struct PersonMonthBar: View {
    let emails: Int
    let calls: Int
    let payments: Int
    let peak: Int
    let height: CGFloat

    var body: some View {
        let unit = height / CGFloat(peak)
        VStack(spacing: 3) {
            Spacer(minLength: 0)
            piece(payments, Palette.lime, unit)
            piece(calls, Palette.violet, unit)
            piece(emails, Palette.blue, unit)
            if emails + calls + payments == 0 {
                RoundedRectangle(cornerRadius: 2).fill(Theme.track).frame(height: 3)
            }
        }
        .frame(height: height)
    }

    @ViewBuilder private func piece(_ n: Int, _ color: Color, _ unit: CGFloat) -> some View {
        if n > 0 {
            RoundedRectangle(cornerRadius: 4).fill(color).frame(height: max(4, CGFloat(n) * unit - 3))
        }
    }
}

/// Chips that wrap onto more lines, centred.
private struct PersonChipFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX + (bounds.width - row.width) / 2
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var items: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            let extra = rows[rows.count - 1].items.isEmpty ? size.width : size.width + spacing
            if rows[rows.count - 1].width + extra > width, !rows[rows.count - 1].items.isEmpty {
                rows.append(Row())
            }
            let gap = rows[rows.count - 1].items.isEmpty ? 0 : spacing
            rows[rows.count - 1].items.append(i)
            rows[rows.count - 1].width += size.width + gap
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
        }
        return rows
    }
}

// MARK: - New project from a person

/// Starts a project with this person on it, then opens it.
private struct PersonNewProjectSheet: View {
    let person: Person
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var people: PeopleStore
    @EnvironmentObject private var navigator: Navigator
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var client = ""
    @State private var role = "Client"

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New project with \(person.name)").font(Theme.font(size: 20, weight: .bold))
            Text("It starts at Quoting, with \(person.name) on its People list.")
                .font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
            Form {
                TextField("Project name", text: $name, prompt: Text("Spring appeal video"))
                TextField("Client", text: $client)
                Picker("Their role", selection: $role) {
                    ForEach(ProjectPerson.roles, id: \.self) { Text($0).tag($0) }
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Start project") { create() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 480)
        .onAppear { client = person.company.isEmpty ? person.name : person.company }
    }

    private func create() {
        var project = Project(name: name.trimmingCharacters(in: .whitespaces), client: client.trimmingCharacters(in: .whitespaces))
        project.people = [ProjectPerson(name: person.name, email: person.primaryEmail, role: role)]
        projects.add(project)
        people.link(person, project: project.id)
        dismiss()
        navigator.openProject(project.id)
    }
}

import SwiftUI

// MARK: - Grouping projects by client

/// Every project for one client, sorted into what's happening now, what's coming and what's done.
/// Clients aren't stored on their own: a client is every project with the same client name.
struct ClientGroup: Identifiable {
    let key: String
    let name: String
    /// Newest first.
    let projects: [Project]

    var id: String { key }

    /// Booked and under way: planning, shooting, editing, getting paid, wrapping up.
    var current: [Project] { Array(projects.filter { $0.stage != .lead && $0.stage != .archived }.reversed()) }
    /// Still being quoted or talked about.
    var upcoming: [Project] { Array(projects.filter { $0.stage == .lead }.reversed()) }
    /// Put away with the past projects.
    var past: [Project] { projects.filter { $0.stage == .archived } }

    var isActive: Bool { projects.contains { $0.stage != .archived } }

    /// The project to show first: the one under way, then the one being quoted, then the latest.
    var featured: Project? { current.first ?? upcoming.first ?? projects.first }

    /// The latest day anything happened or is planned with them.
    var lastDate: Date { projects.map(ClientBook.when).max() ?? .distantPast }
    var firstDate: Date { projects.map(ClientBook.when).min() ?? Date() }

    /// Every key date still ahead across their projects, earliest first.
    var datesAhead: [ProjectKeyDate] {
        projects.flatMap { p in p.dates.filter(\.isAhead).map { ProjectKeyDate(project: p, date: $0) } }
            .sorted { $0.date.date < $1.date.date }
    }

    /// Everyone on any of their projects, once each, with the projects they were on.
    func crew() -> [ClientMember] {
        var found: [String: ClientMember] = [:]
        var order: [String] = []
        for p in projects {
            for m in p.people ?? [] {
                let email = m.email.trimmingCharacters(in: .whitespaces).lowercased()
                let key = email.contains("@") ? email : Person.nameKey(m.name)
                guard !key.isEmpty else { continue }
                if found[key] == nil {
                    found[key] = ClientMember(member: m, projects: [])
                    order.append(key)
                }
                found[key]?.projects.append(p)
            }
        }
        return order.compactMap { found[$0] }
    }
}

/// Someone on one or more of a client's projects.
struct ClientMember: Identifiable {
    let member: ProjectPerson
    var projects: [Project]
    var id: UUID { member.id }

    /// Directors, producers, crew and editors work with her; everyone else is on the client's side.
    var isTeam: Bool { ["Crew", "Editor", "Director", "Producer"].contains(member.role) }
}

enum ClientBook {
    /// The same client however it's typed: "Bloom Co.", "bloom co" and "Bloom  Co" all match.
    static func key(_ name: String) -> String { Person.nameKey(name) }

    /// The day a project is filed under: its first shoot day, else its first key date, else when it was made.
    static func when(_ p: Project) -> Date { p.shootDate ?? p.dates.first?.date ?? p.createdAt }

    /// Every client with at least one project, the ones with live work first, then the most recent.
    static func groups(_ projects: [Project]) -> [ClientGroup] {
        var byKey: [String: [Project]] = [:]
        for p in projects {
            let k = key(p.client)
            guard !k.isEmpty else { continue }
            byKey[k, default: []].append(p)
        }
        return byKey.map { k, list in
            let sorted = list.sorted { when($0) > when($1) }
            // The name as she typed it most recently.
            let name = list.max { $0.createdAt < $1.createdAt }?.client.trimmingCharacters(in: .whitespaces) ?? k
            return ClientGroup(key: k, name: name, projects: sorted)
        }
        .sorted {
            if $0.isActive != $1.isActive { return $0.isActive }
            return $0.lastDate > $1.lastDate
        }
    }

    static func group(_ key: String, in projects: [Project]) -> ClientGroup? {
        groups(projects).first { $0.key == key }
    }
}

// MARK: - The wall of clients

/// Projects, by client: a card for everyone she's working with now (the one who needs her most first, in coral),
/// her own projects, then past clients.
struct ClientWall: View {
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var deals: DealStore
    @EnvironmentObject private var money: MoneyStore

    private var groups: [ClientGroup] { ClientBook.groups(projects.projects) }
    private var ownWork: [Project] {
        projects.active.filter { ClientBook.key($0.client).isEmpty }
    }

    private let columns = [GridItem(.adaptive(minimum: 270, maximum: 420), spacing: 18)]
    private let cardColumns = [GridItem(.adaptive(minimum: 380), spacing: 16, alignment: .top)]

    var body: some View {
        let active = groups.filter(\.isActive)
        let past = groups.filter { g in !g.isActive && !g.projects.allSatisfy { p in deals.didntBook(p) } }
        let hot = WallAttention.mostPressing(projects.active, deals: deals, money: money)
        let ordered = sortByNeed(active)
        VStack(alignment: .leading, spacing: 30) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Clients").font(Theme.display(size: 26)).foregroundStyle(Theme.text)
                    Spacer()
                    Text("Who needs you first").font(Theme.font(size: 14)).foregroundStyle(Theme.muted)
                }
                if ordered.isEmpty && ownWork.isEmpty {
                    Text("No live client work right now.").font(Theme.font(size: 15)).foregroundStyle(Theme.muted).padding(.vertical, 8)
                } else {
                    LazyVGrid(columns: cardColumns, alignment: .leading, spacing: 16) {
                        ForEach(ordered) { g in
                            let live = g.current + g.upcoming
                            ClientCard(name: g.name, projects: live,
                                       since: live.map(\.createdAt).min(),
                                       clientKey: g.key,
                                       hot: hot.flatMap { h in live.contains { $0.id == h.id } ? h : nil })
                        }
                        if !ownWork.isEmpty {
                            ClientCard(name: "Your own projects", projects: ownWork,
                                       hot: hot.flatMap { h in ownWork.contains { $0.id == h.id } ? h : nil })
                        }
                    }
                }
            }
            if !past.isEmpty { section("Past clients", past, empty: "") }
        }
    }

    /// The client who needs her most first, then anyone else with something late, then the usual order.
    private func sortByNeed(_ list: [ClientGroup]) -> [ClientGroup] {
        let need: (ClientGroup) -> Int = { g in
            (g.current + g.upcoming).compactMap { WallAttention.check($0, deals: deals, money: money) }
                .filter(\.urgent).map(\.weight).max() ?? -1
        }
        let weights = Dictionary(uniqueKeysWithValues: list.map { ($0.key, need($0)) })
        return list.enumerated().sorted { a, b in
            let wa = weights[a.element.key] ?? -1, wb = weights[b.element.key] ?? -1
            return wa != wb ? wa > wb : a.offset < b.offset
        }.map(\.element)
    }

    @ViewBuilder private func section(_ title: String, _ list: [ClientGroup], empty: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(Theme.display(size: 20)).foregroundStyle(Theme.text)
                Text("\(list.count)").font(Theme.font(size: 14)).monospacedDigit().foregroundStyle(Theme.muted)
            }
            if list.isEmpty {
                Text(empty).font(Theme.font(size: 15)).foregroundStyle(Theme.muted).padding(.vertical, 8)
            } else {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                    ForEach(list) { ClientTile(group: $0) }
                }
            }
        }
    }
}

/// One client: a picture from their main project, their name, what's on now and what's next.
struct ClientTile: View {
    let group: ClientGroup
    @EnvironmentObject private var navigator: Navigator
    @State private var hovering = false

    var body: some View {
        Button {
            navigator.openClient(group.name)
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .bottomLeading) {
                    if let p = group.featured {
                        ProjectCoverView(project: p)
                    } else {
                        Theme.raised
                    }
                    LinearGradient(colors: [.black.opacity(0), .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)
                    Text(group.name)
                        .font(Theme.display(size: 22))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .padding(14)
                }
                .frame(height: 140)
                .clipped()

                VStack(alignment: .leading, spacing: 6) {
                    if let now = group.current.first ?? group.upcoming.first {
                        Text("\(now.name) · \(now.stage.label)")
                            .font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                            .lineLimit(1)
                    } else if let last = group.projects.first {
                        Text("Last: \(last.name)")
                            .font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text2)
                            .lineLimit(1)
                    }
                    if let next = group.datesAhead.first {
                        Text("Next: \(next.date.title), \(next.date.when)")
                            .font(Theme.font(size: 13)).foregroundStyle(Theme.teal)
                            .lineLimit(1)
                    }
                    Text(countLine)
                        .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.panel)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(hovering ? Theme.teal : Theme.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("See everything with \(group.name)")
    }

    private var countLine: String {
        let n = group.projects.count
        let year = Calendar.current.component(.year, from: group.firstDate)
        return "\(n) project\(n == 1 ? "" : "s") · since \(String(year))"
    }
}

// MARK: - One client's page

/// Everything with one client: the project under way front and center, what's coming, every date ahead,
/// the people on both sides, and past work with what it cost and how it went.
struct ClientDetailView: View {
    let key: String
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var deals: DealStore
    @EnvironmentObject private var money: MoneyStore
    @EnvironmentObject private var navigator: Navigator
    @EnvironmentObject private var peopleStore: PeopleStore
    @State private var creating = false
    @State private var adding = false
    @State private var renaming = false
    @State private var reflecting: Project?

    private var group: ClientGroup? { ClientBook.group(key, in: projects.projects) }

    var body: some View {
        Group {
            if let group {
                page(group)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    BackLink(fallback: "All clients") { navigator.clientKey = nil }
                    Text("This client has no projects any more.")
                        .font(Theme.font(size: 15)).foregroundStyle(Theme.muted)
                }
                .padding(48)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .sheet(isPresented: $creating) {
            ProjectEditor(initial: nil, prefill: Project(name: "", client: group?.name ?? "")) { p in
                projects.add(p)
                if p.stage == .lead && !p.client.trimmingCharacters(in: .whitespaces).isEmpty { deals.startQuote(for: p) }
                navigator.openProject(p.id)
            }
        }
        .sheet(isPresented: $adding) {
            if let group { AddToClientSheet(group: group) }
        }
        .sheet(isPresented: $renaming) {
            if let group { RenameClientSheet(group: group) }
        }
        .sheet(item: $reflecting) { ReflectionSheet(project: $0) }
    }

    private func page(_ group: ClientGroup) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                BackLink(fallback: "All clients") { navigator.clientKey = nil }
                header(group)

                if !group.current.isEmpty {
                    block("Right now", count: group.current.count) { WallGrid(items: group.current) }
                }
                if !group.upcoming.isEmpty {
                    block(group.current.isEmpty ? "Coming up next" : "Coming up", count: group.upcoming.count) {
                        WallGrid(items: group.upcoming)
                    }
                }
                if group.current.isEmpty && group.upcoming.isEmpty {
                    Text("Nothing on with \(group.name) right now. Start their next project with New project.")
                        .font(Theme.font(size: 15)).foregroundStyle(Theme.muted)
                }

                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 24) {
                        datesPanel(group).frame(minWidth: 320, maxWidth: .infinity, alignment: .topLeading)
                        peoplePanel(group).frame(minWidth: 320, maxWidth: .infinity, alignment: .topLeading)
                    }
                    VStack(alignment: .leading, spacing: 24) { datesPanel(group); peoplePanel(group) }
                }

                footagePanel(group)

                pastPanel(group)
            }
            .padding(.horizontal, 48)
            .padding(.vertical, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Header

    private func header(_ group: ClientGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(group.name)
                    .font(Theme.font(size: 30, weight: .bold))
                    .foregroundStyle(Theme.text)
                Menu {
                    Button("Add one of your projects to \(group.name)") { adding = true }
                    Button("Change the client's name") { renaming = true }
                } label: {
                    Image(systemName: "ellipsis.circle").font(Theme.font(size: 16)).foregroundStyle(Theme.muted)
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(.plain)
                .fixedSize()
                .help("Bring another project under this client, or change their name")
                Spacer(minLength: 20)
                if let total = total(group) { HeadlineNumber(text: total, size: 26) }
            }
            Text(summary(group))
                .font(Theme.font(size: 14)).foregroundStyle(Theme.text3)
            HStack(spacing: 10) {
                Button("New project for \(group.name)") { creating = true }
                    .buttonStyle(PrimaryButtonStyle())
                Button {
                    navigator.askDraft = "Tell me about my work with \(group.name): what we've done, how it went, and what to keep in mind for the next one."
                    navigator.askOpen = true
                } label: {
                    Label("Talk to Claude about \(group.name)", systemImage: "sparkles")
                        .font(Theme.font(size: 13, weight: .semibold))
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            .padding(.top, 6)
        }
    }

    private func summary(_ group: ClientGroup) -> String {
        let n = group.projects.count
        let year = Calendar.current.component(.year, from: group.firstDate)
        var parts = ["\(n) project\(n == 1 ? "" : "s") together", "since \(String(year))"]
        if !group.current.isEmpty { parts.append("\(group.current.count) under way") }
        if !group.upcoming.isEmpty { parts.append("\(group.upcoming.count) being quoted") }
        return parts.joined(separator: " · ")
    }

    /// Everything booked with them, counting only work that went ahead.
    private func total(_ group: ClientGroup) -> String? {
        let sum = group.projects.filter { $0.stage != .lead && !deals.didntBook($0) }
            .compactMap { ProjectBooks.make($0, money: money, deals: deals).base }
            .reduce(0, +)
        return sum > 0 ? Money.short(sum) + " in all" : nil
    }

    private func block<Content: View>(_ title: String, count: Int, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(Theme.display(size: 20)).foregroundStyle(Theme.text)
                Text("\(count)").font(Theme.font(size: 14)).monospacedDigit().foregroundStyle(Theme.muted)
            }
            content()
        }
    }

    // MARK: Dates

    private func datesPanel(_ group: ClientGroup) -> some View {
        let dates = group.datesAhead
        return VStack(alignment: .leading, spacing: 12) {
            ColorLabel("Dates ahead · \(dates.count)", Theme.coral)
            if dates.isEmpty {
                Text("No dates coming up.").font(Theme.font(size: 14)).foregroundStyle(Theme.muted)
            }
            ForEach(dates.prefix(12)) { item in
                Button { navigator.openProject(item.project.id) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.date.kind.icon)
                            .font(Theme.font(size: 12)).foregroundStyle(Theme.coral)
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.date.title).font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                            Text(item.project.name).font(Theme.font(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                        Spacer()
                        Text(item.date.when).font(Theme.font(size: 13)).foregroundStyle(Theme.text2)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .panel()
        .accentBar(Theme.coral)
    }

    // MARK: Footage

    /// Where each project's footage is: the drive and folder, whether it's plugged in, and Link for one that has none.
    private func footagePanel(_ group: ClientGroup) -> some View {
        let list = group.current + group.upcoming + group.past
        return VStack(alignment: .leading, spacing: 14) {
            ColorLabel("Footage folders", Palette.blue)
            ForEach(list) { project in
                VStack(alignment: .leading, spacing: 6) {
                    Button { navigator.openProject(project.id) } label: {
                        HStack(spacing: 6) {
                            Text(project.name).font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                            Text(project.stage.label).font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                        }
                    }
                    .buttonStyle(.plain)
                    FootageFolderBox(project: project, compact: true)
                }
                if project.id != list.last?.id { Divider().overlay(Theme.line) }
            }
        }
        .panel()
        .accentBar(Palette.blue)
    }

    // MARK: People

    private func peoplePanel(_ group: ClientGroup) -> some View {
        let everyone = group.crew()
        let theirs = everyone.filter { !$0.isTeam }
        let team = everyone.filter(\.isTeam)
        return VStack(alignment: .leading, spacing: 14) {
            ColorLabel("People · \(everyone.count)", Palette.orchid)
            if everyone.isEmpty {
                Text("No one on their projects yet. Add people on a project's People tab.")
                    .font(Theme.font(size: 14)).foregroundStyle(Theme.muted)
            }
            if !theirs.isEmpty { people("Their side", theirs, of: group) }
            if !team.isEmpty { people("Your team on it", team, of: group) }
        }
        .panel()
        .accentBar(Palette.orchid)
    }

    private func people(_ title: String, _ list: [ClientMember], of group: ClientGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Theme.font(size: 12, weight: .semibold)).foregroundStyle(Theme.text3)
            ForEach(list) { m in
                let entry = peopleStore.person(for: m.member)
                Button {
                    if let entry { navigator.openPerson(entry.id) }
                } label: {
                    HStack(spacing: 10) {
                        Text(initials(m.member.name))
                            .font(Theme.font(size: 12, weight: .bold)).foregroundStyle(Palette.orchid)
                            .frame(width: 32, height: 32)
                            .background(Palette.orchid.opacity(0.14)).clipShape(Circle())
                        VStack(alignment: .leading, spacing: 1) {
                            Text(m.member.name).font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                            Text(detail(m, of: group)).font(Theme.font(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                        Spacer()
                        if entry != nil {
                            Image(systemName: "chevron.right").font(Theme.font(size: 10, weight: .semibold)).foregroundStyle(Theme.muted)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(entry == nil)
                .help(entry == nil ? "\(m.member.name) isn't in People yet" : "Everything you've done with \(m.member.name)")
            }
        }
    }

    private func detail(_ m: ClientMember, of group: ClientGroup) -> String {
        let role = m.member.role.isEmpty ? nil : m.member.role
        let n = m.projects.count
        let on = n == group.projects.count && n > 1 ? "on every project" : n == 1 ? "on \(m.projects[0].name)" : "on \(n) projects"
        return [role, on].compactMap { $0 }.joined(separator: " · ")
    }

    private func initials(_ name: String) -> String {
        let s = name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined()
        return s.isEmpty ? "?" : s.uppercased()
    }

    // MARK: Past work

    private func pastPanel(_ group: ClientGroup) -> some View {
        let done = group.past.filter { !deals.didntBook($0) }
        let lost = group.past.filter { deals.didntBook($0) }
        return VStack(alignment: .leading, spacing: 14) {
            ColorLabel("Past work · \(done.count)", Palette.blue)
            Text("What each one was, what it cost, and your own notes on how it went. Ask Lens reads your notes when you price their next project.")
                .font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
            if done.isEmpty {
                Text("No finished projects with \(group.name) yet.").font(Theme.font(size: 14)).foregroundStyle(Theme.muted)
            }
            ForEach(done) { pastRow($0) }
            // Live work can have notes too; show any she's written so far.
            ForEach((group.current + group.upcoming).filter { !($0.reflection ?? "").isEmpty }) { pastRow($0) }
            if !lost.isEmpty {
                Text("Didn't go ahead: " + lost.map(\.name).joined(separator: ", "))
                    .font(Theme.font(size: 13)).foregroundStyle(Theme.text3)
                    .padding(.top, 4)
            }
        }
        .panel()
        .accentBar(Palette.blue)
    }

    private func pastRow(_ p: Project) -> some View {
        let books = ProjectBooks.make(p, money: money, deals: deals)
        let covered = deals.quote(for: p)?.chosenOption.map { o in
            [o.tagline, o.pitch].filter { !$0.isEmpty }.joined(separator: ": ")
        } ?? ""
        let note = (p.reflection ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Button { navigator.openProject(p.id) } label: {
                    Text(p.name).font(Theme.font(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                }
                .buttonStyle(.plain)
                Text(ClientBook.when(p).formatted(.dateTime.month(.abbreviated).year()))
                    .font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
                if p.stage != .archived {
                    Text(p.stage.label).font(Theme.font(size: 12)).foregroundStyle(Theme.teal)
                }
                Spacer()
                if let price = books.base { Text(Money.short(price)).font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text2) }
            }
            let facts = [covered,
                         p.totalHours >= 0.5 ? "\(p.totalHours.formatted(.number.precision(.fractionLength(0...1)))) hours logged" : "",
                         books.perHour.map { "about \(Money.short($0)) an hour kept" } ?? ""]
                .filter { !$0.isEmpty }
            if !facts.isEmpty {
                Text(facts.joined(separator: " · ")).font(Theme.font(size: 13)).foregroundStyle(Theme.text3)
            }
            if note.isEmpty {
                Button("+ How it went") { reflecting = p }
                    .buttonStyle(.plain)
                    .font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.teal)
                    .help("Write what you quoted, what it really took, and what you'd do differently next time")
            } else {
                Button { reflecting = p } label: {
                    Text(note)
                        .font(Theme.font(size: 14)).foregroundStyle(Theme.text2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(Theme.raised.opacity(0.5))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .help("Change your notes")
            }
        }
        .padding(.vertical, 6)
    }
}

// MARK: - Going back

/// "Back to …" when she came from another page; otherwise the way to the list.
struct BackLink: View {
    let fallback: String
    let onFallback: () -> Void
    @EnvironmentObject private var navigator: Navigator
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var peopleStore: PeopleStore

    var body: some View {
        Button {
            if navigator.backPlace != nil {
                navigator.goBack()
            } else {
                navigator.clearTrail()
                onFallback()
            }
        } label: {
            Label(title, systemImage: "chevron.left")
                .font(Theme.font(size: 13))
                .foregroundStyle(Theme.muted)
        }
        .buttonStyle(.plain)
    }

    private var title: String {
        switch navigator.backPlace {
        case .client(let key):
            return "Back to " + (ClientBook.group(key, in: projects.projects)?.name ?? "the client")
        case .project(let id):
            return "Back to " + (projects.project(id: id)?.name ?? "the project")
        case .person(let id):
            return "Back to " + (peopleStore.person(id: id)?.name ?? "the person")
        case nil:
            return fallback
        }
    }
}

// MARK: - Sheets

/// Her notes on how a project went, for herself and for pricing the next one.
struct ReflectionSheet: View {
    let project: Project
    @EnvironmentObject private var projects: ProjectStore
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("How did \(project.name) go?").font(Theme.display(size: 22)).foregroundStyle(Theme.text)
            Text("What you quoted, what it really took, where the time went, and what you'd charge or do differently next time. Ask Lens remembers this when you price new work.")
                .font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $text)
                .font(Theme.font(size: 14))
                .frame(minHeight: 180)
                .padding(6)
                .background(Theme.raised.opacity(0.5))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle())
                Button("Save") {
                    guard var p = projects.project(id: project.id) else { dismiss(); return }
                    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    p.reflection = t.isEmpty ? nil : t
                    projects.update(p)
                    dismiss()
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        }
        .padding(24)
        .frame(width: 520)
        .onAppear { text = projects.project(id: project.id)?.reflection ?? project.reflection ?? "" }
    }
}

/// Bring a project that was filed under another name (or none) under this client.
struct AddToClientSheet: View {
    let group: ClientGroup
    @EnvironmentObject private var projects: ProjectStore
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var others: [Project] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return projects.projects
            .filter { ClientBook.key($0.client) != group.key }
            .filter { q.isEmpty || $0.name.lowercased().contains(q) || $0.client.lowercased().contains(q) }
            .sorted { ClientBook.when($0) > ClientBook.when($1) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add a project to \(group.name)").font(Theme.display(size: 22)).foregroundStyle(Theme.text)
            Text("Pick one of your projects to file under \(group.name). Its client name changes to match.")
                .font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
            TextField("Find a project", text: $query).textFieldStyle(.roundedBorder)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(others) { p in
                        Button {
                            var changed = p
                            changed.client = group.name
                            changed.events.append(ProjectEvent(text: "Filed under \(group.name)"))
                            projects.update(changed)
                            dismiss()
                        } label: {
                            HStack {
                                Text(p.name).font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                                Text(p.client.isEmpty ? "No client" : p.client).font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                                Spacer()
                                Text(p.stage.label).font(Theme.font(size: 12)).foregroundStyle(Theme.text3)
                            }
                            .padding(.vertical, 6).padding(.horizontal, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(height: 320)
            HStack { Spacer(); Button("Done") { dismiss() }.buttonStyle(SecondaryButtonStyle()) }
        }
        .padding(24)
        .frame(width: 520)
    }
}

/// Change the client's name on every one of their projects at once.
struct RenameClientSheet: View {
    let group: ClientGroup
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var navigator: Navigator
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Change the client's name").font(Theme.display(size: 22)).foregroundStyle(Theme.text)
            Text("Changes it on all \(group.projects.count) of their projects. Use the name of a client you already have to put the two together.")
                .font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            TextField("Client name", text: $name).textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle())
                Button("Save") {
                    let new = name.trimmingCharacters(in: .whitespaces)
                    guard !ClientBook.key(new).isEmpty else { return }
                    for p in group.projects {
                        guard var changed = projects.project(id: p.id) else { continue }
                        changed.client = new
                        projects.update(changed)
                    }
                    navigator.clientKey = ClientBook.key(new)
                    dismiss()
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(ClientBook.key(name).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 440)
        .onAppear { name = group.name }
    }
}

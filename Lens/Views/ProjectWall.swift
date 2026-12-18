import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - What's showing on the wall

/// Which projects the wall shows. Saved, so she comes back to the same view.
enum WallFilter: Hashable {
    case all, needsYou, step(ProjectStage), didntBook, putAway

    var key: String {
        switch self {
        case .all: return "all"
        case .needsYou: return "needs"
        case .step(let s): return "step.\(s.rawValue)"
        case .didntBook: return "lost"
        case .putAway: return "away"
        }
    }

    init(key: String) {
        switch key {
        case "needs": self = .needsYou
        case "lost": self = .didntBook
        case "away": self = .putAway
        default:
            if key.hasPrefix("step."), let n = Int(key.dropFirst(5)), let s = ProjectStage(rawValue: n) { self = .step(s) }
            else { self = .all }
        }
    }
}

/// Why a project is waiting on her, and what to do about it.
struct Attention {
    /// "$2,750 is 9 days late."
    let why: String
    /// "Open it and send a reminder about invoice #1042."
    let next: String?
    /// Late or overdue: the one card on a page that lights up. Otherwise worth knowing ("Shooting tomorrow").
    let urgent: Bool
    /// How pressing it is, to pick the one that lights up: late money first, then the longest overdue.
    let weight: Int

    /// The reason and the next step as one plain sentence.
    var sentence: String { [why, next].compactMap { $0 }.joined(separator: " ") }
}

/// Why a project is waiting on her right now. One place decides it for the wall, the board and the clients.
enum WallAttention {
    /// In a few words, or nil when it isn't waiting on her.
    @MainActor static func reason(_ p: Project, deals: DealStore, money: MoneyStore? = nil) -> String? {
        check(p, deals: deals, money: money)?.why
    }

    @MainActor static func check(_ p: Project, deals: DealStore, money: MoneyStore?) -> Attention? {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let daysAgo: (Date) -> Int = { cal.dateComponents([.day], from: cal.startOfDay(for: $0), to: today).day ?? 0 }
        guard p.stage != .archived else { return nil }

        // Money that should have come in by now.
        if let money {
            let late = money.receivables.filter { $0.projectID == p.id && money.openBalance($0) > 0.005 && $0.due < today }
            if let oldest = late.min(by: { $0.due < $1.due }) {
                let days = max(1, daysAgo(oldest.due))
                let owed = late.reduce(0) { $0 + money.openBalance($1) }
                let what = late.count == 1 ? (oldest.number == nil ? "The invoice" : "Invoice #\(oldest.number!)") : "\(late.count) invoices"
                return Attention(why: "\(what) for \(Money.short(owed)) is \(JobSpeed.daysText(days)) late.",
                                 next: "Send them a reminder.", urgent: true, weight: 1000 + days)
            }
        }

        // Something she's handing over that's past its day.
        if p.stage.order < ProjectStage.delivered.order || p.stage == .revisions {
            if let d = p.deliverableList.filter(\.isLate).min(by: { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }), let due = d.due {
                return Attention(why: "\(d.name) was due \(SimpleProject.when(due)).",
                                 next: "Deliver it, or give it a new day.", urgent: true, weight: 500 + daysAgo(due))
            }
            let kinds: [KeyDateKind] = p.stage == .revisions ? [.revision] : [.delivery, .review]
            if p.stage.order >= ProjectStage.shoot.order,
               let k = p.dates.last(where: { kinds.contains($0.kind) && $0.date < today && daysAgo($0.date) <= 21 }) {
                return Attention(why: "\(k.title) was \(SimpleProject.when(k.date)).",
                                 next: "Send it, or move the date.", urgent: true, weight: 500 + daysAgo(k.date))
            }
        }

        switch p.stage {
        case .lead:
            guard let q = deals.quote(for: p), q.stage.isOpen else { return nil }
            if q.isStale || (q.proposalDue.map { $0 < Date() } ?? false) {
                return Attention(why: DealCard.nextMove(q) + ".", next: nil, urgent: true, weight: 100 + q.daysSinceTouch())
            }
            return nil
        case .retainer:
            guard let d = p.retainer?.nextSession else { return nil }
            let days = -daysAgo(d)
            if days < 0 {
                return Attention(why: "The \(p.retainer!.cadence.label.lowercased()) session was \(SimpleProject.when(d)).",
                                 next: "Finish the round, or set the next session.", urgent: true, weight: 150 - days)
            }
            if (0...2).contains(days) { return Attention(why: "Next session \(SimpleProject.when(d)).", next: nil, urgent: false, weight: 0) }
            return nil
        case .booked, .deposit, .shoot:
            guard let d = p.nextShootDay else { return nil }
            let days = -daysAgo(d)
            if (p.stage == .booked || p.stage == .deposit) && days < 0 {
                return Attention(why: "The shoot was \(SimpleProject.when(d)).", next: "Mark it shot.", urgent: true, weight: 200 - days)
            }
            if (0...2).contains(days) { return Attention(why: "Shooting \(SimpleProject.when(d)).", next: nil, urgent: false, weight: 0) }
            return nil
        default:
            return nil
        }
    }

    /// The one project among these that most needs her, if any is late or overdue.
    @MainActor static func mostPressing(_ items: [Project], deals: DealStore, money: MoneyStore?) -> Project? {
        items.compactMap { p in check(p, deals: deals, money: money).flatMap { $0.urgent ? (p, $0.weight) : nil } }
            .max { $0.1 < $1.1 }?.0
    }
}

// MARK: - The wall

/// Every project as a big picture, filtered by step along the top. Ones waiting on her glow.
struct ProjectWall: View {
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var deals: DealStore
    @EnvironmentObject private var money: MoneyStore
    @AppStorage("projects.wallFilter") private var filterKey = "all"

    private var filter: WallFilter { WallFilter(key: filterKey) }

    private var archived: [Project] { projects.projects.filter { $0.stage == .archived } }
    private var lost: [Project] { archived.filter { deals.didntBook($0) } }
    private var away: [Project] { archived.filter { !deals.didntBook($0) } }
    private var waiting: [Project] { projects.active.filter { WallAttention.reason($0, deals: deals, money: money) != nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            chips
            wall
        }
        .onAppear {
            // A filter that empties out goes back to everything.
            if case .needsYou = filter, waiting.isEmpty { filterKey = "all" }
        }
    }

    @ViewBuilder private var wall: some View {
            switch filter {
            case .all:
                ForEach(ProjectStage.allCases.filter { $0 != .archived }) { step in
                    let items = sorted(projects.active.filter { $0.stage == step })
                    if !items.isEmpty { WallSection(title: title(for: step, items), items: items) }
                }
            case .needsYou:
                shown(waiting, empty: "Nothing is waiting on you. Nice.")
            case .step(let step):
                shown(sorted(projects.active.filter { $0.stage == step }), empty: "No projects at \(step.label) right now.")
            case .didntBook:
                shown(lost, empty: "Nothing here.")
            case .putAway:
                shown(away, empty: "No past projects yet.")
            }
    }

    @ViewBuilder private func shown(_ items: [Project], empty: String) -> some View {
        if items.isEmpty {
            Text(empty).font(Theme.font(size: 15)).foregroundStyle(Theme.muted).padding(.vertical, 20)
        } else {
            WallGrid(items: items)
        }
    }

    private func sorted(_ items: [Project]) -> [Project] {
        items.sorted {
            let a = WallAttention.reason($0, deals: deals, money: money) != nil, b = WallAttention.reason($1, deals: deals, money: money) != nil
            if a != b { return a }
            return ($0.shootDate ?? $0.createdAt) < ($1.shootDate ?? $1.createdAt)
        }
    }

    private func title(for step: ProjectStage, _ items: [Project]) -> String {
        var t = step.label
        if step == .lead {
            let total = items.compactMap { deals.quote(for: $0).flatMap { deals.value(of: $0) } }.reduce(0, +)
            if total > 0 { t += " · up to \(Money.short(total))" }
        }
        return t
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All", count: projects.active.count, .all)
                if !waiting.isEmpty { chip("Needs you", count: waiting.count, .needsYou, warm: true) }
                ForEach(ProjectStage.allCases.filter { $0 != .archived }) { step in
                    let n = projects.active.filter { $0.stage == step }.count
                    if n > 0 { chip(step.label, count: n, .step(step)) }
                }
                if !lost.isEmpty { chip("Didn't book", count: lost.count, .didntBook) }
                if !away.isEmpty { chip("Past projects", count: away.count, .putAway) }
            }
            .padding(.vertical, 2)
        }
    }

    private func chip(_ label: String, count: Int, _ f: WallFilter, warm: Bool = false) -> some View {
        let on = filter == f
        let tint = warm ? Theme.amber : Theme.teal
        return Button {
            withAnimation(.easeOut(duration: 0.15)) { filterKey = f.key }
        } label: {
            HStack(spacing: 6) {
                if warm { Circle().fill(on ? Theme.onTeal : Theme.amber).frame(width: 7, height: 7) }
                Text(label).font(Theme.font(size: 13, weight: .semibold))
                Text("\(count)").font(Theme.font(size: 12)).monospacedDigit().opacity(0.75)
            }
            .padding(.horizontal, 14).padding(.vertical, 7)
            .foregroundStyle(on ? Theme.onTeal : Theme.text2)
            .background(on ? tint : Theme.panel)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(on ? Color.clear : Theme.line))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// A heading and its tiles.
struct WallSection: View {
    let title: String
    let items: [Project]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(Theme.display(size: 20)).foregroundStyle(Theme.text)
                Text("\(items.count)").font(Theme.font(size: 14)).monospacedDigit().foregroundStyle(Theme.muted)
            }
            WallGrid(items: items)
        }
    }
}

struct WallGrid: View {
    let items: [Project]
    private let columns = [GridItem(.adaptive(minimum: 270, maximum: 420), spacing: 18)]

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
            ForEach(items) { ProjectTile(project: $0) }
        }
    }
}

// MARK: - One tile

struct ProjectTile: View {
    let project: Project
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var deals: DealStore
    @EnvironmentObject private var money: MoneyStore
    @EnvironmentObject private var navigator: Navigator
    @EnvironmentObject private var appearance: Appearance
    @State private var hovering = false
    @State private var dropping = false
    /// So the menu says Pin or Take off correctly after a change.
    @AppStorage("topbar.pins") private var pinsRaw = ""

    private var reason: String? { WallAttention.reason(project, deals: deals, money: money) }
    private var lostOne: Bool { deals.didntBook(project) }

    var body: some View {
        Button {
            navigator.openProject(project.id)
        } label: {
            ZStack(alignment: .bottomLeading) {
                ProjectCoverView(project: project)
                LinearGradient(colors: [.black.opacity(0), .black.opacity(0.15), .black.opacity(0.72)],
                               startPoint: .top, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top) {
                        pill(lostOne ? "Didn't book" : project.stage == .retainer && project.retainer != nil ? "\(project.retainer!.cadence.label) retainer" : project.stage.label)
                        if project.isTiming {
                            HStack(spacing: 5) { Circle().fill(Theme.coral).frame(width: 7, height: 7); Text("Timing") }
                                .font(Theme.font(size: 11, weight: .semibold)).foregroundStyle(.white)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(.black.opacity(0.35)).clipShape(Capsule())
                        }
                        Spacer()
                        if !appearance.simple, let worth { pill(worth) }
                    }
                    Spacer(minLength: 0)
                    Text(project.name)
                        .font(Theme.display(size: 20)).foregroundStyle(.white)
                        .lineLimit(2).shadow(color: .black.opacity(0.4), radius: 3, y: 1)
                    Text(line)
                        .font(Theme.font(size: 12, weight: reason == nil ? .regular : .semibold))
                        .foregroundStyle(reason == nil ? .white.opacity(0.85) : Color(hex: 0xFFD27A))
                        .lineLimit(1).padding(.top, 3)
                    steps.padding(.top, 10)
                }
                .padding(14)
            }
            .aspectRatio(3 / 2, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(dropping ? Theme.teal : (reason != nil ? Theme.amber : Color.white.opacity(0.08)),
                                  lineWidth: dropping || reason != nil ? 3 : 1)
            }
            .shadow(color: reason != nil ? Theme.amber.opacity(0.45) : .black.opacity(hovering ? 0.22 : 0.10),
                    radius: reason != nil ? 14 : (hovering ? 14 : 6), y: reason != nil ? 0 : 4)
            .saturation(lostOne || project.stage == .archived ? 0.35 : 1)
            .scaleEffect(hovering ? 1.015 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hovering = h } }
        .help(reason.map { "Needs you: \($0)" } ?? project.name)
        .contextMenu {
            Button("Open") { navigator.projectID = project.id }
            if project.stage != .archived {
                if TopBarPins.isShown(project, in: projects) {
                    Button("Take off the top bar") { TopBarPins.unpin(project, in: projects) }
                } else {
                    Button("Pin to the top bar") { TopBarPins.pin(project, in: projects) }
                }
            }
            Divider()
            Button("Choose cover picture…") { chooseCover() }
            if project.coverPath != nil {
                Button("Let Lens pick the cover") { setCover(nil) }
            }
            Divider()
            ProjectMoveItems(project: project)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: ProjectCover.canUse) else { return false }
            setCover(url.path)
            return true
        } isTargeted: { dropping = $0 }
        .accessibilityLabel("\(project.name), \(project.stage.label)\(reason.map { ", needs you: \($0)" } ?? "")")
    }

    /// What's next, or why it's waiting on her.
    private var line: String {
        if let reason { return reason }
        var parts: [String] = []
        if !project.client.isEmpty { parts.append(project.client) } else { parts.append("Your own idea") }
        if project.stage == .lead, let q = deals.quote(for: project), q.stage.isOpen {
            parts.append(DealCard.nextMove(q))
        } else if project.stage == .retainer, let d = project.retainer?.nextSession {
            parts.append("Next session " + SimpleProject.when(d))
        } else if let d = project.nextShootDay {
            parts.append(SimpleProject.when(d))
        }
        return parts.joined(separator: " · ")
    }

    /// The quote's value at Quoting, otherwise the price.
    private var worth: String? {
        if lostOne { return nil }
        if project.stage == .lead, let q = deals.quote(for: project), deals.value(of: q) != nil { return deals.valueText(of: q) }
        let books = ProjectBooks.make(project, money: money, deals: deals)
        return books.price.map { Money.short($0) }
    }

    private func pill(_ text: String) -> some View {
        Text(text)
            .font(Theme.font(size: 11, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(.ultraThinMaterial.opacity(0.9))
            .background(.black.opacity(0.25))
            .clipShape(Capsule())
    }

    /// The seven steps, drawn to read on any picture.
    private var steps: some View {
        HStack(spacing: 3) {
            ForEach(ProjectStage.flow) { step in
                Capsule()
                    .fill(step.order <= project.stage.order ? Color.white.opacity(step == project.stage ? 1 : 0.7)
                                                                  : Color.white.opacity(0.22))
                    .frame(height: 3)
            }
        }
    }

    private func chooseCover() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image, .movie]
        panel.prompt = "Use as cover"
        panel.message = "Pick a photo or clip for \(project.name)"
        if let folder = project.folderURL { panel.directoryURL = folder }
        if panel.runModal() == .OK, let url = panel.url { setCover(url.path) }
    }

    private func setCover(_ path: String?) {
        guard var p = projects.project(id: project.id) else { return }
        p.coverPath = path
        projects.update(p)
    }
}

// MARK: - The picture

/// The project's photo, or a colour card in its step's colour until there is one.
struct ProjectCoverView: View {
    let project: Project
    @State private var image: NSImage?

    private var key: String { "\(project.id)|\(project.coverPath ?? "")|\(project.folderPath ?? "")|\(project.archivedPath ?? "")" }

    var body: some View {
        Color.clear
            .overlay {
                if let image {
                    Image(nsImage: image).resizable().scaledToFill()
                } else {
                    CoverCard(project: project)
                }
            }
            .clipped()
            .task(id: key) { image = await ProjectCover.image(for: project) }
    }
}

/// A clean card for a project with no pictures yet: its own colour, a soft light and a big monogram.
/// The colour comes from the name, so it stays the same every time and neighbours rarely match.
struct CoverCard: View {
    let project: Project

    private var initials: String {
        let words = project.name.split(separator: " ").filter { $0.first?.isLetter == true }
        return words.prefix(2).compactMap { $0.first.map(String.init) }.joined().uppercased()
    }

    /// Eight warm-to-cool washes, like light at different times of day. Picked from the name, so it never changes.
    private static let washes: [(UInt32, UInt32, UInt32)] = [
        (0xF2B36B, 0xD8615A, 0x5A3A6B),  // sunset
        (0x9FD6E3, 0x3F8FB0, 0x1D4A66),  // sea
        (0xC7D9A3, 0x6F9A5C, 0x2F4D36),  // forest
        (0xF1E1C9, 0xC9A27A, 0x7A5A44),  // sand
        (0xE8B8C8, 0xA8628A, 0x4A2C4F),  // dusk
        (0xD9DDE6, 0x8A96AD, 0x3C4660),  // fog
        (0xFFD98A, 0xE59A3A, 0x8A4B1F),  // golden hour
        (0xA9E0CF, 0x3C9C88, 0x1B4F48),  // lagoon
    ]

    private var wash: [Color] {
        let n = project.name.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) & 0xFFFFF }
        let w = Self.washes[n % Self.washes.count]
        return [Color(hex: w.0), Color(hex: w.1), Color(hex: w.2)]
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: wash, startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [.white.opacity(0.22), .clear], center: .topLeading, startRadius: 0, endRadius: 260)
            Text(initials)
                .font(Theme.display(size: 132))
                .foregroundStyle(.white.opacity(0.17))
                .lineLimit(1).fixedSize()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                .offset(x: 14, y: -10)
        }
    }
}

// MARK: - Board

/// Every live project in a column for its step, left to right, with what each column is worth on top.
/// Only the one project that most needs her lights up.
struct ProjectBoard: View {
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var deals: DealStore
    @EnvironmentObject private var money: MoneyStore

    /// Deposit paid, Revisions and Ongoing retainer are side steps: they get a column only when something is in them.
    private var columns: [(step: ProjectStage, items: [Project])] {
        (ProjectStage.steps + [.retainer]).compactMap { step in
            let items = projects.active.filter { $0.stage == step }
                .sorted { ($0.nextKeyDate?.date ?? $0.createdAt) < ($1.nextKeyDate?.date ?? $1.createdAt) }
            if items.isEmpty && (step == .deposit || step == .revisions || step == .retainer) { return nil }
            return (step, items)
        }
    }

    @State private var width: CGFloat = 1200

    var body: some View {
        let hot = WallAttention.mostPressing(projects.active, deals: deals, money: money)?.id
        let cols = columns
        let fits = (width - 14 * CGFloat(max(cols.count - 1, 0))) / CGFloat(max(cols.count, 1)) >= 180
        Group {
            if fits {
                row(cols, hot: hot, width: nil)
            } else {
                ScrollView(.horizontal, showsIndicators: true) { row(cols, hot: hot, width: 220).padding(.bottom, 10) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .readWidth($width)
    }

    private func row(_ cols: [(step: ProjectStage, items: [Project])], hot: UUID?, width: CGFloat?) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ForEach(cols, id: \.step) { column in
                BoardColumn(step: column.step, items: column.items, hot: hot)
                    .frame(minWidth: width, idealWidth: width, maxWidth: width ?? .infinity, alignment: .top)
            }
        }
    }
}

private struct BoardColumn: View {
    let step: ProjectStage
    let items: [Project]
    let hot: UUID?
    @EnvironmentObject private var deals: DealStore
    @EnvironmentObject private var money: MoneyStore

    private var total: Double {
        items.compactMap { BoardCard.value($0, deals: deals, money: money) }.reduce(0, +)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(step.color).frame(width: 9, height: 9)
                Text(step.label).font(Theme.font(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                    .lineLimit(1).minimumScaleFactor(0.85)
            }
            Text(summary)
                .font(Theme.font(size: 12, weight: .semibold)).foregroundStyle(Theme.muted)
                .lineLimit(1).minimumScaleFactor(0.85)
                .padding(.bottom, 2)
            if items.isEmpty {
                Text("Nothing here right now")
                    .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line, style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
            } else {
                ForEach(items) { BoardCard(project: $0, hot: $0.id == hot) }
            }
        }
        .padding(12)
        .background(Theme.panel.opacity(Theme.look.isDark ? 0.45 : 0.55))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    /// "$6,900 · 2 projects"
    private var summary: String {
        let n = "\(items.count) project\(items.count == 1 ? "" : "s")"
        return total > 0 ? "\(Money.short(total)) · \(n)" : n
    }
}

/// A small card on the board: the name, the client, who's on it, what it's worth and what's next.
private struct BoardCard: View {
    let project: Project
    /// The one project that most needs her: filled in coral.
    let hot: Bool
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var deals: DealStore
    @EnvironmentObject private var money: MoneyStore
    @EnvironmentObject private var navigator: Navigator
    @State private var hovering = false
    @AppStorage("topbar.pins") private var pinsRaw = ""

    private var attention: Attention? { WallAttention.check(project, deals: deals, money: money) }

    /// What a project is worth on the board: the quote while quoting, otherwise the price.
    @MainActor static func value(_ p: Project, deals: DealStore, money: MoneyStore) -> Double? {
        if p.stage == .lead { return deals.quote(for: p).flatMap { deals.value(of: $0) } }
        return ProjectBooks.make(p, money: money, deals: deals).price
    }

    var body: some View {
        let ink = hot ? Theme.onCoral : Theme.text
        let soft = hot ? Theme.onCoral.opacity(0.85) : Theme.text3
        Button {
            navigator.openProject(project.id)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Capsule().fill(hot ? Theme.onCoral.opacity(0.7) : project.stage.color).frame(width: 28, height: 4)
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.name)
                        .font(Theme.font(size: 15, weight: .bold)).foregroundStyle(ink)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Text(project.client.isEmpty ? "Your own idea" : project.client)
                        .font(Theme.font(size: 12.5)).foregroundStyle(soft).lineLimit(1)
                }
                if project.stage == .retainer, let r = project.retainer {
                    RetainerBadge(retainer: r, ink: hot ? Theme.onCoral : nil, size: 11)
                }
                HStack(spacing: 6) {
                    if let lead = (project.people ?? []).first {
                        InitialsBadge(name: lead.name, size: 24, tint: hot ? Theme.coral : Theme.teal)
                    }
                    if let amount { Text(amount).font(Theme.font(size: 13, weight: .bold)).foregroundStyle(ink).monospacedDigit() }
                    Spacer(minLength: 4)
                    if let when {
                        Text(when).font(Theme.font(size: 12, weight: .semibold)).foregroundStyle(soft)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                if let attention, attention.urgent {
                    Text(attention.sentence)
                        .font(Theme.font(size: 12, weight: .bold))
                        .foregroundStyle(Theme.coral)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 9).padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(hot ? Theme.panel : Theme.coral.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hot ? Theme.coral : Theme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(hot ? Color.clear : Theme.line, lineWidth: 1)
            }
            .shadow(color: hot ? Theme.coral.opacity(0.35) : .black.opacity(hovering ? 0.16 : 0.05), radius: hot ? 10 : (hovering ? 8 : 3), y: 2)
            .scaleEffect(hovering ? 1.015 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hovering = h } }
        .help(attention.map { "Needs you: \($0.sentence)" } ?? project.name)
        .contextMenu {
            Button("Open") { navigator.openProject(project.id) }
            if TopBarPins.isShown(project, in: projects) {
                Button("Take off the top bar") { TopBarPins.unpin(project, in: projects) }
            } else {
                Button("Pin to the top bar") { TopBarPins.pin(project, in: projects) }
            }
            Divider()
            ProjectMoveItems(project: project)
        }
        .accessibilityLabel("\(project.name), \(project.stage.label)\(attention.map { ", needs you: \($0.sentence)" } ?? "")")
    }

    /// "$4,500", or "$2,750 owed" once it's delivered and not all paid.
    private var amount: String? {
        if project.stage == .lead, let q = deals.quote(for: project), deals.value(of: q) != nil { return deals.valueText(of: q) }
        if project.stage == .retainer, let price = project.roundPrice, let r = project.retainer {
            return "\(Money.short(price)) \(r.cadence.per)"
        }
        let books = ProjectBooks.make(project, money: money, deals: deals)
        guard let price = books.price else { return nil }
        if project.stage.order >= ProjectStage.delivered.order {
            let owed = max(0, price - books.received)
            return owed > 0.5 ? "\(Money.short(owed)) owed" : "\(Money.short(price)) paid"
        }
        return Money.short(price)
    }

    /// The next thing on its calendar, or where the quote stands.
    private var when: String? {
        if project.stage == .lead, let q = deals.quote(for: project), q.stage.isOpen {
            let days = q.daysSinceTouch()
            return days == 0 ? "Today" : days == 1 ? "Yesterday" : "\(days) days ago"
        }
        if project.stage == .retainer, project.retainer?.nextSession != nil { return nil }   // the badge says it
        if let k = project.nextKeyDate {
            let soon = (Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: k.date).day ?? 99) < 7
            let w = soon ? SimpleProject.when(k.date) : k.date.formatted(.dateTime.month(.abbreviated).day())
            return k.kind == .shoot ? w.prefix(1).uppercased() + w.dropFirst() : "\(k.kind == .delivery ? "Due" : k.title) \(w)"
        }
        return nil
    }
}

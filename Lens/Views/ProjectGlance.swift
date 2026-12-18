import SwiftUI

// Projects at a glance: four tinted numbers along the top, then a card per client with each of their
// live projects and its eight steps. The client who needs her most is the one card that lights up.
// The greeting, the day-by-day week and the monthly goal live on Today; these tiles point there.

// MARK: - The numbers

@MainActor
struct ProjectGlanceNumbers {
    // The next seven days, from today.
    let shoots: Int
    let weekOther: [String]
    let weekDates: Int
    // Invoices not paid yet.
    let owed: Double
    let owedCount: Int
    let lateCount: Int
    // What's waiting on her: projects that are late or overdue, and emails to answer.
    let waitingProjects: [(project: Project, attention: Attention)]
    let waitingEmails: Int
    // Work booked this month.
    let bookedValue: Double
    let bookedCount: Int

    init(projects: ProjectStore, deals: DealStore, money: MoneyStore, gmail: GmailSync, now: Date = Date()) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let weekEnd = cal.date(byAdding: .day, value: 7, to: today) ?? today
        let dates = projects.active.keyDates(from: today, to: weekEnd)
        weekDates = dates.count
        shoots = dates.filter { $0.date.kind == .shoot }.count
        var other: [String] = []
        for kind in KeyDateKind.allCases where kind != .shoot {
            let n = dates.filter { $0.date.kind == kind }.count
            guard n > 0 else { continue }
            other.append(Self.count(n, kind))
        }
        weekOther = other

        let unpaid = money.receivables.filter { money.openBalance($0) > 0.005 }
        owed = unpaid.reduce(0) { $0 + money.openBalance($1) }
        owedCount = unpaid.count
        lateCount = unpaid.filter { $0.due < today }.count

        waitingProjects = projects.active.compactMap { p in
            WallAttention.check(p, deals: deals, money: money).flatMap { $0.urgent ? (p, $0) : nil }
        }.sorted { $0.1.weight > $1.1.weight }
        let box = gmail.inbox()
        waitingEmails = box.inquiries.count + box.waitingOnYou.count

        let monthStart = cal.dateInterval(of: .month, for: now)?.start ?? today
        let booked = projects.projects.filter { (Self.bookedOn($0) ?? .distantPast) >= monthStart }
        bookedCount = booked.count
        bookedValue = booked.compactMap { ProjectBooks.make($0, money: money, deals: deals).price }.reduce(0, +)
    }

    /// The day she booked client work: the first time it moved on from Quoting. A project made past Quoting counts
    /// from the day it was made. Her own projects aren't bookings.
    static func bookedOn(_ p: Project) -> Date? {
        guard p.stage != .lead, p.didntHappen != true, !ClientBook.key(p.client).isEmpty else { return nil }
        let moves = p.events.filter { $0.text.hasPrefix("Moved to ") || $0.text.hasPrefix("Booked") }
        if let first = moves.first(where: { e in ProjectStage.mentioned(in: e.text).map { $0 != .lead && $0 != .archived } ?? false }) {
            return first.date
        }
        return moves.isEmpty && p.stage != .archived ? p.createdAt : nil
    }

    private static func count(_ n: Int, _ kind: KeyDateKind) -> String {
        let word: String
        switch kind {
        case .discovery: word = n == 1 ? "call" : "calls"
        case .delivery: word = n == 1 ? "delivery" : "deliveries"
        case .review: word = n == 1 ? "review" : "reviews"
        case .revision: word = n == 1 ? "revision" : "revisions"
        case .event: word = n == 1 ? "event" : "events"
        case .payment: word = n == 1 ? "payment due" : "payments due"
        case .shoot, .other: word = n == 1 ? "other date" : "other dates"
        }
        return "\(n) \(word)"
    }

    /// "1 late invoice, 2 emails"
    var waitingNote: String {
        if waitingProjects.isEmpty && waitingEmails == 0 { return "Nothing late. Nice." }
        var parts: [String] = []
        let late = waitingProjects.filter { $0.attention.weight >= 1000 }.count
        let overdue = waitingProjects.filter { (500..<1000).contains($0.attention.weight) }.count
        let quotes = waitingProjects.filter { $0.project.stage == .lead }.count
        let rest = waitingProjects.count - late - overdue - quotes
        if late > 0 { parts.append("\(late) late invoice\(late == 1 ? "" : "s")") }
        if overdue > 0 { parts.append("\(overdue) overdue") }
        if quotes > 0 { parts.append("\(quotes) quote\(quotes == 1 ? "" : "s")") }
        if rest > 0 { parts.append("\(rest) to update") }
        if waitingEmails > 0 { parts.append("\(waitingEmails) email\(waitingEmails == 1 ? "" : "s")") }
        return parts.joined(separator: ", ")
    }
}

// MARK: - The tiles

struct ProjectGlanceTiles: View {
    /// Shows the projects waiting on her (the pictures, filtered).
    let showWaiting: () -> Void
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var deals: DealStore
    @EnvironmentObject private var money: MoneyStore
    @EnvironmentObject private var gmail: GmailSync
    @EnvironmentObject private var navigator: Navigator

    var body: some View {
        let n = ProjectGlanceNumbers(projects: projects, deals: deals, money: money, gmail: gmail)
        let waiting = n.waitingProjects.count + n.waitingEmails
        EvenGrid(minimum: 220, most: 4) {
            GlanceTile(label: "This week", tag: Date().formatted(.dateTime.weekday(.abbreviated)),
                       value: n.shoots > 0 ? "\(n.shoots) shoot\(n.shoots == 1 ? "" : "s")"
                            : n.weekDates > 0 ? "\(n.weekDates) date\(n.weekDates == 1 ? "" : "s")" : "Clear",
                       note: n.shoots > 0 && !n.weekOther.isEmpty ? n.weekOther.joined(separator: ", ")
                            : n.weekDates == 0 ? "Nothing on a project this week" : n.shoots > 0 ? "No other dates" : n.weekOther.joined(separator: ", "),
                       door: "See the week", tint: Palette.lime) { navigator.open(.calendar) }
            GlanceTile(label: "Owed to you", tag: n.lateCount > 0 ? "\(n.lateCount) late" : nil,
                       value: Money.short(n.owed),
                       note: n.owedCount == 0 ? "Nobody owes you" : "Across \(n.owedCount) invoice\(n.owedCount == 1 ? "" : "s")",
                       door: "Money", tint: Theme.amber) { navigator.open(.money) }
            GlanceTile(label: "Waiting on you", tag: waiting > 0 ? "Needs you" : nil,
                       value: "\(waiting)", note: n.waitingNote,
                       door: n.waitingProjects.isEmpty && n.waitingEmails > 0 ? "Email" : "Show me", tint: Theme.coral) {
                if n.waitingProjects.isEmpty && n.waitingEmails > 0 { navigator.open(.email) } else { showWaiting() }
            }
            GlanceTile(label: "Booked this month", tag: Date().formatted(.dateTime.month(.wide)),
                       value: Money.short(n.bookedValue),
                       note: n.bookedCount == 0 ? "Nothing booked yet" : "\(n.bookedCount) project\(n.bookedCount == 1 ? "" : "s") booked",
                       door: "Money", tint: Palette.blue) { navigator.open(.money) }
        }
    }
}

// MARK: - A client's card

/// One client and every live project with them: the step bar, what's next and the money.
/// When this client needs her most, the whole card turns coral and says why in a sentence.
struct ClientCard: View {
    let name: String
    let projects: [Project]
    /// Live projects with them, to tell how long she's worked with them.
    var since: Date? = nil
    /// The client's page; nil for her own projects.
    var clientKey: String? = nil
    /// The project here that needs her most, when it's the most pressing one on the page.
    var hot: Project? = nil
    @EnvironmentObject private var deals: DealStore
    @EnvironmentObject private var money: MoneyStore
    @EnvironmentObject private var navigator: Navigator
    @State private var hoverHeader = false

    var body: some View {
        let lit = hot != nil
        let ink: Color = lit ? Theme.onCoral : Theme.text
        VStack(alignment: .leading, spacing: 14) {
            if clientKey == nil { headerRow(lit: lit, ink: ink) } else {
                Button { navigator.openClient(name) } label: { headerRow(lit: lit, ink: ink) }
                    .buttonStyle(.plain)
                    .onHover { hoverHeader = $0 }
                    .help("See everything with \(name)")
            }

            if let hot, let a = WallAttention.check(hot, deals: deals, money: money) {
                Text(projects.count > 1 ? "\(hot.name): \(a.sentence)" : a.sentence)
                    .font(Theme.font(size: 14, weight: .bold)).foregroundStyle(Theme.onCoral)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.onCoral.opacity(0.16))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }

            ForEach(projects) { row($0, lit: lit) }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(lit ? Theme.coral : Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(lit || Theme.look == .daylight ? .clear : Theme.line))
        .shadow(color: lit ? Theme.coral.opacity(0.3) : Color(hex: 0x003631).opacity(Theme.look.isDark ? 0 : 0.06), radius: lit ? 14 : 8, y: 3)
    }

    private func headerRow(lit: Bool, ink: Color) -> some View {
                HStack(spacing: 14) {
                    Text(clientKey == nil ? "" : InitialsBadge.letters(name))
                        .font(Theme.display(size: 19))
                        .foregroundStyle(lit ? Theme.coral : tint)
                        .frame(width: 48, height: 48)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(lit ? Theme.onCoral : tint.opacity(0.16)))
                        .overlay {
                            if clientKey == nil { Image(systemName: "sparkles").font(.system(size: 18)).foregroundStyle(tint) }
                        }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(Theme.font(size: 18, weight: .bold)).foregroundStyle(ink).lineLimit(1)
                            .underline(hoverHeader && clientKey != nil)
                        Text(note).font(Theme.font(size: 13)).foregroundStyle(ink.opacity(0.8)).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    HStack(spacing: -8) {
                        ForEach(faces, id: \.self) { InitialsBadge(name: $0, size: 32, tint: lit ? Theme.coral : Theme.teal, ring: lit ? Theme.coral : Theme.panel) }
                    }
                }
                .contentShape(Rectangle())
    }

    private func row(_ p: Project, lit: Bool) -> some View {
        // On the lit card the reason is already said at the top: the row gets its usual next step.
        let attention = lit && p.id == hot?.id ? nil : WallAttention.check(p, deals: deals, money: money)
        let flagged = !lit && attention?.urgent == true
        let onLit = Theme.onCoral
        return Button { navigator.openProject(p.id) } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(p.name).font(Theme.font(size: 15, weight: .bold)).foregroundStyle(lit ? onLit : Theme.text).lineLimit(1)
                    Spacer(minLength: 6)
                    Text(p.stage.label)
                        .font(Theme.font(size: 12, weight: .bold))
                        .foregroundStyle(lit ? onLit : p.stage.color)
                        .padding(.horizontal, 10).padding(.vertical, 3)
                        .background(Capsule().fill(lit ? onLit.opacity(0.22) : p.stage.color.opacity(0.14)))
                }
                if p.stage == .retainer, let r = p.retainer {
                    RetainerBadge(retainer: r, ink: lit ? onLit : nil)
                } else {
                    StepBar(stage: p.stage, fill: lit ? onLit : p.stage.color, rest: lit ? onLit.opacity(0.25) : Theme.track, height: 6)
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(nextLine(p, attention))
                        .font(Theme.font(size: 13, weight: flagged ? .bold : .regular))
                        .foregroundStyle(lit ? onLit.opacity(0.9) : flagged ? Theme.coral : Theme.text3)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    if let m = moneyLine(p) {
                        Text(m).font(Theme.font(size: 13, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(lit ? onLit : Theme.text2).lineLimit(1)
                    }
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(lit ? onLit.opacity(0.12) : Theme.ground.opacity(Theme.look.isDark ? 0.6 : 1)))
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .help("Open \(p.name)")
        .contextMenu { ProjectMoveItems(project: p) }
    }

    // MARK: Words

    /// A colour of its own for each client, the same every time.
    private var tint: Color {
        let colors = [Palette.blue, Palette.lime, Theme.amber, Palette.violet, Palette.rose, Palette.mint]
        let sum = (clientKey ?? name).unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return colors[sum % colors.count]
    }

    /// "2 live projects · since Mar 2026"
    private var note: String {
        let n = "\(projects.count) live project\(projects.count == 1 ? "" : "s")"
        guard let since else { return n }
        let cal = Calendar.current
        if cal.isDate(since, equalTo: Date(), toGranularity: .month) { return n + " · new this month" }
        return n + " · since " + since.formatted(.dateTime.month(.abbreviated).year())
    }

    /// The people on their side, up to three.
    private var faces: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for p in projects {
            for m in p.people ?? [] where !["Crew", "Editor", "Director", "Producer"].contains(m.role) {
                let k = m.name.lowercased()
                if !m.name.isEmpty, seen.insert(k).inserted { out.append(m.name) }
            }
        }
        return Array(out.prefix(3))
    }

    private func nextLine(_ p: Project, _ a: Attention?) -> String {
        if let a, a.urgent { return a.why }
        if p.stage == .lead, let q = deals.quote(for: p), q.stage.isOpen { return DealCard.nextMove(q) }
        if p.stage == .retainer, let d = p.retainer?.nextSession { return "Next session " + SimpleProject.when(d) }
        if let k = p.nextKeyDate {
            let w = SimpleProject.when(k.date)
            let time = k.hasTime == true ? ", " + k.date.formatted(date: .omitted, time: .shortened) : ""
            return "\(k.title) \(w)\(time)"
        }
        return SimpleProject.nextLine(p)
    }

    /// "$3,100 of $6,200 paid", "$4,500 quoted", "$2,750 owed".
    private func moneyLine(_ p: Project) -> String? {
        if p.stage == .lead {
            guard let q = deals.quote(for: p), deals.value(of: q) != nil else { return nil }
            return deals.valueText(of: q) + " quoted"
        }
        if p.stage == .retainer, let price = p.roundPrice, price > 0 {
            let paid = ProjectBooks.roundPaid(p, money: money)
            if paid >= price - 0.5 { return Money.short(price) + " paid" }
            return paid > 0.5 ? "\(Money.short(paid)) of \(Money.short(price)) paid" : "\(Money.short(price)) \(p.retainer?.cadence.per ?? "")"
        }
        let books = ProjectBooks.make(p, money: money, deals: deals)
        guard let price = books.price, price > 0 else { return books.received > 0 ? Money.short(books.received) + " in" : nil }
        let owed = max(0, price - books.received)
        if p.stage.order >= ProjectStage.delivered.order && owed > 0.5 { return Money.short(owed) + " owed" }
        if books.received > 0.5 { return owed < 0.5 ? Money.short(price) + " paid" : "\(Money.short(books.received)) of \(Money.short(price)) paid" }
        return Money.short(price)
    }
}

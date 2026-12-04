import SwiftUI

/// The deposit, on the Deposit paid step (and Planning): what the deposit should be, what has come in,
/// Zelle payments that look like they're for this project, and payments that landed on another project
/// for the same client, so she can pull them over. She can also add a payment by hand.
struct DepositCard: View {
    let project: Project
    let books: ProjectBooks
    @EnvironmentObject private var money: MoneyStore
    @EnvironmentObject private var deals: DealStore
    @EnvironmentObject private var projects: ProjectStore
    @ObservedObject private var office = BackOffice.shared
    @State private var adding = false
    @State private var amount = ""
    @State private var date = Date()
    @State private var how = "Zelle"
    @State private var editingTxn: UUID?
    @State private var editText = ""

    private var deal: Deal? { deals.deals.first { $0.projectID == project.id } }
    private var percent: Double { deal?.terms?.depositPercent ?? 50 }
    private var expected: Double? { books.price.map { ($0 * percent / 100).rounded() } }

    /// Money in on this project, oldest first.
    private var payments: [Txn] {
        money.txns.filter { $0.projectID == project.id && $0.amount > 0 && $0.category.group == .income }
            .sorted { $0.date < $1.date }
    }

    /// Other projects for the same client (the same client name, or the same words in the name).
    private var siblings: [Project] {
        let client = project.client.trimmingCharacters(in: .whitespaces).lowercased()
        let words = Set(BackOffice.significantWords(project.name + " " + project.client))
        return projects.projects.filter { p in
            guard p.id != project.id else { return false }
            if !client.isEmpty && p.client.trimmingCharacters(in: .whitespaces).lowercased() == client { return true }
            return Set(BackOffice.significantWords(p.name + " " + p.client)).intersection(words).count >= 2
        }
    }

    private struct Elsewhere: Identifiable { let txn: Txn; let on: Project; var id: UUID { txn.id } }

    /// Payments that went on a sibling project: maybe they belong here.
    private var elsewhere: [Elsewhere] {
        siblings.flatMap { p in
            money.txns.filter { $0.projectID == p.id && $0.amount > 0 && $0.category.group == .income }.map { Elsewhere(txn: $0, on: p) }
        }.sorted { $0.txn.date > $1.txn.date }
    }

    /// Zelle payments still waiting for her that look like they're for this project.
    private var waiting: [ZellePayment] {
        office.paymentsNeedingYou.filter { office.suggestedProject(for: $0)?.id == project.id }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel("Deposit and payments")
            HStack(spacing: 22) {
                fact("Price", books.price.map { Money.string($0) } ?? "Not set")
                fact("Deposit (\(Int(percent))%)", expected.map { Money.string($0) } ?? "Set a price first")
                fact("Paid so far", Money.string(books.received))
                if let price = books.price { fact("Still owed", Money.string(max(0, price - books.received))) }
            }
            if payments.isEmpty {
                Text(waiting.isEmpty && elsewhere.isEmpty
                     ? "No payments on this project yet. When a Zelle payment comes in, Lens shows it here."
                     : "No payments on this project yet. These might be for it:")
                    .font(Theme.font(size: 13)).foregroundStyle(Theme.text3).fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(payments) { t in
                    if editingTxn == t.id {
                        HStack(spacing: 8) {
                            TextField("Amount", text: $editText).textFieldStyle(.roundedBorder).frame(width: 100)
                                .onSubmit { saveEdit(t) }
                            Button("Save") { saveEdit(t) }.buttonStyle(PrimaryButtonStyle())
                            Button("Cancel") { editingTxn = nil }.buttonStyle(SecondaryButtonStyle())
                            if t.addedByHand == true {
                                Button("Remove") { money.deleteHandAdded(t); editingTxn = nil }.buttonStyle(SecondaryButtonStyle())
                            }
                        }
                    } else {
                        row(t.date, t.amount, t.description.isEmpty ? (t.note ?? "Payment") : t.description) {
                            Button { editText = String(format: "%.2f", t.amount); editingTxn = t.id } label: {
                                Image(systemName: "pencil").foregroundStyle(Theme.muted)
                            }
                            .buttonStyle(.plain)
                            .help("Change the amount")
                        }
                    }
                }
            }
            ForEach(waiting) { p in
                row(p.date, p.amount, "Zelle from \(p.payer) · waiting in Helper") {
                    Button("Put it on this project") { office.match(p, toProject: project.id) }
                        .buttonStyle(SecondaryButtonStyle())
                }
            }
            ForEach(elsewhere) { item in
                row(item.txn.date, item.txn.amount, "\(item.txn.description) · on \(item.on.name)") {
                    Button("Move it here") { money.setProject(item.txn, project.id) }
                        .buttonStyle(SecondaryButtonStyle())
                        .help("This payment is on \(item.on.name). Move it to this project instead.")
                }
            }
            if adding {
                HStack(spacing: 8) {
                    TextField("Amount", text: $amount).textFieldStyle(.roundedBorder).frame(width: 100)
                    DatePicker("", selection: $date, displayedComponents: .date).labelsHidden()
                    Picker("", selection: $how) {
                        ForEach(["Zelle", "Venmo", "PayPal", "Check", "Cash", "Bank transfer"], id: \.self) { Text($0) }
                    }
                    .labelsHidden().frame(width: 130)
                    Button("Add") { add() }.buttonStyle(PrimaryButtonStyle()).disabled(Double(amount.filter { $0.isNumber || $0 == "." }) == nil)
                    Button("Cancel") { adding = false }.buttonStyle(SecondaryButtonStyle())
                }
            } else {
                Button("Add a payment") { adding = true; amount = expected.map { String(Int($0)) } ?? "" }
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(padding: 22)
    }

    private func saveEdit(_ t: Txn) {
        if let v = Double(editText.filter { $0.isNumber || $0 == "." }), v > 0 { money.setAmount(t.id, v) }
        editingTxn = nil
    }

    private func add() {
        guard let value = Double(amount.filter { $0.isNumber || $0 == "." }), value > 0 else { return }
        let first = payments.isEmpty
        _ = money.bookPayment(amount: value, date: date, description: "\(how) from \(project.client.isEmpty ? project.name : project.client)",
                              projectID: project.id, category: payments.first?.category ?? .otherIncome, note: how)
        projects.addEvent("\(first ? "Deposit" : "Payment") of \(Money.string(value)) by \(how)", to: project)
        adding = false
        amount = ""
    }

    private func fact(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(Theme.font(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
            Text(value).font(Theme.font(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
        }
    }

    private func row<Extra: View>(_ date: Date, _ amount: Double, _ text: String, @ViewBuilder extra: () -> Extra) -> some View {
        HStack(spacing: 10) {
            Text(date.formatted(.dateTime.month(.abbreviated).day())).font(Theme.font(size: 13)).foregroundStyle(Theme.muted).frame(width: 56, alignment: .leading)
            Text(Money.string(amount)).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text).frame(width: 80, alignment: .leading)
            Text(text).font(Theme.font(size: 13)).foregroundStyle(Theme.text2).lineLimit(1)
            Spacer()
            extra()
        }
    }
}

/// Every important date on a project, each on its own line with what it's for: a discovery call,
/// shoot days (full, half or a few hours, as many as she needs), deliveries, reviews, payments.
/// Dates Lens finds in her calendar or email are offered with their type, one Use button each.
struct KeyDatesCard: View {
    let project: Project
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var logins: ConnectionStore
    @State private var fromCalendar: [KeyDate] = []
    @State private var looked = false
    /// The type she picked for a suggestion before pressing Use, by the suggestion's id.
    @State private var chosen: [UUID: KeyDateKind] = [:]

    private var suggestions: [KeyDate] {
        let cal = Calendar.current
        var all = (project.suggestedDates ?? []).filter { $0.isAhead && !project.knows($0) }
        for k in fromCalendar where !project.knows(k)
            && !all.contains(where: { $0.kind == k.kind && cal.isDate($0.date, inSameDayAs: k.date) }) { all.append(k) }
        return Array(all.sorted { $0.date < $1.date }.prefix(6))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionLabel("Key dates")
                Spacer()
                Menu {
                    ForEach(KeyDateKind.allCases) { kind in
                        Button { add(kind) } label: { Label(kind.label, systemImage: kind.icon) }
                    }
                } label: {
                    Label("Add a date", systemImage: "plus")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Add a shoot day, a call, a delivery or any other date for this project")
            }
            let dates = project.dates
            if dates.isEmpty {
                Text("No dates yet. Add the shoot days, calls, reviews and deliveries for this project, each on its own line.")
                    .font(Theme.font(size: 13)).foregroundStyle(Theme.text3).fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(dates) { k in row(k) }
                }
            }
            let offers = suggestions
            if !offers.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(offers) { k in suggestion(k) }
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(padding: 22)
        .task(id: project.id) { await look() }
    }

    // MARK: A date

    private func row(_ k: KeyDate) -> some View {
        HStack(spacing: 10) {
            Image(systemName: k.kind.icon).font(Theme.font(size: 12)).foregroundStyle(Self.color(k.kind)).frame(width: 18)
            Menu {
                ForEach(KeyDateKind.allCases) { kind in
                    Button(kind.label) { change(k.id) { $0.kind = kind; if kind == .shoot && $0.length == nil { $0.length = .full } } }
                }
            } label: {
                Text(k.kind == .other ? "Other" : k.kind.label)
            }
            .menuStyle(.borderlessButton).fixedSize()
            .help("What this date is for")
            if k.kind == .other {
                TextField("What it is", text: Binding(get: { k.label ?? "" }, set: { v in change(k.id) { $0.label = v.isEmpty ? nil : v } }))
                    .textFieldStyle(.roundedBorder).frame(width: 140)
            }
            if k.kind == .shoot {
                Picker("", selection: Binding(get: { k.length ?? .full }, set: { v in change(k.id) { $0.length = v; if v == .hours && $0.hours == nil { $0.hours = 4 } } })) {
                    ForEach(ShootLength.allCases) { Text($0.label).tag($0) }
                }
                .labelsHidden().fixedSize()
                if k.length == .hours {
                    Stepper("\((k.hours ?? 4).formatted(.number.precision(.fractionLength(0...1)))) hours",
                            value: Binding(get: { k.hours ?? 4 }, set: { v in change(k.id) { $0.hours = v } }), in: 0.5...12, step: 0.5)
                        .font(Theme.font(size: 12)).fixedSize()
                }
            }
            DatePicker("", selection: Binding(get: { k.date }, set: { v in change(k.id) { $0.date = v } }),
                       displayedComponents: k.hasTime == true ? [.date, .hourAndMinute] : [.date])
                .labelsHidden().fixedSize()
            Button(k.hasTime == true ? "No time" : "Add a time") {
                change(k.id) { $0.hasTime = $0.hasTime == true ? nil : true }
            }
            .buttonStyle(.link).font(Theme.font(size: 12))
            TextField("Note", text: Binding(get: { k.note ?? "" }, set: { v in change(k.id) { $0.note = v.isEmpty ? nil : v } }))
                .textFieldStyle(.roundedBorder).frame(minWidth: 80)
            Button { remove(k.id) } label: {
                Image(systemName: "trash").font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
            }
            .buttonStyle(.plain).help("Take this date off")
        }
        .opacity(k.isAhead ? 1 : 0.6)
    }

    // MARK: A suggestion

    private func suggestion(_ k: KeyDate) -> some View {
        let kind = chosen[k.id] ?? k.kind
        let what = k.source == "calendar" ? "Your calendar has \"\(k.note ?? "an event")\"" : "An email mentions \(Self.phrase(k.kind))"
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: k.source == "calendar" ? "calendar.badge.plus" : "envelope.badge").foregroundStyle(Theme.amber)
            Text("\(what) on \(k.when). Add as \(kind.label)?")
                .font(Theme.font(size: 13)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            Menu {
                ForEach(KeyDateKind.allCases) { option in
                    Button(option.label) { chosen[k.id] = option }
                }
            } label: { Text("Change type") }
            .menuStyle(.borderlessButton).fixedSize()
            Button("Use") { use(k, as: kind) }.buttonStyle(PrimaryButtonStyle())
            Button("Not this") { skip(k) }.buttonStyle(.link).font(Theme.font(size: 12))
        }
    }

    private static func phrase(_ kind: KeyDateKind) -> String {
        switch kind {
        case .discovery: return "a discovery call"
        case .shoot: return "a shoot day"
        case .delivery: return "a delivery"
        case .review: return "a client review"
        case .revision: return "revisions"
        case .event: return "an event"
        case .payment: return "a payment"
        case .other: return "a date"
        }
    }

    static func color(_ kind: KeyDateKind) -> Color {
        switch kind {
        case .discovery: return Palette.blue
        case .shoot: return Theme.teal
        case .delivery: return Palette.violet
        case .review: return Theme.amber
        case .revision: return Palette.orchid
        case .event: return Palette.gold
        case .payment: return Palette.lime
        case .other: return Palette.slate
        }
    }

    // MARK: Changes

    private func edit(_ change: (inout Project) -> Void) {
        guard var p = projects.project(id: project.id) else { return }
        change(&p)
        projects.update(p)
    }

    private func change(_ id: UUID, _ f: @escaping (inout KeyDate) -> Void) {
        edit { p in
            var list = p.keyDates ?? []
            guard let i = list.firstIndex(where: { $0.id == id }) else { return }
            f(&list[i])
            p.setKeyDates(list)
        }
    }

    private func remove(_ id: UUID) {
        edit { p in p.setKeyDates((p.keyDates ?? []).filter { $0.id != id }) }
    }

    /// A new line: a shoot day lands the day after the last one, anything else a week from today.
    private func add(_ kind: KeyDateKind) {
        let cal = Calendar.current
        let base = kind == .shoot ? project.shootDays.last.flatMap { cal.date(byAdding: .day, value: 1, to: $0.date) } : nil
        let date = base ?? cal.date(bySettingHour: 9, minute: 0, second: 0, of: Date().addingTimeInterval(7 * 86400)) ?? Date()
        edit { p in p.setKeyDates((p.keyDates ?? []) + [KeyDate(kind: kind, date: date)]) }
    }

    private func use(_ k: KeyDate, as kind: KeyDateKind) {
        var new = KeyDate(kind: kind, date: k.date, hasTime: k.hasTime)
        if k.source == "calendar" { new.note = k.note }
        edit { p in
            p.suggestedDates = (p.suggestedDates ?? []).filter { $0.id != k.id }
            if p.suggestedDates?.isEmpty == true { p.suggestedDates = nil }
            p.setKeyDates((p.keyDates ?? []) + [new])
        }
        chosen[k.id] = nil
    }

    private func skip(_ k: KeyDate) {
        edit { p in
            p.suggestedDates = (p.suggestedDates ?? []).filter { $0.id != k.id }
            if p.suggestedDates?.isEmpty == true { p.suggestedDates = nil }
            p.skippedKeyDates = (p.skippedKeyDates ?? []) + [k.dayKey]
        }
        chosen[k.id] = nil
    }

    /// Calendar events coming up in the next six months whose title names this project or its client,
    /// each offered with the type its title points to (a discovery call, a shoot, a review).
    private func look() async {
        guard !looked else { return }
        looked = true
        let cal = Calendar.current
        let events = await logins.calendarEvents(from: cal.startOfDay(for: Date()), to: Date().addingTimeInterval(180 * 86400))
        let hits = events.filter { e in
            let t = e.title.lowercased()
            return project.matches(e.title) || (t.contains("shoot") && !project.client.isEmpty && t.contains(project.client.lowercased()))
        }
        var found: [KeyDate] = []
        for e in hits {
            let kind = KeyDateKind.guess(e.title) ?? .other
            // An all-day event over several days is one line per day (a three-day shoot is three shoot days).
            var day = e.start
            let last = e.allDay ? e.end.addingTimeInterval(-1) : e.start
            repeat {
                var k = KeyDate(kind: kind, date: day, hasTime: e.allDay ? nil : true)
                k.source = "calendar"
                k.note = e.title
                found.append(k)
                guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
            } while cal.startOfDay(for: day) <= cal.startOfDay(for: last) && found.count < 30
        }
        fromCalendar = found
    }
}

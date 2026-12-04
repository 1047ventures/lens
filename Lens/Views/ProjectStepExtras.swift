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
                        let extra = money.folded(into: t.id)
                        row(t.date, t.amount, describe(t, extra: extra)) {
                            if !extra.isEmpty {
                                Button("Not the same payment") { money.unlink(t) }
                                    .buttonStyle(.link).font(Theme.font(size: 12))
                                    .help("Lens put two records of money together as one payment. Count each one on its own instead.")
                            }
                            Button { editText = String(format: "%.2f", t.amount); editingTxn = t.id } label: {
                                Image(systemName: "pencil").foregroundStyle(Theme.muted)
                            }
                            .buttonStyle(.plain)
                            .help("Change the amount")
                        }
                    }
                    ForEach(maybeSame.filter { anchor($0).id == t.id }) { m in
                        askSame(m)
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

    /// Pairs on this project that might be one payment recorded twice, for her to say.
    private var maybeSame: [MoneyStore.PossibleSame] { money.possibleSamePayments(projectID: project.id) }

    /// The question shows under the payment itself (not the FreshBooks invoice).
    private func anchor(_ m: MoneyStore.PossibleSame) -> Txn { m.keep.isFreshBooks ? m.fold : m.keep }

    private func askSame(_ m: MoneyStore.PossibleSame) -> some View {
        let other = anchor(m).id == m.keep.id ? m.fold : m.keep
        let day = other.date.formatted(.dateTime.month(.abbreviated).day())
        let what = other.invoiceNumber.map { "invoice #\($0) (\(day))" } ?? "\(other.description) on \(day)"
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "questionmark.circle").foregroundStyle(Theme.amber)
            Text("Is this the same payment as \(what)?")
                .font(Theme.font(size: 13)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Same payment") { money.markSame(m) }.buttonStyle(PrimaryButtonStyle())
            Button("Different payments") { money.markDifferent(m.keep, m.fold) }.buttonStyle(SecondaryButtonStyle())
        }
        .padding(.leading, 66)
    }

    /// The words on a payment line. One payment recorded in two places reads as one line:
    /// "Deposit: FreshBooks invoice #N, paid by Zelle on Dec 2".
    private func describe(_ t: Txn, extra: [Txn]) -> String {
        let plain = t.description.isEmpty ? (t.note ?? "Payment") : t.description
        guard !extra.isEmpty else { return plain }
        let all = [t] + extra
        let label = payments.first?.id == t.id ? "Deposit" : "Payment"
        let paid = all.first { !$0.isFreshBooks }
        if let invoice = all.first(where: { $0.isFreshBooks })?.invoiceNumber, let paid {
            let day = paid.date.formatted(.dateTime.month(.abbreviated).day())
            return "\(label): FreshBooks invoice #\(invoice), paid by \(Self.how(paid)) on \(day)"
        }
        return "\(label): \(plain), recorded twice and counted once"
    }

    /// How a payment was made: Zelle, Venmo, a check, from what Lens knows about the line.
    private static func how(_ t: Txn) -> String {
        let ways = ["Zelle", "Venmo", "PayPal", "Check", "Cash", "Bank transfer"]
        let text = "\(t.note ?? "") \(t.description)".lowercased()
        if let way = ways.first(where: { text.contains($0.lowercased()) }) { return way == "Check" || way == "Cash" || way == "Bank transfer" ? way.lowercased() : way }
        switch t.account {
        case .venmo: return "Venmo"
        case .paypal: return "PayPal"
        case .cash: return "cash"
        default: return "bank deposit"
        }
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

/// The shoot days: first and last day, changed right here. When her calendar has the shoot on it,
/// Lens offers those dates.
struct ShootDatesCard: View {
    let project: Project
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var logins: ConnectionStore
    @EnvironmentObject private var deals: DealStore
    @State private var found: (start: Date, end: Date, title: String)?
    @State private var looked = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel("Shoot days")
            HStack(spacing: 16) {
                if let start = project.shootDate {
                    DatePicker("First day", selection: Binding(get: { start }, set: { new in setDates(new, project.shootEndDate.flatMap { $0 >= new ? $0 : nil }) }),
                               displayedComponents: [.date, .hourAndMinute])
                    DatePicker("Last day", selection: Binding(get: { project.shootEndDate ?? start },
                                                              set: { setDates(start, $0 < start ? start : $0) }),
                               displayedComponents: .date)
                    Button("Clear") { setDates(nil, nil) }.buttonStyle(.link).font(Theme.font(size: 12))
                } else {
                    Text("No shoot date yet.").font(Theme.font(size: 13)).foregroundStyle(Theme.text3)
                    Button("Set the shoot date") {
                        let start = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date().addingTimeInterval(7 * 86400)) ?? Date()
                        setDates(start, nil)
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
            }
            if let found, !sameAsSaved(found) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "calendar.badge.exclamationmark").foregroundStyle(Theme.amber)
                    Text("Your calendar has \"\(found.title)\" \(Self.span(found.start, found.end)).")
                        .font(Theme.font(size: 13)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
                    Button("Use these dates") { setDates(found.start, Calendar.current.isDate(found.start, inSameDayAs: found.end) ? nil : found.end) }
                        .buttonStyle(PrimaryButtonStyle())
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(padding: 22)
        .task(id: project.id) { await look() }
    }

    private func sameAsSaved(_ f: (start: Date, end: Date, title: String)) -> Bool {
        guard let s = project.shootDate else { return false }
        let cal = Calendar.current
        return cal.isDate(s, inSameDayAs: f.start) && cal.isDate(project.shootEndDate ?? s, inSameDayAs: f.end)
    }

    private func setDates(_ start: Date?, _ end: Date?) {
        guard var p = projects.project(id: project.id) else { return }
        p.shootDate = start
        p.shootEndDate = start == nil ? nil : end.flatMap { Calendar.current.isDate($0, inSameDayAs: start!) ? nil : $0 }
        projects.update(p)
    }

    /// Calendar events in the next six months (and the last two) whose title names this project or its client.
    private func look() async {
        guard !looked else { return }
        looked = true
        let events = await logins.calendarEvents(from: Date().addingTimeInterval(-60 * 86400), to: Date().addingTimeInterval(180 * 86400))
        let hits = events.filter { e in
            let t = e.title.lowercased()
            return project.matches(e.title) || (t.contains("shoot") && !project.client.isEmpty && t.contains(project.client.lowercased()))
        }.sorted { $0.start < $1.start }
        // Prefer events called a shoot; otherwise every matching event.
        let shoots = hits.filter { $0.title.lowercased().contains("shoot") || $0.title.lowercased().contains("film") }
        let pick = shoots.isEmpty ? hits : shoots
        guard let first = pick.first else { return }
        // Days in a row from the first one: a two-day shoot is two events, or one all-day event over two days.
        var last = first
        for e in pick.dropFirst() where e.start.timeIntervalSince(last.end) < 36 * 3600 { last = e }
        let end = last.allDay ? last.end.addingTimeInterval(-1) : last.end
        found = (first.start, end, first.title)
    }

    static func span(_ a: Date, _ b: Date) -> String {
        let f: (Date) -> String = { $0.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) }
        return Calendar.current.isDate(a, inSameDayAs: b) ? "on \(f(a))" : "from \(f(a)) to \(f(b))"
    }
}

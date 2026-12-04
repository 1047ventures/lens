import SwiftUI

/// The deposit, on the Deposit paid step (and Planning), in two parts. Invoices: what was billed (from
/// FreshBooks or added by hand) and where each stands. Payments: what actually came in, each linked to the
/// invoice it pays. Only payments count toward Paid so far. Also Zelle payments that look like they're for this
/// project, and payments that landed on another project for the same client, so she can pull them over.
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
    @State private var forInvoice: UUID?
    @State private var addingInvoice = false
    @State private var invoiceNumber = ""
    @State private var invoiceAmount = ""
    @State private var invoiceSent = Date()
    @State private var invoiceDue = Date().addingTimeInterval(14 * 86400)

    private var deal: Deal? { deals.deals.first { $0.projectID == project.id } }
    private var percent: Double { deal?.terms?.depositPercent ?? 50 }
    private var expected: Double? { books.price.map { ($0 * percent / 100).rounded() } }

    /// What was billed on this project, oldest first.
    private var invoices: [Receivable] {
        money.receivables.filter { $0.projectID == project.id }.sorted { ($0.sent ?? $0.due) < ($1.sent ?? $1.due) }
    }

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
            invoiceList
            Divider().overlay(Theme.lineSoft)
            paymentList
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(padding: 22)
    }

    // MARK: Invoices

    @ViewBuilder private var invoiceList: some View {
        subhead("Invoices", "What you billed")
        if invoices.isEmpty {
            Text("No invoices on this project yet. Invoices from FreshBooks show up here, or add one yourself.")
                .font(Theme.font(size: 13)).foregroundStyle(Theme.text3).fixedSize(horizontal: false, vertical: true)
        }
        ForEach(invoices) { r in
            let status = money.status(of: r)
            let left = money.openBalance(r)
            HStack(spacing: 10) {
                Text(r.number.map { "#\($0)" } ?? r.label).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                    .lineLimit(1).frame(minWidth: 56, alignment: .leading)
                Text(Money.string(r.amount)).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text).frame(width: 80, alignment: .leading)
                Text(invoiceDates(r)).font(Theme.font(size: 13)).foregroundStyle(Theme.text2).lineLimit(1)
                Spacer()
                if status == .partlyPaid {
                    Text("\(Money.string(left)) left").font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                }
                pill(status)
            }
        }
        if addingInvoice {
            HStack(spacing: 8) {
                TextField("Number", text: $invoiceNumber).textFieldStyle(.roundedBorder).frame(width: 80)
                TextField("Amount", text: $invoiceAmount).textFieldStyle(.roundedBorder).frame(width: 100)
                DatePicker("Sent", selection: $invoiceSent, displayedComponents: .date)
                DatePicker("Due", selection: $invoiceDue, displayedComponents: .date)
                Button("Add") { addInvoice() }.buttonStyle(PrimaryButtonStyle()).disabled(number(invoiceAmount) == nil)
                Button("Cancel") { addingInvoice = false }.buttonStyle(SecondaryButtonStyle())
            }
        } else {
            Button("Add an invoice") {
                addingInvoice = true
                invoiceAmount = expected.map { String(Int($0)) } ?? ""
                invoiceNumber = ""
                invoiceSent = Date()
                invoiceDue = Date().addingTimeInterval(14 * 86400)
            }
            .buttonStyle(SecondaryButtonStyle())
        }
    }

    private func invoiceDates(_ r: Receivable) -> String {
        let due = "due \(r.due.formatted(.dateTime.month(.abbreviated).day()))"
        guard let sent = r.sent else { return due }
        return "sent \(sent.formatted(.dateTime.month(.abbreviated).day())), \(due)"
    }

    private func pill(_ status: InvoiceStatus) -> some View {
        let color: Color
        switch status {
        case .paid: color = Theme.teal
        case .partlyPaid: color = Theme.amber
        case .overdue: color = Theme.coral
        case .sent: color = Theme.muted
        }
        return Text(status.label).font(Theme.font(size: 11, weight: .bold))
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(color.opacity(0.18)).foregroundStyle(color).clipShape(Capsule())
    }

    private func addInvoice() {
        guard let value = number(invoiceAmount), value > 0 else { return }
        let n = invoiceNumber.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        money.addReceivable(Receivable(projectID: project.id, client: project.client.isEmpty ? project.name : project.client,
                                       label: n.isEmpty ? "Invoice" : "Invoice \(n)", amount: value, due: invoiceDue,
                                       paidOn: nil, number: n.isEmpty ? nil : n, sent: invoiceSent))
        projects.addEvent("Invoice\(n.isEmpty ? "" : " #\(n)") for \(Money.string(value)) sent", to: project)
        addingInvoice = false
    }

    // MARK: Payments

    @ViewBuilder private var paymentList: some View {
        subhead("Payments", "What came in")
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
                    VStack(alignment: .leading, spacing: 6) {
                        row(t.date, t.amount, extra.isEmpty ? paymentText(t) : describe(t, extra: extra)) {
                            if t.invoiceID != nil {
                                Button("Unlink") { money.unlink(t.id) }
                                    .buttonStyle(.link).font(Theme.font(size: 12))
                                    .help("This payment isn't for that invoice. The money stays; the invoice is open again.")
                            }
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
                        if let r = money.suggestedInvoice(for: t) {
                            HStack(spacing: 8) {
                                Image(systemName: "questionmark.circle").foregroundStyle(Theme.amber)
                                Text("Is this the payment for \(r.name)?")
                                    .font(Theme.font(size: 13)).foregroundStyle(Theme.text2)
                                Button("Yes") { money.link(t.id, to: r.id) }.buttonStyle(PrimaryButtonStyle())
                                Button("No") { money.notFor(t.id, invoice: r.id) }.buttonStyle(SecondaryButtonStyle())
                            }
                            .padding(.leading, 66)
                        }
                    }
                    ForEach(maybeSame.filter { anchor($0).id == t.id }) { m in
                        askSame(m)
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
                    ForEach(["Zelle", "Venmo", "PayPal", "Check", "Cash", "Card", "Bank transfer"], id: \.self) { Text($0) }
                }
                .labelsHidden().frame(width: 130)
                let open = invoices.filter { $0.paidOn == nil }
                if !open.isEmpty {
                    Picker("", selection: $forInvoice) {
                        Text("No invoice").tag(UUID?.none)
                        ForEach(open) { r in Text("For \(r.name)").tag(UUID?.some(r.id)) }
                    }
                    .labelsHidden().frame(width: 170)
                }
                Button("Add") { add() }.buttonStyle(PrimaryButtonStyle()).disabled(number(amount) == nil)
                Button("Cancel") { adding = false }.buttonStyle(SecondaryButtonStyle())
            }
        } else {
            Button("Add a payment") {
                adding = true
                let open = invoices.filter { $0.paidOn == nil }
                forInvoice = open.count == 1 ? open[0].id : nil
                let owedOnInvoice = open.count == 1 ? money.openBalance(open[0]) : nil
                amount = (owedOnInvoice ?? expected).map { String(Int($0)) } ?? ""
            }
            .buttonStyle(SecondaryButtonStyle())
        }
    }

    /// "Zelle · for invoice #1042", or the line's own words when Lens doesn't know how it was paid.
    private func paymentText(_ t: Txn) -> String {
        var parts = [MoneyStore.method(of: t)]
        if let r = t.invoiceID.flatMap({ id in money.receivables.first { $0.id == id } }) { parts.append("for \(r.name)") }
        else if t.description.isEmpty == false, t.addedByHand != true { parts.append(t.description) }
        return parts.joined(separator: " · ")
    }

    private func subhead(_ title: String, _ note: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
            Text(note).font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
        }
    }

    private func number(_ text: String) -> Double? {
        Double(text.filter { $0.isNumber || $0 == "." })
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
        let booked = money.bookPayment(amount: value, date: date, description: "\(how) from \(project.client.isEmpty ? project.name : project.client)",
                                       projectID: project.id, category: payments.first?.category ?? .otherIncome, note: how, method: how)
        // She said which invoice it pays; otherwise Lens links it when only one open invoice is for exactly this amount.
        if let forInvoice { money.link(booked.id, to: forInvoice) } else { money.linkIfSure(booked.id) }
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

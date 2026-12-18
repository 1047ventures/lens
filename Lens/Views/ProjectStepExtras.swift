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
    @ObservedObject private var zelle = ZelleBook.shared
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
        let words = Set(ZelleBook.significantWords(project.name + " " + project.client))
        return projects.projects.filter { p in
            guard p.id != project.id else { return false }
            if !client.isEmpty && p.client.trimmingCharacters(in: .whitespaces).lowercased() == client { return true }
            return Set(ZelleBook.significantWords(p.name + " " + p.client)).intersection(words).count >= 2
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
        zelle.needingYou.filter { zelle.suggestedProject(for: $0)?.id == project.id }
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
            row(p.date, p.amount, "Zelle from \(p.payer) · waiting in Money") {
                Button("Put it on this project") { zelle.match(p, toProject: project.id) }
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
        // A date that's on her calendar (added on the Dates tab) keeps its event in step.
        if projects.project(id: project.id)?.keyDates?.first(where: { $0.id == id })?.calendarEventID != nil {
            Task { _ = await projects.putOnCalendar(id, of: project.id, logins: logins) }
        }
    }

    private func remove(_ id: UUID) {
        projects.removeKeyDate(id, of: project.id, logins: logins)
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

/// People, the place, the budget and deliverables Lens found in this project's emails. Each one says what the
/// email says, with Add (it goes on the project) or Skip. Hidden when there's nothing to look at.
struct FoundInEmailsCard: View {
    let project: Project
    @EnvironmentObject private var projects: ProjectStore

    var body: some View {
        let items = (project.foundDetails ?? []).sorted { $0.found > $1.found }
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    SectionLabel("Found in emails")
                    Spacer()
                    Text("Nothing changes until you say Add").font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                }
                ForEach(items.prefix(8)) { d in row(d) }
                if items.count > 8 {
                    Text("And \(items.count - 8) more after these.").font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .panel(padding: 22)
            .accentBar(Palette.blue)
        }
    }

    private func row(_ d: FoundDetail) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon(d.kind)).font(Theme.font(size: 12)).foregroundStyle(Palette.blue).frame(width: 18)
            VStack(alignment: .leading, spacing: 3) {
                Text(title(d)).font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if !d.text.isEmpty {
                    Text(d.text).font(Theme.font(size: 13)).foregroundStyle(Theme.text3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let link = d.link.flatMap(URL.init(string:)) {
                    Link("From: \(d.subject?.isEmpty == false ? d.subject! : "an email") ↗", destination: link)
                        .font(Theme.font(size: 12))
                }
            }
            Spacer()
            Button(addLabel(d)) { projects.use(d, on: project.id) }.buttonStyle(PrimaryButtonStyle())
            Button("Skip") { projects.skip(d, on: project.id) }.buttonStyle(SecondaryButtonStyle())
        }
    }

    private func title(_ d: FoundDetail) -> String {
        switch d.kind {
        case .person:
            let role = (d.role ?? "").isEmpty ? "" : " (\(d.role!))"
            return "Person: \(d.value)\(role)"
        case .location: return "Where: \(d.value)"
        case .budget: return "Budget: \((d.amount ?? 0).formatted(.currency(code: "USD").precision(.fractionLength(0))))"
        case .deliverable: return "Deliverable: \(d.value)"
        }
    }

    private func addLabel(_ d: FoundDetail) -> String {
        switch d.kind {
        case .person: return "Add to People"
        case .location: return "Use as location"
        case .budget: return project.price == nil ? "Use as price" : "Replace price"
        case .deliverable: return "Add"
        }
    }

    private func icon(_ k: FoundDetail.Kind) -> String {
        switch k {
        case .person: return "person.fill"
        case .location: return "mappin.and.ellipse"
        case .budget: return "dollarsign.circle.fill"
        case .deliverable: return "shippingbox.fill"
        }
    }
}

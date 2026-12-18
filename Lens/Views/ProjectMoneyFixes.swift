import SwiftUI

/// Fixing a project's money by hand: which invoices are on it, whether each one is paid, and the payments that
/// came in. She can link or unlink an invoice, mark it paid or not paid, add a payment, remove a wrong or
/// duplicate one, or move one to another project. Every change shows Undo and adds a line to the timeline.
/// Only the invoices and payments on this project count toward its Invoiced and Paid.
struct ProjectMoneyFixes: View {
    let project: Project
    @EnvironmentObject private var money: MoneyStore
    @EnvironmentObject private var projects: ProjectStore
    @State private var last: Done?
    @State private var adding = false
    @State private var amount = ""
    @State private var date = Date()
    @State private var how = "Zelle"
    @State private var forInvoice: UUID?

    /// The last change, so it can be undone: what changed in Money and the timeline lines it added.
    private struct Done {
        let text: String
        let undo: MoneyStore.Undo
        let events: [(event: UUID, project: UUID)]
    }

    private var invoices: [Receivable] {
        money.receivables.filter { $0.projectID == project.id }.sorted { ($0.sent ?? $0.due) < ($1.sent ?? $1.due) }
    }

    private var payments: [Txn] {
        money.txns.filter { $0.projectID == project.id && $0.amount > 0 && $0.category.group == .income }
            .sorted { $0.date > $1.date }
    }

    /// Other projects for the same client: where a stray invoice or payment most likely belongs.
    private var siblings: [Project] {
        let client = project.client.trimmingCharacters(in: .whitespaces).lowercased()
        let words = Set(ZelleBook.significantWords(project.name + " " + project.client))
        return projects.projects.filter { p in
            guard p.id != project.id else { return false }
            if !client.isEmpty && p.client.trimmingCharacters(in: .whitespaces).lowercased() == client { return true }
            return Set(ZelleBook.significantWords(p.name + " " + p.client)).intersection(words).count >= 2
        }
    }

    /// Every other project, for "Another project": ones under way first, then past ones.
    private var others: [Project] {
        let near = Set(siblings.map(\.id))
        return projects.projects.filter { $0.id != project.id && !near.contains($0.id) }
            .sorted { a, b in
                if (a.stage == .archived) != (b.stage == .archived) { return b.stage == .archived }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
    }

    /// Invoices she could put on this project: ones on no project, then ones on another project for this client.
    private var linkable: [Receivable] {
        let near = Set(siblings.map(\.id))
        let free = money.receivables.filter { $0.projectID == nil }
        let nearby = money.receivables.filter { $0.projectID.map(near.contains) == true }
        return (free + nearby).sorted { ($0.sent ?? $0.due) > ($1.sent ?? $1.due) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let last { undoBar(last) }
            subhead("Invoices", "What you billed on this project")
            if invoices.isEmpty {
                Text("No invoices on this project.").font(Theme.font(size: 13)).foregroundStyle(Theme.text3)
            }
            ForEach(invoices) { invoiceRow($0) }
            linkMenu
            Divider().overlay(Theme.lineSoft).padding(.vertical, 4)
            subhead("Payments", "What came in for this project")
            if payments.isEmpty {
                Text("No payments on this project yet.").font(Theme.font(size: 13)).foregroundStyle(Theme.text3)
            }
            ForEach(payments) { paymentRow($0) }
            addPayment
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Invoices

    private func invoiceRow(_ r: Receivable) -> some View {
        let status = money.status(of: r)
        let left = money.openBalance(r)
        return HStack(spacing: 10) {
            Text(r.number.map { "#\($0)" } ?? r.label).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                .lineLimit(1).frame(minWidth: 56, alignment: .leading)
            Text(Money.string(r.amount)).font(Theme.font(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.text)
                .frame(width: 84, alignment: .leading)
            Text("due \(r.due.formatted(.dateTime.month(.abbreviated).day().year()))")
                .font(Theme.font(size: 12.5)).foregroundStyle(status == .overdue ? Theme.coral : Theme.text3).lineLimit(1)
            Spacer(minLength: 6)
            if status == .partlyPaid {
                Text("\(Money.string(left)) left").font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
            }
            pill(status)
            Menu {
                if r.paidOn == nil {
                    Button("Mark as paid") {
                        run("Marked \(r.name) paid", log: [("Marked \(r.name) paid", project.id)]) { money.markInvoicePaid(r) }
                    }
                } else {
                    Button("Mark as not paid") {
                        run("Marked \(r.name) not paid", log: [("Marked \(r.name) not paid", project.id)]) { money.reopenInvoice(r.id) }
                    }
                }
                moveMenu { p in
                    run("Moved \(r.name) to \(p.name)",
                        log: [("Moved \(r.name) to \(p.name)", project.id), ("Moved \(r.name) here from \(project.name)", p.id)]) {
                        money.setInvoiceProject(r.id, to: p.id)
                    }
                }
                Divider()
                Button("Not for this project") {
                    run("Took \(r.name) off this project", log: [("Took \(r.name) off this project", project.id)]) {
                        money.setInvoiceProject(r.id, to: nil)
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle").foregroundStyle(Theme.muted)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Mark it paid or not paid, move it to another project, or take it off this one. Its payments go with it.")
        }
    }

    @ViewBuilder private var linkMenu: some View {
        let list = linkable
        if !list.isEmpty {
            Menu {
                ForEach(list) { r in
                    let from = projects.project(id: r.projectID)
                    Button("\(r.number.map { "#\($0)" } ?? r.label) · \(Money.string(r.amount)) · \(from.map { "on \($0.name)" } ?? r.client)") {
                        var log = [("Linked \(r.name) to this project", project.id)]
                        if let from { log.append(("Moved \(r.name) to \(project.name)", from.id)) }
                        run("Linked \(r.name) to this project", log: log) { money.setInvoiceProject(r.id, to: project.id) }
                    }
                }
            } label: {
                Text("Link an invoice").font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.teal)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Put an invoice that's on no project, or on another project for this client, on this one.")
        }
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

    // MARK: Payments

    private func paymentRow(_ t: Txn) -> some View {
        let invoice = t.invoiceID.flatMap { id in money.receivables.first { $0.id == id } }
        let what = [MoneyStore.method(of: t)] + (invoice.map { ["for \($0.name)"] } ?? [])
        let open = invoices.filter { $0.paidOn == nil && $0.id != t.invoiceID }
        return HStack(spacing: 10) {
            Text(t.date.formatted(.dateTime.month(.abbreviated).day())).font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
                .frame(width: 56, alignment: .leading)
            Text(Money.string(t.amount)).font(Theme.font(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.text)
                .frame(width: 84, alignment: .leading)
            Text(what.joined(separator: " · ")).font(Theme.font(size: 13)).foregroundStyle(Theme.text2).lineLimit(1)
                .help(t.description)
            Spacer(minLength: 6)
            Menu {
                if !open.isEmpty {
                    Menu("It pays") {
                        ForEach(open) { r in
                            Button("\(r.name) (\(Money.string(r.amount)))") {
                                run("Linked \(Money.string(t.amount)) to \(r.name)",
                                    log: [("Payment of \(Money.string(t.amount)) linked to \(r.name)", project.id)]) {
                                    money.link(t.id, to: r.id)
                                }
                            }
                        }
                    }
                }
                if let invoice {
                    Button("Not for \(invoice.name)") {
                        run("Took \(Money.string(t.amount)) off \(invoice.name)",
                            log: [("Payment of \(Money.string(t.amount)) taken off \(invoice.name)", project.id)]) {
                            money.unlink(t.id)
                        }
                    }
                }
                moveMenu { p in
                    run("Moved \(Money.string(t.amount)) to \(p.name)",
                        log: [("Payment of \(Money.string(t.amount)) moved to \(p.name)", project.id),
                              ("Payment of \(Money.string(t.amount)) moved here from \(project.name)", p.id)]) {
                        money.setProject(t, p.id)
                    }
                }
                Divider()
                if t.addedByHand == true {
                    Button("Delete this payment", role: .destructive) {
                        run("Deleted the \(Money.string(t.amount)) payment",
                            log: [("Deleted a payment of \(Money.string(t.amount))", project.id)]) { money.removePayment(t) }
                    }
                } else {
                    Button("Not for this project") {
                        run("Took \(Money.string(t.amount)) off this project",
                            log: [("Payment of \(Money.string(t.amount)) taken off this project", project.id)]) { money.removePayment(t) }
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle").foregroundStyle(Theme.muted)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help(t.addedByHand == true
                  ? "Link it to an invoice, move it to another project, or delete it if it's wrong or there twice."
                  : "Link it to an invoice, or move it to another project. It came from your bank, so it stays in Money.")
        }
    }

    @ViewBuilder private var addPayment: some View {
        if adding {
            HStack(spacing: 8) {
                TextField("Amount", text: $amount).textFieldStyle(.roundedBorder).frame(width: 90)
                DatePicker("", selection: $date, displayedComponents: .date).labelsHidden()
                Picker("", selection: $how) {
                    ForEach(["Zelle", "Venmo", "PayPal", "Check", "Cash", "Card", "Bank transfer"], id: \.self) { Text($0) }
                }
                .labelsHidden().frame(width: 120)
                let open = invoices.filter { $0.paidOn == nil }
                if !open.isEmpty {
                    Picker("", selection: $forInvoice) {
                        Text("No invoice").tag(UUID?.none)
                        ForEach(open) { r in Text("For \(r.name)").tag(UUID?.some(r.id)) }
                    }
                    .labelsHidden().frame(width: 150)
                }
                Button("Add") { add() }.buttonStyle(PrimaryButtonStyle()).disabled(value(amount) == nil)
                Button("Cancel") { adding = false }.buttonStyle(SecondaryButtonStyle())
            }
        } else {
            Button("Add a payment") {
                let open = invoices.filter { $0.paidOn == nil }
                forInvoice = open.count == 1 ? open[0].id : nil
                amount = open.count == 1 ? String(Int(money.openBalance(open[0]).rounded())) : ""
                date = Date()
                adding = true
            }
            .buttonStyle(SecondaryButtonStyle())
        }
    }

    private func add() {
        guard let v = value(amount) else { return }
        let invoice = forInvoice
        let category = payments.first?.category ?? .otherIncome
        let who = project.client.isEmpty ? project.name : project.client
        run("Added a payment of \(Money.string(v))", log: [("Payment of \(Money.string(v)) by \(how)", project.id)]) {
            let booked = money.bookPayment(amount: v, date: date, description: "\(how) from \(who)", projectID: project.id,
                                           category: category, note: how, method: how)
            if let invoice { money.link(booked.id, to: invoice) } else { money.linkIfSure(booked.id) }
        }
        adding = false
        amount = ""
    }

    private func value(_ text: String) -> Double? {
        guard let v = Double(text.filter { $0.isNumber || $0 == "." }), v > 0 else { return nil }
        return v
    }

    // MARK: Moving, Undo, timeline

    /// "Move to": this client's other projects first, then the rest.
    @ViewBuilder private func moveMenu(_ pick: @escaping (Project) -> Void) -> some View {
        Menu("Move to another project") {
            ForEach(siblings) { p in Button(p.name) { pick(p) } }
            if !siblings.isEmpty && !others.isEmpty { Divider() }
            ForEach(others) { p in Button(p.name) { pick(p) } }
        }
    }

    /// Makes a change, keeps it for Undo and adds its lines to the timeline.
    private func run(_ text: String, log: [(String, UUID)], _ change: () -> Void) {
        let undo = money.recording(change)
        guard !undo.isEmpty else { return }
        let events = log.compactMap { line in projects.logEvent(line.0, to: line.1).map { (event: $0.id, project: line.1) } }
        withAnimation { last = Done(text: text, undo: undo, events: events) }
    }

    private func undoBar(_ done: Done) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.teal)
            Text(done.text).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(2)
            Spacer(minLength: 6)
            Button("Undo") {
                money.undo(done.undo)
                for e in done.events { projects.removeEvent(e.event, from: e.project) }
                withAnimation { last = nil }
            }
            .buttonStyle(SecondaryButtonStyle())
        }
        .padding(10)
        .background(Theme.raised.opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func subhead(_ title: String, _ note: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
            Text(note).font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
        }
    }
}

/// The hand fixes in their own window, opened from the Money card.
struct ProjectMoneyFixesSheet: View {
    let project: Project
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Invoices and payments").font(Theme.font(size: 20, weight: .bold))
            Text("Only what's here counts toward Invoiced and Paid on \(project.name). Use the \(Image(systemName: "ellipsis.circle")) menu on a line to fix it.")
                .font(Theme.font(size: 13)).foregroundStyle(Theme.text3).fixedSize(horizontal: false, vertical: true)
            ScrollView { ProjectMoneyFixes(project: project).padding(.trailing, 6) }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 640, height: 560)
    }
}

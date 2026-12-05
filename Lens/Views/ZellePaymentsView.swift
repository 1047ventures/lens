import SwiftUI

/// Zelle payments, in Money: what came in by Zelle and where Lens put it. Payments Lens couldn't place for sure
/// wait here for Emma to say which invoice or project they were for. Shown on Money in both Simple and Everything
/// whenever there's something to look at.
struct ZellePaymentsBox: View {
    @ObservedObject private var zelle = ZelleBook.shared
    /// Simple shows only what needs her and what Lens just did; Everything can show older ones too.
    var simple = false
    @State private var showOlder = false

    static func hasSomething(_ zelle: ZelleBook) -> Bool { !zelle.needingYou.isEmpty || !zelle.recentlyMatched.isEmpty }

    var body: some View {
        let recent = Set(zelle.recentlyMatched.map(\.id))
        let current = zelle.payments.filter { $0.status == .needsYou || recent.contains($0.id) }
        let older = zelle.payments.filter { $0.status != .needsYou && !recent.contains($0.id) }
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(zelle.needingYou.isEmpty ? "Paid by Zelle" : "Zelle payments to place")
                    .font(Theme.font(size: 13, weight: .bold)).tracking(0.8).textCase(.uppercase)
                    .foregroundStyle(Theme.muted)
                if zelle.checking { ProgressView().controlSize(.small) }
                Spacer()
            }
            Text(zelle.needingYou.isEmpty
                 ? "Lens reads your Zelle emails and marks the matching invoice paid when it's sure."
                 : "Lens wasn't sure what \(zelle.needingYou.count == 1 ? "this one was" : "these were") for. Pick the invoice or project and it goes in your books.")
                .font(Theme.font(size: 14)).foregroundStyle(Theme.text2)
                .fixedSize(horizontal: false, vertical: true)
            if let problem = zelle.problem {
                Text(problem).font(Theme.font(size: 13)).foregroundStyle(Theme.amber)
            }
            if current.isEmpty {
                Text("Nothing new from Zelle.").font(Theme.font(size: 14)).foregroundStyle(Theme.muted)
            }
            ForEach(current) { payment in ZelleRow(payment: payment) }
            if !simple && !older.isEmpty {
                Button(showOlder ? "Hide older Zelle payments" : "Show older Zelle payments (\(older.count))") { showOlder.toggle() }
                    .buttonStyle(.link).font(Theme.font(size: 13))
                if showOlder {
                    ForEach(older.prefix(40)) { payment in ZelleRow(payment: payment) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(padding: 22)
    }
}

/// One Zelle payment: how much, from whom, and where it went (or a way to say where it goes).
private struct ZelleRow: View {
    let payment: ZellePayment
    @ObservedObject private var book = ZelleBook.shared
    // Watched so the lists and totals here stay up to date.
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var people: PeopleStore
    @EnvironmentObject private var money: MoneyStore
    @EnvironmentObject private var navigator: Navigator
    @State private var choice: Target?
    @State private var picked = false
    @State private var editingAmount = false
    @State private var amountText = ""
    // A new project for this payment.
    @State private var newName = ""
    @State private var newWhat = ""
    @State private var newPrice = ""
    @State private var newDone = true

    /// What a payment was for: an unpaid invoice, one of her projects, or a new project made right here.
    enum Target: Hashable { case invoice(UUID), project(UUID), newProject }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: "dollarsign.circle.fill")
                    .foregroundStyle(payment.status == .markedPaid ? Theme.teal : Theme.amber)
                if editingAmount {
                    TextField("Amount", text: $amountText).textFieldStyle(.roundedBorder).frame(width: 100)
                        .onSubmit { saveAmount() }
                    Button("Save") { saveAmount() }.buttonStyle(PrimaryButtonStyle())
                    Button("Cancel") { editingAmount = false }.buttonStyle(SecondaryButtonStyle())
                } else {
                    Text("\(Money.string(payment.amount)) from \(payment.payer.isEmpty ? "someone" : ZelleBook.pretty(payment.payer))")
                        .font(Theme.font(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                    Button { amountText = String(format: "%.2f", payment.amount); editingAmount = true } label: {
                        Image(systemName: "pencil").foregroundStyle(Theme.muted)
                    }
                    .buttonStyle(.plain)
                    .help("Change the amount")
                }
                Text(payment.date.formatted(date: .abbreviated, time: .omitted))
                    .font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
                Spacer()
            }
            switch payment.status {
            case .markedPaid:
                HStack {
                    Text(paidLine).font(Theme.font(size: 13)).foregroundStyle(Theme.text2)
                    Spacer()
                    if let id = payment.projectID, projects.project(id: id) != nil {
                        Button("Open project") { navigator.openProject(id) }.buttonStyle(SecondaryButtonStyle())
                    }
                    Button("Undo") { book.undo(payment) }.buttonStyle(SecondaryButtonStyle())
                }
            case .needsYou:
                needsYou
            case .dismissed:
                Text("Set aside").font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.raised)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .onAppear {
            guard !picked, choice == nil, payment.status == .needsYou,
                  let p = book.suggestedProject(for: payment) else { return }
            choice = .project(p.id)
        }
    }

    private var paidLine: String {
        guard let id = payment.projectID, let p = projects.project(id: id) else {
            return "Marked paid: \(payment.matchedLabel ?? "the matching invoice")"
        }
        var line = "Paid toward \(payment.matchedLabel ?? p.name)."
        if let owed = book.stillOwed(on: p) {
            line += owed > 0.01 ? " \(Money.string(owed)) still owed." : " Paid in full."
        }
        return line
    }

    @ViewBuilder private var needsYou: some View {
        let invoices = book.openInvoices
        let choices = book.projectChoices(for: payment)
        let suggested = book.suggestedProject(for: payment)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { whatFor; markPaid; Spacer() }
            VStack(alignment: .leading, spacing: 8) { whatFor; HStack(spacing: 10) { markPaid } }
        }
        if choice == .newProject { newProjectForm }
        if let suggested, choice == .project(suggested.id), !picked {
            Text("Lens thinks this is for \(suggested.name). Pick something else if it isn't.")
                .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
        } else if invoices.isEmpty && choices.isEmpty {
            Text("No unpaid invoices or projects in Lens yet. Add the project in Projects, or connect FreshBooks in Log-ins.")
                .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
        }
        senderLine
    }

    @ViewBuilder private var whatFor: some View {
        let invoices = book.openInvoices
        let choices = book.projectChoices(for: payment)
        Picker("What was this for?", selection: Binding(get: { choice }, set: { choice = $0; picked = true })) {
            Text("Choose one").tag(Target?.none)
            if !invoices.isEmpty {
                Section("Unpaid invoices") {
                    ForEach(invoices) { r in
                        Text("\(r.client), \(r.label), \(Money.string(r.amount))").tag(Target?.some(.invoice(r.id)))
                    }
                }
            }
            if !choices.isEmpty {
                Section("Projects") {
                    ForEach(choices) { p in
                        Text(projectLine(p)).tag(Target?.some(.project(p.id)))
                    }
                }
            }
            Section("Something else") {
                Text("A new project…").tag(Target?.some(.newProject))
            }
        }
        .font(Theme.font(size: 13))
        .frame(maxWidth: 520)
    }

    @ViewBuilder private var markPaid: some View {
        if choice != .newProject {
            Button("Mark paid") {
                switch choice {
                case .invoice(let id): book.match(payment, to: id)
                case .project(let id): book.match(payment, toProject: id)
                case .newProject, nil: break
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(choice == nil)
        }
        Button("Not a client payment") { book.dismiss(payment) }.buttonStyle(SecondaryButtonStyle())
    }

    /// A project for work that isn't in Lens yet, made right here: what it was, whether it's done, the price.
    private var newProjectForm: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("Project name", text: $newName, prompt: Text(ZelleBook.pretty(payment.payer) + " shoot"))
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 240)
                TextField("What it was", text: $newWhat, prompt: Text("Filming only, no editing"))
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 240)
                TextField("Price", text: $newPrice, prompt: Text(String(Int(payment.amount))))
                    .textFieldStyle(.roundedBorder).frame(width: 90)
            }
            HStack(spacing: 12) {
                Picker("", selection: $newDone) {
                    Text("It's done").tag(true)
                    Text("Still going").tag(false)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 220)
                Button("Make the project and mark paid") {
                    let name = newName.trimmingCharacters(in: .whitespaces)
                    book.newProject(for: payment,
                                      name: name.isEmpty ? ZelleBook.pretty(payment.payer) + " shoot" : name,
                                      what: newWhat,
                                      price: Double(newPrice.filter { $0.isNumber || $0 == "." }),
                                      stage: newDone ? .archived : .edit)
                }
                .buttonStyle(PrimaryButtonStyle())
            }
            Text(newDone ? "It goes straight into Past projects, with this payment on it." : "It starts at Editing. Move it to any step later.")
                .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
        }
    }

    private func saveAmount() {
        if let v = Double(amountText.filter { $0.isNumber || $0 == "." }), v > 0 { book.setAmount(payment, v) }
        editingAmount = false
    }

    /// Who sent it: someone in People, or a way to say who it is or add them.
    @ViewBuilder private var senderLine: some View {
        if !payment.payer.isEmpty {
            if let person = book.sender(of: payment) {
                HStack(spacing: 8) {
                    Image(systemName: "person.crop.circle").foregroundStyle(Theme.muted)
                    Text("From \(person.name), in People.").font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                    Button("Not them") { book.setSender(nil, for: payment) }.buttonStyle(.link).font(Theme.font(size: 12))
                }
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "person.crop.circle.badge.questionmark").foregroundStyle(Theme.muted)
                    Text("\(ZelleBook.pretty(payment.payer)) isn't in People yet.")
                        .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                    Picker("They're", selection: Binding<UUID?>(
                        get: { nil },
                        set: { id in if let id, let p = people.person(id: id) { book.setSender(p, for: payment) } })) {
                        Text("Someone already in People…").tag(UUID?.none)
                        ForEach(people.sorted) { p in
                            Text(p.company.isEmpty || p.company == p.name ? p.name : "\(p.name), \(p.company)").tag(UUID?.some(p.id))
                        }
                    }
                    .labelsHidden()
                    .font(Theme.font(size: 12))
                    .frame(maxWidth: 240)
                    Button("Add to People") { book.addSender(of: payment) }.buttonStyle(SecondaryButtonStyle())
                    Spacer()
                }
            }
        }
    }

    private func projectLine(_ p: Project) -> String {
        var parts = [p.client.trimmingCharacters(in: .whitespaces), p.name].filter { !$0.isEmpty }
        if let price = book.price(of: p) {
            var money = Money.string(price)
            if let owed = book.stillOwed(on: p), owed > 0.01, owed < price - 0.01 { money += ", \(Money.string(owed)) owed" }
            else if let owed = book.stillOwed(on: p), owed <= 0.01 { money += ", paid" }
            parts.append(money)
        }
        return parts.joined(separator: ", ")
    }
}

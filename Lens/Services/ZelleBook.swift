import Foundation

// MARK: - Zelle payments, in Money

/// Reads Zelle "you received money" emails and puts each payment where it belongs in Money. A payment that
/// clearly matches one open invoice (same client, same amount) marks it paid; anything less certain waits for
/// Emma in Money, where she picks the invoice or project it was for. Payments are money, not messages, so
/// this lives with Money rather than in Helper.
///
/// Saved in zelle.json. The first time, it picks up what Helper kept in helper.json (zelle, zelleSeen, payers),
/// so nothing she already sorted is lost. Helper leaves those fields in helper.json untouched.
@MainActor
final class ZelleBook: ObservableObject {
    static let shared = ZelleBook()

    @Published private(set) var payments: [ZellePayment] = []
    @Published private(set) var checking = false
    /// A plain sentence when something didn't work.
    @Published private(set) var problem: String?

    private weak var deals: DealStore?
    private weak var projects: ProjectStore?
    private weak var people: PeopleStore?
    private weak var money: MoneyStore?
    private weak var logins: ConnectionStore?
    private var seen: Set<String> = []
    private var payers: [String: UUID] = [:]
    private var loop: Task<Void, Never>?
    private var lastQuickCheck: Date?

    private init() {
        let saved = Self.read()
        payments = saved.zelle
        seen = Set(saved.zelleSeen)
        payers = saved.payers ?? [:]
    }

    func attach(deals: DealStore, projects: ProjectStore, people: PeopleStore, money: MoneyStore, logins: ConnectionStore) {
        self.deals = deals
        self.projects = projects
        self.people = people
        self.money = money
        self.logins = logins
    }

    /// Starts after Gmail has had a moment to look, then checks every hour while Lens is open.
    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            try? await Task.sleep(for: .seconds(90))
            while !Task.isCancelled {
                await self?.check()
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    /// When Lens comes to the front: look for new Zelle payments if it's been a few minutes.
    func checkSoon() async {
        guard (lastQuickCheck ?? .distantPast) < Date().addingTimeInterval(-300) else { return }
        lastQuickCheck = Date()
        await check()
    }

    // MARK: What needs her

    var needingYou: [ZellePayment] { payments.filter { $0.status == .needsYou } }
    /// Paid automatically in the last three days, so she hears about it once.
    var recentlyMatched: [ZellePayment] {
        payments.filter { $0.status == .markedPaid && $0.date > Date().addingTimeInterval(-3 * 86400) }
    }
    var openInvoices: [Receivable] { (money?.receivables ?? []).filter { $0.paidOn == nil } }
    var canCheck: Bool { !(Keychain.get("anthropic.apiKey") ?? "").isEmpty && (logins?.gmailReady ?? false) }

    // MARK: Reading Zelle emails

    /// Reads recent Zelle emails. A payment that clearly matches one open invoice (same client, same amount)
    /// marks it paid; anything less certain waits for her under Zelle payments in Money.
    func check() async {
        guard !checking, canCheck, let logins, let money else { return }
        checking = true
        defer { checking = false }
        do {
            let token = try await logins.googleAccessToken()
            let found = try await GmailAPI.threadIDs(
                matching: "newer_than:45d zelle -in:sent -in:spam -in:trash", max: 25, token: token)
            let fresh = found.filter { !seen.contains($0.id) }
            guard !fresh.isEmpty else { problem = nil; return }
            var emails: [[String: Any]] = []
            for item in fresh.prefix(15) {
                let thread = try await GmailAPI.thread(item.id, token: token)
                guard let m = thread.messages.first else { seen.insert(item.id); continue }
                emails.append(["email_id": item.id, "from": m.from, "subject": m.subject,
                               "date": m.date.formatted(.iso8601.year().month().day()), "text": String(m.text.prefix(1500))])
            }
            let open = money.receivables.filter { $0.paidOn == nil }
            let invoices: [[String: Any]] = open.map { r in
                var row: [String: Any] = ["invoice_id": r.id.uuidString, "client": r.client, "label": r.label,
                                          "amount": r.amount, "due": r.due.formatted(.iso8601.year().month().day())]
                if let p = projects?.project(id: r.projectID) { row["project"] = p.name; row["project_client"] = p.client }
                return row
            }
            let payload = Self.json(["emails": emails, "open_invoices": invoices])
            guard let answer = try await HelperAI.structured(system: Self.zellePrompt, schema: Self.zelleSchema, payload: payload) else { return }
            let byID = Dictionary(emails.compactMap { e -> (String, [String: Any])? in
                guard let id = e["email_id"] as? String else { return nil }; return (id, e) }, uniquingKeysWith: { a, _ in a })
            for row in answer["emails"] as? [[String: Any]] ?? [] {
                guard let id = row["email_id"] as? String, byID[id] != nil else { continue }
                seen.insert(id)
                guard row["received_payment"] as? Bool == true else { continue }
                let amount = (row["amount"] as? Double) ?? Double((row["amount"] as? Int) ?? 0)
                guard amount > 0, !payments.contains(where: { $0.id == id }) else { continue }
                let payer = (row["payer"] as? String) ?? ""
                let date = (row["date"] as? String).flatMap(Self.day) ?? Date()
                let invoiceID = (row["invoice_id"] as? String).flatMap(UUID.init(uuidString:))
                let sure = row["sure"] as? Bool == true
                var payment = ZellePayment(id: id, payer: payer, amount: amount, date: date, receivableID: nil, matchedLabel: nil, status: .needsYou)
                if sure, let invoiceID, let r = open.first(where: { $0.id == invoiceID }), abs(r.amount - amount) < 0.01 {
                    markPaid(r, on: date, payment: &payment)
                }
                payments.insert(payment, at: 0)
            }
            for item in fresh.prefix(15) { seen.insert(item.id) }
            payments.sort { $0.date > $1.date }
            problem = nil
            save()
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Lens couldn't check Zelle payments just now."
        }
    }

    /// She picked the invoice a payment was for.
    func match(_ payment: ZellePayment, to receivableID: UUID) {
        guard let i = payments.firstIndex(where: { $0.id == payment.id }),
              let r = money?.receivables.first(where: { $0.id == receivableID }) else { return }
        var updated = payments[i]
        markPaid(r, on: payment.date, payment: &updated)
        payments[i] = updated
        save()
    }

    /// Takes back a payment Lens matched: the invoice is open again.
    func undo(_ payment: ZellePayment) {
        guard let i = payments.firstIndex(where: { $0.id == payment.id }) else { return }
        if let rid = payment.receivableID, let r = money?.receivables.first(where: { $0.id == rid }) {
            money?.markUnpaid(r)
        }
        if let tid = payment.txnID { money?.unbookPayment(tid, added: payment.txnAdded == true) }
        payments[i].status = .needsYou
        payments[i].receivableID = nil
        payments[i].matchedLabel = nil
        payments[i].projectID = nil
        payments[i].txnID = nil
        payments[i].txnAdded = nil
        save()
    }

    /// She picked the project a payment was for (no invoice needed). The money goes in Money on that
    /// project, so it counts toward what's been paid and what's still owed. A project can take any
    /// number of payments: deposits, part payments, the balance.
    func match(_ payment: ZellePayment, toProject projectID: UUID) {
        guard let i = payments.firstIndex(where: { $0.id == payment.id }), let money, let projects,
              let p = projects.project(id: projectID) else { return }
        let who = payment.payer.isEmpty ? "a client" : Self.pretty(payment.payer)
        let description = "Zelle from \(who)"
        let taken = Set(payments.compactMap(\.txnID))
        let booked = money.bookPayment(amount: payment.amount, date: payment.date, description: description,
                                       projectID: p.id, category: incomeCategory(for: p, description: description),
                                       note: "Zelle", method: "Zelle", skipping: taken)
        var updated = payments[i]
        updated.status = .markedPaid
        updated.projectID = p.id
        updated.txnID = booked.id
        updated.txnAdded = booked.added
        updated.matchedLabel = p.client.isEmpty ? p.name : "\(p.client), \(p.name)"
        // The one open invoice on this project for exactly this amount: this payment pays it.
        if let r = money.linkIfSure(booked.id) { updated.receivableID = r.id }
        payments[i] = updated
        // Whoever sent it is on this project, so it shows on their page too.
        if let person = sender(of: payment) { people?.link(person, project: p.id) }
        projects.addEvent("Paid \(Money.string(payment.amount)) by Zelle from \(who)", to: p)
        if p.stage == .delivered, let deals {
            let books = ProjectBooks.make(p, money: money, deals: deals)
            if let price = books.price, books.received >= price - 0.01 {
                projects.setStage(.paid, for: p, note: "Paid in full by Zelle")
            }
        }
        save()
    }

    /// The income kind for a payment: what Lens would sort it as, else what this project's other income is, else Other income.
    private func incomeCategory(for p: Project, description: String) -> MoneyCategory {
        guard let money else { return .otherIncome }
        let guess = money.categorize(description, amount: 1)
        if guess.group == .income { return guess }
        let used = money.txns.filter { $0.projectID == p.id && $0.amount > 0 && $0.category.group == .income }.map(\.category)
        return used.first ?? .otherIncome
    }

    // MARK: Who sent it, and what it was for

    /// The person in People who sent a payment: one she picked before, or one whose name or company is the sender's.
    func sender(of payment: ZellePayment) -> Person? {
        let key = Person.nameKey(payment.payer)
        guard !key.isEmpty, let people else { return nil }
        if let id = payers[key], let p = people.person(id: id) { return p }
        let bare = Self.bareName(payment.payer)
        guard !bare.isEmpty else { return nil }
        let hits = people.people.filter { p in
            [p.name, p.company].contains { n in
                let k = Self.bareName(n)
                return !k.isEmpty && k == bare
            }
        }
        return hits.count == 1 ? hits[0] : nil
    }

    /// She says who sent this payment. Lens remembers it for next time.
    func setSender(_ person: Person?, for payment: ZellePayment) {
        let key = Person.nameKey(payment.payer)
        guard !key.isEmpty else { return }
        payers[key] = person?.id
        objectWillChange.send()
        save()
    }

    /// Adds whoever sent a payment to People (as a client), and remembers them as the sender.
    @discardableResult
    func addSender(of payment: ZellePayment) -> Person? {
        guard let people, !payment.payer.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        let name = Self.pretty(payment.payer)
        var person = Person(name: name)
        if Self.looksLikeBusiness(payment.payer) { person.company = name }
        person.addedFrom = "Zelle"
        person.addTag("Client")
        people.add(person)
        setSender(person, for: payment)
        return person
    }

    /// The project a payment most likely was for: the sender's own projects, or one whose client, name, people or
    /// keywords share words with the sender (or the sender's initials: BPC for Bright Path Collective).
    /// Nil when nothing clearly fits. Projects with money still owed win a tie.
    func suggestedProject(for payment: ZellePayment) -> Project? {
        guard let projects, !payment.payer.isEmpty else { return nil }
        let words = Set(Self.significantWords(payment.payer))
        let mine = Set(sender(of: payment)?.projectIDs ?? [])
        func score(_ p: Project) -> Int {
            var s = mine.contains(p.id) ? 3 : 0
            var theirs = Self.significantWords(p.client + " " + p.name)
            theirs += (p.people ?? []).filter { $0.role == "Client" }.flatMap { Self.significantWords($0.name) }
            theirs += (p.keywords ?? []).flatMap { Self.significantWords($0) }
            s += Set(theirs).intersection(words).count * 2
            for n in [p.client, p.name] {
                let initials = String(Person.nameKey(n).split(separator: " ").compactMap(\.first))
                if initials.count >= 2, words.contains(initials) { s += 3 }
            }
            return s
        }
        let scored = projects.projects.map { ($0, score($0)) }.filter { $0.1 > 0 }
        guard let best = scored.map(\.1).max(), best >= 2 else { return nil }
        let top = scored.filter { $0.1 == best }.map(\.0)
        if top.count == 1 { return top[0] }
        let owing = top.filter { (stillOwed(on: $0) ?? 0) > 0.01 }
        return owing.count == 1 ? owing[0] : nil
    }

    /// Projects to choose from: the likely one first, then the rest that aren't put away, then put-away ones.
    func projectChoices(for payment: ZellePayment) -> [Project] {
        guard let projects else { return [] }
        let first = suggestedProject(for: payment)
        let rest = projects.active.filter { $0.id != first?.id }
        let away = projects.projects.filter { $0.stage == .archived && $0.id != first?.id }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return (first.map { [$0] } ?? []) + rest + away
    }

    func price(of p: Project) -> Double? {
        guard let money, let deals else { return p.price }
        return ProjectBooks.make(p, money: money, deals: deals).price
    }

    /// What's left to pay on a project, when it has a price.
    func stillOwed(on p: Project) -> Double? {
        guard let money, let deals else { return nil }
        let books = ProjectBooks.make(p, money: money, deals: deals)
        return books.price.map { max(0, $0 - books.received) }
    }

    /// Lowercased words that say who someone is, without LLC, Inc and everyday words.
    static func significantWords(_ s: String) -> [String] {
        let skip: Set<String> = ["llc", "inc", "pbc", "corp", "co", "ltd", "the", "and", "of", "for", "all", "around",
                                 "company", "group", "media", "llp", "pllc", "foundation", "dr", "mr", "mrs", "ms",
                                 "photo", "photos", "video", "shoot", "project", "wedding", "event", "session", "with"]
        return Person.nameKey(s).split(separator: " ").map(String.init).filter { $0.count >= 3 && !skip.contains($0) }
    }

    /// A sender's name for matching: lowercased, without LLC, Inc and the like.
    private static func bareName(_ s: String) -> String {
        let endings: Set<String> = ["llc", "inc", "pbc", "corp", "co", "ltd", "llp", "pllc"]
        return Person.nameKey(s).split(separator: " ").map(String.init).filter { !endings.contains($0) }.joined(separator: " ")
    }

    private static func looksLikeBusiness(_ s: String) -> Bool {
        let words = Set(Person.nameKey(s).split(separator: " ").map(String.init))
        return !words.isDisjoint(with: ["llc", "inc", "pbc", "corp", "co", "ltd", "llp", "pllc", "collective", "foundation",
                                        "media", "studio", "studios", "group", "company", "families", "center", "church"])
            || words.count >= 4
    }

    /// "SHANA SHOTS MEDIA AND BRANDING LLC" → "Shana Shots Media and Branding LLC". Names already in mixed case stay as they are.
    static func pretty(_ s: String) -> String {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed == trimmed.uppercased() else { return trimmed }
        let upper: Set<String> = ["LLC", "INC", "PBC", "LLP", "PLLC", "LTD", "USA", "CEO"]
        let small: Set<String> = ["AND", "OF", "THE", "FOR", "AT", "IN", "ON"]
        return trimmed.split(separator: " ").enumerated().map { i, w in
            let word = String(w)
            let bare = word.trimmingCharacters(in: .punctuationCharacters)
            if upper.contains(bare) { return word }
            if i > 0, small.contains(bare) { return word.lowercased() }
            return word.capitalized
        }.joined(separator: " ")
    }

    /// She corrected the amount. The line in Money follows when the payment is already on a project.
    func setAmount(_ payment: ZellePayment, _ amount: Double) {
        guard amount > 0, let i = payments.firstIndex(where: { $0.id == payment.id }) else { return }
        payments[i].amount = amount
        if let txn = payments[i].txnID { money?.setAmount(txn, amount) }
        save()
    }

    /// A payment for work that isn't in Lens yet: makes the project (already done, or still going), then
    /// puts the payment on it. Returns the new project.
    @discardableResult
    func newProject(for payment: ZellePayment, name: String, what: String, price: Double?, stage: ProjectStage) -> Project? {
        guard let projects else { return nil }
        var p = Project(name: name, client: sender(of: payment)?.name ?? Self.pretty(payment.payer), stage: stage)
        p.price = price ?? payment.amount
        p.shootDate = payment.date
        if !what.trimmingCharacters(in: .whitespaces).isEmpty {
            p.keywords = [what.trimmingCharacters(in: .whitespaces)]
            p.events.append(ProjectEvent(date: payment.date, text: what.trimmingCharacters(in: .whitespaces)))
        }
        projects.add(p)
        match(payment, toProject: p.id)
        return projects.project(id: p.id)
    }

    func dismiss(_ payment: ZellePayment) {
        guard let i = payments.firstIndex(where: { $0.id == payment.id }) else { return }
        payments[i].status = .dismissed
        save()
    }

    /// The payment is for this invoice: it goes in Money as one payment linked to the invoice (or links the bank
    /// line already there), so the invoice shows Paid and the money counts once.
    private func markPaid(_ r: Receivable, on date: Date, payment: inout ZellePayment) {
        let who = payment.payer.isEmpty ? (r.client.isEmpty ? "a client" : r.client) : Self.pretty(payment.payer)
        let taken = Set(payments.compactMap(\.txnID))
        if let booked = money?.recordInvoicePayment(r.id, amount: payment.amount, date: date, method: "Zelle",
                                                    description: "Zelle from \(who)", note: "Zelle", skipping: taken) {
            payment.txnID = booked.id
            payment.txnAdded = booked.added
        }
        if let r = money?.receivables.first(where: { $0.id == r.id }), r.paidOn == nil, abs(r.amount - payment.amount) < 0.01 {
            money?.markPaid(r, on: date)
        }
        payment.status = .markedPaid
        payment.receivableID = r.id
        payment.matchedLabel = "\(r.client), \(r.label)"
        // A delivered job that's now paid moves on to Paid.
        if let projects, let p = projects.project(id: r.projectID), p.stage == .delivered {
            projects.setStage(.paid, for: p, note: "Paid by Zelle, \(Money.string(payment.amount))")
        }
    }


    // MARK: Asking Claude

    private static let zellePrompt = """
    You read a freelance photographer's Zelle emails from her bank and match money she received to her open invoices.
    For every email: received_payment is true only when it says she received money by Zelle (not money she sent, \
    not requests, not enrollment or security notices, not marketing). payer is the sender's name as the email gives it. \
    amount is the dollar amount received. date is YYYY-MM-DD. invoice_id is the one open invoice this payment is for, \
    or "" when none fits. sure is true only when the payer clearly is that invoice's client (or someone at that \
    client) and the amount equals the invoice amount. When in doubt, sure is false. Never invent ids.
    """

    private static let zelleSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "emails": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": [
                        "email_id": ["type": "string"],
                        "received_payment": ["type": "boolean"],
                        "payer": ["type": "string"],
                        "amount": ["type": "number"],
                        "date": ["type": "string"],
                        "invoice_id": ["type": "string"],
                        "sure": ["type": "boolean"],
                    ],
                    "required": ["email_id", "received_payment", "payer", "amount", "date", "invoice_id", "sure"],
                    "additionalProperties": false,
                ],
            ],
        ],
        "required": ["emails"],
        "additionalProperties": false,
    ]

    private static func day(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: s)
    }

    private static func json(_ value: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Saving

    private struct Saved: Codable {
        var zelle: [ZellePayment] = []
        var zelleSeen: [String] = []
        var payers: [String: UUID]? = nil
    }

    private static var fileURL: URL { DealStore.url("zelle.json") }

    /// zelle.json, or the first time, what Helper kept in helper.json (same field names, so it reads straight across).
    private static func read() -> Saved {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        for url in [fileURL, DealStore.url("helper.json")] {
            guard let raw = try? Data(contentsOf: url) else { continue }
            do { return try decoder.decode(Saved.self, from: raw) }
            catch { NSLog("Lens: couldn't read \(url.lastPathComponent) for Zelle: \(error)") }
        }
        return Saved()
    }

    private func save() {
        // Keep the lists from growing forever.
        let data = Saved(zelle: Array(payments.prefix(200)), zelleSeen: Array(seen.suffix(1000)), payers: payers)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .prettyPrinted
        if let raw = try? encoder.encode(data) { try? raw.write(to: Self.fileURL, options: .atomic) }
    }
}

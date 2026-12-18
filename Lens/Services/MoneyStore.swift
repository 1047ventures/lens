import Foundation
import AppKit

/// The books: transactions, balances, money owed, gear. Works out the three statements
/// for any period, imports bank/card/Venmo/PayPal CSV statements, and learns how to sort
/// transactions from the user's corrections.
@MainActor
final class MoneyStore: ObservableObject {
    @Published private(set) var data = MoneyData()

    init() {
        load()
        splitInvoicesAndPayments()
    }

    /// Every line that counts. A payment recorded twice (a FreshBooks invoice marked paid and the Zelle that paid
    /// it) counts once: the extra line is folded into the other (`sameAs`) and left out here.
    var txns: [Txn] { data.txns.filter { $0.sameAs == nil } }
    var gear: [GearItem] { data.gear }
    var receivables: [Receivable] { data.receivables }
    var monthlyGoal: Double? { data.monthlyGoal }

    // MARK: - Periods

    enum Period: String, CaseIterable, Identifiable {
        case thisMonth = "This month", lastMonth = "Last month", thisYear = "This year", all = "All time"
        var id: String { rawValue }

        func range(now: Date = Date()) -> (start: Date, end: Date) {
            let cal = Calendar.current
            let month = cal.date(from: cal.dateComponents([.year, .month], from: now))!
            switch self {
            case .thisMonth: return (month, cal.date(byAdding: .month, value: 1, to: month)!)
            case .lastMonth: return (cal.date(byAdding: .month, value: -1, to: month)!, month)
            case .thisYear:
                let year = cal.date(from: cal.dateComponents([.year], from: now))!
                return (year, cal.date(byAdding: .year, value: 1, to: year)!)
            case .all: return (.distantPast, .distantFuture)
            }
        }
    }

    typealias Span = (start: Date, end: Date)

    func txns(in period: Period) -> [Txn] { txns(in: period.range()) }
    func income(_ period: Period) -> Income { income(period.range()) }
    func cashFlow(_ period: Period) -> CashFlow { cashFlow(period.range()) }
    func balance(_ period: Period) -> Balance { balance(period.range()) }

    func txns(in r: Span) -> [Txn] {
        return txns.filter { $0.date >= r.start && $0.date < r.end }.sorted { $0.date > $1.date }
    }

    // MARK: - Statements

    struct Line: Identifiable {
        let id = UUID()
        let label: String
        let amount: Double
    }

    struct Income {
        let revenue: [Line]; let direct: [Line]; let overhead: [Line]
        var totalRevenue: Double { revenue.reduce(0) { $0 + $1.amount } }
        var totalDirect: Double { direct.reduce(0) { $0 + $1.amount } }
        var totalOverhead: Double { overhead.reduce(0) { $0 + $1.amount } }
        var gross: Double { totalRevenue - totalDirect }
        var net: Double { gross - totalOverhead }
    }

    /// Did I make money? Revenue and costs by category (costs as positive numbers).
    func income(_ r: Span) -> Income {
        let list = txns(in: r)
        func lines(_ group: MoneyCategory.Group, sign: Double) -> [Line] {
            MoneyCategory.allCases.filter { $0.group == group }.compactMap { cat in
                let total = list.filter { $0.category == cat }.reduce(0) { $0 + $1.amount } * sign
                return abs(total) < 0.005 ? nil : Line(label: cat.label, amount: total)
            }.sorted { $0.amount > $1.amount }
        }
        return Income(revenue: lines(.income, sign: 1), direct: lines(.direct, sign: -1), overhead: lines(.overhead, sign: -1))
    }

    struct CashFlow {
        let start: Double, end: Double
        let clientsPaid: Double, projectCosts: Double, runningCosts: Double
        let cardAndTransfers: Double, gear: Double, owner: Double, taxes: Double, unsorted: Double
    }

    /// Where did the cash go? Only accounts that hold cash; ties out start to end exactly.
    func cashFlow(_ r: Span) -> CashFlow {
        let list = txns.filter { $0.account.isCash && $0.date >= r.start && $0.date < r.end }
        func sum(_ groups: Set<MoneyCategory.Group>) -> Double {
            list.filter { groups.contains($0.category.group) }.reduce(0) { $0 + $1.amount }
        }
        let start = cashBalance(before: r.start)
        return CashFlow(start: start, end: start + list.reduce(0) { $0 + $1.amount },
                        clientsPaid: sum([.income]), projectCosts: sum([.direct]), runningCosts: sum([.overhead]),
                        cardAndTransfers: sum([.transfer]), gear: sum([.capital]), owner: sum([.owner]),
                        taxes: sum([.taxes]), unsorted: sum([.unsorted]))
    }

    struct Balance {
        let cash: [Line]; let owed: Double; let gear: Double; let card: Double
        var totalCash: Double { cash.reduce(0) { $0 + $1.amount } }
        var assets: Double { totalCash + owed + gear }
        var worth: Double { assets - card }
    }

    /// What's it all worth? As of the end of the period (or today).
    func balance(_ r: Span) -> Balance {
        let at = min(r.end, Date().addingTimeInterval(86400))
        let cash = MoneyAccount.allCases.filter(\.isCash).compactMap { account -> Line? in
            let b = accountBalance(account, before: at)
            return abs(b) < 0.005 && data.openings[account.rawValue] == nil ? nil : Line(label: account.label, amount: b)
        }
        // What's still open on each invoice at that date: the amount billed less the payments linked to it by then.
        let owed = data.receivables.filter { $0.paidOn == nil || $0.paidOn! >= at }
            .reduce(0) { $0 + max(0, $1.amount - paidToward($1, before: at)) }
        let gearValue = data.gear.filter { $0.bought < at }.reduce(0) { $0 + $1.value(at: at) }
        return Balance(cash: cash, owed: owed, gear: gearValue, card: -accountBalance(.card, before: at))
    }

    func accountBalance(_ account: MoneyAccount, before date: Date) -> Double {
        let opening = data.openings[account.rawValue] ?? 0
        let since = data.openingDate ?? .distantPast
        return opening + txns.filter { $0.account == account && $0.date >= since && $0.date < date }.reduce(0) { $0 + $1.amount }
    }

    func cashBalance(before date: Date) -> Double {
        MoneyAccount.allCases.filter(\.isCash).reduce(0) { $0 + accountBalance($1, before: date) }
    }

    var unsortedCount: Int { data.txns.filter { $0.category == .uncategorized }.count }

    // MARK: - Changes

    /// Re-sort one transaction, learn the rule, and apply it to similar unsorted ones.
    /// Returns how many others were sorted along with it.
    @discardableResult
    func setCategory(_ txn: Txn, _ category: MoneyCategory) -> Int {
        guard let i = data.txns.firstIndex(where: { $0.id == txn.id }) else { return 0 }
        data.txns[i].category = category
        var others = 0
        if let key = Self.ruleKey(txn.description) {
            data.rules.removeAll { $0.match == key }
            data.rules.append(CategoryRule(match: key, category: category))
            for j in data.txns.indices where data.txns[j].category == .uncategorized && Self.ruleKey(data.txns[j].description) == key {
                data.txns[j].category = category
                others += 1
            }
        }
        save()
        return others
    }

    /// Puts spending that clearly belongs to one project (its name, client, people or keywords are in the
    /// description) on that project by itself. Each line is only ever tagged once, so if Emma takes one off
    /// a project it stays off.
    func autoTagProjects(_ projects: [Project]) {
        let open = projects.filter { $0.stage != .archived && $0.stage != .lead }  // not quotes that aren't booked yet
        guard !open.isEmpty else { return }
        let key = "money.autoTagged"
        var done = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        var changed = false
        for i in data.txns.indices where data.txns[i].projectID == nil && !done.contains(data.txns[i].id.uuidString) {
            let t = data.txns[i]
            guard t.category != .gear, [.income, .direct, .overhead, .unsorted].contains(t.category.group) else { continue }
            let byName = open.filter { $0.matches(t.description) }
            guard byName.count == 1 else { continue }
            data.txns[i].projectID = byName[0].id
            done.insert(t.id.uuidString)
            changed = true
        }
        if changed {
            UserDefaults.standard.set(Array(done), forKey: key)
            linkSamePayments()
            save()
        }
    }

    /// Money in that she typed in (no project). When the bank download already has a line for the same amount
    /// within a few days that isn't on a project, that line gets her description instead of adding a second one.
    func addIncome(amount: Double, date: Date, description: String, note: String?) {
        if let i = data.txns.firstIndex(where: { t in
            t.amount > 0 && abs(t.amount - amount) < 0.005 && abs(t.date.timeIntervalSince(date)) < 4 * 86400
                && t.projectID == nil && [.income, .unsorted].contains(t.category.group)
        }) {
            data.txns[i].note = [data.txns[i].note, description].compactMap { $0 }.joined(separator: " · ")
            if data.txns[i].category.group != .income { data.txns[i].category = .otherIncome }
            save()
            return
        }
        var t = Txn(date: date, amount: abs(amount), description: description, account: .checking,
                    category: .otherIncome, note: note)
        t.addedByHand = true
        data.txns.append(t)
        save()
    }

    /// An outside payment (a FreshBooks invoice marked paid) that isn't in the books yet. Skipped when the bank
    /// download already has it (same amount within a few days) or it was added before. True when added.
    @discardableResult
    func addOutsideIncome(amount: Double, date: Date, description: String, projectID: UUID?, note: String) -> Bool {
        guard amount > 0, !data.txns.contains(where: { $0.note == note }),
              !(data.removedNotes ?? []).contains(note) else { return false }
        if let i = data.txns.firstIndex(where: { t in
            t.amount > 0 && abs(t.amount - amount) < 0.005 && abs(t.date.timeIntervalSince(date)) < 5 * 86400
        }) {
            if data.txns[i].projectID == nil, let projectID { data.txns[i].projectID = projectID; linkSamePayments(); save() }
            return false
        }
        var t = Txn(date: date, amount: amount, description: description, account: .checking,
                    category: .otherIncome, projectID: projectID, note: note)
        t.addedByHand = true
        data.txns.append(t)
        linkSamePayments()
        save()
        return true
    }

    /// An expense from somewhere other than a bank download (FreshBooks). Skipped when the bank line for it is
    /// already in the books (same amount, within a few days), so nothing is counted twice. True when added.
    @discardableResult
    func addOutsideExpense(amount: Double, date: Date, description: String, note: String) -> Bool {
        let value = -abs(amount)
        guard value < 0 else { return false }
        if data.txns.contains(where: { $0.note == note }) { return false }
        if data.txns.contains(where: { abs($0.amount - value) < 0.005 && abs($0.date.timeIntervalSince(date)) < 4 * 86400 }) { return false }
        var t = Txn(date: date, amount: value, description: description, account: .checking,
                    category: categorize(description, amount: value), note: note)
        t.addedByHand = true
        data.txns.append(t)
        save()
        return true
    }

    /// She changed what a payment or charge was for: keeps its sign (money in stays money in).
    func setAmount(_ id: UUID, _ amount: Double) {
        guard let i = data.txns.firstIndex(where: { $0.id == id }), amount > 0 else { return }
        data.txns[i].amount = data.txns[i].amount < 0 ? -amount : amount
        if let invoice = data.txns[i].invoiceID { settle(invoice, reopen: true) }
        linkSamePayments()
        save()
    }

    /// Moves a line to a project (or off one). Lines folded into it are the same payment, so they move with it.
    func setProject(_ txn: Txn, _ projectID: UUID?) {
        guard let i = data.txns.firstIndex(where: { $0.id == txn.id }) else { return }
        data.txns[i].projectID = projectID
        // Moved off the project its invoice is on: it no longer pays that invoice.
        if let invoice = data.txns[i].invoiceID, let r = data.receivables.first(where: { $0.id == invoice }),
           r.projectID != nil, r.projectID != projectID {
            data.txns[i].invoiceID = nil
            settle(invoice, reopen: true)
        }
        data.txns[i].sameAs = nil
        for j in data.txns.indices where data.txns[j].sameAs == txn.id { data.txns[j].projectID = projectID }
        linkSamePayments()
        save()
    }

    // MARK: - Projects

    /// Money out that belongs to a project (not card payments, transfers or money paid to the user).
    static func expenses(in list: [Txn]) -> [Txn] {
        list.filter { $0.amount < 0 && ![.transfer, .owner, .taxes].contains($0.category.group) }
            .sorted { $0.date > $1.date }
    }

    /// Adds an expense the user typed in, with an optional receipt kept alongside the books.
    func addExpense(amount: Double, date: Date, description: String, category: MoneyCategory,
                    account: MoneyAccount, projectID: UUID?, receipt: URL?) {
        var t = Txn(date: date, amount: -abs(amount), description: description, account: account,
                    category: category, projectID: projectID)
        t.addedByHand = true
        if let receipt { t.receiptFile = Self.keepReceipt(receipt, id: t.id) }
        data.txns.append(t)
        save()
    }

    /// Books money a client paid (a Zelle payment, say) on a project. When the bank line is already in the
    /// books (same amount, within a few days, not on another project), that line goes on the project instead
    /// of adding a second one. Returns the line's id and whether it was added new.
    func bookPayment(amount: Double, date: Date, description: String, projectID: UUID,
                     category: MoneyCategory, note: String?, method: String? = nil, skipping taken: Set<UUID> = []) -> (id: UUID, added: Bool) {
        if let i = data.txns.firstIndex(where: { t in
            t.amount > 0 && t.account.isCash && abs(t.amount - amount) < 0.005 && !taken.contains(t.id) && t.invoiceID == nil
                && abs(t.date.timeIntervalSince(date)) < 4 * 86400
                && (t.projectID == nil || t.projectID == projectID)
                && [.income, .unsorted].contains(t.category.group)
        }) {
            data.txns[i].projectID = projectID
            if data.txns[i].category.group != .income { data.txns[i].category = category }
            if data.txns[i].method == nil { data.txns[i].method = method }
            let id = data.txns[i].id
            linkSamePayments()
            save()
            return (id, false)
        }
        var t = Txn(date: date, amount: abs(amount), description: description, account: .checking,
                    category: category, projectID: projectID, note: note)
        t.addedByHand = true
        t.method = method
        data.txns.append(t)
        linkSamePayments()
        save()
        return (t.id, true)
    }

    /// Takes back a payment booked with `bookPayment` or `recordInvoicePayment`: a line Lens added goes away,
    /// a bank line just comes off the project and its invoice.
    func unbookPayment(_ id: UUID, added: Bool) {
        guard let i = data.txns.firstIndex(where: { $0.id == id }) else { return }
        let invoice = data.txns[i].invoiceID
        // Anything folded into it (a FreshBooks invoice marked paid) is still real money, so it counts again.
        for j in data.txns.indices where data.txns[j].sameAs == id { data.txns[j].sameAs = nil }
        if added, data.txns[i].addedByHand == true { data.txns.remove(at: i) } else {
            data.txns[i].projectID = nil
            data.txns[i].invoiceID = nil
            data.txns[i].sameAs = nil
        }
        if let invoice { settle(invoice, reopen: true) }
        linkSamePayments()
        save()
    }

    /// Only for lines typed in by hand (or added by Lens); statement lines stay in the books. A payment that was
    /// recorded twice goes as a whole: its extra lines go too, and a FreshBooks one won't come back on the next sync.
    func deleteHandAdded(_ txn: Txn) {
        guard txn.addedByHand == true else { return }
        let folded = data.txns.filter { $0.sameAs == txn.id }
        forget(txn)
        for f in folded {
            if f.addedByHand == true { forget(f) }
            else if let j = data.txns.firstIndex(where: { $0.id == f.id }) { data.txns[j].sameAs = nil }
        }
        if let invoice = txn.invoiceID { settle(invoice, reopen: true) }
        save()
    }

    private func forget(_ txn: Txn) {
        data.txns.removeAll { $0.id == txn.id }
        if txn.isFreshBooks, let note = txn.note { data.removedNotes = (data.removedNotes ?? []) + [note] }
        if let file = txn.receiptFile { try? FileManager.default.removeItem(at: Self.receiptsFolder.appendingPathComponent(file)) }
    }

    // MARK: - One payment, recorded twice

    /// How far apart two lines can be and still be one payment.
    static let samePaymentWindow: TimeInterval = 14 * 86400

    /// Where a line came from: the bank download, a payment she or Lens recorded (by hand, from a Zelle email),
    /// or a FreshBooks invoice marked paid.
    private static func source(_ t: Txn) -> Int { t.isFreshBooks ? 2 : (t.addedByHand == true ? 1 : 0) }

    /// Which of two lines for one payment is the one that counts: the bank line first, then the payment itself,
    /// then the FreshBooks invoice. The other one is folded into it.
    static func keeps(_ a: Txn, over b: Txn) -> Bool {
        let sa = source(a), sb = source(b)
        return sa != sb ? sa < sb : a.date <= b.date
    }

    /// Could these be one payment? Money in on the same project, the same amount, about two weeks apart at most,
    /// recorded in different places, and she hasn't said they're different.
    private static func couldBeSame(_ a: Txn, _ b: Txn) -> Bool {
        a.id != b.id && a.projectID != nil && a.projectID == b.projectID
            && a.amount > 0 && b.amount > 0 && a.category.group == .income && b.category.group == .income
            && abs(a.amount - b.amount) < 0.005 && abs(a.date.timeIntervalSince(b.date)) <= samePaymentWindow
            && source(a) != source(b)
            && !(a.notSameAs ?? []).contains(b.id) && !(b.notSameAs ?? []).contains(a.id)
    }

    /// Folds together lines that are clearly one payment: each has no other possible match, and they're
    /// within a week of each other. Anything less certain is left for her to say (`possibleSamePayments`).
    @discardableResult
    fileprivate func linkSamePayments() -> Bool {
        let counted = txns.filter { $0.projectID != nil && $0.amount > 0 && $0.category.group == .income }
        var changed = false
        for (_, list) in Dictionary(grouping: counted, by: { $0.projectID! }) where list.count > 1 {
            for a in list {
                let matches = list.filter { Self.couldBeSame(a, $0) }
                guard matches.count == 1, let b = matches.first,
                      list.filter({ Self.couldBeSame(b, $0) }).count == 1,
                      abs(a.date.timeIntervalSince(b.date)) <= 7 * 86400 else { continue }
                let (keep, fold) = Self.keeps(a, over: b) ? (a, b) : (b, a)
                guard let i = data.txns.firstIndex(where: { $0.id == fold.id }), data.txns[i].sameAs == nil,
                      data.txns.first(where: { $0.id == keep.id })?.sameAs == nil else { continue }
                data.txns[i].sameAs = keep.id
                changed = true
            }
        }
        return changed
    }

    /// Two lines on a project that might be one payment, for her to say. `keep` is the one that would count.
    struct PossibleSame: Identifiable {
        let keep: Txn
        let fold: Txn
        var id: String { keep.id.uuidString + fold.id.uuidString }
    }

    func possibleSamePayments(projectID: UUID) -> [PossibleSame] {
        let list = txns.filter { $0.projectID == projectID && $0.amount > 0 && $0.category.group == .income }
        var out: [PossibleSame] = []
        for (n, a) in list.enumerated() {
            for b in list[(n + 1)...] where Self.couldBeSame(a, b) {
                out.append(Self.keeps(a, over: b) ? PossibleSame(keep: a, fold: b) : PossibleSame(keep: b, fold: a))
            }
        }
        return out
    }

    /// The extra lines folded into this one (the same payment, recorded somewhere else too).
    func folded(into id: UUID) -> [Txn] {
        data.txns.filter { $0.sameAs == id }.sorted { $0.date < $1.date }
    }

    /// She said these are one payment: only `keep` counts from now on.
    func markSame(_ match: PossibleSame) {
        guard let i = data.txns.firstIndex(where: { $0.id == match.fold.id }) else { return }
        data.txns[i].sameAs = match.keep.id
        for j in data.txns.indices where data.txns[j].sameAs == match.fold.id { data.txns[j].sameAs = match.keep.id }
        save()
    }

    /// She said these are two different payments: both count, and Lens won't ask again.
    func markDifferent(_ a: Txn, _ b: Txn) {
        for (x, y) in [(a.id, b.id), (b.id, a.id)] {
            guard let i = data.txns.firstIndex(where: { $0.id == x }) else { continue }
            if data.txns[i].sameAs == y { data.txns[i].sameAs = nil }
            data.txns[i].notSameAs = Array(Set((data.txns[i].notSameAs ?? []) + [y]))
        }
        save()
    }

    /// Takes apart a payment Lens put together by mistake: every line counts on its own again.
    func unlink(_ keep: Txn) {
        for f in folded(into: keep.id) { markDifferent(keep, f) }
    }

    static var receiptsFolder: URL {
        let dir = DealStore.url("Receipts")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func receiptURL(_ txn: Txn) -> URL? {
        txn.receiptFile.map { receiptsFolder.appendingPathComponent($0) }
    }

    private static func keepReceipt(_ url: URL, id: UUID) -> String? {
        let name = "\(id.uuidString).\(url.pathExtension.isEmpty ? "jpg" : url.pathExtension.lowercased())"
        do {
            try FileManager.default.copyItem(at: url, to: receiptsFolder.appendingPathComponent(name))
            return name
        } catch {
            NSLog("Lens: couldn't keep receipt: \(error)")
            return nil
        }
    }

    /// The one open project a transaction clearly belongs to: its name or client is in the
    /// description, or (for crew, rentals, travel and music) it's within a day of the shoot.
    /// Nil when it's unclear or already on a project.
    static func suggestedProject(for t: Txn, in projects: [Project]) -> Project? {
        guard t.projectID == nil, t.category != .gear,
              [.income, .direct, .overhead, .unsorted].contains(t.category.group) else { return nil }
        let byName = projects.filter { $0.matches(t.description) }
        if byName.count == 1 { return byName[0] }
        guard byName.isEmpty, t.category.group == .direct else { return nil }
        let byDate = projects.filter { p in p.shootDate.map { abs($0.timeIntervalSince(t.date)) < 36 * 3600 } ?? false }
        return byDate.count == 1 ? byDate[0] : nil
    }

    func markPaid(_ r: Receivable, on date: Date = Date()) {
        guard let i = data.receivables.firstIndex(where: { $0.id == r.id }) else { return }
        data.receivables[i].paidOn = date
        save()
    }

    /// Takes back a "paid" (an undo): the money is owed again.
    func markUnpaid(_ r: Receivable) {
        guard let i = data.receivables.firstIndex(where: { $0.id == r.id }) else { return }
        data.receivables[i].paidOn = nil
        save()
    }

    func addReceivable(_ r: Receivable) {
        data.receivables.append(r)
        save()
    }

    /// Fills in an invoice's number and the day it was sent, when they weren't known yet.
    func setInvoiceDetails(_ id: UUID, number: String?, sent: Date?) {
        guard let i = data.receivables.firstIndex(where: { $0.id == id }) else { return }
        var changed = false
        if let number, !number.isEmpty, data.receivables[i].number != number { data.receivables[i].number = number; changed = true }
        if let sent, data.receivables[i].sent == nil { data.receivables[i].sent = sent; changed = true }
        if changed { save() }
    }

    // MARK: - Invoices and payments

    /// The payments linked to an invoice, oldest first.
    func payments(for r: Receivable) -> [Txn] {
        data.txns.filter { $0.invoiceID == r.id && $0.amount > 0 }.sorted { $0.date < $1.date }
    }

    /// What's come in toward an invoice: the payments linked to it (before a date, if given).
    func paidToward(_ r: Receivable, before date: Date = .distantFuture) -> Double {
        // One payment recorded twice counts once: a folded line stands for the line it was folded into.
        let ids = Set(data.txns.filter { $0.invoiceID == r.id && $0.amount > 0 && $0.date < date }.map { $0.sameAs ?? $0.id })
        return data.txns.filter { ids.contains($0.id) }.reduce(0) { $0 + $1.amount }
    }

    /// What's still owed on an invoice: nothing once it's paid, otherwise the amount less the payments linked to it.
    func openBalance(_ r: Receivable) -> Double {
        r.paidOn != nil ? 0 : max(0, r.amount - paidToward(r))
    }

    func status(of r: Receivable, now: Date = Date()) -> InvoiceStatus {
        if r.paidOn != nil { return .paid }
        if paidToward(r) > 0.005 { return .partlyPaid }
        return r.due < Calendar.current.startOfDay(for: now) ? .overdue : .sent
    }

    /// How a payment came in, in a word or two.
    static func method(of t: Txn) -> String {
        if let m = t.method, !m.isEmpty { return m }
        let known = ["Zelle", "Venmo", "PayPal", "Check", "Cash", "Bank transfer", "Card"]
        if let note = t.note, let hit = known.first(where: { note.lowercased() == $0.lowercased() }) { return hit }
        if t.note?.hasPrefix("freshbooks:") == true { return "FreshBooks" }
        if let hit = known.first(where: { t.description.lowercased().contains($0.lowercased()) }) { return hit }
        return t.account.label
    }

    /// Ties a payment to the invoice it pays. The invoice shows Paid or Partly paid; the money still counts once.
    func link(_ txnID: UUID, to invoiceID: UUID) {
        guard let i = data.txns.firstIndex(where: { $0.id == txnID }),
              let r = data.receivables.first(where: { $0.id == invoiceID }) else { return }
        let old = data.txns[i].invoiceID
        attach(i, to: r)
        if let old, old != invoiceID { settle(old, reopen: true) }
        settle(invoiceID)
        save()
    }

    /// Takes a payment off its invoice (Lens matched it wrongly). The money stays; the invoice is open again
    /// unless other payments cover it, and Lens won't suggest that invoice for this payment again.
    func unlink(_ txnID: UUID) {
        guard let i = data.txns.firstIndex(where: { $0.id == txnID }), let invoice = data.txns[i].invoiceID else { return }
        data.txns[i].invoiceID = nil
        data.txns[i].notInvoices = Array(Set((data.txns[i].notInvoices ?? []) + [invoice]))
        settle(invoice, reopen: true)
        save()
    }

    /// She said a payment isn't for this invoice.
    func notFor(_ txnID: UUID, invoice invoiceID: UUID) {
        guard let i = data.txns.firstIndex(where: { $0.id == txnID }) else { return }
        data.txns[i].notInvoices = Array(Set((data.txns[i].notInvoices ?? []) + [invoiceID]))
        save()
    }

    /// The open invoice a payment on a project might be for, when Lens isn't sure enough to link it by itself.
    /// The same amount comes first, then the invoice due closest to the payment.
    func suggestedInvoice(for t: Txn) -> Receivable? {
        guard t.invoiceID == nil, t.amount > 0, [.income, .unsorted].contains(t.category.group), let pid = t.projectID else { return nil }
        let no = Set(t.notInvoices ?? [])
        return data.receivables
            .filter { $0.projectID == pid && $0.paidOn == nil && !no.contains($0.id) && t.amount <= openBalance($0) + 0.01 }
            .sorted { a, b in
                let ea = abs(openBalance(a) - t.amount) < 0.01, eb = abs(openBalance(b) - t.amount) < 0.01
                if ea != eb { return ea }
                return abs(a.due.timeIntervalSince(t.date)) < abs(b.due.timeIntervalSince(t.date))
            }
            .first
    }

    /// Links a payment on a project to its invoice by itself when only one open invoice there is for exactly
    /// that amount. Returns the invoice when it did.
    @discardableResult
    func linkIfSure(_ txnID: UUID) -> Receivable? {
        guard let t = data.txns.first(where: { $0.id == txnID }), t.invoiceID == nil, let pid = t.projectID else { return nil }
        let no = Set(t.notInvoices ?? [])
        let exact = data.receivables.filter {
            $0.projectID == pid && $0.paidOn == nil && !no.contains($0.id) && abs(openBalance($0) - t.amount) < 0.01
        }
        guard exact.count == 1 else { return nil }
        link(txnID, to: exact[0].id)
        return exact[0]
    }

    /// Money came in on an invoice (FreshBooks reported it, a Zelle email matched it, or she clicked Paid).
    /// When there's already a payment of the same amount within about 14 days that isn't tied to an invoice,
    /// that one is linked instead of adding a second line. Otherwise a payment is added, if `mayAdd`.
    /// Returns the payment's id and whether it was added new; nil when nothing matched and nothing was added.
    @discardableResult
    func recordInvoicePayment(_ invoiceID: UUID, amount: Double, date: Date, method: String?, description: String,
                              note: String?, mayAdd: Bool = true, skipping taken: Set<UUID> = []) -> (id: UUID, added: Bool)? {
        guard amount > 0, let r = data.receivables.first(where: { $0.id == invoiceID }) else { return nil }
        let candidates = data.txns.indices.filter { i in
            let t = data.txns[i]
            return t.amount > 0 && t.account.isCash && t.invoiceID == nil && !taken.contains(t.id)
                && abs(t.amount - amount) < 0.005 && abs(t.date.timeIntervalSince(date)) < 14 * 86400
                && (t.projectID == nil || r.projectID == nil || t.projectID == r.projectID)
                && [.income, .unsorted].contains(t.category.group)
                && !(t.notInvoices ?? []).contains(invoiceID)
        }
        if let i = candidates.min(by: { abs(data.txns[$0].date.timeIntervalSince(date)) < abs(data.txns[$1].date.timeIntervalSince(date)) }) {
            attach(i, to: r)
            if data.txns[i].method == nil, let method { data.txns[i].method = method }
            settle(invoiceID)
            save()
            return (data.txns[i].id, false)
        }
        guard mayAdd else { return nil }
        var t = Txn(date: date, amount: amount, description: description, account: .checking,
                    category: incomeCategory(for: r.projectID), projectID: r.projectID, note: note)
        t.addedByHand = true
        t.invoiceID = invoiceID
        t.method = method
        data.txns.append(t)
        settle(invoiceID)
        save()
        return (t.id, true)
    }

    /// She clicked Paid on an invoice: books what was still open on it as one payment (or links the bank line
    /// for it) and marks it paid.
    func markInvoicePaid(_ r: Receivable, on date: Date = Date()) {
        let left = openBalance(r)
        if left > 0.005 {
            recordInvoicePayment(r.id, amount: left, date: date, method: nil,
                                 description: "\(r.client.isEmpty ? "Client" : r.client) paid \(r.name)", note: nil)
        }
        if let i = data.receivables.firstIndex(where: { $0.id == r.id }), data.receivables[i].paidOn == nil {
            data.receivables[i].paidOn = date
            save()
        }
    }

    private func attach(_ i: Int, to r: Receivable) {
        data.txns[i].invoiceID = r.id
        data.txns[i].notInvoices?.removeAll { $0 == r.id }
        if data.txns[i].projectID == nil { data.txns[i].projectID = r.projectID }
        if data.txns[i].category.group != .income { data.txns[i].category = incomeCategory(for: data.txns[i].projectID) }
    }

    /// The income kind for a new payment: what the project's other income is, else Other income.
    func incomeCategory(for projectID: UUID?) -> MoneyCategory {
        guard let projectID else { return .otherIncome }
        return data.txns.first { $0.projectID == projectID && $0.amount > 0 && $0.category.group == .income }?.category ?? .otherIncome
    }

    /// Marks an invoice paid once its payments cover it. With `reopen`, an invoice whose payments no longer
    /// cover it is open again.
    fileprivate func settle(_ invoiceID: UUID, reopen: Bool = false) {
        guard let j = data.receivables.firstIndex(where: { $0.id == invoiceID }) else { return }
        let linked = data.txns.filter { $0.invoiceID == invoiceID && $0.amount > 0 }
        let total = linked.reduce(0) { $0 + $1.amount }
        if total >= data.receivables[j].amount - 0.01 {
            if data.receivables[j].paidOn == nil { data.receivables[j].paidOn = linked.map(\.date).max() }
        } else if reopen {
            data.receivables[j].paidOn = nil
        }
    }

    /// Once, for books from before invoices and payments were kept apart: a paid FreshBooks invoice used to add
    /// its own money-in line, so the same money could be counted twice next to the real payment (a Zelle line,
    /// one added by hand, or the bank line). Each of those FreshBooks lines is now tied to its invoice, and
    /// where a real payment of the same amount came within about 14 days, that payment pays the invoice and
    /// the extra line goes away.
    private func splitInvoicesAndPayments() {
        let key = "money.invoicesSplit"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        let map = UserDefaults.standard.dictionary(forKey: "freshbooks.invoiceMap") as? [String: String] ?? [:]
        let prefix = "freshbooks:invoice:"
        var extra = Set<UUID>()
        var touched = Set<UUID>()
        for i in data.txns.indices {
            let fb = data.txns[i]
            guard fb.amount > 0, fb.invoiceID == nil, let note = fb.note, note.hasPrefix(prefix),
                  let rid = map[String(note.dropFirst(prefix.count))].flatMap(UUID.init(uuidString:)),
                  let r = data.receivables.first(where: { $0.id == rid }) else { continue }
            let nearest = data.txns.indices.filter { j in
                let t = data.txns[j]
                return j != i && !extra.contains(t.id) && t.amount > 0 && t.account.isCash && t.invoiceID == nil
                    && !(t.note ?? "").hasPrefix(prefix)
                    && abs(t.amount - fb.amount) < 0.005 && abs(t.date.timeIntervalSince(fb.date)) < 14 * 86400
                    && (t.projectID == nil || fb.projectID == nil || t.projectID == fb.projectID)
                    && [.income, .unsorted].contains(t.category.group)
            }.min { abs(data.txns[$0].date.timeIntervalSince(fb.date)) < abs(data.txns[$1].date.timeIntervalSince(fb.date)) }
            // Already put together as one payment (the FreshBooks line folded into the real one): use that one.
            let same = fb.sameAs.flatMap { id in data.txns.firstIndex { $0.id == id && $0.invoiceID == nil && $0.amount > 0 } }
            let real = same ?? nearest
            if let j = real, fb.addedByHand == true {
                attach(j, to: r)
                if data.txns[j].projectID == nil { data.txns[j].projectID = fb.projectID }
                extra.insert(fb.id)
            } else {
                attach(i, to: r)
                if data.txns[i].method == nil { data.txns[i].method = "FreshBooks" }
            }
            touched.insert(rid)
        }
        data.txns.removeAll { extra.contains($0.id) }
        for j in data.txns.indices where data.txns[j].sameAs.map(extra.contains) == true { data.txns[j].sameAs = nil }
        for rid in touched { settle(rid) }
        UserDefaults.standard.set(true, forKey: key)
        if !touched.isEmpty { save() }
    }

    /// Sets what she'd like to keep each month. Nil (or zero) takes the goal away.
    func setMonthlyGoal(_ amount: Double?) {
        data.monthlyGoal = amount.flatMap { $0 > 0 ? $0.rounded() : nil }
        save()
    }

    func saveGear(_ item: GearItem) {
        if let i = data.gear.firstIndex(where: { $0.id == item.id }) { data.gear[i] = item } else { data.gear.append(item) }
        save()
    }

    func deleteGear(_ item: GearItem) {
        data.gear.removeAll { $0.id == item.id }
        save()
    }

    // MARK: - Sorting

    /// The word that identifies who a transaction is with ("adobe", "squarespace", "jordan").
    static func ruleKey(_ description: String) -> String? {
        let skip: Set<String> = ["the", "and", "payment", "from", "for", "pos", "debit", "card", "purchase", "online", "ach", "zelle", "venmo", "paypal", "inc", "llc"]
        return description.lowercased()
            .split { !$0.isLetter && $0 != "&" }
            .map(String.init)
            .first { $0.count >= 3 && !skip.contains($0) }
    }

    private static let defaults: [(String, MoneyCategory)] = [
        ("adobe", .software), ("frame.io", .software), ("frameio", .software), ("google", .software), ("notion", .software),
        ("squarespace", .marketing), ("showit", .marketing), ("wix", .marketing), ("instagram", .marketing),
        ("dropbox", .storage), ("backblaze", .storage), ("samsung", .storage), ("sandisk", .storage),
        ("insurance", .insurance), ("hiscox", .insurance), ("next insurance", .insurance),
        ("shell", .travel), ("chevron", .travel), ("exxon", .travel), ("conoco", .travel), ("united", .travel), ("southwest", .travel), ("hotel", .travel), ("airbnb", .travel),
        ("lensrentals", .rentals), ("borrowlenses", .rentals),
        ("artlist", .music), ("musicbed", .music), ("epidemic", .music),
        ("b&h", .gear), ("adorama", .gear),
        ("payment thank you", .transfer), ("transfer", .transfer), ("autopay", .transfer),
        ("paypal fee", .fees), ("stripe fee", .fees), ("fee", .fees),
        ("irs", .taxes), ("dept of revenue", .taxes),
    ]

    func categorize(_ description: String, amount: Double) -> MoneyCategory {
        let d = description.lowercased()
        if let key = Self.ruleKey(description), let rule = data.rules.first(where: { $0.match == key }) { return rule.category }
        if let hit = Self.defaults.first(where: { d.contains($0.0) }) { return hit.1 }
        return .uncategorized
    }

    // MARK: - Import

    /// Reads a CSV statement (bank, card, Venmo or PayPal export). Skips anything already in
    /// the books. Returns (added, skipped as duplicates).
    func importCSV(_ url: URL, account: MoneyAccount, chargesArePositive: Bool = false) throws -> (Int, Int) {
        let text = try String(contentsOf: url, encoding: .utf8)
        let rows = Self.parseCSV(text).filter { !$0.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty } }
        guard let headerIndex = rows.firstIndex(where: { row in row.contains { $0.lowercased().contains("date") } }) else {
            throw ImportError("Couldn't find a Date column in that file.")
        }
        let header = rows[headerIndex].map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
        func col(_ names: [String]) -> Int? { header.firstIndex { h in names.contains { h.contains($0) } } }
        guard let dateCol = col(["date"]) else { throw ImportError("Couldn't find a Date column.") }
        let descCol = col(["description", "memo", "note", "name", "payee", "details", "merchant"])
        let amountCol = col(["amount (total)", "amount", "total", "net"])
        let debitCol = col(["debit", "withdrawal"]), creditCol = col(["credit", "deposit"])
        guard amountCol != nil || debitCol != nil || creditCol != nil else { throw ImportError("Couldn't find an Amount column.") }

        var added = 0, skipped = 0
        for row in rows[(headerIndex + 1)...] {
            func cell(_ i: Int?) -> String { guard let i, i < row.count else { return "" }; return row[i] }
            guard let date = Self.parseDate(cell(dateCol)) else { continue }
            var amount: Double?
            if let a = Self.parseAmount(cell(amountCol)) { amount = a }
            else {
                let debit = Self.parseAmount(cell(debitCol)) ?? 0, credit = Self.parseAmount(cell(creditCol)) ?? 0
                if debit != 0 || credit != 0 { amount = credit - abs(debit) }
            }
            guard var value = amount, value != 0 else { continue }
            // Some card exports list charges as positive numbers; flip them so charges are money out.
            if chargesArePositive { value = -value }
            let description = cell(descCol).isEmpty ? "Transaction" : cell(descCol)
            let duplicate = data.txns.contains {
                $0.account == account && abs($0.amount - value) < 0.005 && Calendar.current.isDate($0.date, inSameDayAs: date)
            }
            if duplicate { skipped += 1; continue }
            data.txns.append(Txn(date: date, amount: value, description: description, account: account,
                                 category: categorize(description, amount: value)))
            added += 1
        }
        if data.openingDate == nil { data.openingDate = data.txns.map(\.date).min() }
        save()
        return (added, skipped)
    }

    struct ImportError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    static func parseCSV(_ text: String) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = "", quoted = false
        var chars = Array(text.replacingOccurrences(of: "\r\n", with: "\n")).makeIterator()
        while let c = chars.next() {
            if quoted {
                if c == "\"" {
                    if let next = chars.next() {
                        if next == "\"" { field.append("\"") } else {
                            quoted = false
                            if next == "," { row.append(field); field = "" } else if next == "\n" { row.append(field); rows.append(row); row = []; field = "" } else { field.append(next) }
                        }
                    } else { quoted = false }
                } else { field.append(c) }
            } else if c == "\"" { quoted = true }
            else if c == "," { row.append(field); field = "" }
            else if c == "\n" { row.append(field); rows.append(row); row = []; field = "" }
            else { field.append(c) }
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows
    }

    static func parseDate(_ s: String) -> Date? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        for format in ["MM/dd/yyyy", "M/d/yyyy", "M/d/yy", "yyyy-MM-dd", "yyyy-MM-dd'T'HH:mm:ss", "MMM d, yyyy", "dd MMM yyyy"] {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = format
            if let d = f.date(from: String(t.prefix(format.count + 2)).trimmingCharacters(in: .whitespaces)) ?? f.date(from: t) { return d }
        }
        return ISO8601DateFormatter().date(from: t)
    }

    static func parseAmount(_ s: String) -> Double? {
        var t = s.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        let negative = t.hasPrefix("-") || t.hasPrefix("(") || t.hasPrefix("- ")
        t = t.filter { $0.isNumber || $0 == "." }
        guard let v = Double(t) else { return nil }
        return negative ? -v : v
    }

    // MARK: - Persistence

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let raw = try? Data(contentsOf: DealStore.url("money.json")) else { return }
        do { data = try decoder.decode(MoneyData.self, from: raw) }
        catch { NSLog("Lens: couldn't read money.json: \(error)"); return }
        // A line folded into one that's gone counts again.
        let ids = Set(data.txns.map(\.id))
        var changed = false
        for i in data.txns.indices where data.txns[i].sameAs.map({ !ids.contains($0) }) == true {
            data.txns[i].sameAs = nil
            changed = true
        }
        if linkSamePayments() || changed { save() }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .prettyPrinted
        if let raw = try? encoder.encode(data) { try? raw.write(to: DealStore.url("money.json"), options: .atomic) }
    }
}

// MARK: - Payments changed from Ask Lens, each with Undo

extension MoneyStore {
    /// The payments and invoices on some projects as they were before a change, so Undo can put them back.
    struct Snapshot {
        fileprivate let txns: [Txn]
        fileprivate let receivables: [Receivable]
        fileprivate let removedNotes: [String]?
    }

    /// What's on these projects (and these lines, wherever they are) right now.
    func snapshot(projects: Set<UUID>, txns ids: Set<UUID> = []) -> Snapshot {
        let lines = data.txns.filter { t in
            ids.contains(t.id) || t.projectID.map(projects.contains) == true || t.sameAs.map(ids.contains) == true
        }
        let invoices = data.receivables.filter { r in
            r.projectID.map(projects.contains) == true || lines.contains { $0.invoiceID == r.id }
        }
        return Snapshot(txns: lines, receivables: invoices, removedNotes: data.removedNotes)
    }

    /// Puts back what a snapshot saw. Lines added since (`added`) go away; lines and invoices it saw are as they were.
    func restore(_ s: Snapshot, removing added: Set<UUID> = []) {
        data.txns.removeAll { added.contains($0.id) }
        for t in s.txns {
            if let i = data.txns.firstIndex(where: { $0.id == t.id }) { data.txns[i] = t } else { data.txns.append(t) }
        }
        for r in s.receivables {
            if let i = data.receivables.firstIndex(where: { $0.id == r.id }) { data.receivables[i] = r }
        }
        data.removedNotes = s.removedNotes
        save()
    }

    /// Every payment in on a project (folded copies left out), newest first.
    func payments(projectID: UUID) -> [Txn] {
        txns.filter { $0.projectID == projectID && $0.amount > 0 && [.income, .unsorted].contains($0.category.group) }
            .sorted { $0.date > $1.date }
    }

    func txn(_ id: UUID) -> Txn? { data.txns.first { $0.id == id } }

    /// A payment she told Ask Lens about. Paying an invoice on the project (by its number) when one matches,
    /// otherwise booked on the project, using the bank line for it when it's already in the books.
    /// Returns the payment's id, whether it was added new, and the invoice it paid.
    func recordPayment(amount: Double, date: Date, method: String?, invoiceNumber: String?, projectID: UUID,
                       client: String, projectName: String) -> (id: UUID, added: Bool, invoice: Receivable?)? {
        guard amount > 0 else { return nil }
        let number = invoiceNumber?.trimmingCharacters(in: CharacterSet(charactersIn: " #")).lowercased() ?? ""
        let who = client.isEmpty ? "Client" : client
        if !number.isEmpty, let r = data.receivables.first(where: {
            $0.projectID == projectID && ($0.number ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " #")).lowercased() == number
        }) {
            guard let made = recordInvoicePayment(r.id, amount: amount, date: date, method: method,
                                                  description: "\(who) paid \(r.name)", note: nil) else { return nil }
            return (made.id, made.added, data.receivables.first { $0.id == r.id })
        }
        let what = number.isEmpty ? projectName : "\(projectName), invoice #\(invoiceNumber!.trimmingCharacters(in: CharacterSet(charactersIn: " #")))"
        let made = bookPayment(amount: amount, date: date, description: "\(who) paid for \(what)", projectID: projectID,
                               category: incomeCategory(for: projectID), note: nil, method: method)
        let invoice = linkIfSure(made.id)
        return (made.id, made.added, invoice)
    }

    /// Fixes a payment's amount, day or how it was paid. Its invoice is worked out again.
    func correctPayment(_ id: UUID, amount: Double?, date: Date?, method: String?) {
        guard let i = data.txns.firstIndex(where: { $0.id == id }) else { return }
        if let amount, amount > 0 { data.txns[i].amount = data.txns[i].amount < 0 ? -amount : amount }
        if let date { data.txns[i].date = date }
        if let method, !method.isEmpty { data.txns[i].method = method }
        if let invoice = data.txns[i].invoiceID { settle(invoice, reopen: true) }
        linkSamePayments()
        save()
    }

    /// A payment matched wrongly: one Lens or she added goes away (a FreshBooks one won't come back on the next
    /// sync); a line from the bank stays in the books but comes off the project and its invoice.
    func removePayment(_ id: UUID) {
        guard let t = data.txns.first(where: { $0.id == id }) else { return }
        if t.addedByHand == true, t.isFreshBooks, let note = t.note {
            data.removedNotes = (data.removedNotes ?? []) + [note]
        }
        unbookPayment(id, added: true)
    }

    /// Marks an invoice paid (booking what was still open on it) or unpaid. Unpaid takes its payments off it:
    /// the money stays on the project, so it can be moved or removed.
    func setInvoicePaid(_ id: UUID, paid: Bool, on date: Date = Date()) {
        guard let r = data.receivables.first(where: { $0.id == id }) else { return }
        if paid { markInvoicePaid(r, on: date); return }
        for t in data.txns where t.invoiceID == id { unlink(t.id) }
        if let i = data.receivables.firstIndex(where: { $0.id == id }) { data.receivables[i].paidOn = nil }
        save()
    }
}

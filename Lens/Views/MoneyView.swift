import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Money, laid out like the Profit tab in List That Shit, Yo!: the three statements side by
/// side for any period, the numbers that matter in coloured groups, what's coming in, and
/// every transaction (sortable in one click, and Lens learns from each correction).
struct MoneyView: View {
    @EnvironmentObject private var money: MoneyStore
    @EnvironmentObject private var deals: DealStore
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var navigator: Navigator
    @EnvironmentObject private var appearance: Appearance
    @ObservedObject private var zelle = ZelleBook.shared

    /// The books' tab: day, week, month or year. `back` steps to earlier ones (0 is the current one).
    @AppStorage("money.span") private var spanRaw = BooksSpan.month.rawValue
    @State private var back = 0
    @State private var onlyUnsorted = false
    @State private var toast: String?
    @State private var importURL: URL?
    /// How wide the page is right now, so every box can lay itself out to fit the window.
    @State private var pageWidth: CGFloat = 1200
    @State private var addingPayment = false
    /// Which groups in the books are open. Closed by default so only the main numbers show.
    @AppStorage("moneyOpenGroups") private var openGroupsRaw = ""

    private var span: BooksSpan { BooksSpan(rawValue: spanRaw) ?? .month }
    private var range: MoneyStore.Span { span.range(back: back) }
    private var rangeTitle: String { span.title(back: back) }

    var body: some View {
        if appearance.simple { simpleMoney } else { everything }
    }

    /// Narrow windows stack the books' three columns and the transaction rows.
    private var narrow: Bool { pageWidth < 980 }

    private var everything: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                ArrangeablePage("money", columns: true, spacing: 20, boxes: everythingBoxes)
            }
            .padding(pageWidth < 800 ? 20 : 36)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(GeometryReader { g in
            Color.clear
                .onAppear { pageWidth = g.size.width }
                .onChange(of: g.size.width) { _, w in pageWidth = w }
        })
        .sheet(isPresented: $addingPayment) { AddPaymentSheet { show($0) } }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast).font(Theme.font(size: 13, weight: .semibold))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Theme.raised).clipShape(Capsule())
                    .overlay(Capsule().stroke(Theme.line))
                    .padding(.bottom, 20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .sheet(item: Binding(get: { importURL.map(ImportTarget.init) }, set: { importURL = $0?.url })) { target in
            ImportSheet(url: target.url) { message in show(message) }
        }
    }

    /// The Everything boxes in their usual order; she can rearrange, resize or hide them.
    private var everythingBoxes: [PageBox] {
        var boxes: [PageBox] = []
        if money.unsortedCount > 0 {
            boxes.append(PageBox("unsorted", "Things to sort", color: Theme.amber) { unsortedBanner })
        }
        // Zelle payments Lens couldn't place wait at the top; once placed, they're further down with the rest.
        if !zelle.needingYou.isEmpty {
            boxes.append(PageBox("zelle", "Zelle payments", color: Theme.amber) { ZellePaymentsBox() })
        }
        boxes += [
            PageBox("books", "The books", color: Palette.violet) { books },
            PageBox("numbers", "The numbers that matter", color: Palette.lime) { numbers },
            PageBox("expenses", "Where your money went", color: Theme.coral) { expenses },
            PageBox("comingIn", "Coming in", color: Theme.amber, half: true) { comingIn },
            PageBox("accounts", "Accounts", color: Palette.mint, half: true) { accounts },
            PageBox("transactions", "All transactions", color: Palette.blue) { transactions },
        ]
        if zelle.needingYou.isEmpty && !zelle.payments.isEmpty {
            boxes.append(PageBox("zelle", "Zelle payments", color: Palette.mint) { ZellePaymentsBox() })
        }
        return boxes
    }

    // MARK: Simple

    /// Simple's boxes in their usual order; she can rearrange or hide them.
    private var simpleBoxes: [PageBox] {
        let inc = money.income(.thisMonth)
        let cameIn = inc.totalRevenue
        let unpaid = money.receivables.filter { money.openBalance($0) > 0.005 }.sorted { $0.due < $1.due }
        let owed = unpaid.reduce(0) { $0 + money.openBalance($1) }
        let hasMonthActivity = !money.txns(in: .thisMonth).isEmpty
        let hasBank = !money.data.openings.isEmpty
        let bank = money.balance(.thisMonth).totalCash
        let sortCount = money.unsortedCount
        var boxes: [PageBox] = []
        // A Zelle payment Lens couldn't place comes first: it's the one thing here that needs her.
        if !zelle.needingYou.isEmpty {
            boxes.append(PageBox("zelle", "Zelle payments", color: Theme.amber) { ZellePaymentsBox(simple: true) })
        }
        boxes.append(PageBox("cameIn", "Came in this month", color: Palette.lime, half: true) {
        simplePanel("Came in this month") {
            HeadlineNumber(text: dollars(cameIn), size: 44)
            if let usual = usualMonth {
                let ratio = cameIn / usual
                Text(ratio > 1.15 ? "A bit more than usual" : ratio < 0.85 ? "A bit less than usual so far" : "About usual")
                    .font(Theme.font(size: 15)).foregroundStyle(Theme.text2)
            }
        }
        })
        boxes.append(PageBox("owed", "Waiting to be paid", color: Theme.amber, half: true) {
        simplePanel("Waiting to be paid") {
            HeadlineNumber(text: dollars(owed), size: 44)
            if unpaid.isEmpty {
                Text("Nobody owes you anything right now.")
                    .font(Theme.font(size: 15)).foregroundStyle(Theme.text2)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(unpaid.prefix(3))) { r in
                        let (when, late) = dueText(r)
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.client.isEmpty ? r.label : r.client)
                                    .font(Theme.font(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                                Text("\(dollars(money.openBalance(r))), \(when)")
                                    .font(Theme.font(size: 14))
                                    .foregroundStyle(late ? Theme.coral : Theme.muted)
                            }
                            Spacer()
                            if late {
                                Button("See it") {
                                    if let id = r.projectID { navigator.openProject(id) }
                                    else { Appearance.shared.detail = .everything }
                                }
                                .buttonStyle(SecondaryButtonStyle())
                            }
                        }
                    }
                    if unpaid.count > 3 {
                        Text("and \(unpaid.count - 3) more")
                            .font(Theme.font(size: 14)).foregroundStyle(Theme.muted)
                    }
                }
                .padding(.top, 4)
            }
        }
        })
        if hasMonthActivity {
            boxes.append(PageBox("kept", "What you kept", color: Palette.violet, half: hasBank) {
                    simplePanel("What you kept") {
                        HeadlineNumber(text: dollars(inc.net), size: 44)
                        Text(inc.net >= 0 ? "After costs you kept \(dollars(inc.net)) this month."
                                          : "Costs ran \(dollars(-inc.net)) more than came in this month.")
                            .font(Theme.font(size: 15)).foregroundStyle(Theme.text2)
                    }
            })
        }
        if hasBank {
            boxes.append(PageBox("bank", "In the bank", color: Palette.blue, half: hasMonthActivity) {
                    simplePanel("In the bank") {
                        HeadlineNumber(text: dollars(bank), size: 44)
                        Text("Across your accounts and cash on hand.")
                            .font(Theme.font(size: 15)).foregroundStyle(Theme.text2)
                    }
            })
        }
        if zelle.needingYou.isEmpty && !zelle.recentlyMatched.isEmpty {
            boxes.append(PageBox("zelle", "Zelle payments", color: Palette.mint) { ZellePaymentsBox(simple: true) })
        }
        if sortCount > 0 {
            boxes.append(PageBox("unsorted", "Things to sort", color: Theme.amber) {
                    HStack(spacing: 12) {
                        Image(systemName: "tray.full").foregroundStyle(Theme.amber)
                        Text("\(sortCount) to sort when you have a minute")
                            .font(Theme.font(size: 15)).foregroundStyle(Theme.text2)
                        Spacer()
                        Button("Sort them") {
                            onlyUnsorted = true
                            Appearance.shared.detail = .everything
                        }
                        .buttonStyle(SecondaryButtonStyle())
                    }
                    .panel(padding: 16)
            })
        }
        return boxes
    }

    private func dollars(_ v: Double) -> String {
        (v < 0 ? "-" : "") + abs(v).formatted(.currency(code: "USD").precision(.fractionLength(0)))
    }

    /// Money received in the three calendar months before this one, averaged. Nil when there's no history.
    private var usualMonth: Double? {
        let cal = Calendar.current
        let thisStart = MoneyStore.Period.thisMonth.range().start
        guard let from = cal.date(byAdding: .month, value: -3, to: thisStart) else { return nil }
        let past = money.txns.filter { $0.category.group == .income && $0.date >= from && $0.date < thisStart }
        guard !past.isEmpty else { return nil }
        let avg = past.reduce(0) { $0 + $1.amount } / 3
        return avg > 0 ? avg : nil
    }

    private func dueText(_ r: Receivable) -> (String, Bool) {
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: r.due), to: cal.startOfDay(for: Date())).day ?? 0
        if days > 0 { return ("\(days) day\(days == 1 ? "" : "s") late", true) }
        return ("due \(r.due.formatted(.dateTime.month(.abbreviated).day()))", false)
    }

    private func simplePanel<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(Theme.font(size: 13, weight: .bold)).tracking(0.8).textCase(.uppercase)
                .foregroundStyle(Theme.muted)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(padding: 24)
    }

    private var simpleMoney: some View {
        return ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Money").font(Theme.display(size: 34)).foregroundStyle(Theme.text)
                        Text("A quick look at how this month is going.")
                            .font(Theme.font(size: 15)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Button("Add a payment") { addingPayment = true }.buttonStyle(PrimaryButtonStyle())
                }

                ArrangeablePage("money", columns: true, spacing: 22, boxes: simpleBoxes)

                HStack(spacing: 0) {
                    Text("Statements, charts and every transaction are in ")
                    Button { Appearance.shared.detail = .everything } label: {
                        Text("Everything").underline().foregroundStyle(Palette.violet)
                    }
                    .buttonStyle(.plain)
                    Text(".")
                }
                .font(Theme.font(size: 14)).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 48)
            .padding(.vertical, 40)
            .frame(maxWidth: .infinity)
        }
        .sheet(isPresented: $addingPayment) { AddPaymentSheet { show($0) } }
    }

    private func show(_ message: String) {
        withAnimation { toast = message }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { withAnimation { if toast == message { toast = nil } } }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Money").font(Theme.font(size: 30, weight: .bold)).foregroundStyle(Theme.text)
                Text(subtitle).font(Theme.font(size: 14)).foregroundStyle(Theme.muted)
            }
            Spacer()
            Button("Add a payment") { addingPayment = true }
                .buttonStyle(PrimaryButtonStyle())
                .help("Zelle, cash, a check or a transfer Lens didn't pick up: who paid, how much, when, and which project if any")
            Menu {
                Button("Bank + credit card") { navigator.bankLogin = .bank }
                Button("Venmo") { navigator.bankLogin = .venmo }
                Button("PayPal") { navigator.bankLogin = .paypal }
                Divider()
                Button("Import a file I already downloaded…") { pickStatement() }
            } label: {
                Text("Update from bank")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Theme.raised).clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line))
        }
    }

    private var subtitle: String {
        let i = money.income(range)
        if i.totalRevenue == 0 && money.txns.isEmpty { return "Tap Update from bank to bring in your transactions and start the books." }
        return i.net >= 0 ? "\(rangeTitle): you kept \(Money.string(i.net)) of the \(Money.string(i.totalRevenue)) that came in."
                          : "\(rangeTitle): you spent \(Money.string(-i.net)) more than came in."
    }

    private var unsortedBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "tray.full").foregroundStyle(Theme.amber)
            Text("\(money.unsortedCount) transaction\(money.unsortedCount == 1 ? "" : "s") need\(money.unsortedCount == 1 ? "s" : "") sorting. Pick a category once and Lens sorts the rest like it.")
                .font(Theme.font(size: 13)).foregroundStyle(Theme.text2)
            Spacer()
            Button(onlyUnsorted ? "Show all" : "Sort them") { onlyUnsorted.toggle() }.buttonStyle(SecondaryButtonStyle())
        }
        .panel(padding: 14)
        .accentBar(Theme.amber)
    }

    // MARK: The books

    /// Day, Week, Month, Year, with arrows to step back and forward and the dates showing.
    private var spanTabs: some View {
        HStack(spacing: 10) {
            Picker("", selection: Binding(get: { spanRaw }, set: { spanRaw = $0; back = 0 })) {
                ForEach(BooksSpan.allCases) { Text($0.label).tag($0.rawValue) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 240)
            Button { back += 1 } label: { Image(systemName: "chevron.left") }
                .buttonStyle(.borderless).help("Earlier")
            Text(rangeTitle).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                .monospacedDigit().lineLimit(1).fixedSize().frame(minWidth: 130)
            Button { back -= 1 } label: { Image(systemName: "chevron.right") }
                .buttonStyle(.borderless).help("Later").disabled(back == 0)
            if back > 0 {
                Button { back = 0 } label: {
                    Text("Back to now").font(Theme.font(size: 12, weight: .semibold)).foregroundStyle(Theme.teal)
                        .lineLimit(1)
                }
                .buttonStyle(.borderless)
                .fixedSize()
            }
        }
    }

    private var books: some View {
        let inc = money.income(range), cash = money.cashFlow(range), bal = money.balance(range)
        let rev = inc.totalRevenue
        func pct(_ v: Double) -> String? { rev > 0 ? "\(Int((100 * v / rev).rounded()))%" : nil }
        return VStack(alignment: .leading, spacing: 14) {
            // On a narrow window the date controls drop under the title instead of running off the edge.
            if pageWidth >= 1100 {
                HStack {
                    ColorLabel("The books", Palette.lime)
                    Spacer()
                    spanTabs
                    linesButton
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        ColorLabel("The books", Palette.lime)
                        Spacer()
                        linesButton
                    }
                    spanTabs
                }
            }
            if !narrow {
                // All three as tall as the tallest, so their bottom lines sit level.
                HStack(alignment: .top, spacing: 14) {
                    incomeColumn(inc, pct: pct)
                    cashColumn(cash)
                    balanceColumn(bal)
                }
                .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    incomeColumn(inc, pct: pct)
                    cashColumn(cash)
                    balanceColumn(bal)
                }
            }
            Text("Gear purchases show in cash flow and on the balance sheet at today's value, not as an expense. Card charges count when they happen; paying the card shows in cash flow.")
                .font(Theme.font(size: 11)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .panel()
        .accentBar(Palette.lime)
    }

    private var linesButton: some View {
        Button(openGroups.isEmpty ? "Show every line" : "Main numbers only") {
            withAnimation(.easeInOut(duration: 0.2)) {
                openGroupsRaw = openGroups.isEmpty ? Self.allGroups.joined(separator: ",") : ""
            }
        }
        .buttonStyle(SecondaryButtonStyle())
    }

    /// Where the money went: every kind of cost in this stretch of time, biggest first, as bars.
    private var expenses: some View {
        let inc = money.income(range)
        let lines = (inc.direct + inc.overhead).filter { $0.amount > 0.005 }.sorted { $0.amount > $1.amount }
        let total = lines.reduce(0) { $0 + $1.amount }
        let biggest = lines.first?.amount ?? 1
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                ColorLabel("Where your money went", Theme.coral)
                Text(rangeTitle).font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                Spacer()
                Text(Money.string(total)).font(Theme.font(size: 15, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.text)
            }
            if lines.isEmpty {
                Text("No costs in this stretch yet. Expenses come in with your bank and card downloads, and Lens sorts them into kinds like gear, crew, software and travel.")
                    .font(Theme.font(size: 13)).foregroundStyle(Theme.text3).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(lines, id: \.label) { line in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(line.label).font(Theme.font(size: 13)).foregroundStyle(Theme.text2)
                        Spacer()
                        Text(Money.string(line.amount)).font(Theme.font(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.text2)
                        if inc.totalRevenue > 0 {
                            Text("\(Int((100 * line.amount / inc.totalRevenue).rounded()))% of income")
                                .font(Theme.font(size: 11)).foregroundStyle(Theme.muted).frame(width: 96, alignment: .trailing)
                        }
                    }
                    GeometryReader { g in
                        Capsule().fill(Theme.coral.opacity(0.7)).frame(width: max(4, g.size.width * line.amount / biggest), height: 6)
                    }
                    .frame(height: 6)
                }
            }
            if money.unsortedCount > 0 {
                Text("\(money.unsortedCount) transaction\(money.unsortedCount == 1 ? " still needs" : "s still need") a kind. Sort them in All transactions so this is complete.")
                    .font(Theme.font(size: 12)).foregroundStyle(Theme.amber).fixedSize(horizontal: false, vertical: true)
            }
        }
        .panel()
        .accentBar(Theme.coral)
    }

    private func column<Content: View>(_ question: String, _ formal: String, color: Color, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(formal.uppercased()).font(Theme.font(size: 12, weight: .bold)).tracking(0.8).foregroundStyle(color)
            Text(question).font(Theme.display(size: 24)).foregroundStyle(Theme.text).padding(.bottom, 10)
            content()
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.raised.opacity(0.5))
        .overlay(alignment: .top) { Rectangle().fill(color.opacity(0.8)).frame(height: 3) }
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private enum RowStyle { case item, sub, total }

    private func row(_ label: String, _ amount: Double, _ style: RowStyle = .item, pct: String? = nil,
                     good: Bool? = nil, meaning: String? = nil) -> some View {
        let tone = good == nil ? (style == .item ? Theme.text2 : Theme.text) : (good! ? Theme.teal : Theme.coral)
        return HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(Theme.font(size: style == .total ? 18 : (style == .sub ? 17 : 16),
                                 weight: style == .total ? .bold : (style == .sub ? .semibold : .regular)))
                .foregroundStyle(style == .item ? Theme.text3 : Theme.text)
                .lineLimit(style == .total ? 2 : 1)
                .minimumScaleFactor(0.85)
                .padding(.leading, style == .item ? 10 : 0)
            Spacer(minLength: 8)
            if let pct {
                Text(pct).font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
                    .help("Share of total revenue")
            }
            Text(signed(amount))
                .font(style == .total ? Theme.display(size: 28) : Theme.font(size: style == .sub ? 17 : 16, weight: style == .item ? .regular : .semibold))
                .monospacedDigit()
                .foregroundStyle(tone)
        }
        .padding(.vertical, style == .item ? 4 : 8)
        .padding(.horizontal, style == .total ? 10 : 0)
        .background {
            if style == .total {
                RoundedRectangle(cornerRadius: 8).fill((good == false ? Theme.coral : Theme.teal).opacity(0.12))
            }
        }
        .overlay(alignment: .top) { if style == .sub { Rectangle().fill(Theme.line).frame(height: 1) } }
        .padding(.top, style == .total ? 6 : 0)
        .contentShape(Rectangle())
        .help(meaning ?? "")
    }

    private static let allGroups = ["Revenue", "Project costs", "Running the business", "Working",
                                    "Investing + owner", "What you have", "What you owe"]

    private var openGroups: Set<String> {
        Set(openGroupsRaw.split(separator: ",").map(String.init))
    }

    /// A group of line items that opens and closes. Closed, it shows just its total (if it has one).
    @ViewBuilder
    private func group<Content: View>(_ title: String, total: Double? = nil, @ViewBuilder _ items: () -> Content) -> some View {
        let open = openGroups.contains(title)
        Button {
            var set = openGroups
            if open { set.remove(title) } else { set.insert(title) }
            withAnimation(.easeInOut(duration: 0.2)) { openGroupsRaw = set.sorted().joined(separator: ",") }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "chevron.right")
                    .font(Theme.font(size: 10, weight: .bold))
                    .rotationEffect(.degrees(open ? 90 : 0))
                Text(title).font(Theme.font(size: 16, weight: .semibold))
                Spacer(minLength: 8)
                if !open, let total {
                    Text(signed(total)).font(Theme.font(size: 16)).monospacedDigit().foregroundStyle(Theme.text2)
                }
            }
            .foregroundStyle(Theme.muted)
            .padding(.top, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(open ? "Hide these lines" : "Show these lines")
        if open { items() }
    }

    private func cents(_ v: Double) -> String {
        (v < -0.004 ? "−" : "") + abs(v).formatted(.currency(code: "USD").precision(.fractionLength(2)))
    }

    private func signed(_ v: Double) -> String {
        (v < -0.004 ? "−" : "") + Money.string(abs(v))
    }

    private func incomeColumn(_ i: MoneyStore.Income, pct: @escaping (Double) -> String?) -> some View {
        column("Did I make money?", "Income statement", color: Palette.lime) {
            group("Revenue") {
                if i.revenue.isEmpty { Text("Nothing yet").font(Theme.font(size: 15)).foregroundStyle(Theme.muted) }
                ForEach(i.revenue) { row($0.label, $0.amount, pct: pct($0.amount)) }
            }
            row("Total revenue", i.totalRevenue, .sub, meaning: "Everything clients paid you")
            group("Project costs", total: -i.direct.reduce(0) { $0 + $1.amount }) {
                ForEach(i.direct) { row($0.label, -$0.amount, pct: pct($0.amount)) }
            }
            row("Gross profit", i.gross, .sub, pct: pct(i.gross), meaning: "What's left after each shoot's own costs")
            group("Running the business") {
                ForEach(i.overhead) { row($0.label, -$0.amount, pct: pct($0.amount)) }
            }
            row("Total overhead", -i.totalOverhead, .sub, pct: pct(i.totalOverhead), meaning: "What the business costs to run, shoot or no shoot")
            Spacer(minLength: 0)
            row("You kept", i.net, .total, pct: pct(i.net), good: i.net >= 0, meaning: "Your profit: revenue minus every cost")
        }
    }

    private func cashColumn(_ c: MoneyStore.CashFlow) -> some View {
        column("Where did the cash go?", "Cash flow · checking, Venmo, PayPal", color: Theme.amber) {
            row("Started with", c.start, .sub, meaning: "Cash in your accounts at the start")
            group("Working", total: c.clientsPaid + c.projectCosts + c.runningCosts + c.cardAndTransfers + c.taxes) {
                row("Clients paid you", c.clientsPaid)
                if c.projectCosts != 0 { row("Crew and project costs", c.projectCosts) }
                if c.runningCosts != 0 { row("Running the business", c.runningCosts) }
                if c.cardAndTransfers != 0 { row("Paid the card / moved money", c.cardAndTransfers) }
                if c.taxes != 0 { row("Taxes", c.taxes) }
            }
            group("Investing + owner", total: c.gear + c.owner + c.unsorted) {
                if c.gear != 0 { row("Bought gear", c.gear) }
                row("Paid to you / put in", c.owner)
                if abs(c.unsorted) > 0.004 { row("Not sorted yet", c.unsorted) }
            }
            row(abs(c.end - c.start) < 0.005 ? "No change" : (c.end > c.start ? "Up by" : "Down by"), abs(c.end - c.start))
            Spacer(minLength: 0)
            row("Ended with", c.end, .total, meaning: "Cash in your accounts at the end")
        }
    }

    private func balanceColumn(_ b: MoneyStore.Balance) -> some View {
        column("What's it all worth?", "Balance sheet · end of period", color: Palette.blue) {
            group("What you have") {
                ForEach(b.cash) { row($0.label, $0.amount) }
                row("Clients owe you", b.owed)
                row("Gear at today's value", b.gear)
            }
            row("Total you have", b.assets, .sub, meaning: "Cash, money owed to you and your gear")
            group("What you owe", total: -b.card) {
                row("Credit card", -b.card)
            }
            Spacer(minLength: 0)
            row("Your business is worth", b.worth, .total, good: b.worth >= 0, meaning: "What you have minus what you owe")
        }
    }

    // MARK: Numbers

    private var numbers: some View {
        let inc = money.income(range)
        let list = money.txns(in: range)
        let rev = inc.totalRevenue
        let hasMoney = !list.isEmpty
        let soon = "Shows once money comes in"
        // Revenue
        let projectRevenue = Dictionary(grouping: list.filter { $0.category.group == .income && $0.projectID != nil }, by: { $0.projectID! })
            .mapValues { $0.reduce(0) { $0 + $1.amount } }
        let biggest = projectRevenue.max { $0.value < $1.value }
        // Costs
        let costLines = inc.direct + inc.overhead
        let spent = inc.totalDirect + inc.totalOverhead
        let biggestCost = costLines.max { $0.amount < $1.amount }
        let year = money.income(.thisYear)
        // Quotes
        let closed = deals.deals.filter { ($0.stage == .won || $0.stage == .lost) && $0.lastTouch >= range.start && $0.lastTouch < range.end }
        let won = closed.filter { $0.stage == .won }
        let wonValue = won.compactMap { deals.value(of: $0) }
        let inPlay = deals.open.compactMap { deals.value(of: $0) }.reduce(0, +)
        let daysToClose = won.map { Calendar.current.dateComponents([.day], from: $0.createdAt, to: $0.lastTouch).day ?? 0 }
        let bySource = Dictionary(grouping: deals.deals.filter { $0.stage == .won }, by: \.source).mapValues { $0.compactMap { deals.value(of: $0) }.reduce(0, +) }
        // Projects
        let crew = list.filter { $0.category == .crew }.reduce(0) { $0 - $1.amount }
        let delivered = projects.active.filter { $0.stage == .delivered }.count
        let rates = deals.deals.filter { $0.stage == .won }.compactMap { $0.chosenOption }.map { deals.estimate($0).takeHomePerHour }
        let deliverDays = JobSpeed.toDeliver(projects.projects)
        let paidDays = JobSpeed.toPaid(projects.projects, money: money)
        // Cash
        let bal = money.balance(range)
        let openBills = money.receivables.filter { money.openBalance($0) > 0.005 }
        let overdue = openBills.filter { $0.due < Calendar.current.startOfDay(for: Date()) }
        let firstLate = overdue.sorted { $0.due < $1.due }.first
        // Gear
        let gearBought = list.filter { $0.category == .gear }.reduce(0) { $0 - $1.amount }

        func tile(_ id: String, _ label: String, _ about: String, value: String, note: String, color: Color,
                  noteColor: Color = Theme.text3, go: @escaping () -> Void) -> TileOption {
            TileOption(id: id, label: label, about: about) {
                StatTile(label: label, value: value, note: note, color: color, noteColor: noteColor, action: go)
            }
        }
        let toMoney = { navigator.open(.money) }
        let toProjects = { navigator.open(.projects) }
        let toGear = { navigator.open(.gear) }
        func toProject(_ id: UUID?) -> () -> Void { { if let id { navigator.openProject(id) } else { navigator.open(.projects) } } }

        let options: [TileOption] = [
            tile("revenue", "Revenue", "Everything clients paid you in this stretch of time.",
                 value: hasMoney ? Money.short(rev) : "None yet",
                 note: hasMoney ? "\(projectRevenue.count) paying project\(projectRevenue.count == 1 ? "" : "s")" : soon,
                 color: Palette.lime, go: toMoney),
            tile("kept", "You kept", "Your profit: what came in minus every cost.",
                 value: hasMoney ? (inc.net < 0 ? "-\(Money.short(-inc.net))" : Money.short(inc.net)) : "None yet",
                 note: !hasMoney ? soon : rev > 0 ? "\(Int((100 * inc.net / rev).rounded()))% margin" : "After costs",
                 color: inc.net >= 0 ? Palette.lime : Theme.coral, go: toMoney),
            tile("avgProject", "Avg per project", "What a paying project brings in, on average.",
                 value: projectRevenue.isEmpty ? "None yet" : Money.short(projectRevenue.values.reduce(0, +) / Double(projectRevenue.count)),
                 note: projectRevenue.isEmpty ? soon : "money in, this period", color: Palette.lime, go: toMoney),
            tile("biggestClient", "Biggest client", "The client who paid you the most.",
                 value: biggest.flatMap { projects.project(id: $0.key)?.client } ?? "None yet",
                 note: biggest.map { Money.string($0.value) } ?? soon, color: Palette.lime, go: toProject(biggest?.key)),
            tile("margin", "Profit margin", "How many cents of every dollar you keep after costs.",
                 value: rev > 0 ? "\(Int((100 * inc.net / rev).rounded()))%" : "None yet",
                 note: rev > 0 ? "of what came in" : soon, color: Palette.lime, go: toMoney),
            tile("spent", "Spent", "Everything it cost to do the work and run the business.",
                 value: spent > 0 ? Money.short(spent) : "None yet", note: spent > 0 ? "project and business costs" : "Shows once you have costs",
                 color: Theme.coral, go: toMoney),
            tile("biggestCost", "Your biggest cost", "The kind of cost taking the most money.",
                 value: biggestCost?.label ?? "None yet", note: biggestCost.map { Money.string($0.amount) } ?? "Shows once you have costs",
                 color: Theme.coral, go: toMoney),
            tile("taxSetAside", "About set aside for tax", "A rough guess at what to put away for taxes. Ask your accountant for the real number.",
                 value: inc.net > 0 ? "About \(Money.short(inc.net * 0.25))" : "None yet",
                 note: inc.net > 0 ? "roughly a quarter of what you kept" : "Shows once you have a profit",
                 color: Palette.gold, go: toMoney),
            tile("yearToDate", "Year to date", "What you have kept so far this calendar year.",
                 value: year.totalRevenue > 0 || year.totalDirect + year.totalOverhead > 0 ? (year.net < 0 ? "-\(Money.short(-year.net))" : Money.short(year.net)) : "None yet",
                 note: year.totalRevenue > 0 ? "\(Money.short(year.totalRevenue)) came in" : soon,
                 color: Palette.violet, go: toMoney),

            tile("inPlay", "In play", "The value of deals you could still win.",
                 value: deals.open.isEmpty ? "None yet" : Money.short(inPlay),
                 note: deals.open.isEmpty ? "Shows once you have an open quote" : "\(deals.open.count) open quotes",
                 color: Palette.violet, go: toProjects),
            tile("winRate", "Win rate", "How often an inquiry turns into a booking.",
                 value: closed.isEmpty ? "None yet" : "\(Int((100 * Double(won.count) / Double(closed.count)).rounded()))%",
                 note: closed.isEmpty ? "Shows once a quote is booked or lost" : "\(won.count) won of \(closed.count) closed",
                 color: Palette.violet, go: toProjects),
            tile("avgDeal", "Avg deal won", "The usual size of a booking.",
                 value: wonValue.isEmpty ? "None yet" : Money.short(wonValue.reduce(0, +) / Double(wonValue.count)),
                 note: wonValue.isEmpty ? "Shows once a quote is booked" : "this period", color: Palette.violet, go: toProjects),
            tile("daysToClose", "Days to close", "How long it takes from first hello to a booking.",
                 value: daysToClose.isEmpty ? "None yet" : "\(daysToClose.reduce(0, +) / daysToClose.count)",
                 note: daysToClose.isEmpty ? "Shows once a quote is booked" : "inquiry to booked", color: Palette.violet, go: toProjects),
            tile("bestSource", "Best source", "Where your best clients come from.",
                 value: bySource.max { $0.value < $1.value }?.key ?? "None yet",
                 note: bySource.max { $0.value < $1.value }.map { "\(Money.short($0.value)) won, all time" } ?? "Shows once a quote is booked",
                 color: Palette.violet, go: toProjects),

            tile("active", "Active projects", "Jobs you are working on right now.",
                 value: "\(projects.active.count)", note: "\(delivered) delivered, awaiting payment", color: Palette.blue, go: toProjects),
            tile("crewShare", "Crew share", "How much of what came in went to collaborators.",
                 value: rev > 0 ? "\(Int((100 * crew / rev).rounded()))%" : "None yet",
                 note: rev > 0 ? "\(Money.string(crew)) to collaborators" : soon, color: Palette.blue, go: toMoney),
            tile("yourRate", "Your rate", "What you take home per hour on booked quotes.",
                 value: rates.isEmpty ? "None yet" : "\(Money.string(rates.reduce(0, +) / Double(rates.count)))/hr",
                 note: rates.isEmpty ? "Shows once a quote is booked" : "take-home, on booked quotes", color: Palette.blue, go: toProjects),
            tile("daysToDeliver", "Days to deliver", "How long it usually takes from the shoot to handing the work over.",
                 value: JobSpeed.usual(deliverDays).map(JobSpeed.daysText) ?? "None yet",
                 note: deliverDays.isEmpty ? "Shows once a job is marked delivered"
                    : "usually, from \(deliverDays.count) job\(deliverDays.count == 1 ? "" : "s")",
                 color: Palette.blue, go: toProjects),
            tile("daysToPaid", "Days to get paid", "How long it usually takes from delivering a job to being paid for it.",
                 value: JobSpeed.usual(paidDays).map(JobSpeed.daysText) ?? "None yet",
                 note: paidDays.isEmpty ? "Shows once a delivered job is paid"
                    : "usually, from \(paidDays.count) job\(paidDays.count == 1 ? "" : "s")",
                 color: Palette.blue, go: toProjects),

            tile("cash", "Cash on hand", "What is in your accounts right now.",
                 value: money.data.openings.isEmpty && !hasMoney ? "None yet" : Money.short(bal.totalCash),
                 note: money.data.openings.isEmpty && !hasMoney ? "Shows once you add an account" : "checking, Venmo, PayPal",
                 color: Theme.amber, go: toMoney),
            tile("owed", "Owed to you", "Money clients still need to pay.",
                 value: openBills.isEmpty ? "None yet" : Money.short(bal.owed),
                 note: openBills.isEmpty ? "Nobody owes you" : "\(openBills.count) open invoice\(openBills.count == 1 ? "" : "s")",
                 color: Theme.amber, go: toProject(openBills.first?.projectID)),
            tile("overdue", "Overdue", "Money that should already have been paid.",
                 value: overdue.isEmpty ? "None" : Money.short(overdue.reduce(0) { $0 + $1.amount }),
                 note: overdue.isEmpty ? "nothing late" : overdue.map(\.client).joined(separator: ", "),
                 color: overdue.isEmpty ? Theme.amber : Theme.coral,
                 noteColor: overdue.isEmpty ? Theme.text3 : Theme.coral, go: toProject(firstLate?.projectID)),
            tile("card", "Card balance", "What you owe on the credit card.",
                 value: Money.short(bal.card), note: "owed on the card", color: Theme.amber, go: toMoney),

            tile("gearWorth", "Gear worth", "What your gear is worth today.",
                 value: money.gear.isEmpty ? "None yet" : Money.short(bal.gear),
                 note: money.gear.isEmpty ? "Shows once you add gear" : "\(money.gear.count) items, today's value",
                 color: Palette.gold, go: toGear),
            tile("gearBought", "Gear bought", "What you spent on gear.",
                 value: gearBought > 0 ? Money.short(gearBought) : "None yet",
                 note: gearBought > 0 ? "this period" : "Shows once you buy gear", color: Palette.gold, go: toGear),
            tile("needsService", "Needs service", "Gear that has not had a check-up in a year.",
                 value: "\(money.gear.filter(\.needsService).count)", note: "no check-up in a year",
                 color: Palette.gold, go: toGear),
        ]

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                ColorLabel("Numbers", Palette.violet)
                Spacer()
                Text(rangeTitle).font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
            }
            ChoosableTiles(key: "money", options: options, defaults: [
                "revenue", "kept", "avgProject", "biggestClient",
                "inPlay", "winRate", "avgDeal", "daysToClose", "bestSource",
                "active", "crewShare", "yourRate",
                "cash", "owed", "overdue", "card",
                "gearWorth", "gearBought", "needsService",
            ])
        }
        .panel()
        .accentBar(Palette.violet)
    }

    // MARK: Coming in

    private var comingIn: some View {
        let open = money.receivables.filter { money.openBalance($0) > 0.005 }.sorted { $0.due < $1.due }
        let today = Calendar.current.startOfDay(for: Date())
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                ColorLabel("Coming in", Theme.amber)
                Spacer()
                Text(Money.string(open.reduce(0) { $0 + money.openBalance($1) })).font(Theme.font(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.text2)
            }
            if open.isEmpty { Text("Nobody owes you anything right now.").font(Theme.font(size: 13)).foregroundStyle(Theme.muted) }
            ForEach(open) { r in
                HStack(spacing: 12) {
                    Text(r.due.formatted(.dateTime.month(.abbreviated).day()))
                        .font(Theme.font(size: 12)).monospacedDigit().foregroundStyle(r.due < today ? Theme.coral : Theme.muted).frame(width: 52, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(r.client).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                            if r.due < today {
                                Text("Overdue").font(Theme.font(size: 10, weight: .bold)).padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Theme.coral.opacity(0.2)).foregroundStyle(Theme.coral).clipShape(Capsule())
                            }
                        }
                        let partly = money.status(of: r) == .partlyPaid
                        Text(partly ? "\(r.label), partly paid (\(Money.string(r.amount)) billed)" : r.label)
                            .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Text(Money.string(money.openBalance(r))).font(Theme.font(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.text2)
                    Button("Paid") { money.markInvoicePaid(r); show("Marked \(r.client) paid") }.buttonStyle(SecondaryButtonStyle())
                        .help("Records the payment for what's left on this invoice, or links the bank line for it if it's already in Money.")
                }
                .padding(.vertical, 4)
            }
        }
        .panel()
        .accentBar(Theme.amber)
    }

    private var accounts: some View {
        let now = Date().addingTimeInterval(86400)
        return VStack(alignment: .leading, spacing: 10) {
            ColorLabel("Accounts", Palette.mint)
            ForEach(MoneyAccount.allCases.filter { a in money.txns.contains { $0.account == a } || money.data.openings[a.rawValue] != nil }) { a in
                HStack {
                    Text(a.label).font(Theme.font(size: 13)).foregroundStyle(Theme.text3)
                    Spacer()
                    Text(signed(money.accountBalance(a, before: now))).font(Theme.font(size: 13, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(a.isCash ? Theme.text2 : Theme.coral)
                }
            }
            Text("Transactions come in through Update from bank. Lens only reads statements; it never moves money.")
                .font(Theme.font(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .panel()
        .accentBar(Palette.mint)
    }

    // MARK: Transactions

    private var transactions: some View {
        let list = money.txns(in: range).filter { !onlyUnsorted || $0.category == .uncategorized }
        let total = list.reduce(0) { $0 + $1.amount }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                ColorLabel("All transactions", Palette.blue)
                Text("\(list.count) · \(rangeTitle)").font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                Spacer()
                Toggle("Only unsorted", isOn: $onlyUnsorted).toggleStyle(.checkbox).font(Theme.font(size: 12))
            }
            if !narrow {
                HStack {
                    Text("Date").frame(width: 64, alignment: .leading)
                    Text("Description").frame(minWidth: 160, maxWidth: .infinity, alignment: .leading)
                    Text("Account").frame(width: 90, alignment: .leading)
                    Text("Category").frame(width: 170, alignment: .leading)
                    Text("Amount").frame(width: 96, alignment: .trailing)
                }
                .font(Theme.font(size: 10, weight: .bold)).tracking(0.6).foregroundStyle(Theme.muted)
            }
            ForEach(list.prefix(300)) { t in
              // Wide: one line per transaction. Narrow: the description on top, the rest underneath.
              Group {
                if !narrow {
                HStack(alignment: .center) {
                    Text(t.date.formatted(.dateTime.month(.abbreviated).day())).font(Theme.font(size: 12)).monospacedDigit()
                        .foregroundStyle(Theme.muted).frame(width: 64, alignment: .leading)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t.description).font(Theme.font(size: 13)).foregroundStyle(Theme.text).lineLimit(1)
                        projectTag(t)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(t.account.label).font(Theme.font(size: 12)).foregroundStyle(Theme.text3).frame(width: 90, alignment: .leading)
                    Menu {
                        ForEach(MoneyCategory.pickable) { cat in
                            Button(cat.label) {
                                let n = money.setCategory(t, cat)
                                show(n > 0 ? "Sorted, plus \(n) like it. Lens will remember." : "Sorted. Lens will remember \(MoneyStore.ruleKey(t.description).map { "\"\($0)\"" } ?? "this").")
                            }
                        }
                    } label: {
                        Text(t.category.label).font(Theme.font(size: 12))
                            .foregroundStyle(t.category == .uncategorized ? Theme.amber : Theme.text2)
                    }
                    .menuStyle(.borderlessButton)
                    .frame(width: 170, alignment: .leading)
                    Text(cents(t.amount)).font(Theme.font(size: 13, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(t.amount > 0 ? Theme.teal : Theme.text2).frame(width: 96, alignment: .trailing)
                }
                } else {
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(t.description).font(Theme.font(size: 13)).foregroundStyle(Theme.text).lineLimit(1)
                        Spacer()
                        Text(cents(t.amount)).font(Theme.font(size: 13, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(t.amount > 0 ? Theme.teal : Theme.text2)
                    }
                    HStack(spacing: 10) {
                        Text(t.date.formatted(.dateTime.month(.abbreviated).day())).font(Theme.font(size: 12)).monospacedDigit().foregroundStyle(Theme.muted)
                        Text(t.account.label).font(Theme.font(size: 12)).foregroundStyle(Theme.text3)
                        categoryMenu(t)
                        projectTag(t)
                    }
                }
                }
              }
                .padding(.vertical, 5)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.lineSoft).frame(height: 1) }
            }
            if !list.isEmpty {
                HStack {
                    Text("Net").font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                    Spacer()
                    Text(cents(total)).font(Theme.font(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.text)
                }
                .padding(.top, 4)
            }
        }
        .panel()
        .accentBar(Palette.blue)
    }

    private func categoryMenu(_ t: Txn) -> some View {
        Menu {
            ForEach(MoneyCategory.pickable) { cat in
                Button(cat.label) {
                    let n = money.setCategory(t, cat)
                    show(n > 0 ? "Sorted, plus \(n) like it. Lens will remember." : "Sorted. Lens will remember \(MoneyStore.ruleKey(t.description).map { "\"\($0)\"" } ?? "this").")
                }
            }
        } label: {
            Text(t.category.label).font(Theme.font(size: 12))
                .foregroundStyle(t.category == .uncategorized ? Theme.amber : Theme.text2)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    /// The project a transaction belongs to, picked in one click from the open projects.
    /// When the description or date clearly fits one, Lens offers it.
    @ViewBuilder private func projectTag(_ t: Txn) -> some View {
        let open = projects.active
        HStack(spacing: 10) {
            Menu {
                if let p = projects.project(id: t.projectID) {
                    Button("Open \(p.name)") { navigator.openProject(p.id) }
                    Button("Take off \(p.name)") { money.setProject(t, nil) }
                    Divider()
                }
                ForEach(open.filter { $0.id != t.projectID }) { p in
                    Button(p.name) { money.setProject(t, p.id); show("Added to \(p.name)") }
                }
            } label: {
                Text(projects.project(id: t.projectID)?.name ?? "Add to project")
                    .font(Theme.font(size: 11))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .foregroundStyle(t.projectID == nil ? Theme.muted : Palette.blue)
            if t.projectID == nil, let guess = MoneyStore.suggestedProject(for: t, in: open) {
                Button("\(guess.name)?") { money.setProject(t, guess.id); show("Added to \(guess.name)") }
                    .buttonStyle(.plain)
                    .font(Theme.font(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.teal)
                    .help("Looks like it's for \(guess.name). Click to add it.")
            }
        }
    }

    // MARK: Import

    private func pickStatement() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .plainText]
        panel.message = "Choose a statement exported as CSV from your bank, card, Venmo or PayPal."
        panel.prompt = "Import"
        if panel.runModal() == .OK, let url = panel.url { importURL = url }
    }
}

private struct ImportTarget: Identifiable {
    let url: URL
    var id: String { url.path }
}

private struct ImportSheet: View {
    @EnvironmentObject private var money: MoneyStore
    @Environment(\.dismiss) private var dismiss
    let url: URL
    let done: (String) -> Void
    @State private var account: MoneyAccount = .checking
    @State private var chargesPositive = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Import \(url.lastPathComponent)").font(Theme.font(size: 17, weight: .bold))
            Picker("Which account is this?", selection: $account) {
                ForEach(MoneyAccount.allCases) { Text($0.label).tag($0) }
            }
            if account == .card {
                Toggle("Charges show as positive numbers in this file", isOn: $chargesPositive).toggleStyle(.checkbox)
            }
            Text("Lens skips anything already in the books, and sorts what it recognizes. You'll sort the rest once; it learns from each one.")
                .font(Theme.font(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            if let error { Text(error).font(Theme.font(size: 12)).foregroundStyle(Theme.coral) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle())
                Button("Import") {
                    do {
                        let (added, skipped) = try money.importCSV(url, account: account, chargesArePositive: chargesPositive)
                        done("Imported \(added) transaction\(added == 1 ? "" : "s")" + (skipped > 0 ? ", skipped \(skipped) already in the books" : ""))
                        dismiss()
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        }
        .padding(24)
        .frame(width: 440)
    }
}

/// The tabs on the books: one day, week, month or year at a time.
enum BooksSpan: String, CaseIterable, Identifiable {
    case day, week, month, year
    var id: String { rawValue }
    var label: String { rawValue.capitalized }

    private var unit: Calendar.Component {
        switch self { case .day: return .day; case .week: return .weekOfYear; case .month: return .month; case .year: return .year }
    }

    /// The `back`-th one before the current one (0 is today, this week, this month, this year).
    func range(back: Int, now: Date = Date()) -> MoneyStore.Span {
        let cal = Calendar.current
        let current = cal.dateInterval(of: unit, for: now)!.start
        let start = cal.date(byAdding: unit, value: -back, to: current)!
        return (start, cal.date(byAdding: unit, value: 1, to: start)!)
    }

    func title(back: Int, now: Date = Date()) -> String {
        let r = range(back: back, now: now)
        let cal = Calendar.current
        switch self {
        case .day:
            if back == 0 { return "Today" }
            if back == 1 { return "Yesterday" }
            return r.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        case .week:
            if back == 0 { return "This week" }
            if back == 1 { return "Last week" }
            let last = cal.date(byAdding: .day, value: -1, to: r.end)!
            return "\(r.start.formatted(.dateTime.month(.abbreviated).day())) to \(last.formatted(.dateTime.month(.abbreviated).day()))"
        case .month:
            return cal.isDate(r.start, equalTo: now, toGranularity: .year)
                ? r.start.formatted(.dateTime.month(.wide)) : r.start.formatted(.dateTime.month(.wide).year())
        case .year:
            return r.start.formatted(.dateTime.year())
        }
    }
}


/// A payment Lens didn't pick up by itself: Zelle, cash, a check, a transfer. Who paid, how much, when,
/// how, and (if it was for one) which project. When the same amount is already in the books from a bank
/// download, that line is used instead of adding a second one.
struct AddPaymentSheet: View {
    let done: (String) -> Void
    @EnvironmentObject private var money: MoneyStore
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var people: PeopleStore
    @Environment(\.dismiss) private var dismiss
    @State private var who = ""
    @State private var amount = ""
    @State private var date = Date()
    @State private var how = "Zelle"
    @State private var projectID: UUID?
    @State private var note = ""

    private static let ways = ["Zelle", "Cash", "Bank transfer", "Check", "Venmo", "PayPal", "Card", "Other"]

    private var value: Double? {
        let v = Double(amount.filter { $0.isNumber || $0 == "." })
        return (v ?? 0) > 0 ? v : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add a payment").font(Theme.font(size: 20, weight: .bold)).foregroundStyle(Theme.text)
            Text("For money Lens didn't pick up by itself.").font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
            HStack(spacing: 10) {
                field("Who paid you") {
                    HStack(spacing: 6) {
                        TextField("Name or company", text: $who).textFieldStyle(.roundedBorder)
                        Menu {
                            ForEach(people.sorted.prefix(200)) { p in
                                Button(p.company.isEmpty || p.company == p.name ? p.name : "\(p.name), \(p.company)") { who = p.name }
                            }
                        } label: { Image(systemName: "person.crop.circle") }
                        .menuStyle(.borderlessButton).fixedSize()
                        .help("Pick someone from People")
                    }
                }
                field("Amount") { TextField("$", text: $amount).textFieldStyle(.roundedBorder).frame(width: 110) }
            }
            HStack(spacing: 10) {
                field("Date") { DatePicker("", selection: $date, displayedComponents: .date).labelsHidden() }
                field("How") {
                    Picker("", selection: $how) { ForEach(Self.ways, id: \.self) { Text($0) } }.labelsHidden().frame(width: 150)
                }
                field("For a project? (optional)") {
                    Picker("", selection: $projectID) {
                        Text("Not for a project").tag(UUID?.none)
                        ForEach(projects.projects.sorted { $0.name < $1.name }) { p in
                            Text(p.client.isEmpty ? p.name : "\(p.name) · \(p.client)").tag(UUID?.some(p.id))
                        }
                    }
                    .labelsHidden().frame(maxWidth: 260)
                }
            }
            field("Note (optional)") { TextField("Deposit, final payment, tip…", text: $note).textFieldStyle(.roundedBorder) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle())
                Button("Add payment") { save() }.buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
                    .disabled(value == nil || who.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 620)
        .background(Theme.ground)
    }

    private func save() {
        guard let value else { return }
        let name = who.trimmingCharacters(in: .whitespaces)
        let description = "\(how) from \(name)"
        let extra = note.trimmingCharacters(in: .whitespaces)
        if let projectID, let p = projects.project(id: projectID) {
            let category = money.txns.first { $0.projectID == p.id && $0.amount > 0 && $0.category.group == .income }?.category ?? .otherIncome
            _ = money.bookPayment(amount: value, date: date, description: description, projectID: p.id,
                                  category: category, note: extra.isEmpty ? how : "\(how) · \(extra)")
            projects.addEvent("Paid \(Money.string(value)) by \(how) from \(name)", to: p)
            done("Added \(Money.string(value)) from \(name) to \(p.name).")
        } else {
            money.addIncome(amount: value, date: date, description: description, note: extra.isEmpty ? how : "\(how) · \(extra)")
            done("Added \(Money.string(value)) from \(name).")
        }
        dismiss()
    }

    private func field<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(Theme.font(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
            content()
        }
    }
}

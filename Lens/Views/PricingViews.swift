import SwiftUI

// MARK: - Add an option

/// "Add option": from one of her offers, or a size of job (an hour, a half day, a finished film…).
/// Every new option starts without a price.
struct AddOptionMenu: View {
    let dealID: UUID
    var label = "Add option"
    var primary = false
    var onAdded: (UUID) -> Void = { _ in }
    @EnvironmentObject private var deals: DealStore
    @ObservedObject private var offers = OfferStore.shared
    @State private var editingOffers = false

    var body: some View {
        Group {
            if primary {
                menu.buttonStyle(PrimaryButtonStyle())
            } else {
                menu.buttonStyle(SecondaryButtonStyle())
            }
        }
        .sheet(isPresented: $editingOffers) { OffersSheet() }
    }

    private var menu: some View {
        Menu {
            if offers.offers.isEmpty {
                Text("No offers yet")
            }
            ForEach(offers.byKind, id: \.kind) { group in
                Section(group.kind) {
                    ForEach(group.offers) { offer in
                        Button("\(offer.name) · \(offer.priceText)") { add { ScopeOption.from(offer, name: $0) } }
                    }
                }
            }
            Section("A size of job") {
                ForEach(ScopeOption.Size.menu, id: \.label) { item in
                    Button(item.label) { add { ScopeOption.sized(item.size, name: $0) } }
                }
            }
            Divider()
            Button("Your offers and prices…") { editingOffers = true }
        } label: {
            Text(label)
        }
        .menuStyle(.button)
        .fixedSize()
    }

    private func add(_ make: (String) -> ScopeOption) {
        guard var d = deals.deal(id: dealID) else { return }
        let option = make(ScopeOption.nextName(after: d.options))
        d.options.append(option)
        d.noPrice = nil
        deals.update(d)
        onAdded(option.id)
    }
}

// MARK: - Similar past quotes

/// Her past quotes most like this job, each with what it cost and whether the client said yes, as a guide.
struct SimilarQuotesPanel: View {
    let dealID: UUID
    @EnvironmentObject private var deals: DealStore
    @EnvironmentObject private var quotes: QuoteStore
    @State private var showAll = false

    var body: some View {
        let list = matches
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                ColorLabel("Your similar past quotes", Palette.gold)
                Spacer()
                if list.count > 4 {
                    Button(showAll ? "Show fewer" : "Show all \(list.count)") { showAll.toggle() }
                        .buttonStyle(.link).font(Theme.font(size: 12))
                }
            }
            if list.isEmpty {
                Text("No past quotes like this one yet. Upload old proposals on a project, or mark your quotes Accepted or Declined, and they show up here as a guide.")
                    .font(Theme.font(size: 13)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("A guide only. Nothing here sets a price.").font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                ForEach(showAll ? list : Array(list.prefix(4))) { q in row(q) }
                let decided = list.filter { $0.status == "Accepted" || $0.status == "Declined" }
                let yes = decided.filter { $0.status == "Accepted" }.compactMap(\.amount)
                let no = decided.filter { $0.status == "Declined" }.compactMap(\.amount)
                if !yes.isEmpty || !no.isEmpty {
                    Text(summary(yes: yes, no: no)).font(Theme.font(size: 12, weight: .semibold)).foregroundStyle(Theme.text3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .panel()
        .accentBar(Palette.gold)
    }

    private func summary(yes: [Double], no: [Double]) -> String {
        var parts: [String] = []
        if !yes.isEmpty { parts.append("Said yes at \(range(yes))") }
        if !no.isEmpty { parts.append("said no at \(range(no))") }
        let text = parts.joined(separator: ", ")
        return String(text.prefix(1)).uppercased() + String(text.dropFirst()) + "."
    }

    private func range(_ values: [Double]) -> String {
        guard let low = values.min(), let high = values.max() else { return "" }
        return low == high ? Money.string(low) : "\(Money.string(low)) to \(Money.string(high))"
    }

    private func row(_ q: Quote) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(q.status.isEmpty ? "No answer" : q.status == "Sent" ? "No answer yet" : q.status)
                .font(Theme.font(size: 10, weight: .bold))
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(tone(q.status).opacity(0.2))
                .foregroundStyle(tone(q.status))
                .clipShape(Capsule())
                .frame(width: 92, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(q.client.isEmpty ? q.title : "\(q.client) · \(q.title)")
                    .font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Text(details(q)).font(Theme.font(size: 12)).foregroundStyle(Theme.muted).lineLimit(2)
            }
            Spacer()
            Text(q.amount.map { Money.string($0) } ?? "").font(Theme.font(size: 13, weight: .semibold)).monospacedDigit()
                .foregroundStyle(Theme.text2)
        }
    }

    private func tone(_ status: String) -> Color {
        status == "Accepted" ? Theme.teal : status == "Declined" ? Theme.coral : Theme.muted
    }

    private func details(_ q: Quote) -> String {
        var parts = [q.date.formatted(.dateTime.month(.abbreviated).year())]
        if !q.kind.isEmpty { parts.append(q.kind) }
        if let days = q.shootDays { parts.append(days == 1 ? "1 shoot day" : "\(days.formatted()) shoot days") }
        if let chosen = q.chosen { parts.append("they picked \(chosen)") }
        if !q.deliverables.isEmpty { parts.append(q.deliverables) }
        return parts.joined(separator: " · ")
    }

    /// Past quotes that share the most words with this job (what it is, the offers on it, what they asked for).
    private var matches: [Quote] {
        guard let deal = deals.deal(id: dealID) else { return [] }
        let jobText = [deal.title, deal.disc.formats, deal.disc.goal, deal.callNotes, deal.budgetHint]
            + deal.options.flatMap { [$0.offerName ?? "", $0.tagline] + $0.includedItems }
        let job = Self.words(jobText.joined(separator: " "))
        let past = quotes.history(deals: deals).filter { $0.dealID != dealID && ($0.amount ?? 0) > 0 }
        let scored = past.map { q -> (Quote, Int) in
            let text = [q.title, q.kind, q.deliverables] + q.packages.map { $0.name + " " + $0.includes } + q.items.map(\.name)
            return (q, Self.words(text.joined(separator: " ")).intersection(job).count)
        }
        let hits = scored.filter { $0.1 > 0 }.sorted { a, b in a.1 != b.1 ? a.1 > b.1 : a.0.date > b.0.date }.map { $0.0 }
        return Array(hits.prefix(12))
    }

    private static let skip: Set<String> = ["the", "and", "for", "with", "our", "your", "you", "that", "this", "from",
                                            "will", "are", "was", "have", "about", "into", "up", "to", "of", "a", "an",
                                            "option", "options", "hours", "hour", "day", "days"]

    private static func words(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter }.map(String.init).filter { $0.count >= 4 && !skip.contains($0) }
            .map { $0.hasSuffix("s") ? String($0.dropLast()) : $0 })
    }
}

// MARK: - Her offers

/// The offers proposals start from: each with its own price, time and what's included.
/// Saved on this Mac. "Bring in my rate sheet" copies them from the rate sheet in her business notes.
struct OffersSheet: View {
    @ObservedObject private var offers = OfferStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var message: String?
    @State private var open: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your offers and prices").font(Theme.font(size: 22, weight: .bold)).foregroundStyle(Theme.text)
                    Text("Proposals start from these. Each option still waits for you to pick its price.")
                        .font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
                }
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
            }
            .padding(24)
            Divider().overlay(Theme.line)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Button("Add an offer") {
                            let o = Offer(name: "New offer", kind: "Photo")
                            offers.add(o)
                            open = o.id
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        Button("Bring in my rate sheet") {
                            Task {
                                await BusinessMemory.shared.refresh()
                                let n = offers.bringInRateSheet()
                                message = n > 0 ? "Brought in \(n) offer\(n == 1 ? "" : "s") from your rate sheet."
                                    : offers.notesHaveRateSheet ? "Your offers already match your rate sheet."
                                    : "Lens didn't find a rate sheet in your business notes. It looks for a table under a heading called Rate sheet."
                            }
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .help("Copies the offers from the Rate sheet table in your business notes. Offers you made here stay as they are.")
                    }
                    if let message {
                        Text(message).font(Theme.font(size: 12)).foregroundStyle(Theme.text3)
                    }
                    if offers.offers.isEmpty {
                        Text("No offers yet. Add your packages here (a brand photo session, a brand film, event coverage, a retainer, editing by the hour) with their price, hours and what's included.")
                            .font(Theme.font(size: 13)).foregroundStyle(Theme.text3).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(offers.byKind, id: \.kind) { group in
                        SectionLabel(group.kind)
                        ForEach(group.offers) { offer in
                            OfferRow(offer: offer, isOpen: Binding(get: { open == offer.id }, set: { open = $0 ? offer.id : nil }))
                        }
                    }
                }
                .padding(24)
            }
        }
        .frame(minWidth: 640, idealWidth: 720, minHeight: 560, idealHeight: 720)
        .background(Theme.ground)
    }
}

/// One offer: a summary line that opens into its details.
private struct OfferRow: View {
    let offer: Offer
    @Binding var isOpen: Bool
    @ObservedObject private var offers = OfferStore.shared
    @State private var confirmRemove = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { isOpen.toggle() } label: {
                HStack {
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right").foregroundStyle(Theme.muted).frame(width: 14)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(offer.name).font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                        let more = [offer.hoursText, offer.includes.prefix(3).joined(separator: ", ")].filter { !$0.isEmpty }
                        if !more.isEmpty {
                            Text(more.joined(separator: " · ")).font(Theme.font(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                    }
                    Spacer()
                    Text(offer.priceText).font(Theme.font(size: 14, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.text2)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isOpen { editor }
        }
        .panel(padding: 14)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                field("Name", TextField("Brand photo session", text: bind(\.name)))
                field("Kind", Picker("", selection: bind(\.kind)) {
                    ForEach(Offer.kinds, id: \.self) { Text($0) }
                }.labelsHidden().frame(width: 160))
            }
            HStack(spacing: 10) {
                field("Price", TextField("Custom", text: Binding(
                    get: { offer.price.map { String(Int($0.rounded())) } ?? "" },
                    set: { t in let d = t.filter(\.isNumber); change { $0.price = d.isEmpty ? nil : Double(d) } })).frame(width: 100))
                field("Starting price?", Toggle("From", isOn: bind(\.startingAt)).toggleStyle(.checkbox))
                field("Per", TextField("per month, per hour", text: bind(\.per)).frame(width: 140))
                field("Hours", TextField("2", text: Binding(
                    get: { offer.hours.map { $0 == $0.rounded() ? String(Int($0)) : String($0) } ?? "" },
                    set: { t in let d = t.filter { $0.isNumber || $0 == "." }; change { $0.hours = Double(d) } })).frame(width: 60))
            }
            field("What's included (one per line)", TextField("60 edited photos", text: Binding(
                get: { offer.includes.joined(separator: "\n") },
                set: { t in change { $0.includes = t.components(separatedBy: "\n") } }), axis: .vertical).lineLimit(2...10))
            field("Note (only you see this)", TextField("When to use it, what it doesn't include", text: bind(\.note)))
            HStack {
                if offer.fromRateSheet {
                    Text("From your rate sheet. Bringing it in again updates this offer.").font(Theme.font(size: 11)).foregroundStyle(Theme.muted)
                }
                Spacer()
                Button {
                    if confirmRemove { offers.remove(offer) } else { confirmRemove = true }
                } label: {
                    Text(confirmRemove ? "Remove it?" : "Remove").font(Theme.font(size: 12, weight: .semibold))
                        .foregroundStyle(confirmRemove ? Theme.coral : Theme.muted)
                }
                .buttonStyle(.plain)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(.leading, 22)
    }

    private func change(_ edit: (inout Offer) -> Void) {
        guard var o = offers.offers.first(where: { $0.id == offer.id }) else { return }
        edit(&o)
        // Changed by hand: bringing the rate sheet in again won't overwrite it.
        o.fromRateSheet = false
        offers.update(o)
    }

    private func bind<T>(_ path: WritableKeyPath<Offer, T>) -> Binding<T> {
        Binding(get: { (offers.offers.first { $0.id == offer.id } ?? offer)[keyPath: path] },
                set: { v in change { $0[keyPath: path] = v } })
    }

    private func field<Content: View>(_ label: String, _ content: Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(Theme.font(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
            content
        }
    }
}

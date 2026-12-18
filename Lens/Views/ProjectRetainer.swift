import SwiftUI

/// An ongoing retainer on the project page: how often, the next session, what a round costs, what's come in
/// this round, and every finished round with its own price and payment.
struct ProjectRetainerCard: View {
    let project: Project
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var money: MoneyStore
    @State private var priceText = ""

    private var retainer: Retainer? { project.retainer }
    private var live: Bool { project.stage == .retainer }

    var body: some View {
        if let retainer {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    ColorLabel(live ? "Ongoing retainer" : "Retainer", ProjectStage.retainer.color)
                    Spacer(minLength: 8)
                    if live { RetainerBadge(retainer: retainer) }
                }
                if live { settings(retainer) }
                thisRound(retainer)
                history(retainer)
            }
            .panel(padding: 22)
            .accentBar(ProjectStage.retainer.color)
            .onAppear { priceText = project.roundPrice.map { format($0) } ?? "" }
            .onChange(of: project.roundPrice) { _, v in priceText = v.map { format($0) } ?? "" }
        }
    }

    // MARK: How often, when, how much

    private func settings(_ r: Retainer) -> some View {
        HStack(alignment: .center, spacing: 18) {
            Picker("How often", selection: Binding(get: { r.cadence }, set: { c in change { $0.makeRetainer(cadence: c) } })) {
                ForEach(RetainerCadence.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            DatePicker("Next session", selection: Binding(get: { r.nextSession ?? Date() },
                                                          set: { d in change { $0.makeRetainer(nextSession: d) } }),
                       displayedComponents: .date)
                .fixedSize()
            HStack(spacing: 6) {
                Text("Each round").font(Theme.font(size: 13)).foregroundStyle(Theme.text3)
                TextField("Price", text: $priceText, prompt: Text("$X"))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 90)
                    .onSubmit(savePrice)
            }
            Spacer(minLength: 0)
        }
        .font(Theme.font(size: 13))
    }

    private func savePrice() {
        let digits = priceText.filter { $0.isNumber || $0 == "." }
        guard let v = Double(digits), v > 0 else { return }
        change { $0.makeRetainer(roundPrice: v) }
    }

    // MARK: This round

    @ViewBuilder private func thisRound(_ r: Retainer) -> some View {
        if live {
            let paid = ProjectBooks.roundPaid(project, money: money)
            let price = project.roundPrice
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("This round").font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                    Text(roundLine(paid: paid, price: price))
                        .font(Theme.font(size: 13)).foregroundStyle(Theme.text3)
                }
                Spacer(minLength: 8)
                Button("Finish this round") {
                    change { $0.finishRound(paid: paid) }
                }
                .buttonStyle(PrimaryButtonStyle())
                .help("Keep this round in the history with its price and what was paid, and move the next session on one \(r.cadence == .monthly ? "month" : "quarter")")
            }
        }
    }

    private func roundLine(paid: Double, price: Double?) -> String {
        guard let price, price > 0 else { return paid > 0 ? "\(Money.short(paid)) in so far." : "Nothing paid yet." }
        if paid >= price - 0.5 { return "\(Money.short(price)), all paid." }
        if paid > 0.5 { return "\(Money.short(paid)) of \(Money.short(price)) paid." }
        return "\(Money.short(price)), not paid yet."
    }

    // MARK: Finished rounds

    @ViewBuilder private func history(_ r: Retainer) -> some View {
        let rounds = (r.rounds ?? []).reversed()
        if rounds.isEmpty {
            if live {
                Text("When a round is done, click Finish this round. It's kept here with its own price and payment.")
                    .font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Finished rounds").font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                ForEach(Array(rounds)) { round in
                    HStack(spacing: 10) {
                        Circle().fill(ProjectStage.retainer.color).frame(width: 7, height: 7)
                        Text(round.name).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text2)
                        Text("finished " + round.finished.formatted(.dateTime.month(.abbreviated).day()))
                            .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                        Spacer(minLength: 8)
                        Text(Self.money(round)).font(Theme.font(size: 13)).monospacedDigit()
                            .foregroundStyle(Self.short(round) ? Theme.coral : Theme.text2)
                    }
                }
            }
        }
    }

    /// "$X, all paid", "$Y of $X paid", "$Y paid".
    static func money(_ round: RetainerRound) -> String {
        let paid = round.paid ?? 0
        guard let price = round.price, price > 0 else { return paid > 0 ? "\(Money.short(paid)) paid" : "No price" }
        if paid >= price - 0.5 { return "\(Money.short(price)), all paid" }
        return "\(Money.short(paid)) of \(Money.short(price)) paid"
    }

    static func short(_ round: RetainerRound) -> Bool {
        guard let price = round.price, price > 0 else { return false }
        return (round.paid ?? 0) < price - 0.5
    }

    private func change(_ edit: (inout Project) -> Void) {
        guard var p = projects.project(id: project.id) else { return }
        edit(&p)
        projects.update(p)
    }

    private func format(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.2f", v) }
}

/// The small coloured badge a retainer wears on Projects at a glance, the Board and the project page:
/// "Quarterly retainer · next session Mar 2".
struct RetainerBadge: View {
    let retainer: Retainer
    /// On a coloured card (the lit client card): drawn in the card's ink instead of the retainer colour.
    var ink: Color? = nil
    var size: CGFloat = 12

    var body: some View {
        let tint = ink ?? ProjectStage.retainer.color
        HStack(spacing: 5) {
            Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: size - 1, weight: .bold))
            Text(retainer.line).lineLimit(1)
        }
        .font(Theme.font(size: size, weight: .semibold))
        .foregroundStyle(tint)
        .padding(.horizontal, 9).padding(.vertical, 3)
        .background(Capsule().fill(tint.opacity(0.14)))
        .help("Ongoing retainer: \(retainer.cadence.label.lowercased()), each round with its own price and payment")
    }
}

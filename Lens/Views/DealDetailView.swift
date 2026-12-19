import SwiftUI

/// One potential gig: the options and their live prices, the budget and workload the
/// proposal will show, what the user actually keeps, and the words of the pitch.
struct DealDetailView: View {
    @EnvironmentObject private var quotes: QuoteStore
    @EnvironmentObject private var deals: DealStore
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var people: PeopleStore
    @EnvironmentObject private var navigator: Navigator
    let dealID: UUID
    /// Shown inside its project's Quoting step: the project page has the name, the stage bar and the buttons.
    var embedded = false

    @State private var selectedOptionID: UUID?
    @State private var showStory = false
    @State private var showFollowUp = false
    @State private var showLost = false
    @State private var showWon = false
    @State private var confirmDelete = false

    private var deal: Deal? { deals.deal(id: dealID) }

    var body: some View {
        if embedded, let deal {
            quote(deal)
                .sheet(isPresented: $showStory) { StoryEditor(dealID: dealID) }
        } else if navigator.builderDealID == dealID {
            ProposalBuilderView(dealID: dealID)
        } else if let deal {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    Button {
                        navigator.dealID = nil
                    } label: {
                        Label("Pipeline", systemImage: "chevron.left")
                            .font(Theme.font(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.text3)
                    }
                    .buttonStyle(.plain)

                    header(deal)
                    actions(deal)
                    quote(deal)
                }
                .padding(40)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .sheet(isPresented: $showStory) { StoryEditor(dealID: dealID) }
            .sheet(isPresented: $showFollowUp) { FollowUpSheet(dealID: dealID) }
            .sheet(isPresented: $showLost) { LostSheet(dealID: dealID) }
            .sheet(isPresented: $showWon) { WonSheet(dealID: dealID) }
        }
    }

    /// The quote itself: checks, proposals, the options and their prices, the budget and workload, the pitch, the plan.
    private func quote(_ deal: Deal) -> some View {
        VStack(alignment: .leading, spacing: 26) {
            checks(deal)
            QuotesPanel(projectID: deal.projectID, dealID: deal.id, client: deal.client)
            optionsSection(deal)
            SimilarQuotesPanel(dealID: deal.id)
            if let option = selectedOption(deal), !option.isPackage, deals.estimate(option).hasPrice {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 18) {
                        budget(option).frame(minWidth: 380)
                        workload(option).frame(minWidth: 380)
                    }
                    VStack(alignment: .leading, spacing: 18) {
                        budget(option)
                        workload(option)
                    }
                }
            }
            storySection(deal)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 18) {
                    planColumn(deal).frame(minWidth: 380)
                    peopleColumn(deal).frame(minWidth: 380)
                }
                VStack(alignment: .leading, spacing: 18) {
                    planColumn(deal)
                    peopleColumn(deal)
                }
            }
        }
    }

    private func selectedOption(_ deal: Deal) -> ScopeOption? {
        deal.options.first { $0.id == selectedOptionID } ?? deal.chosenOption ?? deal.options.first
    }

    // MARK: - Header and actions

    private func header(_ deal: Deal) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(deal.client) · came in by \(deal.source.lowercased())")
                .font(Theme.font(size: 13, weight: .semibold))
                .foregroundStyle(Theme.muted)
            HStack(alignment: .firstTextBaseline) {
                Text(deal.title)
                    .font(Theme.font(size: 30, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 20)
                HeadlineNumber(text: deals.valueText(of: deal), size: 30)
            }
            HStack(spacing: 6) {
                ForEach([DealStage.inquiry, .proposalOut, .talking, deal.stage == .lost ? .lost : .won]) { stage in
                    Text(stage.label)
                        .font(Theme.font(size: 11, weight: .semibold))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(stage == deal.stage ? (stage == .lost ? Theme.coral.opacity(0.25) : Theme.teal.opacity(0.22)) : Theme.raised)
                        .foregroundStyle(stage == deal.stage ? Theme.text : (stage.rawValue < deal.stage.rawValue ? Theme.text3 : Theme.muted))
                        .clipShape(Capsule())
                }
                Spacer()
                Text(DealCard.nextMove(deal))
                    .font(Theme.font(size: 13))
                    .foregroundStyle(deal.isStale ? Theme.amber : Theme.muted)
            }
        }
    }

    private func actions(_ deal: Deal) -> some View {
        HStack(spacing: 10) {
            switch deal.stage {
            case .inquiry:
                Button("Quote sent") { deals.setStage(.proposalOut, for: deal, note: "Quote sent") }
                    .buttonStyle(SecondaryButtonStyle())
                    .help("Move this to Quote sent on Pipeline")
                Button("Book it…") { showWon = true }.buttonStyle(SecondaryButtonStyle())
                    .help("They said yes: make it a project")
            case .proposalOut, .talking:
                Button("Book it…") { showWon = true }.buttonStyle(PrimaryButtonStyle())
                    .help("They said yes: make it a project")
            case .won:
                if let id = deal.projectID {
                    Button("Open the project") { navigator.openProject(id) }.buttonStyle(PrimaryButtonStyle())
                }
            case .lost:
                Button("Reopen") { deals.setStage(.talking, for: deal, note: "Reopened") }.buttonStyle(SecondaryButtonStyle())
            }
            if quotes.uploadedProposal(dealID: deal.id, projectID: deal.projectID) != nil {
                // She has her own proposal: that's the one to open; building one in Lens is optional.
                Button("Open your proposal") { quotes.openProposal(for: deal, deals: deals, projects: projects) }
                    .buttonStyle(PrimaryButtonStyle())
                Button("Build one in Lens instead") { navigator.builderDealID = deal.id }
                    .buttonStyle(SecondaryButtonStyle())
            } else {
                Button("Build proposal · \(BuilderStep.progress(deal))/\(BuilderStep.allCases.count)") { navigator.builderDealID = deal.id }
                    .buttonStyle(deal.stage == .inquiry ? AnyButtonStyle(PrimaryButtonStyle()) : AnyButtonStyle(SecondaryButtonStyle()))
                Button("Preview proposal") { quotes.openProposal(for: deal, deals: deals, projects: projects) }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(deal.options.isEmpty)
            }
            if deal.stage.isOpen {
                Button("Log a follow-up") { showFollowUp = true }.buttonStyle(SecondaryButtonStyle())
                Button("Didn't book…") { showLost = true }.buttonStyle(SecondaryButtonStyle())
            }
            Button(confirmDelete ? "Delete for good?" : "Delete") {
                if confirmDelete {
                    deals.delete(deal)
                    navigator.dealID = nil
                } else {
                    confirmDelete = true
                }
            }
            .buttonStyle(SecondaryButtonStyle())
            .foregroundStyle(confirmDelete ? Theme.coral : Theme.text2)
            .help("Remove this inquiry from Lens. Its emails stay in Gmail.")
            Spacer()
        }
    }

    @ViewBuilder
    private func checks(_ deal: Deal) -> some View {
        let found = deal.options.flatMap { option in deals.estimate(option).checks.map { "\(option.name): \($0)" } }
        if !found.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ColorLabel("Worth a second look", Theme.amber)
                ForEach(found, id: \.self) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Circle().fill(Theme.amber).frame(width: 6, height: 6)
                        Text(line).font(Theme.font(size: 13)).foregroundStyle(Theme.text2)
                    }
                }
            }
            .panel(padding: 18)
            .accentBar(Theme.amber)
        }
    }

    // MARK: - Options

    private func optionsSection(_ deal: Deal) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                ColorLabel(deal.options.count > 1 ? "Options · \(deal.options.count)" : "Scope", Palette.blue)
                Spacer()
                if deal.options.count == 1 && !deal.options[0].isPackage {
                    Button("Offer three options") {
                        var d = deal
                        d.options = d.options[0].threeWays()
                        selectedOptionID = d.options.first?.id
                        deals.update(d)
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
                AddOptionMenu(dealID: deal.id) { selectedOptionID = $0 }
            }
            if deal.options.isEmpty {
                Text("No options yet. Add one from your offers, or pick a size of job: an hour or two, a half day, a full day, a finished film, or edited images and B-roll only. Nothing gets a price until you pick one.")
                    .font(Theme.font(size: 14)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true).panel()
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(deal.options) { option in
                        OptionColumn(dealID: deal.id, optionID: option.id,
                                     isSelected: selectedOption(deal)?.id == option.id,
                                     isChosen: deal.chosenOptionID == option.id,
                                     canRemove: true) {
                            selectedOptionID = option.id
                        }
                    }
                }
            }
        }
    }

    // MARK: - Budget and workload

    private func budget(_ option: ScopeOption) -> some View {
        let est = deals.estimate(option)
        return VStack(alignment: .leading, spacing: 12) {
            ColorLabel("Budget · \(option.name)", Palette.lime)
            VStack(spacing: 0) {
                ForEach(est.clientLines) { line in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(line.category).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                            if !line.detail.isEmpty {
                                Text(line.detail).font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                            }
                        }
                        Spacer()
                        // Emma can type the amount for any line; the total follows.
                        TextField(Money.string(line.amount), text: Binding(
                            get: { option.lineSet?[line.category].map { String(Int($0.rounded())) } ?? String(Int(line.amount.rounded())) },
                            set: { text in
                                let digits = text.filter(\.isNumber)
                                setLine(option, line.category, digits.isEmpty ? nil : Double(digits))
                            }))
                            .textFieldStyle(.roundedBorder).frame(width: 90).multilineTextAlignment(.trailing)
                    }
                    .padding(.vertical, 8)
                    Divider().overlay(Theme.lineSoft)
                }
                if !(option.lineSet ?? [:]).isEmpty {
                    Button("Use my rates again") { clearLines(option) }
                        .buttonStyle(.link).font(Theme.font(size: 12)).padding(.top, 4)
                }
                if est.travelAllowance > 0 {
                    row("Travel allowance", Money.string(est.travelAllowance))
                    Divider().overlay(Theme.lineSoft)
                }
                row("Total to the client", Money.string(est.total), bold: true)
            }
            VStack(alignment: .leading, spacing: 6) {
                ColorLabel("What you keep", Palette.lime)
                row("Collaborators", "−\(Money.string(est.collaboratorCost))")
                row("Drives, music, gear, assistant", "−\(Money.string(est.hardCosts))")
                if est.handOffCost > 0 {
                    row("Handed-off work (\(Int(est.handOffHours.rounded())) h)", "−\(Money.string(est.handOffCost))")
                }
                row("Your take-home", Money.string(est.takeHome), bold: true)
                if est.handOffCost > 0 {
                    Text("You net \(Money.string(est.handOffMargin)) on handed-off work without doing the hours yourself.")
                        .font(Theme.font(size: 12)).foregroundStyle(Theme.teal)
                }
                HStack {
                    Text("About \(Int(est.emmaHours.rounded())) of your hours")
                        .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                    Spacer()
                    Text("\(Money.string(est.takeHomePerHour))/hr")
                        .font(Theme.font(size: 15, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(est.takeHomePerHour >= deals.rates.targetHourly ? Theme.teal : Theme.amber)
                }
            }
            .padding(.top, 6)
        }
        .panel()
        .accentBar(Palette.lime)
    }

    /// Emma typed an amount for a budget line: it replaces Lens's number, and the price follows the lines.
    private func setLine(_ option: ScopeOption, _ category: String, _ amount: Double?) {
        guard var d = deals.deal(id: dealID), let i = d.options.firstIndex(where: { $0.id == option.id }) else { return }
        var lines = d.options[i].lineSet ?? [:]
        lines[category] = amount
        d.options[i].lineSet = lines.isEmpty ? nil : lines
        d.options[i].quote = nil
        deals.update(d)
    }

    private func clearLines(_ option: ScopeOption) {
        guard var d = deals.deal(id: dealID), let i = d.options.firstIndex(where: { $0.id == option.id }) else { return }
        d.options[i].lineSet = nil
        deals.update(d)
    }

    private func row(_ label: String, _ value: String, bold: Bool = false) -> some View {
        HStack {
            Text(label).font(Theme.font(size: 13, weight: bold ? .semibold : .regular)).foregroundStyle(bold ? Theme.text : Theme.text3)
            Spacer()
            Text(value).font(Theme.font(size: 13, weight: bold ? .semibold : .regular)).monospacedDigit().foregroundStyle(Theme.text)
        }
        .padding(.vertical, 6)
    }

    private func workload(_ option: ScopeOption) -> some View {
        let est = deals.estimate(option)
        return VStack(alignment: .leading, spacing: 12) {
            ColorLabel("Workload · \(option.name)", Palette.gold)
            VStack(spacing: 0) {
                ForEach(est.workload) { item in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.label).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                            Text(item.detail).font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        Text("\(item.hoursText) h").font(Theme.font(size: 13)).monospacedDigit().foregroundStyle(Theme.text2)
                    }
                    .padding(.vertical, 8)
                    Divider().overlay(Theme.lineSoft)
                }
                row("Combined team hours", "\(Estimate.range(est.teamHoursLow, est.teamHoursHigh)) h", bold: true)
            }
            Text("Worked out from your rates and the hours you typed on the option. Change the hours there and this follows.")
                .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
        }
        .panel()
        .accentBar(Palette.gold)
    }

    // MARK: - Story

    private func storySection(_ deal: Deal) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                ColorLabel("The pitch", Palette.violet)
                Spacer()
                Button("Draft from call notes") {}
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(true)
                    .help("Needs the home server: the local AI drafts these words from the inquiry and call notes")
                Button(deal.story.isEmpty ? "Write it" : "Edit words") { showStory = true }
                    .buttonStyle(SecondaryButtonStyle())
            }
            if deal.story.isEmpty {
                Text("No words yet. The proposal will use the job title as its headline until you add some.")
                    .font(Theme.font(size: 14)).foregroundStyle(Theme.muted)
            } else {
                Text(deal.story.headline)
                    .font(Theme.font(size: 22, weight: .semibold))
                    .foregroundStyle(Theme.text)
                if !deal.story.logline.isEmpty {
                    Text(deal.story.logline).font(Theme.font(size: 14)).foregroundStyle(Theme.text3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(alignment: .top, spacing: 12) {
                    ForEach(deal.story.pillars) { pillar in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(pillar.title).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                            Text(pillar.text).font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                                .lineLimit(4)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .background(Theme.raised)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
        }
        .panel()
        .accentBar(Palette.violet)
    }

    // MARK: - Plan and people

    private func planColumn(_ deal: Deal) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            if !deal.milestones.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ColorLabel("Timeline", Palette.orchid)
                    ForEach(deal.milestones) { m in
                        HStack {
                            Text(m.phase).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                            Spacer()
                            Text(m.when).font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
                        }
                    }
                }
                .panel()
                .accentBar(Palette.orchid)
            }
            if !deal.nextSteps.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ColorLabel("Next steps", Palette.mint)
                    ForEach(deal.nextSteps) { step in
                        Button {
                            var d = deal
                            if let i = d.nextSteps.firstIndex(where: { $0.id == step.id }) {
                                d.nextSteps[i].done.toggle()
                                if d.nextSteps[i].done { d.events.append(ProjectEvent(text: "Done: \(step.text)")) }
                                deals.update(d)
                            }
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Image(systemName: step.done ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(step.done ? Theme.teal : Theme.muted)
                                Text(step.text).font(Theme.font(size: 13))
                                    .foregroundStyle(step.done ? Theme.muted : Theme.text2)
                                    .strikethrough(step.done)
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .panel()
                .accentBar(Palette.mint)
            }
            VStack(alignment: .leading, spacing: 10) {
                ColorLabel("The story so far", Palette.slate)
                ForEach(deal.events.reversed()) { event in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(event.date.formatted(.dateTime.month(.abbreviated).day()))
                            .font(Theme.font(size: 12)).foregroundStyle(Theme.muted).frame(width: 52, alignment: .leading)
                        Text(event.text).font(Theme.font(size: 13)).foregroundStyle(Theme.text2)
                    }
                }
            }
            .panel()
            .accentBar(Palette.slate)
        }
    }

    private func peopleColumn(_ deal: Deal) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                ColorLabel("Details", Palette.sand)
                if !deal.contacts.isEmpty {
                    ForEach(deal.contacts) { c in
                        HStack(alignment: .firstTextBaseline) {
                            Text(c.name).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                            Text(c.role).font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                            Spacer()
                            if !c.email.isEmpty { Text(c.email).font(Theme.font(size: 12)).foregroundStyle(Theme.text3) }
                        }
                    }
                }
                if !deal.location.isEmpty { detail("Where", deal.location) }
                if let date = deal.eventDate { detail("When", date.formatted(date: .abbreviated, time: .omitted)) }
                if !deal.budgetHint.isEmpty { detail("Budget they mentioned", deal.budgetHint) }
                ForEach(deal.originalLinks, id: \.self) { link in
                    if let url = URL(string: link) {
                        Link("Original deck ↗", destination: url).font(Theme.font(size: 13))
                    }
                }
            }
            .panel()
            .accentBar(Palette.sand)
            if !people.people(onDeal: deal.id).isEmpty {
                PeoplePanel(target: .deal(deal.id))
            }
            if let notes = deal.meetingNotes, !notes.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ColorLabel("Meeting notes · \(notes.count)", Palette.violet)
                    MeetingNotesList(notes: notes)
                }
                .panel()
                .accentBar(Palette.violet)
            }
            if let emails = deal.emails, !emails.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ColorLabel("Emails · \(emails.count)", Palette.blue)
                    EmailThreadsList(threads: emails)
                }
                .panel()
                .accentBar(Palette.blue)
            }
            if !deal.callNotes.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ColorLabel("Notes", Palette.rose)
                    Text(deal.callNotes).font(Theme.font(size: 13)).foregroundStyle(Theme.text2)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .panel()
                .accentBar(Palette.rose)
            }
        }
    }

    private func detail(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(Theme.font(size: 12)).foregroundStyle(Theme.muted).frame(width: 140, alignment: .leading)
            Text(value).font(Theme.font(size: 13)).foregroundStyle(Theme.text2)
            Spacer()
        }
    }
}

// MARK: - One option's dials and live price

struct OptionColumn: View {
    @EnvironmentObject private var deals: DealStore
    @ObservedObject private var offers = OfferStore.shared
    @State private var pricing = false
    let dealID: UUID
    let optionID: UUID
    let isSelected: Bool
    let isChosen: Bool
    let canRemove: Bool
    let onSelect: () -> Void

    private var option: ScopeOption? { deals.deal(id: dealID)?.options.first { $0.id == optionID } }

    var body: some View {
        if let option {
            let est = deals.estimate(option)
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        TextField("Name", text: bind(\.name))
                            .textFieldStyle(.plain)
                            .font(Theme.font(size: 15, weight: .bold))
                        TextField("Tagline", text: bind(\.tagline))
                            .textFieldStyle(.plain)
                            .font(Theme.font(size: 12))
                            .foregroundStyle(Theme.muted)
                    }
                    if isChosen {
                        Text("Chosen").font(Theme.font(size: 10, weight: .bold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Theme.teal.opacity(0.25)).clipShape(Capsule())
                    }
                    if canRemove {
                        Button {
                            deals.removeOption(optionID, from: dealID)
                        } label: { Image(systemName: "xmark").font(Theme.font(size: 10)) }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.muted)
                        .help("Remove this option")
                    }
                }

                if option.isPackage {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("What's included").font(Theme.font(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                        TextField("One item per line", text: Binding(
                            get: { (option.includes ?? []).joined(separator: "\n") },
                            set: { text in update { $0.includes = text.components(separatedBy: "\n") } }), axis: .vertical)
                            .textFieldStyle(.roundedBorder).lineLimit(3...12)
                            .font(Theme.font(size: 12))
                        Text("One item per line. This is what the proposal lists.").font(Theme.font(size: 10)).foregroundStyle(Theme.muted)
                    }
                    VStack(spacing: 6) {
                        Dial("Hours on site", bind(\.hourCount), 0...40)
                        Dial("Half days", bind(\.halfDayCount), 0...20)
                        Dial("Full days", bind(\.localDays), 0...30)
                        Dial("Crew beside you", bind(\.localCrew), 0...6)
                    }
                } else {
                VStack(spacing: 6) {
                    Dial("Local days", bind(\.localDays), 0...30)
                    Dial("Local half days", bind(\.halfDayCount), 0...20)
                    Dial("Hours of filming", bind(\.hourCount), 0...40)
                    Dial("Out-of-state days", bind(\.travelDays), 0...10)
                    Dial("Crew beside you", bind(\.localCrew), 0...6)
                    Dial("Cameras", bind(\.cameraCount), 1...6)
                    Dial("Interviewees", bind(\.interviewees), 0...20)
                    if !option.footageOnly {
                        Dial("Film minutes", bind(\.filmMinutes), 1...60)
                        Dial("Revision rounds", bind(\.revisionRounds), 0...6)
                    }
                }
                Toggle(isOn: bind(\.footageOnly)) {
                    Text("Edited images and B-roll only, no final film").font(Theme.font(size: 12)).foregroundStyle(Theme.text2)
                }
                .toggleStyle(.checkbox)
                .help("For shoots where you deliver edited photos and B-roll clips without editing a finished film")

                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Extra.allCases) { extra in
                        Toggle(isOn: Binding(
                            get: { option.extras.contains(extra) },
                            set: { on in
                                update { o in
                                    if on { o.extras.append(extra) } else { o.extras.removeAll { $0 == extra } }
                                    o.extras = Extra.allCases.filter(o.extras.contains)
                                }
                            })) {
                            Text(extra.shortLabel).font(Theme.font(size: 12)).foregroundStyle(Theme.text3)
                        }
                        .toggleStyle(.checkbox)
                    }
                    if !option.clientTakesOn.isEmpty {
                        Text("Client takes on \(option.clientTakesOn.count) planning tasks")
                            .font(Theme.font(size: 12)).foregroundStyle(Theme.muted).padding(.top, 4)
                    }
                    Text("Hand off").font(Theme.font(size: 11, weight: .semibold)).foregroundStyle(Theme.muted).padding(.top, 6)
                    HStack(spacing: 6) {
                        ForEach(WorkType.allCases) { work in
                            let on = option.handedOff.contains(work)
                            Button {
                                update { o in
                                    var set = o.handedOff
                                    if on { set.remove(work) } else { set.insert(work) }
                                    o.handOff = WorkType.allCases.filter(set.contains)
                                }
                            } label: {
                                Text(work.shortLabel)
                                    .font(Theme.font(size: 10, weight: .semibold))
                                    .lineLimit(1)
                                    .fixedSize()
                                    .padding(.horizontal, 6).padding(.vertical, 3)
                                    .background(on ? Theme.teal.opacity(0.25) : Theme.raised)
                                    .foregroundStyle(on ? Theme.text : Theme.muted)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .help(on ? "Someone cheaper does the \(work.label.lowercased()); you keep the difference" : "You do the \(work.label.lowercased()) yourself")
                        }
                    }
                    if option.travelDays > 0 {
                        HStack {
                            Text("Travel allowance").font(Theme.font(size: 12)).foregroundStyle(Theme.text3)
                            Spacer()
                            TextField("0", value: bind(\.travelAllowance), format: .number)
                                .textFieldStyle(.roundedBorder).frame(width: 80).multilineTextAlignment(.trailing)
                        }
                        .padding(.top, 4)
                    }
                }

                // Emma's own hours and costs for this job. Empty = worked out from her rates.
                VStack(alignment: .leading, spacing: 5) {
                    Text("Your rates for this job").font(Theme.font(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                    ownNumber("Day rate ($)", \.dayRateSet, auto: deals.rates.emmaDayRate)
                    ownNumber("Half day rate ($)", \.halfDayRateSet, auto: deals.rates.halfDay)
                    ownNumber("Hourly rate ($)", \.hourRateSet, auto: deals.rates.shootHourly)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("Your hours for this job").font(Theme.font(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                    ownNumber("Planning hours", \.planningHoursSet, auto: est.planningHours)
                    ownNumber(option.footageOnly ? "Editing images + B-roll hours" : "Editing hours", \.editHoursSet, auto: est.editHours)
                    ownNumber("Media + backup hours", \.mediaHoursSet, auto: est.mediaHours)
                    ownNumber("Gear and costs ($)", \.gearCostSet, auto: est.gearCost)
                    Text("Leave a box empty and Lens works it out from your rates.")
                        .font(Theme.font(size: 10)).foregroundStyle(Theme.muted)
                }
                }

                Divider().overlay(Theme.line)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Price").font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                        Spacer()
                        TextField("Type a price", text: quoteText)
                            .textFieldStyle(.roundedBorder).frame(width: 110).multilineTextAlignment(.trailing)
                    }
                    if est.hasPrice {
                        HeadlineNumber(text: Money.string(est.total), size: 26)
                        if let from = option.priceFrom {
                            Text(from == "package" ? "Your package price" : from == "calculator" ? "Picked in the pricing chat" : "Your price")
                                .font(Theme.font(size: 11)).foregroundStyle(Theme.muted)
                        }
                    } else {
                        Text("No price yet").font(Theme.font(size: 18, weight: .semibold)).foregroundStyle(Theme.text3)
                        Text("Lens never fills one in. Pick yours:").font(Theme.font(size: 11)).foregroundStyle(Theme.muted)
                    }
                    if let offer = packageOffer, let price = offer.price, option.quote != price {
                        Button("Use package price \(offer.priceText)") {
                            update { $0.quote = price; $0.priceFrom = "package" }
                        }
                        .buttonStyle(SecondaryButtonStyle())
                    }
                    Button("Work out a price with Lens") { pricing = true }
                        .buttonStyle(SecondaryButtonStyle())
                        .help("Lens asks what it needs to know, checks going rates online and your past quotes, then suggests low, fair and high. You pick.")
                    if !option.isPackage, est.calculated > 0 {
                        Text("Day-rate math, a guide only: \(Money.string(est.calculated))")
                            .font(Theme.font(size: 11)).foregroundStyle(Theme.muted)
                    }
                    if est.travelAllowance > 0 {
                        Text("incl. \(Money.string(est.travelAllowance)) travel").font(Theme.font(size: 11)).foregroundStyle(Theme.muted)
                    }
                    if est.hasPrice {
                        HStack {
                            Text("You keep").font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                            Spacer()
                            Text("\(Money.short(est.takeHome)) · \(Money.string(est.takeHomePerHour))/hr")
                                .font(Theme.font(size: 12, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(est.takeHomePerHour >= deals.rates.targetHourly ? Theme.teal : Theme.amber)
                        }
                    }
                }
            }
            .padding(16)
            .frame(width: 236, alignment: .topLeading)
            .background(Theme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(isSelected ? Theme.teal.opacity(0.7) : Theme.line, lineWidth: isSelected ? 1.5 : 1))
            .contentShape(Rectangle())
            .onTapGesture(perform: onSelect)
            .sheet(isPresented: $pricing) { PricingChatSheet(dealID: dealID, optionID: optionID) }
        }
    }

    /// The offer this option started from, when it's still in her offers.
    private var packageOffer: Offer? {
        guard let name = option?.offerName else { return nil }
        return offers.offers.first { $0.name == name }
    }

    private func update(_ change: (inout ScopeOption) -> Void) {
        guard var d = deals.deal(id: dealID), let i = d.options.firstIndex(where: { $0.id == optionID }) else { return }
        change(&d.options[i])
        // She typed a price on the option: a price she cleared earlier comes back as this one.
        if d.options[i].quote != nil { d.noPrice = nil }
        deals.update(d)
    }

    private func bind<T>(_ path: WritableKeyPath<ScopeOption, T>) -> Binding<T> {
        // The option can vanish mid-update (removed, or replaced by "Offer three options"),
        // so reads fall back to a placeholder instead of force-unwrapping.
        Binding(get: { (option ?? ScopeOption.starter())[keyPath: path] },
                set: { value in update { $0[keyPath: path] = value } })
    }

    /// One of Emma's own numbers: shows what Lens would use as the placeholder, and her number once typed.
    private func ownNumber(_ label: String, _ path: WritableKeyPath<ScopeOption, Double?>, auto: Double) -> some View {
        HStack {
            Text(label).font(Theme.font(size: 12)).foregroundStyle(Theme.text3)
            Spacer()
            TextField(String(Int(auto.rounded())), text: Binding(
                get: { option?[keyPath: path].map { String(Int($0.rounded())) } ?? "" },
                set: { text in
                    let digits = text.filter { $0.isNumber || $0 == "." }
                    update { $0[keyPath: path] = digits.isEmpty ? nil : Double(digits) }
                }))
                .textFieldStyle(.roundedBorder).frame(width: 64).multilineTextAlignment(.trailing)
        }
    }

    private var quoteText: Binding<String> {
        Binding(
            get: { option?.quote.map { String(Int($0)) } ?? "" },
            set: { text in
                let digits = text.filter(\.isNumber)
                update {
                    $0.quote = digits.isEmpty ? nil : Double(digits)
                    $0.priceFrom = digits.isEmpty ? nil : "typed"
                }
            })
    }
}

struct Dial: View {
    let label: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step = 1

    init(_ label: String, _ value: Binding<Int>, _ range: ClosedRange<Int>, step: Int = 1) {
        self.label = label
        self._value = value
        self.range = range
        self.step = step
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(label).font(Theme.font(size: 12)).foregroundStyle(Theme.text3)
            Spacer()
            stepButton("minus", enabled: value > range.lowerBound) { value = max(range.lowerBound, value - step) }
            Text("\(value)")
                .font(Theme.font(size: 13, weight: .semibold)).monospacedDigit()
                .foregroundStyle(Theme.text)
                .frame(minWidth: 20)
            stepButton("plus", enabled: value < range.upperBound) { value = min(range.upperBound, value + step) }
        }
    }

    private func stepButton(_ icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(Theme.font(size: 9, weight: .bold))
                .frame(width: 20, height: 20)
                .background(Theme.raised)
                .clipShape(RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? Theme.text2 : Theme.track)
        .disabled(!enabled)
    }
}

// MARK: - Sheets

struct StoryEditor: View {
    @EnvironmentObject private var deals: DealStore
    @Environment(\.dismiss) private var dismiss
    let dealID: UUID
    @State private var story = ProposalStory()
    @State private var why = ""
    @State private var feelings = ""
    @State private var pillars = ""
    @State private var choices = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("The pitch").font(Theme.font(size: 20, weight: .bold))
            Text("Paragraphs are separated by a blank line. For pillars and choices, start each paragraph with its title followed by a colon.")
                .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
            Form {
                TextField("Headline", text: $story.headline)
                TextField("One-line pitch", text: $story.logline, axis: .vertical).lineLimit(2...4)
                TextField("Callout", text: $story.callout, axis: .vertical).lineLimit(2...4)
                TextField("“Why this matters” title", text: $story.whyTitle)
                TextField("Why this matters", text: $why, axis: .vertical).lineLimit(4...10)
                TextField("What viewers should feel (one per line)", text: $feelings, axis: .vertical).lineLimit(2...5)
                TextField("Creative approach title", text: $story.approachTitle)
                TextField("Pillars", text: $pillars, axis: .vertical).lineLimit(4...10)
                TextField("Choices to make together", text: $choices, axis: .vertical).lineLimit(4...10)
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle())
                Button("Save") {
                    guard var d = deals.deal(id: dealID) else { return }
                    story.why = paragraphs(why)
                    story.feelings = feelings.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    story.pillars = points(pillars)
                    story.choices = points(choices)
                    d.story = story
                    deals.update(d)
                    dismiss()
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        }
        .padding(24)
        .frame(width: 640, height: 720)
        .onAppear {
            guard let d = deals.deal(id: dealID) else { return }
            story = d.story
            why = d.story.why.joined(separator: "\n\n")
            feelings = d.story.feelings.joined(separator: "\n")
            pillars = d.story.pillars.map { "\($0.title): \($0.text)" }.joined(separator: "\n\n")
            choices = d.story.choices.map { "\($0.title): \($0.text)" }.joined(separator: "\n\n")
        }
    }

    private func paragraphs(_ text: String) -> [String] {
        text.components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private func points(_ text: String) -> [Point] {
        paragraphs(text).map { para in
            if let colon = para.firstIndex(of: ":") {
                return Point(title: String(para[..<colon]).trimmingCharacters(in: .whitespaces),
                             text: String(para[para.index(after: colon)...]).trimmingCharacters(in: .whitespaces))
            }
            return Point(title: para, text: "")
        }
    }
}

struct FollowUpSheet: View {
    @EnvironmentObject private var deals: DealStore
    @Environment(\.dismiss) private var dismiss
    let dealID: UUID
    @State private var text = "Followed up by email"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Log a follow-up").font(Theme.font(size: 18, weight: .bold))
            TextField("What happened", text: $text, axis: .vertical).lineLimit(2...5).textFieldStyle(.roundedBorder)
            Text("This only notes what happened. When a quote goes quiet, Lens writes the follow-up for you in Outreach.")
                .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle())
                Button("Log it") {
                    if let d = deals.deal(id: dealID) { deals.logTouch(text, for: d) }
                    dismiss()
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        }
        .padding(24).frame(width: 420)
    }
}

struct LostSheet: View {
    @EnvironmentObject private var deals: DealStore
    @EnvironmentObject private var projects: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let dealID: UUID
    @State private var reason = "Went with someone cheaper"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Didn't book").font(Theme.font(size: 18, weight: .bold))
            Picker("Why", selection: $reason) {
                ForEach(["Went with someone cheaper", "Budget fell through", "Dates didn't work", "Went quiet", "Not a fit"], id: \.self) { Text($0) }
            }
            Text("Reasons add up over time and show which jobs and prices you tend to win.")
                .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle())
                Button("Didn't book") {
                    if let d = deals.deal(id: dealID) { deals.markLost(d, reason: reason, projects: projects) }
                    dismiss()
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        }
        .padding(24).frame(width: 420)
    }
}

struct WonSheet: View {
    /// A project Emma made herself for the same job: same name, or the same client.
    static func sameJob(_ p: Project, _ deal: Deal) -> Bool {
        guard p.stage != .archived else { return false }
        let title: String = deal.title.lowercased()
        let client: String = deal.client.lowercased()
        let name: String = p.name.lowercased()
        if name == title { return true }
        if !client.isEmpty && p.client.lowercased() == client { return true }
        if !title.isEmpty && name.contains(title) { return true }
        return !name.isEmpty && title.contains(name)
    }

    @EnvironmentObject private var deals: DealStore
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var navigator: Navigator
    @Environment(\.dismiss) private var dismiss
    let dealID: UUID
    @State private var optionID: UUID?
    /// nil = make a new project; otherwise the project Emma already made for this job.
    @State private var existingProjectID: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Mark as booked").font(Theme.font(size: 18, weight: .bold))
            if let deal = deals.deal(id: dealID) {
                Text("Which option did they pick?").font(Theme.font(size: 13)).foregroundStyle(Theme.text3)
                ForEach(deal.options) { option in
                    Button {
                        optionID = option.id
                    } label: {
                        HStack {
                            Image(systemName: optionID == option.id ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(optionID == option.id ? Theme.teal : Theme.muted)
                            Text("\(option.name) · \(option.tagline)").font(Theme.font(size: 14))
                            Spacer()
                            Text(deals.estimate(option).hasPrice ? Money.string(deals.estimate(option).total) : "No price yet").monospacedDigit()
                        }
                        .padding(10)
                        .background(Theme.raised)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                let own = deal.projectID.flatMap { projects.project(id: $0) }
                let open = projects.projects.filter { $0.stage != .archived && $0.id != own?.id }
                if !open.isEmpty {
                    // Usually it's this project; she can pick another if she'd already made one for the same job.
                    Picker("Project", selection: $existingProjectID) {
                        Text(own == nil ? "Make a new project" : "This project").tag(own?.id)
                        ForEach(open) { p in Text("Use \(p.name)").tag(UUID?.some(p.id)) }
                    }
                }
                Text(existingProjectID == own?.id
                     ? "It moves on to Planning with this option's price."
                     : existingProjectID == nil
                     ? "This creates the project at Planning, with the emails, call notes, people and price."
                     : "This books it into that project and brings its emails, call notes, people and price with it.")
                    .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle())
                    Button("Mark as booked") {
                        guard let option = deal.options.first(where: { $0.id == optionID }) else { return }
                        if let existing = existingProjectID {
                            deals.link(deal, to: existing, option: option, projects: projects)
                            dismiss()
                            navigator.openProject(existing)
                        } else {
                            let projectID = deals.markWon(deal, option: option, projects: projects)
                            dismiss()
                            navigator.openProject(projectID)
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(optionID == nil)
                }
                .onAppear {
                    optionID = deal.chosenOptionID ?? (deal.options.count == 1 ? deal.options.first?.id : nil)
                    // Its own project; or, for an older deal without one, a project Emma already made for this job.
                    existingProjectID = deal.projectID ?? projects.projects.first(where: { Self.sameJob($0, deal) })?.id
                }
            }
        }
        .padding(24).frame(width: 460)
    }
}


/// Lets a button switch between the primary and secondary look.
struct AnyButtonStyle: ButtonStyle {
    private let make: (Configuration) -> AnyView
    init<S: ButtonStyle>(_ style: S) { make = { AnyView(style.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}

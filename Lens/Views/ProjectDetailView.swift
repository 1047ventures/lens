import SwiftUI
import AppKit

/// One project's page. At the top: where it is (the stage card, with the one button that moves it on),
/// the money and what she's handing over. Underneath: everything that happened, as a timeline.
/// Everything adds tabs for people, calls, emails, files, hours and money, and each step's own page.
struct ProjectDetailView: View {
    let project: Project
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var deals: DealStore
    @EnvironmentObject private var zoom: ZoomNotes
    @State private var place: ProjectPlace = .tab(.timeline)
    @EnvironmentObject private var viewModel: ScanViewModel
    @EnvironmentObject private var navigator: Navigator
    @EnvironmentObject private var money: MoneyStore
    @State private var editing = false
    @State private var moving = false
    @EnvironmentObject private var appearance: Appearance
    @State private var addingPerson = false
    @EnvironmentObject private var quotes: QuoteStore
    @State private var showWon = false
    @State private var showLost = false
    @State private var showFollowUp = false
    @State private var reflecting = false
    /// Lens asking once, as the project wraps up: "How did it go?"
    @State private var askingHowItWent = false
    /// The simple page shows the timeline, or her notes.
    @State private var simpleNotes = false
    /// The step she clicked on the simple page's stage card, to peek at what happened in it.
    @State private var simplePeek: ProjectStage?
    /// The page's width, so the stage, money and deliverables cards sit side by side when there's room.
    @State private var pageWidth: CGFloat = 1300
    /// The quote behind this project, when it has one (every inquiry does).
    private var quote: Deal? { deals.quote(for: project) }

    @ObservedObject private var index = LibraryIndex.shared
    @ObservedObject private var links = LibraryLinks.shared
    @ObservedObject private var catalog = DriveCatalog.shared
    private var books: ProjectBooks { ProjectBooks.make(project, money: money, deals: deals) }

    var body: some View {
        Group {
            if let quote, navigator.builderDealID == quote.id {
                ProposalBuilderView(dealID: quote.id)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        topBar
                        header
                        topRow
                        PastLessonsCard(project: project)
                        if appearance.simple { simpleBelow } else { everythingBelow }
                    }
                    .padding(.horizontal, 44)
                    .padding(.vertical, 30)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .readWidth($pageWidth)
                }
            }
        }
        .sheet(isPresented: $showWon) { if let quote { WonSheet(dealID: quote.id) } }
        .sheet(isPresented: $showLost) { if let quote { LostSheet(dealID: quote.id) } }
        .sheet(isPresented: $showFollowUp) { if let quote { FollowUpSheet(dealID: quote.id) } }
        .sheet(isPresented: $reflecting) { ReflectionSheet(project: project) }
        .sheet(isPresented: $askingHowItWent) { ReflectionSheet(project: project, asking: true) }
        .sheet(isPresented: $editing) { ProjectEditor(initial: project) { projects.update($0) } }
        .sheet(isPresented: $addingPerson) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Who's on it").font(Theme.display(size: 22)).foregroundStyle(Theme.text)
                ScrollView { ProjectPeopleTab(project: project) }
                HStack { Spacer(); Button("Done") { addingPerson = false }.buttonStyle(PrimaryButtonStyle()) }
            }
            .padding(24)
            .frame(width: 640, height: 520)
        }
        // Back where she left this project, even after visiting another section; a project she
        // hasn't opened yet starts on its timeline.
        .onAppear {
            place = navigator.projectTabs[project.id] ?? .tab(.timeline)
            askHowItWentIfJustFinished()
        }
        .onChange(of: project.id) { _, id in
            simplePeek = nil
            simpleNotes = false
            place = navigator.projectTabs[id] ?? .tab(.timeline)
            askHowItWentIfJustFinished()
        }
        .onChange(of: place) { _, now in navigator.projectTabs[project.id] = now }
        // When she moves the project on, follow it if she was looking at the step it left.
        .onChange(of: project.stage) { old, new in
            if place == .stage(old) { place = .stage(new) }
            if simplePeek == new { simplePeek = nil }
            if new.order > old.order { askHowItWentIfJustFinished() }
        }
    }

    /// When a project has just reached Wrapping up or Past projects, Lens asks once how it went.
    /// Not for one that didn't go through, one she already wrote about, or one that got there a while ago.
    private func askHowItWentIfJustFinished() {
        guard let p = projects.project(id: project.id), p.stage == .paid || p.stage == .archived,
              p.howItWentAsked != true, (p.reflection ?? "").isEmpty,
              p.didntHappen != true, !deals.didntBook(p) else { return }
        let arrived = p.events.last { $0.text.contains(ProjectStage.paid.label) || $0.text.contains(ProjectStage.archived.label) }?.date
        guard let arrived, Date().timeIntervalSince(arrived) < 14 * 86_400 else { return }
        var asked = p
        asked.howItWentAsked = true
        projects.update(asked)
        // Let the move finish on screen first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { askingHowItWent = true }
    }

    // MARK: - Top: back, Ask Lens, Edit

    private var topBar: some View {
        HStack(spacing: 18) {
            BackLink(fallback: "All projects") { navigator.projectID = nil; navigator.clientKey = nil }
            clientLink
            Spacer(minLength: 12)
            Button {
                navigator.askDraft = "How's \(project.name) going? What should I do next?"
                navigator.askOpen = true
            } label: {
                Label("Ask Lens about this", systemImage: "sparkles")
            }
            .buttonStyle(SecondaryButtonStyle())
            .help("Ask Lens anything about this project: how it's going, what's next, what the client said")
            Menu {
                Button("Edit details…") { editing = true }
                Button(project.reflection?.isEmpty == false ? "Change how it went…" : "Notes on how it went…") { reflecting = true }
                Divider()
                ProjectMoveItems(project: project)
            } label: {
                Text("Edit").font(Theme.font(size: 13, weight: .bold))
            }
            .menuStyle(.button)
            .fixedSize()
            .help("Change the name, client, place or price, move it to another step, or delete it")
        }
    }

    /// The way to everything with this project's client, unless that's where she just came from.
    @ViewBuilder private var clientLink: some View {
        let key = ClientBook.key(project.client)
        if !key.isEmpty, navigator.backPlace != .client(key) {
            let count = projects.projects.filter { ClientBook.key($0.client) == key }.count
            Button { navigator.openClient(project.client) } label: {
                Label(count > 1 ? "All \(count) projects with \(project.client)" : "Everything with \(project.client)",
                      systemImage: "person.crop.rectangle.stack")
                    .font(Theme.font(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.teal)
            }
            .buttonStyle(.plain)
            .help("The client's page: every project with them, the people, the dates and how past work went")
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    let meta = [project.client.isEmpty ? "Your own project" : project.client,
                                project.location,
                                project.stage == .lead && !(quote?.source ?? "").isEmpty && quote?.source != "Added by hand" ? "came in by \(quote!.source.lowercased())" : ""]
                        .filter { !$0.isEmpty }
                    Text(meta.joined(separator: " · "))
                        .font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.muted)
                    Text(project.name)
                        .font(Theme.display(size: 40)).foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                let crew = (project.people ?? []).prefix(4)
                if !crew.isEmpty {
                    HStack(spacing: -8) {
                        ForEach(Array(crew)) { InitialsBadge(name: $0.name, size: 36, tint: $0.role == "Client" ? Palette.blue : Theme.teal, ring: Theme.ground) }
                    }
                }
                if let price = headerPrice { HeadlineNumber(text: price, size: 36) }
            }
            ProjectSummaryView(project: project, size: 16)
                .padding(.top, 2)
        }
    }

    /// The price: what's being quoted while it's at Quoting, what it's booked at after.
    private var headerPrice: String? {
        if project.stage == .lead, let quote {
            let text = deals.valueText(of: quote)
            return text == "No price yet" || text.isEmpty ? nil : text
        }
        return books.price.map { Money.short($0) }
    }

    // MARK: - Stage, money, deliverables

    @ViewBuilder private var topRow: some View {
        if pageWidth >= 1150 {
            HStack(alignment: .top, spacing: 16) {
                stageCard.frame(minWidth: 420, maxWidth: .infinity)
                ProjectMoneyCard(project: project, books: books, openMore: appearance.simple ? nil : { place = .tab(.money) })
                    .frame(minWidth: 260, maxWidth: 320)
                ProjectDeliverablesCard(project: project).frame(minWidth: 300, maxWidth: 400)
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(alignment: .leading, spacing: 16) {
                stageCard
                HStack(alignment: .top, spacing: 16) {
                    ProjectMoneyCard(project: project, books: books, openMore: appearance.simple ? nil : { place = .tab(.money) })
                    ProjectDeliverablesCard(project: project)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var stageCard: some View {
        let lostOne = deals.didntBook(project) || project.didntHappen == true
        let since = StageWindows(project).windows[project.stage]?.start
        let selected: ProjectStage? = appearance.simple ? simplePeek : { if case .stage(let s) = place { return s } else { return nil } }()
        return StageCard(
            stage: project.stage,
            title: project.stage == .archived ? (lostOne ? "Didn't go through" : "Past project") : nil,
            since: since.flatMap { $0 == .distantPast ? nil : "since " + $0.formatted(.dateTime.month(.abbreviated).day()) },
            next: stageNext,
            selected: selected,
            onBack: backStep,
            onForward: forwardStep,
            onStep: { step in
                if appearance.simple {
                    simplePeek = simplePeek == step || step == project.stage ? nil : step
                } else {
                    place = .stage(step)
                }
            }
        ) {
            primaryAction
            moreMenu
        }
    }

    /// What's next, in a sentence: what's late first, then the step's next move and the next date.
    private var stageNext: String {
        if let a = WallAttention.check(project, deals: deals, money: money), a.urgent { return a.sentence }
        var line = SimpleProject.nextLine(project)
        if project.stage == .lead, let quote, quote.stage.isOpen { line = DealCard.nextMove(quote) + "." }
        if project.stage == .delivered,
           let due = money.receivables.filter({ $0.projectID == project.id && $0.paidOn == nil }).map(\.due).min() {
            line = "Delivered. The final payment is due \(SimpleProject.when(due))."
        }
        if let k = project.nextKeyDate, k.kind != .shoot, project.stage != .lead {
            line += " Next: \(k.title.lowercased()), \(k.when)."
        }
        return line
    }

    private var backStep: (() -> Void)? {
        guard project.stage != .lead, let previous = project.stage.previous else { return nil }
        if project.stage == .archived, let quote, quote.stage == .lost { return nil }
        return { ProjectMoves.move(project, to: previous, projects: projects, deals: deals) }
    }

    private var forwardStep: (() -> Void)? {
        guard let next = project.stage.next else { return nil }
        if project.stage == .lead, let quote, quote.stage.isOpen { return { showWon = true } }
        return { ProjectMoves.move(project, to: next, projects: projects, deals: deals) }
    }

    /// The one button that moves the project on.
    @ViewBuilder private var primaryAction: some View {
        switch project.stage {
        case .lead:
            if let quote, quote.stage.isOpen {
                if quote.stage == .inquiry {
                    if quotes.uploadedProposal(dealID: quote.id, projectID: project.id) != nil {
                        Button("Open your proposal") { quotes.openProposal(for: quote, deals: deals, projects: projects) }
                            .buttonStyle(OnDarkButtonStyle())
                    } else {
                        Button("Build the proposal") { navigator.builderDealID = quote.id }.buttonStyle(OnDarkButtonStyle())
                    }
                } else {
                    Button("Mark as booked") { showWon = true }.buttonStyle(OnDarkButtonStyle())
                }
            } else {
                Button("Mark as booked") { projects.setStage(.booked, for: project) }.buttonStyle(OnDarkButtonStyle())
            }
        case .paid:
            if project.folderPath != nil, !project.isOnServer {
                Button(moving ? "Moving…" : "Move footage to the server") { moveToServer() }
                    .buttonStyle(OnDarkButtonStyle()).disabled(moving)
            } else {
                Button("Move to past projects") { projects.setStage(.archived, for: project) }.buttonStyle(OnDarkButtonStyle())
            }
        case .archived:
            if let quote, quote.stage == .lost {
                Button("Reopen") { deals.reopen(quote, projects: projects) }.buttonStyle(OnDarkButtonStyle())
                    .help("They came back: put it back at Quoting")
            }
        case .revisions:
            Button("Changes sent, mark as paid") { projects.setStage(.paid, for: project) }.buttonStyle(OnDarkButtonStyle())
        case .shoot:
            Button("The shoot is done") { projects.setStage(.edit, for: project) }.buttonStyle(OnDarkButtonStyle())
                .help("On to editing")
        default:
            if let next = project.stage.next {
                Button(next.moveLabel) { projects.setStage(next, for: project) }.buttonStyle(OnDarkButtonStyle())
            }
        }
    }

    /// Everything else she can do from here: the quote's other moves, changes, and any step.
    private var moreMenu: some View {
        Menu {
            if project.stage == .lead, let quote, quote.stage.isOpen {
                if quote.stage == .inquiry {
                    Button("Quote sent") { deals.setStage(.proposalOut, for: quote, note: "Quote sent") }
                    Button("Mark as booked…") { showWon = true }
                } else {
                    Button("See the proposal") { navigator.builderDealID = quote.id }
                }
                Button("Log a follow-up…") { showFollowUp = true }
                Button("Didn't book…") { showLost = true }
                Divider()
            }
            if project.stage == .delivered {
                Button("They want changes") { projects.setStage(.revisions, for: project) }
            }
            if project.stage == .edit, project.folderURL == nil {
                Button("Choose the footage folder…") { chooseFolder() }
            }
            ProjectMoveItems(project: project, includeDelete: false)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Theme.current.sideText)
                .frame(width: 38, height: 38)
                .background(Circle().fill(Theme.current.sideText.opacity(0.12)))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More: other moves for this project")
    }

    // MARK: - Simple: the timeline and who's on it

    @ViewBuilder private var simpleBelow: some View {
        if let step = simplePeek, step != project.stage {
            ProjectStageView(project: project, stage: step, books: books, footage: EmptyView(), briefOnly: true) { _ in }
        }
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 4) {
                    tabButton("Timeline", on: !simpleNotes) { simpleNotes = false }
                    tabButton(noteCount > 0 ? "Notes · \(noteCount)" : "Notes", on: simpleNotes) { simpleNotes = true }
                }
                .padding(4)
                .background(Theme.panel)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line))
                .fixedSize()
                if simpleNotes {
                    ProjectJournalTab(project: project, onHowItWent: { reflecting = true })
                } else {
                    ProjectTimeline(project: project)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !simpleNotes {
                VStack(alignment: .leading, spacing: 20) {
                    ProjectPeopleCard(project: project) { addingPerson = true }
                }
                .frame(width: 320)
                .padding(.top, 58)
            }
        }
        HStack(spacing: 0) {
            Text("Meeting notes, files, hours and every detail are in ")
            Button("Everything") { Appearance.shared.detail = .everything }
                .buttonStyle(.link)
            Text(".")
        }
        .font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
    }

    // MARK: - Everything: tabs

    @ViewBuilder private var everythingBelow: some View {
        tabBar
        switch place {
        case .stage(let step):
            ProjectStageView(project: project, stage: step, books: books, footage: footagePanel) { place = .tab($0) }
        case .tab(.timeline):
            HStack(alignment: .top, spacing: 20) {
                ProjectTimeline(project: project) { place = .tab($0) }
                    .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 20) {
                    ProjectPeopleCard(project: project) { place = .tab(.people) }
                    footagePanel
                    AutoFiledPanel(project: project)
                }
                .frame(width: 340)
            }
        case .tab(.people):
            ProjectPeopleTab(project: project)
        case .tab(.journal): ProjectJournalTab(project: project, onHowItWent: { reflecting = true })
        case .tab(.notes): ProjectNotesTab(project: project)
        case .tab(.emails): ProjectEmailsTab(project: project)
        case .tab(.proposal): ProjectProposalTab(project: project)
        case .tab(.hours):
            VStack(alignment: .leading, spacing: 28) {
                ProjectTimePanel(project: project, books: books)
                ProjectHoursTab(project: project)
            }
        case .tab(.money):
            VStack(alignment: .leading, spacing: 28) {
                ProjectMoneyPanel(project: project, books: books)
                ProjectMoneyTab(project: project)
            }
        }
    }

    private func count(_ t: ProjectTab) -> Int? {
        switch t {
        case .people: return project.people?.count ?? 0
        case .journal: return noteCount
        case .notes: return project.meetingNotes?.count ?? 0
        case .emails: return project.emails?.count ?? 0
        case .proposal:
            return (project.documents?.count ?? 0) + (deals.deals.contains { $0.projectID == project.id } ? 1 : 0)
        case .timeline, .hours, .money: return nil
        }
    }

    /// The step's own page first (the step it's at, or the one she clicked on the stage card), then the tabs.
    private var tabBar: some View {
        let shownStep: ProjectStage = { if case .stage(let s) = place { return s } else { return project.stage } }()
        let onStep: Bool = { if case .stage = place { return true } else { return false } }()
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                tabButton(ProjectTab.timeline.rawValue, on: place == .tab(.timeline)) { place = .tab(.timeline) }
                tabButton(shownStep == project.stage ? "This step: \(shownStep.label)" : "Step: \(shownStep.label)", on: onStep) {
                    place = .stage(project.stage)
                }
                ForEach(ProjectTab.allCases.filter { $0 != .timeline }) { t in
                    let label = count(t).map { "\(t.rawValue) · \($0)" } ?? t.rawValue
                    let waiting = t == .notes ? zoom.waiting(for: project.id).count : 0
                    tabButton(label, badge: waiting > 0 ? "\(waiting) new" : nil, on: place == .tab(t)) { place = .tab(t) }
                }
            }
        }
        .padding(4)
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line))
    }

    private func tabButton(_ label: String, badge: String? = nil, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(label)
                if let badge {
                    Text(badge)
                        .font(Theme.font(size: 11, weight: .bold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Palette.violet.opacity(0.25))
                        .foregroundStyle(on ? Theme.current.sideText : Palette.violet)
                        .clipShape(Capsule())
                }
            }
            .font(Theme.font(size: 13, weight: on ? .bold : .medium))
            .foregroundStyle(on ? Theme.current.sideText : Theme.text3)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(on ? Theme.current.sidebar : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var noteCount: Int { project.notes?.count ?? 0 }

    // MARK: - Footage

    /// The photos and videos the Library has filed under this project, on any drive.
    private var libraryFiles: (photos: Int, videos: Int, bytes: Int64, sample: [LibraryItem]) {
        let shelf = index.shelf(projects: projects.projects, links: links, catalog: catalog)
        var photos = 0, videos = 0, bytes: Int64 = 0
        var items: [LibraryItem] = []
        for i in shelf.byProject[project.id] ?? [] where index.folders.indices.contains(i) {
            let f = index.folders[i]
            photos += f.photos; videos += f.videos; bytes += f.bytes
            items += f.items.compactMap { index.items.indices.contains($0) ? index.items[$0] : nil }
        }
        let picked = items.filter { $0.kind == .photo || $0.kind == .video }.sorted { $0.date < $1.date }
        let step = max(picked.count / 5, 1)
        let sample = stride(from: 0, to: picked.count, by: step).prefix(5).map { picked[$0] }
        return (photos, videos, bytes, sample)
    }

    private var footagePanel: some View {
        let found = libraryFiles
        return VStack(alignment: .leading, spacing: 14) {
            SectionLabel("Footage")
            if found.photos + found.videos > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    HeadlineNumber(text: "\(found.photos + found.videos)", size: 30)
                    Text(footageCounts(found.photos, found.videos, found.bytes))
                        .font(Theme.font(size: 14))
                        .foregroundStyle(Theme.text3)
                }
                Button { navigator.openShoot(project.id) } label: {
                    HStack(spacing: 4) {
                        ForEach(found.sample) { item in
                            Thumbnail(url: LibraryFiles.url(of: item, catalog: catalog), assetID: item.assetID, kind: item.kind)
                                .frame(width: 88, height: 56)
                                .background(Theme.raised)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
                .buttonStyle(.plain)
            } else if project.folderURL != nil || project.isOnServer {
                Text("Lens hasn't looked in this project's folder yet. Look at its drive in Library and the photos and videos show up here.")
                    .font(Theme.font(size: 14))
                    .foregroundStyle(Theme.text3)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("No footage folder yet. Pick the folder this project's photos and videos live in.")
                    .font(Theme.font(size: 14))
                    .foregroundStyle(Theme.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let path = project.isOnServer ? project.archivedPath : project.folderPath {
                Text((project.isOnServer ? "On the server: " : "") + path)
                    .font(Theme.font(size: 12, design: .monospaced))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1).truncationMode(.middle)
            }
            HStack(spacing: 10) {
                if found.photos + found.videos > 0 {
                    Button("See the photos and videos") { navigator.openShoot(project.id) }
                        .buttonStyle(PrimaryButtonStyle())
                } else if project.folderURL != nil || project.isOnServer {
                    Button("Open Library") { navigator.open(.footage) }
                        .buttonStyle(SecondaryButtonStyle())
                } else {
                    Button("Choose folder…") { chooseFolder() }
                        .buttonStyle(SecondaryButtonStyle())
                }
                if let path = project.isOnServer ? project.archivedPath : project.folderPath {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
            }
        }
        .panel(padding: 22)
        .onAppear { index.start() }
    }

    private func footageCounts(_ photos: Int, _ videos: Int, _ bytes: Int64) -> String {
        var parts: [String] = []
        if photos > 0 { parts.append("\(photos) photo\(photos == 1 ? "" : "s")") }
        if videos > 0 { parts.append("\(videos) video\(videos == 1 ? "" : "s")") }
        parts.append(ByteFormat.string(bytes))
        return parts.joined(separator: " · ")
    }

    // MARK: - Actions

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Use this folder"
        guard panel.runModal() == .OK, let url = panel.urls.first else { return }
        var updated = project
        updated.folderPath = url.path
        updated.events.append(ProjectEvent(text: "Footage folder set to \(url.lastPathComponent)"))
        projects.update(updated)
    }

    private func moveToServer() {
        guard let server = ServerFolder.resolve(viewModel.trustSettings) else { return }
        moving = true
        Task {
            do {
                try await projects.moveToServer(project, serverFolder: server)
                viewModel.scan(runAutoApply: false)
            } catch {
                viewModel.errorMessage = "Couldn't move \(project.name) to the server: \(error.localizedDescription)"
            }
            moving = false
        }
    }
}

/// Where finished projects go. Reuses the Archive destination setting, asking once if it's unset.
enum ServerFolder {
    @MainActor
    static func resolve(_ settings: TrustSettings) -> URL? {
        if let path = settings.archiveDestinationPath { return URL(fileURLWithPath: path) }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = "Choose the folder on the home server where finished projects should go."
        panel.prompt = "Use as server folder"
        guard panel.runModal() == .OK, let url = panel.urls.first else { return nil }
        settings.archiveDestinationPath = url.path
        settings.save()
        return url
    }
}



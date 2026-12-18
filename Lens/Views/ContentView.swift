import SwiftUI
import Combine

enum SidebarSection: String, CaseIterable, Identifiable {
    case today = "Today"
    case pipeline = "Pipeline"
    case email = "Email"
    case people = "People"
    case projects = "Projects"
    case footage = "Library"
    case gear = "Gear"
    case money = "Money"
    case helper = "Outreach"
    case logins = "Log-ins"
    case settings = "Settings"
    case calendar = "Calendar"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .today: return "sun.max"
        case .pipeline: return "line.3.horizontal.decrease"
        case .email: return "envelope"
        case .people: return "person.2"
        case .projects: return "folder"
        case .footage: return "photo.stack"
        case .gear: return "camera"
        case .money: return "dollarsign"
        case .helper: return "tray.full"
        case .logins: return "key"
        case .settings: return "gearshape"
        case .calendar: return "calendar"
        }
    }

    // Pipeline isn't its own place any more: a deal is a project at its Quoting step.
    static var main: [SidebarSection] { [.today, .people, .projects, .footage, .gear, .money, .logins] }
    /// Simple mode keeps the list short: Gear and Log-ins live under "More".
    static var simpleMain: [SidebarSection] { [.today, .people, .projects, .footage, .money] }
    static var simpleMore: [SidebarSection] { [.gear, .logins] }
}

/// Shared navigation state, so any screen can jump to a section or open a project.
@MainActor
final class Navigator: ObservableObject {
    @Published var section: SidebarSection? = .today
    /// "Style" is open.
    @Published var choosingStyle = false
    @Published var projectID: UUID?
    /// What she typed in the Projects search box, kept while she visits other sections.
    @Published var projectQuery = ""
    @Published var dealID: UUID?
    /// The person whose page is open in People.
    @Published var personID: UUID?
    /// Whether the find bar (⌘K) is showing.
    @Published var findOpen = false
    /// Asks Projects to open its New project sheet (from the find bar).
    @Published var newProjectRequested = false
    /// The deal whose proposal builder is open.
    @Published var builderDealID: UUID?
    /// Whether the Ask Lens panel is open.
    @Published var askOpen = false
    /// A question to drop into the Ask Lens box when it opens. Ask Lens clears it once used.
    @Published var askDraft: String?
    /// The bank, Venmo or PayPal log-in window, when open.
    @Published var bankLogin: LoginID?
    /// Whether the one minute tour is showing.
    @Published var touring = false
    /// Which stop of the tour is showing.
    @Published var tourStep = 0

    func startTour() {
        tourStep = 0
        askOpen = false
        section = .today
        touring = true
    }

    /// Set once at launch, so a deal can be opened as the project it belongs to.
    weak var deals: DealStore?
    weak var projects: ProjectStore?

    func open(_ section: SidebarSection) {
        // Going to a section from the top bar starts fresh: no way back to collect, and Projects opens on the list.
        trail = []
        if section == .projects || section == .pipeline { clientKey = nil }
        self.section = section == .pipeline ? .projects : section
        if section == .pipeline { projectID = nil }
    }

    /// A deal is a project at its Quoting step: open that project there.
    func openDeal(_ id: UUID) {
        builderDealID = nil
        openQuote(id)
    }

    /// The proposal builder for a deal, on its project's page.
    func openBuilder(_ id: UUID) {
        openQuote(id)
        builderDealID = id
    }

    private func openQuote(_ id: UUID) {
        dealID = id
        if let deals, let projects, deals.deal(id: id)?.projectID == nil { deals.giveEveryDealAProject(projects) }
        guard let pid = deals?.deal(id: id)?.projectID else { section = .projects; return }
        if projects?.project(id: pid)?.stage == .lead { projectTabs[pid] = .stage(.lead) }
        openProject(pid)
    }

    func openPerson(_ id: UUID) {
        leaveMark()
        personID = id
        section = .people
    }

    // MARK: Clients and the way back

    /// The client whose page is open in Projects (`ClientBook.key` of their name).
    @Published var clientKey: String?

    /// A page she can come back to: a client, a project or a person.
    enum Place: Equatable {
        case client(String)
        case project(UUID)
        case person(UUID)
    }

    /// Where she came from, newest last, so following a person or a client never loses her place.
    @Published private(set) var trail: [Place] = []

    /// The page showing now, when it's a client, a project or a person.
    var here: Place? {
        switch section {
        case .people: return personID.map(Place.person)
        case .projects:
            if let projectID { return .project(projectID) }
            return clientKey.map(Place.client)
        default: return nil
        }
    }

    /// Remembers the page she's on before she follows a link to another one.
    private func leaveMark() {
        guard let here, trail.last != here else { return }
        trail.append(here)
        if trail.count > 30 { trail.removeFirst(trail.count - 30) }
    }

    func openClient(_ name: String) {
        let key = ClientBook.key(name)
        guard !key.isEmpty else { return }
        leaveMark()
        clientKey = key
        projectID = nil
        section = .projects
    }

    /// The page she was on before this one.
    var backPlace: Place? { trail.last }

    /// Back to the page she was on before.
    func goBack() {
        guard let place = trail.popLast() else { return }
        switch place {
        case .client(let key):
            clientKey = key
            projectID = nil
            section = .projects
        case .project(let id):
            projectID = id
            section = .projects
        case .person(let id):
            personID = id
            section = .people
        }
    }

    /// Back to a list (All projects, All people): the trail starts fresh.
    func clearTrail() { trail = [] }

    /// A Library page to open when the Library next shows, like one shoot's photos and videos.
    @Published var footageRoute: FootageRoute?
    /// Where she is in the Library (a shoot, a drive, a folder), kept here so going to another
    /// section and back returns her to the same page instead of the top.
    @Published var libraryPath: [FootageRoute] = []
    /// A copy of `libraryPath` taken while the Library is showing. SwiftUI empties the live one
    /// when the Library is put away, so this is what's put back on return.
    var librarySaved: [FootageRoute] = []
    /// The tab each project was last on, so a project opens where she left it.
    var projectTabs: [UUID: ProjectPlace] = [:]

    func openShoot(_ id: UUID) {
        footageRoute = .shoot(id)
        section = .footage
    }

    func openProject(_ id: UUID) {
        leaveMark()
        projectID = id
        section = .projects
    }
}

struct ContentView: View {
    @StateObject private var viewModel = ScanViewModel()
    @StateObject private var projects = ProjectStore()
    @StateObject private var deals = DealStore()
    @StateObject private var logins = ConnectionStore()
    @StateObject private var ai = LensAI()
    @StateObject private var money = MoneyStore()
    @StateObject private var navigator = Navigator()
    @StateObject private var gmail = GmailSync()
    @StateObject private var zoom = ZoomNotes()
    @StateObject private var people = PeopleStore()
    @StateObject private var quotes = QuoteStore()
    @StateObject private var history = EmailHistory()
    @StateObject private var freshbooks = FreshBooksSync()
    @State private var whatsNew: [WhatsNew.Item] = []
    /// The morning cards, while they're showing.
    @State private var morning: [TodayItem]?
    @ObservedObject private var appearance = Appearance.shared
    @ObservedObject private var updater = Updater.shared
    @ObservedObject private var askVoice = VoiceInput.askLens

    /// Once a day, at launch: a few cards for what needs her. Nothing to do, nothing shown.
    private func startMorning() {
        guard morning == nil, whatsNew.isEmpty, !navigator.touring, !MorningCards.shownToday else { return }
        let things = MorningCards.things(viewModel: viewModel, projects: projects, deals: deals,
                                         logins: logins, people: people, navigator: navigator)
        guard !things.isEmpty else { return }
        MorningCards.markShown()
        withAnimation(.easeOut(duration: 0.25)) { morning = things }
    }

    /// Done or skipped: she lands on Home, the day, week and month at a glance (a card's own button goes where it says).
    private func finishMorning() {
        navigator.open(.today)
        withAnimation(.easeOut(duration: 0.25)) { morning = nil }
    }

    var body: some View {
        // No sidebar: the bar across the top gets her everywhere, and the page gets the whole width.
        VStack(spacing: 0) {
            UpdateBanner()
            // One container (not a Group, which would rebuild the overlays with every page) so Ask Lens
            // and its microphone stay put while she moves between pages.
            ZStack(alignment: .topLeading) {
                switch navigator.section ?? .today {
                case .today: TodayView()
                case .pipeline: ProjectsView()
                case .email: EmailView()
                case .people: PeopleView()
                case .projects: ProjectsView()
                case .footage: FootageView()
                case .gear: GearView()
                case .money: MoneyView()
                case .helper: HelperView()
                case .logins: LoginsView()
                case .settings: SettingsView(viewModel: viewModel)
                case .calendar: CalendarView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.ground)
            .overlay {
                if let morning {
                    MorningCardsView(items: morning) { finishMorning() }
                        .transition(.opacity)
                }
            }
            // Ask Lens floats over the page, which stays usable behind it.
            .overlay {
                if navigator.askOpen { AskLensFloat().transition(.opacity) }
            }
            .animation(.easeOut(duration: 0.15), value: navigator.askOpen)
            .overlay {
                if navigator.findOpen { FindBar().transition(.opacity) }
            }
            // The tour steps aside to the left while Ask Lens is open in its corner.
            .overlay(alignment: navigator.askOpen ? .bottomLeading : .bottomTrailing) {
                if navigator.touring { TourCard().transition(.opacity) }
            }
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    TopBarLeading()
                }
                // Only there while a timer runs or there's update news, so the bar never holds empty space.
                if projects.timing != nil || updater.available != nil || updater.phase != .idle {
                    ToolbarItem(placement: .primaryAction) {
                        HStack(spacing: 10) {
                            TimerPill()
                            UpdatePill()
                        }
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    TopBarPlaces()
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        navigator.findOpen.toggle()
                    } label: {
                        Label("Find anything", systemImage: "magnifyingglass")
                    }
                    .keyboardShortcut("k", modifiers: .command)
                    .help("Find anything (⌘K)")
                }
                ToolbarItem(placement: .primaryAction) {
                    // How much every screen shows, one click away wherever she is.
                    Picker("", selection: $appearance.detail) {
                        ForEach(Detail.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .help("Simple shows just what you need. Everything shows every number and option.")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        navigator.askOpen.toggle()
                    } label: {
                        // Words, not just an icon, so it's obvious what it does.
                        HStack(spacing: 6) {
                            if askVoice.listening {
                                // Still listening, even with the panel closed: a tap opens it to stop.
                                Image(systemName: "waveform").foregroundStyle(Theme.coral)
                                    .symbolEffect(.variableColor.iterative, isActive: true)
                            } else {
                                Image(systemName: "sparkles")
                            }
                            Text(askVoice.listening ? "Listening" : "Ask Lens").fontWeight(.semibold)
                        }
                        .font(Theme.font(size: 13))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Palette.violet.opacity(navigator.askOpen ? 0.35 : 0.2))
                        .foregroundStyle(Theme.text)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(Palette.violet.opacity(0.55)))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("j", modifiers: .command)
                    .help("Ask Lens (⌘J)")
                }
                ToolbarItem(placement: .primaryAction) {
                    ProfileMenu()
                }
            }
            .toolbarBackground(Theme.ground, for: .windowToolbar)
            .navigationTitle("")
            .sheet(isPresented: Binding(get: { !whatsNew.isEmpty }, set: { if !$0 { whatsNew = []; WhatsNew.markSeen(); startMorning() } })) {
                WhatsNewView(items: whatsNew)
            }
            .task {
                try? await Task.sleep(for: .seconds(1))
                whatsNew = WhatsNew.unseen()
                if whatsNew.isEmpty { WhatsNew.markSeen() }
                // Give the stores a moment to fill, then the day's cards (after any "What's new").
                try? await Task.sleep(for: .seconds(1))
                startMorning()
            }
            .sheet(item: $navigator.bankLogin) { id in
                BankLoginView(id: id, folder: logins.state.statementsFolder.map { URL(fileURLWithPath: $0) } ?? BankSite.defaultFolder)
                    .environmentObject(logins)
                    .environmentObject(money)
            }
        }
        // A new look redraws the window with its colours (the stores and their data stay as they are).
        .id(appearance.look)
        // Outside the part that redraws, so the picker stays open while the look changes.
        .sheet(isPresented: $navigator.choosingStyle) { StylePickerView() }
        .preferredColorScheme(appearance.look.isDark ? .dark : .light)
        .tint(Theme.teal)
        .environmentObject(appearance)
        .environmentObject(viewModel)
        .environmentObject(projects)
        .environmentObject(deals)
        .environmentObject(logins)
        .environmentObject(ai)
        .environmentObject(money)
        .environmentObject(navigator)
        .environmentObject(gmail)
        .environmentObject(zoom)
        .environmentObject(people)
        .environmentObject(quotes)
        .environmentObject(history)
        .environmentObject(freshbooks)
        // Look at the remembered drive as soon as the app opens, so Today is current right away.
        .task {
            // People: everyone on a deal or project, kept up to date as those change.
            people.attach(deals: deals, projects: projects, money: money, logins: logins)
            ai.attach(deals: deals, projects: projects, navigator: navigator, money: money, people: people)
            // Look through Gmail now and every hour for new inquiries and booked work.
            gmail.attach(deals: deals, projects: projects, logins: logins, ai: ai, people: people)
            gmail.start()
            // Zoom AI summaries, straight from Zoom (or from Gmail until Zoom is connected): attach each to its deal or project.
            zoom.attach(deals: deals, projects: projects, logins: logins, ai: ai)
            ai.attachZoom(zoom)
            ai.attachLogins(logins)
            ai.attachQuotes(quotes)
            // A deal that was attached to a project already past Quoting but never booked (an older way
            // of linking): finish booking it, so its emails, people and price are on the project.
            for d in deals.deals where d.stage.isOpen {
                if let pid = d.projectID, let p = projects.project(id: pid), p.stage != .lead, p.stage != .archived {
                    deals.link(d, to: pid, option: nil, projects: projects)
                }
            }
            // Every deal is a project from the moment it comes in, at Quoting until it's booked.
            navigator.deals = deals
            navigator.projects = projects
            deals.giveEveryDealAProject(projects)
            // Once: each project keeps only emails with its own people, and people Lens added come off.
            ProjectRelevance.me = logins.ownerEmail
            ProjectRelevance.tidy(projects)
            // Once: clear junk Lens added to People before it got stricter.
            if !UserDefaults.standard.bool(forKey: "peopleTidy.v1") {
                UserDefaults.standard.set(true, forKey: "peopleTidy.v1")
                people.tidy()
            }
            ai.attachHistory(history)
            // Every work conversation in Gmail, summarized, with people's details and quotes pulled out.
            history.attach(logins: logins, gmail: gmail, people: people, quotes: quotes, ai: ai)
            history.attachWork(deals: deals, projects: projects, zoom: zoom)
            // FreshBooks invoices and estimates, hourly once connected.
            freshbooks.attach(money: money, quotes: quotes, projects: projects)
            // The Helper: every message to clients and leads (replies, follow-ups, check-ins, thank-yous,
            // past clients, pitches), written hourly. Zelle payments, in Money, checked hourly too.
            BackOffice.shared.attach(gmail: gmail, deals: deals, projects: projects, people: people, logins: logins, history: history)
            BackOffice.shared.start()
            ZelleBook.shared.attach(deals: deals, projects: projects, people: people, money: money, logins: logins)
            ZelleBook.shared.start()
            history.start()
            logins.importZoomClient()
            zoom.start()
            // First time Lens opens, show the tour.
            if !UserDefaults.standard.bool(forKey: "tourSeen") { navigator.startTour() }
            Updater.shared.start()
            // A drive Lens knows gets read again whenever it's plugged back in (new files only; the
            // rest is remembered). Looking for space to free up waits until she asks.
            DriveCatalog.shared.onKnownDrivePlugged = { [weak viewModel] url in
                guard let viewModel else { return }
                if !viewModel.roots.contains(where: { $0.path.hasPrefix(url.path) }) { viewModel.addRoot(url) }
                DriveCatalog.shared.read(url)
            }
            DriveCatalog.shared.readKnownPlugged()
        }
        // After every scan (including the rescan an undo triggers), notice footage that came back from the server.
        // Once Google is connected, look at email straight away rather than waiting for the hourly check.
        .onChange(of: logins.gmailReady) { _, ready in
            if ready { Task { await gmail.check(); await zoom.check() } }
        }
        // Zoom just got connected: start reading every summary in the background.
        // Coming back to Lens: look for new FreshBooks payments and Zelle emails right away.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task {
                await Updater.shared.checkSoon()
                await freshbooks.syncSoon()
                await ZelleBook.shared.checkSoon()
            }
        }
        .onChange(of: logins.zoomConnected) { _, connected in
            if connected {
                zoom.zoomReconnected()
                Task { await zoom.check() }
            } else {
                zoom.zoomDisconnected()
            }
        }
        // @Published sends the new list before it's stored, so pass it along rather than reading the store.
        .onReceive(deals.$deals) { list in
            people.sync(deals: list, projects: projects.projects)
            DealHistory.pull(list, gmail: gmail)
            // A new inquiry (from Gmail, Ask Lens or by hand) becomes a project at Quoting right away.
            if list.contains(where: { $0.projectID == nil && $0.stage != .won }) {
                DispatchQueue.main.async { deals.giveEveryDealAProject(projects) }
            }
        }
        .onReceive(projects.$projects) { list in
            people.sync(deals: deals.deals, projects: list)
            money.autoTagProjects(list)
            ProjectHistory.pull(list, gmail: gmail, zoom: zoom)
        }
        // New statement lines: put the ones that clearly belong to a project on it (after they're stored).
        .onReceive(money.$data.map(\.txns.count).removeDuplicates().debounce(for: .seconds(2), scheduler: RunLoop.main)) { _ in
            money.autoTagProjects(projects.projects)
        }
        // Everyone on a Zoom call Lens hasn't filed yet goes in People too.
        .onReceive(zoom.$unmatched) { notes in people.noteMeetings(notes) }
        .onChange(of: viewModel.isScanning) { _, scanning in
            if !scanning { projects.reconcileArchives() }
        }
        .alert("Auto-apply paused", isPresented: .constant(viewModel.pendingCheckpointMessage != nil)) {
            Button("OK") { viewModel.pendingCheckpointMessage = nil }
        } message: {
            Text(viewModel.pendingCheckpointMessage ?? "")
        }
        .alert("Something went wrong", isPresented: .constant(viewModel.errorMessage != nil)) {
            Button("OK") { viewModel.errorMessage = nil }
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }
}

// MARK: - Placeholder for sections still to come

struct ComingSoonView: View {
    let title: String
    let summary: String
    let points: [String]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(title)
                        .font(Theme.font(size: 30, weight: .bold))
                        .foregroundStyle(Theme.text)
                    Text(summary)
                        .font(Theme.font(size: 15))
                        .foregroundStyle(Theme.muted)
                }
                VStack(alignment: .leading, spacing: 12) {
                    SectionLabel("Coming next")
                    ForEach(points, id: \.self) { point in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Circle().fill(Theme.tealDim).frame(width: 6, height: 6)
                            Text(point)
                                .font(Theme.font(size: 14))
                                .foregroundStyle(Theme.text2)
                        }
                    }
                }
                .panel(padding: 22)
                .frame(maxWidth: 640, alignment: .leading)
            }
            .padding(40)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}


/// When people, keywords or a name are added to a project, Lens goes back through Gmail and every Zoom
/// summary for everything about it, however old, so the project page has its whole history.
@MainActor
enum ProjectHistory {
    private static var running = Set<UUID>()

    static func pull(_ list: [Project], gmail: GmailSync, zoom: ZoomNotes) {
        for project in list where project.stage != .archived {
            let people = (project.people ?? []).map { "\($0.name.lowercased())|\($0.email.lowercased())" }.sorted()
            let signature = ([project.name.lowercased()] + people + (project.keywords ?? []).map { $0.lowercased() }.sorted())
                .joined(separator: ";")
            let key = "history.\(project.id.uuidString)"
            guard !(project.people ?? []).isEmpty || !(project.keywords ?? []).isEmpty,
                  UserDefaults.standard.string(forKey: key) != signature, !running.contains(project.id) else { continue }
            running.insert(project.id)
            Task {
                // Give Emma a moment to finish typing before searching.
                try? await Task.sleep(for: .seconds(5))
                await gmail.backfill(project)
                await zoom.backfill(project)
                UserDefaults.standard.set(signature, forKey: key)
                running.remove(project.id)
            }
        }
    }
}

/// When a deal gets its people (or its first email), Lens goes back through Gmail for every conversation
/// with them, however old, so the deal shows the whole thread of the job.
@MainActor
enum DealHistory {
    private static var running = Set<UUID>()

    static func pull(_ list: [Deal], gmail: GmailSync) {
        for deal in list where deal.stage != .lost {
            var people = deal.contacts.map { $0.email.lowercased() }.filter { $0.contains("@") }
            for t in deal.emails ?? [] { people += GmailSync.emails(in: t).map { $0.lowercased() } }
            let signature = Set(people).sorted().joined(separator: ";")
            let key = "dealHistory.\(deal.id.uuidString)"
            guard !signature.isEmpty, UserDefaults.standard.string(forKey: key) != signature, !running.contains(deal.id) else { continue }
            running.insert(deal.id)
            Task {
                try? await Task.sleep(for: .seconds(5))
                await gmail.backfill(deal: deal)
                UserDefaults.standard.set(signature, forKey: key)
                running.remove(deal.id)
            }
        }
    }
}

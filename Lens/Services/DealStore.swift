import Foundation

/// Every potential gig plus the user's rate card, persisted to Application Support as JSON.
@MainActor
final class DealStore: ObservableObject {
    @Published private(set) var deals: [Deal] = []
    @Published var rates = RateCard() { didSet { saveRates() } }

    init() {
        load()
    }

    func deal(id: UUID?) -> Deal? {
        guard let id else { return nil }
        return deals.first { $0.id == id }
    }

    func deals(in stage: DealStage) -> [Deal] {
        deals.filter { $0.stage == stage }.sorted { $0.lastTouch > $1.lastTouch }
    }

    var open: [Deal] { deals.filter { $0.stage.isOpen } }

    /// Recently closed deals, for the right-hand column of the board.
    var recentlyClosed: [Deal] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -45, to: Date()) ?? .distantPast
        return deals.filter { !$0.stage.isOpen && $0.lastTouch >= cutoff }.sorted { $0.lastTouch > $1.lastTouch }
    }

    func estimate(_ option: ScopeOption) -> Estimate {
        Estimator.estimate(option, rates: rates)
    }

    /// The chosen option's price, or the most expensive one while the client is still deciding.
    /// A relationship, or a deal whose price she cleared, has no price.
    func value(of deal: Deal) -> Double? {
        if deal.isRelationship || deal.noPrice == true { return nil }
        if let chosen = deal.chosenOption, estimate(chosen).hasPrice { return estimate(chosen).total }
        return deal.options.map { estimate($0) }.filter(\.hasPrice).map(\.total).max() ?? deal.ownPrice
    }

    func valueText(of deal: Deal) -> String {
        if deal.isRelationship { return "Relationship" }
        if deal.noPrice == true { return "No price" }
        if deal.options.isEmpty, let own = deal.ownPrice { return Money.short(own) }
        let totals = deal.options.map { estimate($0) }.filter(\.hasPrice).map(\.total)
        if let chosen = deal.chosenOption, estimate(chosen).hasPrice { return Money.short(estimate(chosen).total) }
        guard let low = totals.min(), let high = totals.max() else { return deal.budgetHint.isEmpty ? "No price yet" : deal.budgetHint }
        return low == high ? Money.short(low) : "\(Money.short(low))–\(Money.short(high))"
    }

    // MARK: - Price and relationships

    /// What a project at Quoting is quoted at: the price she set on it, otherwise its quote's value.
    /// A relationship has none.
    func quotedValue(for project: Project) -> Double? {
        if project.isRelationship { return nil }
        if let own = project.price, own > 0 { return own }
        return quote(for: project).flatMap { value(of: $0) }
    }

    /// The same, as words for a card ("$4.5k", "$3k–$6k"), or nil when there's no price.
    func quotedText(for project: Project) -> String? {
        if project.isRelationship { return nil }
        if let own = project.price, own > 0 { return Money.short(own) }
        guard let q = quote(for: project), value(of: q) != nil else { return nil }
        return valueText(of: q)
    }

    /// Emma set or cleared a project's price (on the project, in Money, or through Ask Lens). The project takes it,
    /// and so does its deal, so the proposal option never puts the old number back. Nil clears it.
    func setPrice(_ amount: Double?, for projectID: UUID, projects: ProjectStore) {
        let amount = amount.flatMap { $0 > 0 ? $0 : nil }
        if var d = deals.first(where: { $0.projectID == projectID }) {
            if let amount {
                d.noPrice = nil
                if let i = d.options.firstIndex(where: { $0.id == d.chosenOptionID }) ?? d.options.indices.first {
                    d.options[i].quote = amount
                    d.options[i].lineSet = nil
                    d.chosenOptionID = d.options[i].id
                    d.ownPrice = nil
                } else {
                    d.ownPrice = amount
                }
            } else {
                d.noPrice = true
                d.ownPrice = nil
            }
            update(d)
        }
        projects.edit(projectID) { $0.price = amount }
    }

    /// Marks a lead as a relationship (a connection she's building, no quote) or back to a job she'd quote.
    /// Its emails, people and history all stay; only the price and the quote follow-ups go.
    func setRelationship(_ on: Bool, for projectID: UUID, projects: ProjectStore) {
        if var d = deals.first(where: { $0.projectID == projectID }) {
            d.relationship = on ? true : nil
            d.events.append(ProjectEvent(text: on ? "Marked as a relationship, no quote" : "Back to quoting"))
            update(d)
        }
        projects.edit(projectID) { p in
            p.relationship = on ? true : nil
            if on { p.price = nil }
            p.events.append(ProjectEvent(text: on ? "Marked as a relationship, no quote" : "Back to quoting"))
        }
    }

    /// She took an option out. With none left, the proposal has no price at all.
    func removeOption(_ optionID: UUID, from dealID: UUID) {
        guard var d = deal(id: dealID) else { return }
        d.options.removeAll { $0.id == optionID }
        if d.chosenOptionID == optionID { d.chosenOptionID = nil }
        if d.options.isEmpty { d.ownPrice = nil }
        update(d)
    }

    // MARK: - Changes

    func add(_ deal: Deal) {
        deals.append(deal)
        save()
    }

    func update(_ deal: Deal) {
        guard let index = deals.firstIndex(where: { $0.id == deal.id }) else { return }
        deals[index] = deal
        save()
    }

    func delete(_ deal: Deal) {
        deals.removeAll { $0.id == deal.id }
        save()
    }

    func setStage(_ stage: DealStage, for deal: Deal, note: String? = nil) {
        guard var d = self.deal(id: deal.id) else { return }
        d.stage = stage
        d.lastTouch = Date()
        d.events.append(ProjectEvent(text: note ?? stage.label))
        update(d)
    }

    func logTouch(_ text: String, for deal: Deal) {
        guard var d = self.deal(id: deal.id) else { return }
        d.lastTouch = Date()
        d.events.append(ProjectEvent(text: text))
        update(d)
    }

    /// She didn't get it: the deal closes and its project leaves the funnel as "Didn't book".
    func markLost(_ deal: Deal, reason: String, projects: ProjectStore? = nil) {
        guard var d = self.deal(id: deal.id) else { return }
        d.stage = .lost
        d.lostReason = reason
        d.lastTouch = Date()
        d.events.append(ProjectEvent(text: reason.isEmpty ? "Lost" : "Lost: \(reason)"))
        update(d)
        if let projects, let id = d.projectID, let p = projects.project(id: id), p.stage == .lead {
            projects.setStage(.archived, for: p, note: reason.isEmpty ? "Didn't book" : "Didn't book: \(reason)")
        }
    }

    /// Back into the funnel: the deal is open again and its project is back at Quoting.
    func reopen(_ deal: Deal, projects: ProjectStore) {
        setStage(.talking, for: deal, note: "Reopened")
        if let id = deal.projectID, let p = projects.project(id: id), p.stage == .archived {
            projects.setStage(.lead, for: p, note: "Back to quoting")
        }
    }

    /// Whether this project left the funnel because she didn't get the job.
    func didntBook(_ project: Project) -> Bool {
        project.stage == .archived && deals.contains { $0.projectID == project.id && $0.stage == .lost }
    }

    /// The quote behind a project, if it has one.
    func quote(for project: Project) -> Deal? {
        deals.first { $0.projectID == project.id }
    }

    /// A project of her own gets a quote when she wants one: a deal tied to it, ready to price.
    @discardableResult
    func startQuote(for project: Project) -> Deal {
        if let existing = quote(for: project) { return existing }
        var d = Deal(client: project.client, title: project.name, source: "Added by hand", stage: .inquiry,
                     location: project.location, eventDate: project.shootDate, lastTouch: Date(), createdAt: Date())
        d.projectID = project.id
        d.contacts = (project.people ?? []).map { Contact(name: $0.name, role: $0.role, email: $0.email) }
        d.options = []
        d.events = [ProjectEvent(text: "Quote started")]
        add(d)
        return d
    }

    /// Every deal is a project from the moment it comes in, sitting at Quoting until it's booked.
    /// This gives any deal that doesn't have one its project. Safe to run any number of times.
    func giveEveryDealAProject(_ projects: ProjectStore) {
        var changed = false
        for i in deals.indices where deals[i].projectID == nil && deals[i].stage != .won {
            let d = deals[i]
            var p = Project(name: d.title.isEmpty ? d.client : d.title, client: d.client, shootDate: d.eventDate,
                            location: d.location, stage: d.stage == .lost ? .archived : .lead)
            p.events = d.events + (d.stage == .lost ? [ProjectEvent(text: "Didn't book")] : [])
            let people = d.contacts.map { ProjectPerson(name: $0.name, email: $0.email, role: $0.role.isEmpty ? "Client" : $0.role) }
            p.people = people.isEmpty ? nil : people
            projects.add(p)
            deals[i].projectID = p.id
            changed = true
        }
        if changed { save() }
    }

    /// Books the gig: the deal becomes a project at "Booked", carrying the chosen option's
    /// price, the milestones and the whole conversation history along with it.
    @discardableResult
    func markWon(_ deal: Deal, option: ScopeOption, projects: ProjectStore) -> UUID {
        guard var d = self.deal(id: deal.id) else { return UUID() }
        // It already is a project (every deal is): book it right there.
        if let own = d.projectID, projects.project(id: own) != nil {
            link(d, to: own, option: option, projects: projects)
            return own
        }
        let estimate = self.estimate(option)
        var project = Project(name: d.title, client: d.client, shootDate: d.eventDate, location: d.location, stage: .booked)
        project.events = d.events
            + d.milestones.map { ProjectEvent(text: "Planned: \($0.phase) · \($0.when)") }
            + [ProjectEvent(text: "Booked: \(option.name) (\(option.tagline))" + (estimate.hasPrice ? " at \(Money.string(estimate.total))" : ""))]
        project.emails = d.emails
        project.meetingNotes = d.meetingNotes
        projects.add(project)

        d.stage = .won
        d.chosenOptionID = option.id
        d.projectID = project.id
        d.lastTouch = Date()
        d.events.append(ProjectEvent(text: "Won with \(option.name)" + (estimate.hasPrice ? " · \(Money.string(estimate.total))" : "")))
        update(d)
        return project.id
    }

    /// Books a deal into a project that already exists (Emma made it herself): the deal is marked won
    /// with that option, and its emails, call notes, people and price go onto the project.
    func link(_ deal: Deal, to projectID: UUID, option: ScopeOption?, projects: ProjectStore) {
        guard var d = self.deal(id: deal.id) else { return }
        let ownProject = d.projectID == projectID
        let chosen = option ?? d.chosenOption ?? d.options.first
        // Booked into a project she made herself: the deal's own Quoting project isn't needed any more.
        if !ownProject, let old = d.projectID, let p = projects.project(id: old), p.stage == .lead,
           (p.timeEntries ?? []).isEmpty, (p.documents ?? []).isEmpty {
            projects.delete(p)
        }
        d.projectID = projectID
        d.stage = .won
        if let chosen { d.chosenOptionID = chosen.id }
        d.lastTouch = Date()
        let chosenPrice: Double? = chosen.flatMap { o in estimate(o).hasPrice ? estimate(o).total : nil }
        let price = d.noPrice == true || d.isRelationship ? nil : chosenPrice ?? d.ownPrice
        d.events.append(ProjectEvent(text: "Booked into its project" + (price.map { " · \(Money.string($0))" } ?? "")))
        update(d)
        for n in d.meetingNotes ?? [] { projects.attachNote(n, to: projectID) }
        projects.edit(projectID) { p in
            var people = p.people ?? []
            for c in d.contacts where !people.contains(where: {
                (!c.email.isEmpty && $0.email.lowercased() == c.email.lowercased()) || $0.name.lowercased() == c.name.lowercased()
            }) {
                people.append(ProjectPerson(name: c.name, email: c.email, role: c.role.isEmpty ? "Client" : c.role))
            }
            p.people = people.isEmpty ? nil : people
            if let price { p.price = price }
            if p.client.isEmpty { p.client = d.client }
            if p.shootDate == nil { p.shootDate = d.eventDate }
        }
        // The deal's emails go on the project when someone on the project is in them (all of them
        // when it's the deal's own project), and a project still at Quoting moves on to Planning.
        if let p = projects.project(id: projectID) {
            for t in d.emails ?? [] where ownProject || ProjectRelevance.belongs(t, to: p) { projects.attachEmail(t, to: projectID) }
            if p.stage == .lead {
                projects.edit(projectID) { p in
                    p.stage = .booked
                    p.events += d.milestones.map { ProjectEvent(text: "Planned: \($0.phase) · \($0.when)") }
                    p.events.append(ProjectEvent(text: "Booked" + (chosen.map { ": \($0.name) (\($0.tagline))" } ?? "")
                                                 + (price.map { " at \(Money.string($0))" } ?? "")))
                }
            }
        }
    }

    /// Adds a Zoom meeting summary, or refreshes it if it's already there.
    func attachNote(_ note: MeetingNote, to dealID: UUID) {
        guard var d = deal(id: dealID) else { return }
        var list = d.meetingNotes ?? []
        if let i = list.firstIndex(where: { $0.id == note.id }) {
            guard list[i] != note else { return }
            list[i] = note
        } else {
            list.append(note)
        }
        d.meetingNotes = list.sorted { $0.date > $1.date }
        update(d)
    }

    /// Takes a meeting summary off, for when it landed on the wrong one.
    func removeNote(_ noteID: String, from dealID: UUID) {
        guard var d = deal(id: dealID), let list = d.meetingNotes, list.contains(where: { $0.id == noteID }) else { return }
        d.meetingNotes = list.filter { $0.id != noteID }
        update(d)
    }

    /// Links a Gmail conversation to a deal, or refreshes it if it's already linked.
    func attachEmail(_ thread: EmailThread, to dealID: UUID) {
        guard var d = deal(id: dealID) else { return }
        var list = d.emails ?? []
        if let i = list.firstIndex(where: { $0.id == thread.id }) {
            guard list[i] != thread else { return }
            list[i] = thread
        } else {
            list.append(thread)
        }
        d.emails = list.sorted { $0.lastDate > $1.lastDate }
        update(d)
    }

    /// Takes a Gmail conversation off, for when it landed on the wrong deal.
    func removeEmail(_ threadID: String, from dealID: UUID) {
        guard var d = deal(id: dealID), let list = d.emails, list.contains(where: { $0.id == threadID }) else { return }
        d.emails = list.filter { $0.id != threadID }
        update(d)
    }

    // MARK: - Persistence

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: Self.url("deals.json")) {
            do { deals = try decoder.decode([Deal].self, from: data) }
            catch { NSLog("Lens: couldn't read deals.json: \(error)") }
        }
        loadRates(decoder)
        keepSentPrices()
    }

    /// Lens used to fill in a price from day rates whenever an option had none. It no longer does, so the
    /// options on quotes that already went out keep the price the client saw, written in as her price.
    /// Quotes not sent yet are left without a price until she picks one. Runs once.
    private func keepSentPrices() {
        let key = "pricesKeptFromDayRates"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        var changed = false
        for i in deals.indices where deals[i].stage != .inquiry {
            for j in deals[i].options.indices where deals[i].options[j].quote == nil {
                deals[i].options[j].quote = Estimator.estimate(deals[i].options[j], rates: rates).calculated
                deals[i].options[j].priceFrom = "typed"
                changed = true
            }
        }
        if changed { save() }
        UserDefaults.standard.set(true, forKey: key)
    }

    private func loadRates(_ decoder: JSONDecoder) {
        // Merge the saved card over the defaults, so fields added in later versions keep their defaults.
        if let data = try? Data(contentsOf: Self.url("rate_card.json")),
           let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let defaultsData = try? JSONEncoder().encode(RateCard()),
           var merged = try? JSONSerialization.jsonObject(with: defaultsData) as? [String: Any] {
            merged.merge(saved) { _, new in new }
            if let mergedData = try? JSONSerialization.data(withJSONObject: merged),
               let card = try? decoder.decode(RateCard.self, from: mergedData) {
                rates = card
            }
        }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .prettyPrinted
        guard let data = try? encoder.encode(deals) else { return }
        try? data.write(to: Self.url("deals.json"), options: .atomic)
    }

    private func saveRates() {
        guard let data = try? JSONEncoder().encode(rates) else { return }
        try? data.write(to: Self.url("rate_card.json"), options: .atomic)
    }

    static func url(_ name: String) -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Lens", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(name)
    }
}

import Foundation

/// The steps every gig moves through. Order matters: it drives the progress bar
/// shown wherever a project appears.
/// Each step is saved in projects.json by its number, so the numbers never change: a new step gets
/// a new number. The order the cases are written in is the order of the steps (use `order`, not the number).
enum ProjectStage: Int, Codable, CaseIterable, Identifiable {
    case lead = 0, booked = 1, deposit = 7, shoot = 2, edit = 3, delivered = 4, revisions = 8, paid = 5, retainer = 9, archived = 6

    var id: Int { rawValue }

    /// Where the step sits in the flow, from 0 (Quoting) up. Compare steps with this, never the saved number.
    var order: Int { Self.allCases.firstIndex(of: self) ?? 0 }

    /// The step before, along the usual flow. Ongoing retainer sits to the side: nothing comes before it.
    var previous: ProjectStage? {
        if self == .retainer { return nil }
        let flow = Self.flow
        guard let i = flow.firstIndex(of: self), i > 0 else { return nil }
        return flow[i - 1]
    }

    /// The usual flow from Quoting to Past projects. Ongoing retainer is a side step for repeat work, so it isn't in it.
    static var flow: [ProjectStage] { allCases.filter { $0 != .retainer } }

    /// "Step 5 of 8", "All steps done" or "Ongoing", for the top of a stage card.
    var stepText: String {
        switch self {
        case .archived: return "All steps done"
        case .retainer: return "Repeat work"
        default: return "Step \(order + 1) of 8"
        }
    }

    /// The step's name everywhere in Lens, read as what's happening now.
    var label: String {
        switch self {
        case .lead: return "Quoting"
        case .booked: return "Planning"
        case .deposit: return "Deposit paid"
        case .shoot: return "Shooting"
        case .edit: return "Editing"
        case .delivered: return "Getting paid"
        case .revisions: return "Revisions"
        case .paid: return "Wrapping up"
        case .retainer: return "Ongoing retainer"
        case .archived: return "Past projects"
        }
    }

    /// What the step means, in one plain sentence.
    var meaning: String {
        switch self {
        case .lead: return "Someone asked about it and it isn't booked yet. Quotes and first conversations live here."
        case .booked: return "They said yes, and the shoot hasn't happened yet."
        case .deposit: return "Booked and the deposit is in. The shoot is next."
        case .shoot: return "Being filmed or photographed now."
        case .edit: return "Shot, and you're editing it."
        case .delivered: return "They have it, and you're waiting to be paid."
        case .revisions: return "The client came back for changes or extra edits."
        case .paid: return "Paid, and not put away on the server yet."
        case .retainer: return "They book the same work every month or quarter. Each round keeps its own price and payment."
        case .archived: return "Done. Kept here so you can see all your past work."
        }
    }

    /// What gathers in this step, for a step that hasn't started or has nothing in it yet.
    var collects: String {
        switch self {
        case .lead: return "The inquiry, your quote, and the first emails and calls land here."
        case .booked: return "The shoot date and place, who's involved, the contract, call sheets and planning calls land here."
        case .deposit: return "The deposit, the signed contract and the final plans for shoot day land here."
        case .shoot: return "Shoot day: the photos and videos, and the hours you spend shooting."
        case .edit: return "The footage sorted by scene, camera or person, and the hours you spend editing."
        case .delivered: return "What you delivered, the invoice, and anything still owed."
        case .revisions: return "The changes they asked for, the extra editing hours, and any extra payment."
        case .paid: return "Payments in, what you kept, a testimonial, and moving the footage to the server."
        case .retainer: return "Each round's sessions, price and payment, and the date of the next session."
        case .archived: return "Where the footage went, and the final numbers."
        }
    }

    /// The button that moves a project into this step.
    var moveLabel: String {
        switch self {
        case .lead: return "Back to quoting"
        case .booked: return "Mark as booked"
        case .deposit: return "Mark deposit paid"
        case .shoot: return "Start shooting"
        case .edit: return "Start editing"
        case .delivered: return "Mark as delivered"
        case .revisions: return "They want changes"
        case .paid: return "Mark as paid"
        case .retainer: return "Make it an ongoing retainer"
        case .archived: return "Move to past projects"
        }
    }

    /// The step after, along the usual flow. An ongoing retainer ends in Past projects.
    var next: ProjectStage? {
        if self == .retainer { return .archived }
        let flow = Self.flow
        guard let i = flow.firstIndex(of: self), i + 1 < flow.count else { return nil }
        return flow[i + 1]
    }

    /// The eight working steps, Quoting to Wrapping up (Past projects isn't a step she works in, and Ongoing
    /// retainer is a side step).
    static var steps: [ProjectStage] { allCases.filter { $0 != .archived && $0 != .retainer } }

    /// The step a history line is about ("Paid", "Moved to Edit", "Shoot day at…"), if any.
    static func mentioned(in text: String) -> ProjectStage? {
        var t = text.lowercased().trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("moved to ") { t.removeFirst(9) }
        let starts: [(String, ProjectStage)] = [
            ("deposit", .deposit), ("paid", .paid), ("deliver", .delivered), ("shot", .shoot), ("shoot", .shoot),
            ("edit", .edit), ("booked", .booked), ("lead", .lead), ("inquiry", .lead), ("archiv", .archived),
            ("quoting", .lead), ("planning", .booked), ("getting paid", .delivered), ("wrapping up", .paid), ("put away", .archived),
            ("revision", .revisions), ("past project", .archived), ("didn't go through", .archived),
            ("ongoing retainer", .retainer), ("retainer", .retainer)
        ]
        return starts.first { t.hasPrefix($0.0) }?.1
    }
}

/// One line in a project's running history ("Booked", "Footage moved to the server"…).
struct ProjectEvent: Codable, Identifiable, Hashable {
    let id: UUID
    let date: Date
    let text: String

    init(date: Date = Date(), text: String) {
        self.id = UUID()
        self.date = date
        self.text = text
    }
}

/// Something Lens found in one of a project's emails that could go on the project: a person, where it is,
/// the budget, or a deliverable. She says Add or Skip; nothing changes until she does.
struct FoundDetail: Codable, Hashable, Identifiable {
    enum Kind: String, Codable {
        case person, location, budget, deliverable
        init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Kind(rawValue: raw) ?? .deliverable
        }
    }
    var id = UUID()
    var kind: Kind
    /// The thing itself: the person's name, the place, the deliverable.
    var value: String
    /// What the email says, in a short sentence.
    var text: String
    var email: String?
    var role: String?
    var amount: Double?
    /// The email it came from.
    var threadID: String?
    var subject: String?
    var link: String?
    var found: Date = Date()

    /// The same detail offered twice reads as one: the kind and the value (or the person's email).
    var key: String {
        let v = kind == .person ? (email?.isEmpty == false ? email! : value) : (kind == .budget ? String(Int(amount ?? 0)) : value)
        return kind.rawValue + ":" + v.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Someone working on or appearing in a project: the client, directors, interviewees, crew.
/// Meeting notes and emails that involve any of them land on the project.
struct ProjectPerson: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var email: String
    var role: String

    static let roles = ["Client", "Director", "Producer", "Interviewee", "Crew", "Editor", "Planning"]
}

/// A contract, treatment, call sheet or other file for a project: a link to Google Drive or
/// the web, or a file on the user's Mac. Lens only remembers where it is; the file stays put.
struct ProjectFile: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var kind: String
    /// A web address, or the full path of a file on the Mac.
    var location: String
    var added = Date()

    var isWebLink: Bool { location.lowercased().hasPrefix("http") }

    static let kinds = ["Proposal", "Quote", "Contract", "Treatment", "Call sheet", "Script", "Release form", "Other"]
}

/// One thing she hands over on a project: "3 minute film", "60 second social cut", "12 stills".
struct Deliverable: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var due: Date?
    /// The day it went to the client. Nil while it's still being made.
    var delivered: Date?
    /// She's working on it now.
    var started: Bool?

    init(name: String, due: Date? = nil) {
        self.name = name
        self.due = due
    }

    var isDone: Bool { delivered != nil }

    /// "Delivered", "In progress" or "Not started".
    var status: String { isDone ? "Delivered" : started == true ? "In progress" : "Not started" }

    /// "Due Fri, Dec 18", "Delivered Thu, Dec 10", or nothing.
    var when: String? {
        let f: (Date) -> String = { $0.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) }
        if let delivered { return "Delivered " + f(delivered) }
        return due.map { "Due " + f($0) }
    }

    var isLate: Bool { !isDone && (due.map { $0 < Calendar.current.startOfDay(for: Date()) } ?? false) }
}

/// Something Lens put on a project by itself (a Zoom note, an email, a person), so the user can see it
/// on the project and undo it with Move or Not this project.
struct AutoFiled: Codable, Hashable, Identifiable {
    enum Kind: String, Codable { case note, email, person }

    var id = UUID()
    var kind: Kind
    /// The meeting note's id, the email conversation's id, or the person's email address.
    var itemID: String
    var title: String
    /// Where it came from, as the user sees it: "Zoom call", "Email", "Emails and calls".
    var source: String
    var date = Date()
}

/// A gig. Footage, history and (later) money and gear all hang off this.
struct Project: Codable, Identifiable, Hashable {
    let id: UUID
    var name: String
    var client: String
    var shootDate: Date?
    var location: String
    /// The project's footage folder on the working drive.
    var folderPath: String?
    /// Where the footage went when it was moved to the server.
    var archivedPath: String?
    var stage: ProjectStage
    var events: [ProjectEvent]
    let createdAt: Date
    /// Proof for future proposals.
    var testimonial: String?
    var portfolioURL: String?
    /// Gmail conversations about this project. Optional so older saved projects still load.
    var emails: [EmailThread]?
    /// Zoom meeting summaries for this project. Optional so older saved projects still load.
    var meetingNotes: [MeetingNote]?
    /// The people on this project. Optional so older saved projects still load.
    var people: [ProjectPerson]?
    /// Words that point to this project in meeting titles and notes ("CU", "documentary").
    var keywords: [String]?
    /// Contracts, treatments, call sheets and other files. Optional so older saved projects still load.
    var documents: [ProjectFile]?
    /// Hours spent on this project. Optional so older saved projects still load.
    var timeEntries: [TimeEntry]?
    /// When the running timer started, if it's running. Saved so it survives quitting Lens.
    var timerStartedAt: Date?
    /// What the running timer is counting (Shoot, Edit…).
    var timerKind: TimeKind?
    /// Zoom calls and calendar events the user said not to count as time.
    var skippedTimeSources: [String]?
    /// What the user is charging, when it isn't already on a won deal in Pipeline.
    var price: Double?
    /// What Lens filed on this project by itself lately, newest first. Optional so older saved projects still load.
    var autoFiled: [AutoFiled]?
    /// Email addresses the user said aren't on this project, so Lens doesn't add them again.
    var notPeople: [String]?
    /// The picture she picked for this project's tile. Nil means Lens picks one from the footage folder.
    var coverPath: String?
    /// The few lines at the top of the project page: what it is, how it came in, where it stands.
    /// Lens writes it from the emails, notes and people; nil until it has.
    var summary: String?
    /// What the summary was written from, so Lens only writes it again when something changed.
    var summaryKey: String?
    /// The last shoot day, for a shoot over more than one day (the first is `shootDate`). Optional so older
    /// saved projects still load; nil means a one-day shoot.
    var shootEndDate: Date?
    /// She said this one didn't go through (it sits with past projects). Optional so older saved projects still load.
    var didntHappen: Bool?
    /// Every important date on the project, each with a type: discovery call, shoot days, deliveries,
    /// reviews. Optional so older saved projects still load; nil means it hasn't been filled from
    /// `shootDate` yet (see `settleKeyDates`). `shootDate` and `shootEndDate` follow the Shoot day entries.
    var keyDates: [KeyDate]?
    /// Dates Lens found in email that she hasn't said yes or no to yet. Optional so older saved projects still load.
    var suggestedDates: [KeyDate]?
    /// Suggestions she turned down ("review:2027-03-04"), so Lens doesn't offer them again.
    var skippedKeyDates: [String]?
    /// People, a location, a budget or deliverables Lens found in this project's emails, waiting for her to
    /// say Add or Skip. Optional so older saved projects still load.
    var foundDetails: [FoundDetail]?
    /// Details she skipped or added (`FoundDetail.key`), so Lens doesn't offer them again.
    var settledDetails: [String]?
    /// Mail from these goes on this project by itself: an address ("sam at bloomco.example") or everyone at an
    /// organisation ("@bloomco.example"). Optional so older saved projects still load.
    var mailFrom: [String]?
    /// Her own notes on how the project went: what she quoted, what it really took, what she'd do differently.
    /// Ask Lens reads these when she prices new work. Optional so older saved projects still load.
    var reflection: String?
    /// What she's handing over: the film, a social cut, the stills, each with a due day and whether it's gone.
    /// Optional so older saved projects still load; nil means none added yet (see `deliverableList`).
    var deliverables: [Deliverable]?
    /// Repeat work booked every month or quarter: how often, the next session and each finished round.
    /// Optional so older saved projects still load; nil for a one-off job.
    var retainer: Retainer?

    init(name: String, client: String = "", shootDate: Date? = nil, location: String = "",
         folderPath: String? = nil, stage: ProjectStage = .lead) {
        self.id = UUID()
        self.name = name
        self.client = client
        self.shootDate = shootDate
        self.location = location
        self.folderPath = folderPath
        self.archivedPath = nil
        self.stage = stage
        self.events = [ProjectEvent(text: "Project created")]
        self.createdAt = Date()
        self.keyDates = shootDate.map { [KeyDate(kind: .shoot, date: $0)] } ?? []
    }

    var folderURL: URL? { folderPath.map { URL(fileURLWithPath: $0) } }

    /// True once the footage has been moved off the working drive.
    var isOnServer: Bool { archivedPath != nil }

    /// Files from the latest scan that live inside this project's folder.
    func files(in all: [MediaFile]) -> [MediaFile] {
        guard let folderPath else { return [] }
        let prefix = folderPath.hasSuffix("/") ? folderPath : folderPath + "/"
        return all.filter { $0.path.hasPrefix(prefix) }
    }
}

// MARK: - Ongoing retainer

/// How often a retainer client books the work.
enum RetainerCadence: String, Codable, CaseIterable, Identifiable {
    case monthly, quarterly
    var id: String { rawValue }

    var label: String { self == .monthly ? "Monthly" : "Quarterly" }
    /// "a month", "a quarter"
    var per: String { self == .monthly ? "a month" : "a quarter" }
    var months: Int { self == .monthly ? 1 : 3 }

    /// A cadence saved by a newer Lens that this one doesn't know reads as Quarterly, so the file still loads.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = RetainerCadence(rawValue: raw) ?? .quarterly
    }

    /// The start of the next month or quarter after a day.
    func nextStart(after day: Date) -> Date {
        let cal = Calendar.current
        var c = cal.dateComponents([.year, .month], from: day)
        let month = c.month ?? 1
        c.month = self == .quarterly ? ((month - 1) / 3) * 3 + 1 : month
        c.day = 1
        let start = cal.date(from: c) ?? day
        return cal.date(byAdding: .month, value: months, to: start) ?? day
    }

    /// One round on from a session day (Mar 12 to Jun 12 for quarterly).
    func following(_ day: Date) -> Date {
        Calendar.current.date(byAdding: .month, value: months, to: day) ?? day.addingTimeInterval(Double(months) * 30 * 86400)
    }

    /// What a round is called: "Q4 2026" or "December 2026".
    func roundName(for day: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month], from: day)
        if self == .quarterly { return "Q\(((c.month ?? 1) - 1) / 3 + 1) \(c.year ?? 0)" }
        return day.formatted(.dateTime.month(.wide).year())
    }
}

/// One finished round of a retainer (Q4, say), kept with its own price and what was paid for it.
struct RetainerRound: Codable, Hashable, Identifiable {
    var id = UUID()
    /// "Q4 2026" or "December 2026".
    var name: String
    /// The day she marked it finished. Payments from the round before up to this day belong to it.
    var finished: Date
    var price: Double?
    var paid: Double?
}

/// Repeat work: how often, the next session, the price of a round and every finished round.
struct Retainer: Codable, Hashable {
    var cadence: RetainerCadence
    var nextSession: Date?
    /// What one round costs. Nil means the project's own price.
    var roundPrice: Double?
    /// Finished rounds, oldest first. Optional so it can grow without breaking saved files.
    var rounds: [RetainerRound]?
    /// When it became a retainer: the first round's payments count from here.
    var started: Date?

    init(cadence: RetainerCadence, nextSession: Date? = nil, roundPrice: Double? = nil, started: Date? = Date()) {
        self.cadence = cadence
        self.nextSession = nextSession
        self.roundPrice = roundPrice
        self.started = started
    }

    /// Where the round she's in now began: the day the last one finished, or the day it became a retainer.
    var roundStart: Date { rounds?.last?.finished ?? started ?? .distantPast }

    /// "Quarterly · next session Mar 2"
    var line: String {
        var parts = [cadence.label + " retainer"]
        if let nextSession { parts.append("next session " + nextSession.formatted(.dateTime.month(.abbreviated).day())) }
        return parts.joined(separator: " · ")
    }
}

extension Project {
    /// What one round of this retainer costs: its own round price, else the project's price.
    var roundPrice: Double? { retainer?.roundPrice ?? price }

    /// Turns it into a retainer (or changes one), keeping any rounds already finished. A new one starts with the
    /// next session at the start of the coming month or quarter, unless a day is given.
    mutating func makeRetainer(cadence: RetainerCadence? = nil, nextSession: Date? = nil, roundPrice: Double? = nil) {
        var r = retainer ?? Retainer(cadence: cadence ?? .quarterly, roundPrice: price)
        if let cadence { r.cadence = cadence }
        if let nextSession { r.nextSession = nextSession }
        if r.nextSession == nil { r.nextSession = r.cadence.nextStart(after: Date()) }
        if let roundPrice, roundPrice > 0 { r.roundPrice = roundPrice }
        retainer = r
    }

    /// Closes the round she's in now: it goes in the retainer's history with its price and what was paid, a line
    /// goes in the timeline, and the next session moves on one round. Returns the round.
    @discardableResult
    mutating func finishRound(paid: Double?, name: String? = nil, on day: Date = Date()) -> RetainerRound? {
        guard var r = retainer else { return nil }
        let session = r.nextSession ?? day
        let own = (name ?? "").trimmingCharacters(in: .whitespaces)
        let round = RetainerRound(name: own.isEmpty ? r.cadence.roundName(for: min(session, day)) : own,
                                  finished: day, price: roundPrice, paid: paid)
        r.rounds = (r.rounds ?? []) + [round]
        var next = r.cadence.following(session)
        let today = Calendar.current.startOfDay(for: day)
        while next < today { next = r.cadence.following(next) }
        r.nextSession = next
        retainer = r
        var text = "\(round.name) round finished"
        if let price = round.price { text += ": \(Money.short(price))" }
        if let paid = round.paid { text += round.price == nil ? ": \(Money.short(paid)) paid" : ", \(Money.short(paid)) paid" }
        events.append(ProjectEvent(date: day, text: text))
        return round
    }
}

// MARK: - Key dates

/// What a key date is for.
enum KeyDateKind: String, Codable, CaseIterable, Identifiable {
    case discovery, shoot, delivery, review, revision, event, payment, other

    var id: String { rawValue }

    var label: String {
        switch self {
        case .discovery: return "Discovery call"
        case .shoot: return "Shoot day"
        case .delivery: return "Delivery due"
        case .review: return "Client review due"
        case .revision: return "Revision due"
        case .event: return "Event or go-live"
        case .payment: return "Payment due"
        case .other: return "Other"
        }
    }

    var icon: String {
        switch self {
        case .discovery: return "phone.fill"
        case .shoot: return "video.fill"
        case .delivery: return "shippingbox.fill"
        case .review: return "eye.fill"
        case .revision: return "pencil"
        case .event: return "star.fill"
        case .payment: return "dollarsign.circle.fill"
        case .other: return "calendar"
        }
    }

    /// A type saved by a newer Lens that this one doesn't know reads as Other, so the file still loads.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = KeyDateKind(rawValue: raw) ?? .other
    }

    /// The type a calendar event or email subject points to, from its words.
    static func guess(_ text: String) -> KeyDateKind? {
        let t = text.lowercased()
        let words: [(KeyDateKind, [String])] = [
            (.discovery, ["discovery", "intro call", "introductory", "consult", "get to know", "kickoff", "kick-off"]),
            (.review, ["review", "feedback", "rough cut", "first cut", "screening"]),
            (.revision, ["revision", "changes due", "recut", "re-cut"]),
            (.payment, ["invoice", "payment", "balance due", "deposit"]),
            (.delivery, ["deliver", "final cut", "hand off", "handoff"]),
            (.event, ["launch", "go-live", "go live", "premiere", "event", "wedding", "gala", "conference"]),
            (.shoot, ["shoot", "film", "filming", "b-roll", "broll", "interview", "on set", "photo"])
        ]
        return words.first { $0.1.contains { t.contains($0) } }?.0
    }
}

/// How long a shoot day is.
enum ShootLength: String, Codable, CaseIterable, Identifiable {
    case full, half, hours
    var id: String { rawValue }
    var label: String {
        switch self {
        case .full: return "Full day"
        case .half: return "Half day"
        case .hours: return "Hours"
        }
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ShootLength(rawValue: raw) ?? .full
    }
}

/// One important date on a project, with what it's for.
struct KeyDate: Codable, Hashable, Identifiable {
    var id = UUID()
    var kind: KeyDateKind
    var date: Date
    /// True when the time of day matters (a call at 2pm); otherwise only the day shows.
    var hasTime: Bool?
    /// Her own name for it, for Other ("Music licence sorted").
    var label: String?
    var note: String?
    /// For a shoot day: full, half or a number of hours.
    var length: ShootLength?
    var hours: Double?
    /// Where a suggested date came from ("email"); nil for one she added.
    var source: String?

    init(kind: KeyDate.Kind, date: Date, hasTime: Bool? = nil, label: String? = nil, note: String? = nil) {
        self.kind = kind
        self.date = date
        self.hasTime = hasTime
        self.label = label
        self.note = note
        if kind == .shoot { length = .full }
    }

    typealias Kind = KeyDateKind

    /// What it's called on screen: "Half shoot day", "Delivery due", or her own label.
    var title: String {
        switch kind {
        case .shoot:
            switch length ?? .full {
            case .full: return "Shoot day"
            case .half: return "Half shoot day"
            case .hours:
                guard let h = hours, h > 0 else { return "Shoot day" }
                return "Shoot day, \(h.formatted(.number.precision(.fractionLength(0...1)))) hours"
            }
        case .other:
            let own = (label ?? "").trimmingCharacters(in: .whitespaces)
            return own.isEmpty ? "Other" : own
        default: return kind.label
        }
    }

    /// "Tue, Mar 3" or "Tue, Mar 3, 2:00 PM".
    var when: String {
        let day = date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        return hasTime == true ? day + ", " + date.formatted(date: .omitted, time: .shortened) : day
    }

    var isAhead: Bool { date >= Calendar.current.startOfDay(for: Date()) }

    /// The type and the day, for telling whether a suggestion is already in or was turned down.
    var dayKey: String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return "\(kind.rawValue):\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }
}

extension Project {
    /// What she's handing over. Before she adds any, deliverables Lens once noted from emails
    /// ("Deliverable: 60 second cut" in the history) show here, so nothing found earlier is lost.
    var deliverableList: [Deliverable] {
        if let deliverables { return deliverables }
        return events.compactMap { e in
            guard e.text.hasPrefix("Deliverable: ") else { return nil }
            let name = String(e.text.dropFirst(13)).trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? nil : Deliverable(name: name)
        }
    }

    /// Every key date, earliest first.
    var dates: [KeyDate] { (keyDates ?? []).sorted { $0.date < $1.date } }

    /// Only the entries typed as Shoot day, earliest first.
    var shootDays: [KeyDate] { dates.filter { $0.kind == .shoot } }

    /// The next key date from today on.
    var nextKeyDate: KeyDate? { dates.first(where: \.isAhead) }

    /// The next shoot day from today on, or the last one if they're all past.
    var nextShootDay: Date? { shootDays.first(where: \.isAhead)?.date ?? shootDays.last?.date }

    /// True when one of the shoot days falls on this day.
    func shoots(on day: Date) -> Bool {
        shootDays.contains { Calendar.current.isDate($0.date, inSameDayAs: day) }
    }

    /// True when there's already a date of this type on that day, or she turned it down.
    func knows(_ k: KeyDate) -> Bool {
        let cal = Calendar.current
        return (keyDates ?? []).contains { $0.kind == k.kind && cal.isDate($0.date, inSameDayAs: k.date) }
            || (skippedKeyDates ?? []).contains(k.dayKey)
    }

    /// Offers a date Lens found, unless it's already there, already offered or turned down.
    mutating func suggest(_ k: KeyDate) {
        guard !knows(k) else { return }
        let cal = Calendar.current
        var list = suggestedDates ?? []
        guard !list.contains(where: { cal.isDate($0.date, inSameDayAs: k.date) && $0.kind == k.kind }) else { return }
        list.append(k)
        suggestedDates = list.sorted { $0.date < $1.date }
    }

    /// Puts in new key dates and keeps the first and last shoot day (`shootDate`, `shootEndDate`) in step.
    mutating func setKeyDates(_ list: [KeyDate]) {
        keyDates = list.sorted { $0.date < $1.date }
        syncShootDates()
    }

    private mutating func syncShootDates() {
        let shoots = shootDays
        shootDate = shoots.first?.date
        if let first = shoots.first, let last = shoots.last, !Calendar.current.isDate(first.date, inSameDayAs: last.date) {
            shootEndDate = last.date
        } else {
            shootEndDate = nil
        }
    }

    /// Fills key dates from the old first and last shoot day the first time, and picks up a shoot date
    /// set somewhere else in Lens (a won deal, the edit sheet), so the two never disagree.
    mutating func settleKeyDates() {
        let cal = Calendar.current
        guard var list = keyDates else {
            var made: [KeyDate] = []
            if let start = shootDate {
                made.append(KeyDate(kind: .shoot, date: start))
                if let end = shootEndDate, end > start {
                    // Every day of the old range, up to two weeks; past that, only the first and last.
                    var day = cal.date(byAdding: .day, value: 1, to: start) ?? end
                    let days = cal.dateComponents([.day], from: cal.startOfDay(for: start), to: cal.startOfDay(for: end)).day ?? 0
                    if days <= 14 {
                        while cal.startOfDay(for: day) <= cal.startOfDay(for: end) {
                            made.append(KeyDate(kind: .shoot, date: day))
                            day = cal.date(byAdding: .day, value: 1, to: day) ?? end.addingTimeInterval(86400)
                        }
                    } else {
                        made.append(KeyDate(kind: .shoot, date: end))
                    }
                }
            }
            keyDates = made
            syncShootDates()
            return
        }
        let first = shootDays.first?.date
        guard first != shootDate else { return }
        // Something else changed the shoot date: move the first shoot day, add one, or clear them.
        if let new = shootDate {
            if let i = list.firstIndex(where: { $0.kind == .shoot && $0.date == first }) {
                list[i].date = new
            } else {
                list.append(KeyDate(kind: .shoot, date: new))
            }
        } else {
            list.removeAll { $0.kind == .shoot }
        }
        setKeyDates(list)
    }
}

/// One key date with the project it belongs to, for lists across every project (Today, the week).
struct ProjectKeyDate: Identifiable {
    let project: Project
    let date: KeyDate
    var id: UUID { date.id }
}

extension Array where Element == Project {
    /// Every key date from these projects that falls on this day, earliest first.
    func keyDates(on day: Date) -> [ProjectKeyDate] {
        let cal = Calendar.current
        return flatMap { p in p.dates.filter { cal.isDate($0.date, inSameDayAs: day) }.map { ProjectKeyDate(project: p, date: $0) } }
            .sorted { $0.date.date < $1.date.date }
    }

    /// Every key date from these projects from `start` up to (not including) `end`, earliest first.
    func keyDates(from start: Date, to end: Date) -> [ProjectKeyDate] {
        flatMap { p in p.dates.filter { $0.date >= start && $0.date < end }.map { ProjectKeyDate(project: p, date: $0) } }
            .sorted { $0.date.date < $1.date.date }
    }
}

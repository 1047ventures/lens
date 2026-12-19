import Foundation

/// Where a potential gig is before it becomes a booked project.
enum DealStage: Int, Codable, CaseIterable, Identifiable {
    case inquiry, proposalOut, talking, won, lost

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .inquiry: return "New inquiry"
        case .proposalOut: return "Quote sent"
        case .talking: return "Quote sent"
        case .won: return "Booked"
        case .lost: return "Didn't book"
        }
    }

    var isOpen: Bool { self == .inquiry || self == .proposalOut || self == .talking }

    /// Days without contact before a deal at this stage needs a nudge.
    var staleAfterDays: Int {
        switch self {
        case .inquiry: return 2
        case .proposalOut: return 7
        case .talking: return 10
        default: return .max
        }
    }
}

/// Add-ons beyond the main film. Each carries its own edit time.
enum Extra: String, Codable, CaseIterable, Identifiable {
    case trailer, socialCut, verticalCut, stills, interviewLibrary, rawFootage

    var id: String { rawValue }

    var label: String {
        switch self {
        case .trailer: return "60–90 sec trailer"
        case .socialCut: return "30 sec social cut"
        case .verticalCut: return "Vertical version"
        case .stills: return "Edited stills"
        case .interviewLibrary: return "Edited interview library"
        case .rawFootage: return "Raw footage + project files"
        }
    }

    var shortLabel: String {
        switch self {
        case .trailer: return "Trailer"
        case .socialCut: return "Social cut"
        case .verticalCut: return "Vertical"
        case .stills: return "Stills"
        case .interviewLibrary: return "Interview library"
        case .rawFootage: return "Raw footage"
        }
    }

    /// Extras that come in a number ("3 vertical clips", "10 stills").
    var hasQuantity: Bool { self == .socialCut || self == .verticalCut || self == .stills }

    var defaultQuantity: Int { self == .stills ? 10 : 1 }

    /// How the deliverable reads on the proposal, with its quantity.
    func deliverable(_ quantity: Int) -> String {
        switch self {
        case .socialCut: return quantity == 1 ? "30 sec social cut" : "\(quantity) × 30 sec social cuts"
        case .verticalCut: return quantity == 1 ? "Vertical version" : "\(quantity) vertical clips"
        case .stills: return "\(quantity) edited stills"
        default: return label
        }
    }
}

/// Kinds of work the user can hand to someone cheaper and net the difference.
enum WorkType: String, Codable, CaseIterable, Identifiable {
    case planning, editing, extras, media
    var id: String { rawValue }
    var label: String {
        switch self {
        case .planning: return "Planning"
        case .editing: return "Editing"
        case .extras: return "Extras"
        case .media: return "Media"
        }
    }

    var shortLabel: String {
        switch self {
        case .planning: return "Plan"
        case .editing: return "Edit"
        case .extras: return "Extras"
        case .media: return "Media"
        }
    }
}

/// One way of doing the job. A deal usually carries one (simple gigs) or three
/// (full vision / close to it / bare bones). Every number on the proposal comes from these dials.
struct ScopeOption: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String            // "Option A"
    var tagline: String         // "Full vision"
    var pitch: String           // one sentence for the comparison table

    var localDays: Int
    var travelDays: Int         // out-of-state shoot days
    var travelPlaces: String    // "Nevada, Cincinnati"
    var localCrew: Int          // collaborators beside the owner on local days
    var travelCrew: Int         // collaborators beside the owner on travel days
    var interviewees: Int       // upper bound shown as "up to N"
    var filmMinutes: Int        // upper bound of the main film
    var revisionRounds: Int
    var extras: [Extra]
    var clientTakesOn: [String] // work shifted to the client to bring the price down
    var travelAllowance: Double // passed through on top of the fee
    var quote: Double?          // what the owner actually charges; nil = use the calculated price
    var note: String            // fine print about trade-offs
    /// Work handed to someone cheaper on this option. Optional so older saved deals still load.
    var handOff: [WorkType]? = nil

    var handedOff: Set<WorkType> { Set(handOff ?? []) }

    /// Cameras rolling on a local day. Defaults to one per person, up to three.
    var cameras: Int? = nil
    var cameraCount: Int {
        get { cameras ?? min(1 + localCrew, 3) }
        set { cameras = newValue }
    }

    /// How many of each countable extra, keyed by Extra raw value.
    var quantities: [String: Int]? = nil
    func quantity(_ extra: Extra) -> Int { quantities?[extra.rawValue] ?? extra.defaultQuantity }
    mutating func setQuantity(_ extra: Extra, _ n: Int) {
        var q = quantities ?? [:]
        q[extra.rawValue] = n
        quantities = q
    }

    var shootDays: Int { localDays + travelDays }

    // Smaller shoots. Optional so older saved deals still load.
    /// Local half days (about 4 to 5 hours on set).
    var halfDays: Int? = nil
    /// Local filming booked by the hour.
    var shootHours: Int? = nil
    /// "footage": edited images and B-roll only, no final film edit. nil means a finished film.
    var deliverable: String? = nil

    var halfDayCount: Int {
        get { halfDays ?? 0 }
        set { halfDays = newValue > 0 ? newValue : nil }
    }
    var hourCount: Int {
        get { shootHours ?? 0 }
        set { shootHours = newValue > 0 ? newValue : nil }
    }
    var footageOnly: Bool {
        get { deliverable == "footage" }
        set { deliverable = newValue ? "footage" : nil }
    }
    // Emma's own numbers for this job, used instead of the rate card's rules of thumb. Optional so older
    // saved deals still load; nil means "work it out from my rates".
    var planningHoursSet: Double? = nil
    var editHoursSet: Double? = nil
    var mediaHoursSet: Double? = nil
    var gearCostSet: Double? = nil
    /// Emma's rates for this job when they differ from her rate card.
    var dayRateSet: Double? = nil
    var halfDayRateSet: Double? = nil
    var hourRateSet: Double? = nil
    /// Budget lines she typed in herself (category → amount). When set, the total follows her lines.
    var lineSet: [String: Double]? = nil

    /// Shoot time in full-day equivalents, for planning, gear and media.
    var filmDayEquivalent: Double { Double(shootDays) + Double(halfDayCount) * 0.5 + Double(hourCount) / 8 }

    // Built from one of her own offers. Optional so older saved deals still load.
    /// The offer this option started from, by name ("Brand photo session").
    var offerName: String? = nil
    /// What the client gets, in her words, one item per line. When set, the proposal lists these
    /// instead of the film-day breakdown.
    var includes: [String]? = nil
    /// Where the price came from: "package" (her offer's price), "calculator" (a number she picked in the
    /// pricing chat) or "typed". Nil for older options.
    var priceFrom: String? = nil

    var includedItems: [String] { (includes ?? []).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
    /// Started from one of her offers or a size of job: priced as a package, not from day rates.
    var isPackage: Bool { offerName != nil || !(includes ?? []).isEmpty }
}

struct Contact: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var role: String
    var email: String
}

/// A Gmail conversation linked to a deal or project, so opening it shows who said what.
struct EmailThread: Codable, Hashable, Identifiable {
    var id: String          // Gmail's thread id
    var subject: String
    var from: String        // who wrote the latest message
    var snippet: String     // the start of the latest message
    var lastDate: Date
    var messageCount: Int
    var link: String        // opens the conversation in Gmail
    /// Everyone on the conversation except the user, as "Name <email>". Optional so older saved links still load.
    var people: [String]? = nil
}

/// A Zoom AI Companion summary of a call, attached to a deal or project. It comes either straight
/// from Zoom (the full summary) or, when Zoom isn't connected, from the summary email in Gmail.
struct MeetingNote: Codable, Hashable, Identifiable {
    var id: String          // Gmail's thread id for the summary email, or "zoom:<meeting uuid>"
    var title: String       // the meeting's name, e.g. "Smith wedding planning"
    var date: Date
    var summary: String     // the email text, or the overview for a summary read from Zoom
    var link: String        // opens the summary email in Gmail, or the summary in Zoom
    // Added for summaries read straight from Zoom. Optional so older saved notes still load.
    var source: String?                 // "zoom" when read from Zoom; nil for the Gmail email
    var zoomMeetingID: String?          // Zoom's id for that one meeting (its uuid)
    var overview: String?
    var sections: [MeetingNoteSection]?
    var nextSteps: [String]?
    var people: [MeetingPerson]?
    /// Email addresses of the people on the call, when the summary email lists them. Optional so older notes still load.
    var attendees: [String]? = nil
    /// Everything that was said, for calls recorded with Zoom My Notes. Optional so older notes still load.
    var transcript: String? = nil

    /// Read straight from Zoom: a meeting's AI summary ("zoom") or a My Notes note ("zoom_notes").
    var fromZoom: Bool { source == "zoom" || source == "zoom_notes" }
    /// A call Emma recorded with Zoom My Notes (often a phone call).
    var fromMyNotes: Bool { source == "zoom_notes" }

    /// Everything in the note as plain text, for matching and for Ask Lens.
    var fullText: String {
        var parts: [String] = []
        if let overview, !overview.isEmpty { parts.append(overview) } else if !summary.isEmpty { parts.append(summary) }
        for s in sections ?? [] { parts.append(s.title.isEmpty ? s.text : "\(s.title)\n\(s.text)") }
        if let steps = nextSteps, !steps.isEmpty { parts.append("Next steps\n" + steps.map { "- \($0)" }.joined(separator: "\n")) }
        if let people, !people.isEmpty {
            parts.append("In the meeting: " + people.map { $0.email.isEmpty ? $0.name : "\($0.name) <\($0.email)>" }.joined(separator: ", "))
        }
        if let transcript, !transcript.isEmpty { parts.append("Transcript\n" + transcript) }
        return parts.joined(separator: "\n\n")
    }

    /// True when the note has more than the short text (sections, next steps or people).
    var hasDetails: Bool {
        !(sections ?? []).isEmpty || !(nextSteps ?? []).isEmpty || !(people ?? []).isEmpty
    }
}

/// One titled part of a Zoom summary, e.g. "Shoot schedule" and what was said about it.
struct MeetingNoteSection: Codable, Hashable {
    var title: String
    var text: String
}

/// Someone who was in the meeting.
struct MeetingPerson: Codable, Hashable {
    var name: String
    var email: String
}

struct Milestone: Codable, Hashable, Identifiable {
    var id = UUID()
    var phase: String
    var when: String
}

struct ChecklistItem: Codable, Hashable, Identifiable {
    var id = UUID()
    var text: String
    var done: Bool
}

/// A titled paragraph: creative pillars, choices to make together.
struct Point: Codable, Hashable, Identifiable {
    var id = UUID()
    var title: String
    var text: String
}

/// The words of the proposal. Today the user writes or pastes them; once the home server is
/// running, the local AI drafts them from the inquiry and call notes for her to approve.
struct ProposalStory: Codable, Hashable {
    var headline = ""
    var logline = ""
    var callout = ""
    var whyTitle = ""
    var why: [String] = []
    var feelings: [String] = []
    var approachTitle = ""
    var pillars: [Point] = []
    var choices: [Point] = []

    var isEmpty: Bool { headline.isEmpty && logline.isEmpty && why.isEmpty && pillars.isEmpty }
}

/// The six questions from the discovery call. Everything else in the proposal flows from these.
struct Discovery: Codable, Hashable {
    var goal = ""           // what the video has to do, in their words
    var audience = ""
    var whereWatched = ""
    var onCamera = ""
    var locations = ""
    var formats = ""
    var goLive: Date?
    var callDate: Date?

    var answered: Int {
        [goal, audience, whereWatched, onCamera, locations, formats]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count + (goLive == nil ? 0 : 1)
    }
    static let questionCount = 7
}

/// Money and promises in writing: deposit, payments, rights, what happens if plans change.
struct DealTerms: Codable, Hashable {
    var depositPercent: Double
    var paymentSchedule: String
    var usageRights: String
    var cancellation: String
    var weather: String
}

/// Something extra the client can add, priced separately so scope creep gets paid for.
struct AddOn: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var price: Double
    var note: String
}

struct Deal: Codable, Identifiable, Hashable {
    var id = UUID()
    var client: String
    var title: String
    var source: String              // "Email", "Website form", "Referral"…
    var stage: DealStage
    var contacts: [Contact] = []
    var location: String = ""
    var eventDate: Date?
    var budgetHint: String = ""     // what the client said about money, verbatim-ish
    var callNotes: String = ""
    var options: [ScopeOption] = []
    var chosenOptionID: UUID?
    var story = ProposalStory()
    var milestones: [Milestone] = []
    var nextSteps: [ChecklistItem] = []
    var originalLinks: [String] = []  // decks made outside the app
    var events: [ProjectEvent] = []
    var lastTouch: Date
    var lostReason: String?
    var projectID: UUID?
    var createdAt: Date

    // Filled in by the proposal builder. Optional so older saved deals still load.
    var discovery: Discovery?
    var exclusions: [String]?
    var formats: [String]?
    var approachNote: String?
    var shootStart: Date?
    var addOns: [AddOn]?
    var terms: DealTerms?
    var proofProjectIDs: [UUID]?
    var testimonial: String?
    var acceptHow: String?
    var expiresOn: Date?
    var nameChecked: Bool?
    var shortProposal: Bool?
    /// Gmail conversations about this deal. Optional so older saved deals still load.
    var emails: [EmailThread]?
    /// Zoom meeting summaries for this deal. Optional so older saved deals still load.
    var meetingNotes: [MeetingNote]?
    /// She cleared the price: no price shows and the options don't fill one in. Optional so older saved deals still load.
    var noPrice: Bool?
    /// Her own price for a deal with no options left. Optional so older saved deals still load.
    var ownPrice: Double?
    /// A connection she's building, not a job to quote: no price, gentle check-ins instead of quote follow-ups.
    /// Optional so older saved deals still load.
    var relationship: Bool?

    var isRelationship: Bool { relationship == true }

    var disc: Discovery {
        get { discovery ?? Discovery() }
        set { discovery = newValue }
    }

    /// When the proposal should go out: 48 hours after the discovery call.
    var proposalDue: Date? {
        disc.callDate.map { $0.addingTimeInterval(48 * 3600) }
    }

    var chosenOption: ScopeOption? {
        options.first { $0.id == chosenOptionID }
    }

    func daysSinceTouch(now: Date = Date()) -> Int {
        Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: lastTouch),
                                        to: Calendar.current.startOfDay(for: now)).day ?? 0
    }

    /// Days without contact before a relationship is worth a gentle check-in.
    static let checkInAfterDays = 30

    var isStale: Bool {
        stage.isOpen && daysSinceTouch() >= (isRelationship ? Self.checkInAfterDays : stage.staleAfterDays)
    }
}

extension ScopeOption {
    static func starter() -> ScopeOption {
        ScopeOption(name: "Option A", tagline: "The plan", pitch: "", localDays: 1, travelDays: 0, travelPlaces: "",
                    localCrew: 1, travelCrew: 1, interviewees: 2, filmMinutes: 3, revisionRounds: 2, extras: [],
                    clientTakesOn: [], travelAllowance: 0, quote: nil, note: "")
    }

    /// An option built from one of her offers: its name, time and what's included. No price yet: she
    /// picks it (her package price, a number from the pricing chat, or her own).
    static func from(_ offer: Offer, name: String) -> ScopeOption {
        let isFilm = offer.kind == "Film" || offer.kind == "Video"
        let size: Size = isFilm ? .film : .hours(offer.hours ?? 2)
        var o = ScopeOption.sized(size, name: name)
        if let hours = offer.hours, hours > 0 {
            o.localDays = 0; o.halfDayCount = 0; o.hourCount = 0
            if hours >= 8 { o.localDays = Int((hours / 8).rounded(.down)); o.hourCount = Int((hours.truncatingRemainder(dividingBy: 8)).rounded()) }
            else if hours == 4 || hours == 5 { o.halfDayCount = 1 }
            else { o.hourCount = max(1, Int(hours.rounded())) }
        }
        o.tagline = offer.name
        o.offerName = offer.name
        o.includes = offer.includes.isEmpty ? [offer.hoursText].filter { !$0.isEmpty } : offer.includes
        o.pitch = offer.includes.first ?? ""
        return o
    }

    /// The sizes a job can come in, for options that don't start from an offer.
    enum Size: Hashable {
        case hours(Double), halfDay, fullDay, film, footage

        static let menu: [(label: String, size: Size)] = [
            ("An hour", .hours(1)), ("Two hours", .hours(2)), ("Half day", .halfDay), ("Full day", .fullDay),
            ("A finished film", .film), ("Edited images and B-roll only", .footage),
        ]
    }

    /// A blank option of one size, with no price. She fills in what's included.
    static func sized(_ size: Size, name: String) -> ScopeOption {
        var o = ScopeOption(name: name, tagline: "", pitch: "", localDays: 0, travelDays: 0, travelPlaces: "",
                            localCrew: 0, travelCrew: 0, interviewees: 0, filmMinutes: 1, revisionRounds: 1, extras: [],
                            clientTakesOn: [], travelAllowance: 0, quote: nil, note: "")
        switch size {
        case .hours(let h):
            o.hourCount = max(1, Int(h.rounded()))
            o.tagline = o.hourCount == 1 ? "One hour" : "\(o.hourCount) hours"
            o.footageOnly = true
            o.includes = ["\(o.tagline) on site"]
        case .halfDay:
            o.halfDayCount = 1
            o.tagline = "Half day"
            o.footageOnly = true
            o.includes = ["Half day on site (4 hours)"]
        case .fullDay:
            o.localDays = 1
            o.tagline = "Full day"
            o.footageOnly = true
            o.includes = ["Full day on site (8 hours)"]
        case .film:
            o.halfDayCount = 1
            o.filmMinutes = 2
            o.revisionRounds = 2
            o.tagline = "Finished film"
            o.includes = ["Half day of filming", "A finished film up to 2 minutes", "2 rounds of changes"]
        case .footage:
            o.halfDayCount = 1
            o.tagline = "Images and B-roll"
            o.footageOnly = true
            o.includes = ["Half day on site", "Edited photos", "Selected, color-corrected B-roll clips", "No finished film"]
        }
        return o
    }

    /// The next free option name: Option A, B, C…
    static func nextName(after options: [ScopeOption]) -> String {
        let taken = Set(options.map(\.name))
        for letter in "ABCDEFGHIJKLMNOPQRSTUVWXYZ" where !taken.contains("Option \(letter)") { return "Option \(letter)" }
        return "Option \(options.count + 1)"
    }

    static let standardClientTasks = [
        "Pick the interviewees with the strongest stories and share their backgrounds",
        "Arrange participants, interview times, quiet rooms and filming access",
        "Supply background materials and archives, with permission information",
    ]

    /// the user's usual trio, spun out of one scope: the full vision with every extra,
    /// a leaner version of the main film, and a bare-bones version where the client
    /// takes on some of the planning.
    func threeWays() -> [ScopeOption] {
        var full = self
        full.id = UUID()
        full.name = "Option A"; full.tagline = "Full vision"
        full.pitch = "The full vision, plus every asset for a multi-channel campaign."
        full.extras = Extra.allCases
        full.revisionRounds = max(revisionRounds, 3)
        full.clientTakesOn = []
        full.quote = nil

        var close = self
        close.id = UUID()
        close.name = "Option B"; close.tagline = "Close to full vision"
        close.pitch = "Close to the full vision, with a smaller team and fewer days. The main film only."
        close.localDays = max(1, localDays - 1)
        close.travelDays = max(0, travelDays - 1)
        close.travelAllowance = travelDays > 0 ? (travelAllowance * Double(close.travelDays) / Double(travelDays)).rounded() : 0
        close.interviewees = max(1, interviewees - 1)
        close.filmMinutes = max(1, filmMinutes - 1)
        close.revisionRounds = 2
        close.extras = []
        close.clientTakesOn = []
        close.quote = nil

        var bare = self
        bare.id = UUID()
        bare.name = "Option C"; bare.tagline = "Bare bones"
        bare.pitch = "The essentials, simply told. The main film only."
        bare.localDays = max(1, localDays - 2)
        bare.travelDays = 0
        bare.travelPlaces = ""
        bare.travelAllowance = 0
        bare.localCrew = max(0, localCrew - 1)
        bare.interviewees = max(1, interviewees - 2)
        bare.filmMinutes = max(1, filmMinutes - 2)
        bare.revisionRounds = 2
        bare.extras = []
        bare.clientTakesOn = interviewees > 0 ? Self.standardClientTasks : []
        bare.note = "With a smaller crew, camera, sound and lighting overlap while you direct: setups are more sequential and the edit is simpler."
        bare.quote = nil

        return [full, close, bare]
    }
}

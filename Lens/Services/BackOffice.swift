import Foundation
import AppKit

// MARK: - What the Helper keeps

/// A brand or organisation Lens found that could be a good fit, with a pitch written for Emma to review.
struct Prospect: Codable, Identifiable, Hashable {
    enum Status: String, Codable { case ready, inGmail, skipped }

    var id = UUID()
    var organization: String
    var website: String
    var contactName: String
    var contactEmail: String
    /// Why they fit, in a sentence or two, from what Lens read about them.
    var why: String
    /// The story or visual idea the pitch leads with.
    var idea: String
    var sources: [String]
    var subject: String
    var body: String
    var found = Date()
    var status: Status = .ready
    var draftID: String? = nil
    /// She said Not now: it comes back on this day. Optional so older helper.json files still load.
    var later: Date? = nil
}

/// A first reply to a new inquiry, drafted for Emma to check before it goes anywhere.
struct InquiryReply: Codable, Identifiable, Hashable {
    var id: String { threadID }
    var threadID: String
    var person: String
    var to: String
    var title: String
    var subject: String
    var body: String
    var made = Date()
    var status: Prospect.Status = .ready
    var draftID: String? = nil
    /// She said Not now: it comes back on this day. Optional so older helper.json files still load.
    var later: Date? = nil
}

/// A message Lens wrote because her own work says now is a good moment: a quote with no answer yet, a lead
/// that's gone silent, a project that just wrapped, or a past client worth a hello.
struct Outreach: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable {
        case proposalFollowUp, quietLead, thankYou, pastClient

        /// The label on the card.
        var label: String {
            switch self {
            case .proposalFollowUp: return "Quote follow-up"
            case .quietLead: return "Check-in"
            case .thankYou: return "Thank you and review"
            case .pastClient: return "Past client"
            }
        }
    }

    /// What it's about and when ("proposalFollowUp:<deal>:2026-11-28"), so the same moment is never written twice.
    var id: String
    var kind: Kind
    var person: String
    var to: String
    var title: String
    /// Why now, in one plain sentence.
    var why: String
    var subject: String
    var body: String
    var dealID: UUID? = nil
    var projectID: UUID? = nil
    var personID: UUID? = nil
    /// The Gmail conversation it answers, so the draft lands as a reply there.
    var threadID: String? = nil
    var made = Date()
    var status: Prospect.Status = .ready
    var draftID: String? = nil
    var later: Date? = nil
}

private struct HelperData: Codable {
    var prospects: [Prospect] = []
    var replies: [InquiryReply] = []
    /// Zelle payments now live in Money (zelle.json). These three are kept here as they were, so an
    /// older Lens still finds them, and Money reads them across once.
    var zelle: [ZellePayment] = []
    var zelleSeen: [String] = []
    var lastProspectRun: Date? = nil
    var brief: String? = nil
    var perWeek: Int? = nil
    var weekly: Bool? = nil
    /// Zelle sender names she tied to someone in People ("bpc collective llc" → their id).
    var payers: [String: UUID]? = nil
    /// Follow-ups, check-ins, thank-yous and past-client notes. Optional so older helper.json files still load.
    var outreach: [Outreach]? = nil
}

/// One message on the Helper page, whatever kind it is, so every card looks and works the same.
struct HelperMessage: Identifiable {
    enum Source { case reply(InquiryReply), prospect(Prospect), outreach(Outreach) }

    let source: Source
    var id: String {
        switch source {
        case .reply(let r): return "reply:" + r.id
        case .prospect(let p): return "prospect:" + p.id.uuidString
        case .outreach(let o): return o.id
        }
    }
}

// MARK: - The Helper

/// Lens's back office, and the one home for every sales and marketing message Emma sends. Once an hour while
/// Lens is open it writes, in her voice and from her own projects and email:
/// - a first reply to each new inquiry Lens spotted in Gmail,
/// - a follow-up when a quote has had no answer for a few days,
/// - a check-in when a lead has gone silent,
/// - a thank-you with a review request when a project wraps up,
/// - a hello to past clients worth hearing from again,
/// and once a week it researches a few new prospects and writes a pitch for each.
/// Nothing is ever sent: messages go to Gmail drafts only when Emma clicks the button.
/// (Zelle payments used to live here; they're in Money now, see ZelleBook.)
@MainActor
final class BackOffice: ObservableObject {
    static let shared = BackOffice()

    @Published private(set) var prospects: [Prospect] = []
    @Published private(set) var replies: [InquiryReply] = []
    @Published private(set) var outreach: [Outreach] = []
    @Published private(set) var lastProspectRun: Date?
    @Published private(set) var findingProspects = false
    @Published private(set) var drafting = false
    /// A plain sentence when something didn't work.
    @Published private(set) var problem: String?
    /// Who the last message put in Gmail drafts was for, so Helper can say it's there.
    @Published var justPut: String?
    @Published var brief: String { didSet { save() } }
    @Published var perWeek: Int { didSet { save() } }
    @Published var weekly: Bool { didSet { save() } }

    static let defaultBrief = """
    Purpose-driven organizations, nonprofits, wellness businesses and founders near where I work \
    who would get real value from authentic photo and video storytelling: brand shoots, mission films, event coverage \
    and on-camera confidence. Good signs: a new program, launch, anniversary, event or fundraising campaign coming up, \
    or a website with few real photos of their own people.
    """

    private weak var gmail: GmailSync?
    private weak var deals: DealStore?
    private weak var projects: ProjectStore?
    private weak var people: PeopleStore?
    private weak var logins: ConnectionStore?
    private weak var history: EmailHistory?
    /// Kept only to write back to helper.json unchanged (see HelperData).
    private var oldZelle: [ZellePayment] = []
    private var oldZelleSeen: [String] = []
    private var oldPayers: [String: UUID]?
    private var loop: Task<Void, Never>?

    private init() {
        let saved = Self.read()
        prospects = saved.prospects
        replies = saved.replies
        outreach = saved.outreach ?? []
        oldZelle = saved.zelle
        oldZelleSeen = saved.zelleSeen
        oldPayers = saved.payers
        lastProspectRun = saved.lastProspectRun
        brief = saved.brief ?? Self.defaultBrief
        perWeek = saved.perWeek ?? 5
        weekly = saved.weekly ?? true
    }

    func attach(gmail: GmailSync, deals: DealStore, projects: ProjectStore, people: PeopleStore, logins: ConnectionStore, history: EmailHistory) {
        self.gmail = gmail
        self.deals = deals
        self.projects = projects
        self.people = people
        self.logins = logins
        self.history = history
    }

    /// Starts after Gmail has had a moment to look, then runs every hour while Lens is open.
    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            try? await Task.sleep(for: .seconds(90))
            while !Task.isCancelled {
                await self?.runOnce()
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    func runOnce() async {
        await draftReplies()
        await draftOutreach()
        if weekly, prospectsDue { await findProspects() }
    }

    // MARK: What needs her

    private static func waiting(_ status: Prospect.Status, _ later: Date?) -> Bool {
        status == .ready && (later ?? .distantPast) <= Date()
    }

    /// Replies waiting on her, minus any to a conversation she has since said isn't work in Email.
    var readyReplies: [InquiryReply] {
        replies.filter { Self.waiting($0.status, $0.later) && !(gmail?.isSetAside($0.threadID) ?? false) }
    }
    var readyProspects: [Prospect] { prospects.filter { Self.waiting($0.status, $0.later) } }
    var readyOutreach: [Outreach] {
        outreach.filter { Self.waiting($0.status, $0.later) }
            .sorted { Self.rank($0.kind) == Self.rank($1.kind) ? $0.made > $1.made : Self.rank($0.kind) < Self.rank($1.kind) }
    }
    var waitingCount: Int { readyReplies.count + readyProspects.count + readyOutreach.count }

    /// Most time-sensitive first: a quote waiting on an answer, then a quiet lead, a thank-you, a past client.
    private static func rank(_ kind: Outreach.Kind) -> Int { Outreach.Kind.allCases.firstIndex(of: kind) ?? 9 }

    /// Every message ready to send, in the order she should look at them: replies to people waiting on her,
    /// then follow-ups and check-ins, thank-yous, past clients, and new pitches last.
    var readyMessages: [HelperMessage] {
        readyReplies.map { HelperMessage(source: .reply($0)) }
            + readyOutreach.map { HelperMessage(source: .outreach($0)) }
            + readyProspects.map { HelperMessage(source: .prospect($0)) }
    }

    /// Set aside with Not now, soonest back first.
    var laterMessages: [HelperMessage] {
        func asleep(_ status: Prospect.Status, _ later: Date?) -> Bool { status == .ready && (later ?? .distantPast) > Date() }
        var list: [(Date, HelperMessage)] = []
        list += replies.filter { asleep($0.status, $0.later) }.map { ($0.later!, HelperMessage(source: .reply($0))) }
        list += outreach.filter { asleep($0.status, $0.later) }.map { ($0.later!, HelperMessage(source: .outreach($0))) }
        list += prospects.filter { asleep($0.status, $0.later) }.map { ($0.later!, HelperMessage(source: .prospect($0))) }
        return list.sorted { $0.0 < $1.0 }.map(\.1)
    }

    /// Put in Gmail or skipped, newest first.
    var doneMessages: [HelperMessage] {
        var list: [(Date, HelperMessage)] = []
        list += replies.filter { $0.status != .ready }.map { ($0.made, HelperMessage(source: .reply($0))) }
        list += outreach.filter { $0.status != .ready }.map { ($0.made, HelperMessage(source: .outreach($0))) }
        list += prospects.filter { $0.status != .ready }.map { ($0.found, HelperMessage(source: .prospect($0))) }
        return list.sorted { $0.0 > $1.0 }.map(\.1)
    }

    /// The ready message about this project or quote, if Helper has one, so other screens can point here.
    func readyOutreach(project: UUID? = nil, deal: UUID? = nil, person: UUID? = nil) -> Outreach? {
        readyOutreach.first { o in
            (project != nil && o.projectID == project) || (deal != nil && o.dealID == deal) || (person != nil && o.personID == person)
        }
    }

    /// The reply Helper has ready for this Gmail conversation, so Email's Reply can open it instead of starting over.
    func readyReply(thread: String) -> InquiryReply? { readyReplies.first { $0.threadID == thread } }

    /// The follow-up or check-in Helper has ready for this conversation, or for its project or quote.
    func readyFollowUp(thread: String, project: UUID?, deal: UUID?) -> Outreach? {
        readyOutreach.first { $0.threadID == thread } ?? readyOutreach(project: project, deal: deal)
    }

    /// She wrote a reply to a new inquiry from Email. Kept with Helper's replies (as done), so Helper never
    /// drafts a second one for the same conversation and its list shows every reply in one place.
    func noteReplyFromEmail(thread: String, person: String, to: String, title: String, subject: String, body: String) {
        guard !replies.contains(where: { $0.threadID == thread }) else { return }
        replies.insert(InquiryReply(threadID: thread, person: person, to: to, title: title, subject: subject,
                                    body: body, status: .inGmail), at: 0)
        save()
    }

    var hasClaude: Bool { !(Keychain.get("anthropic.apiKey") ?? "").isEmpty }
    var gmailReady: Bool { logins?.gmailReady ?? false }
    var canDraft: Bool { logins?.gmailCanDraft ?? false }

    private var prospectsDue: Bool {
        guard let last = lastProspectRun else { return true }
        return Date().timeIntervalSince(last) > 7 * 86400
    }

    // MARK: Not now

    /// Sets a message aside for a week. It comes back to the top of Helper then.
    func notNow(_ message: HelperMessage, days: Int = 7) {
        let until = Calendar.current.startOfDay(for: Date().addingTimeInterval(Double(days) * 86400))
        switch message.source {
        case .reply(let r): if let i = replies.firstIndex(where: { $0.id == r.id }) { replies[i].later = until }
        case .prospect(let p): if let i = prospects.firstIndex(where: { $0.id == p.id }) { prospects[i].later = until }
        case .outreach(let o): if let i = outreach.firstIndex(where: { $0.id == o.id }) { outreach[i].later = until }
        }
        save()
    }

    /// Brings a set-aside message back now.
    func bringBack(_ message: HelperMessage) {
        switch message.source {
        case .reply(let r): if let i = replies.firstIndex(where: { $0.id == r.id }) { replies[i].later = nil }
        case .prospect(let p): if let i = prospects.firstIndex(where: { $0.id == p.id }) { prospects[i].later = nil }
        case .outreach(let o): if let i = outreach.firstIndex(where: { $0.id == o.id }) { outreach[i].later = nil }
        }
        save()
    }

    // MARK: Replies to new inquiries

    /// A first reply for each new inquiry Lens spotted in Gmail (a few at a time).
    func draftReplies() async {
        guard !drafting, hasClaude, gmailReady, let gmail, let logins else { return }
        let known = Set(replies.map(\.threadID))
        // The same list as Email's New inquiries, so the two always agree.
        let fresh = gmail.newInquiries.filter { !known.contains($0.thread.id) }
        guard !fresh.isEmpty else { return }
        drafting = true
        defer { drafting = false }
        do {
            let token = try await logins.googleAccessToken()
            for s in fresh.prefix(3) {
                let thread = try await GmailAPI.thread(s.thread.id, token: token)
                let conversation = thread.messages.suffix(6).map {
                    "From: \($0.from)\nDate: \($0.date.formatted(date: .abbreviated, time: .omitted))\nSubject: \($0.subject)\n\n\(String($0.text.prefix(3000)))"
                }.joined(separator: "\n\n---\n\n")
                let payload = """
                \(ownerFacts())
                Today is \(Date().formatted(date: .complete, time: .omitted)).

                What Lens understood: \(s.person) (\(s.client)) wants: \(s.wants)
                Date: \(s.eventDate.map { $0.formatted(date: .long, time: .omitted) } ?? "not given"). Location: \(s.location.isEmpty ? "not given" : s.location). Budget: \(s.budget.isEmpty ? "not given" : s.budget). Came from: \(s.source).

                The conversation, oldest first:
                \(conversation)
                """
                guard let answer = try await HelperAI.structured(system: Self.replyPrompt, schema: Self.replySchema, payload: payload),
                      let body = answer["body"] as? String, !body.isEmpty else { continue }
                let subject = (answer["subject"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? (s.thread.subject.lowercased().hasPrefix("re:") ? s.thread.subject : "Re: \(s.thread.subject)")
                let to = s.email.isEmpty ? (s.senderEmail ?? "") : s.email
                replies.insert(InquiryReply(threadID: s.thread.id, person: s.person.isEmpty ? (s.senderName ?? to) : s.person,
                                            to: to, title: s.displayTitle, subject: subject, body: Self.clean(body)), at: 0)
                save()
            }
            problem = nil
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Lens couldn't draft replies just now. It tries again within the hour."
        }
    }

    func putInGmail(_ reply: InquiryReply, subject: String, body: String) async {
        guard let i = replies.firstIndex(where: { $0.id == reply.id }) else { return }
        replies[i].subject = subject
        replies[i].body = body
        save()
        do {
            let id = try await makeDraft(to: reply.to, subject: subject, body: body, threadID: reply.threadID)
            replies[i].draftID = id
            replies[i].status = .inGmail
            justPut = reply.person
            problem = nil
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Lens couldn't put that in Gmail just now."
        }
        save()
    }

    func skip(_ reply: InquiryReply) {
        guard let i = replies.firstIndex(where: { $0.id == reply.id }) else { return }
        replies[i].status = .skipped
        save()
    }

    // MARK: Prospects and pitches

    /// Researches a few new prospects on the web and writes a pitch for each.
    func findProspects() async {
        guard !findingProspects else { return }
        guard hasClaude else { problem = "Connect Claude in Log-ins so Lens can look for prospects."; return }
        findingProspects = true
        defer { findingProspects = false }
        var names: Set<String> = Set(prospects.map(\.organization))
        for p in projects?.projects ?? [] { names.insert(p.client) }
        for person in people?.people ?? [] { names.insert(person.company) }
        let avoid: [String] = names.filter { !$0.isEmpty }.sorted()
        let payload = """
        \(ownerFacts())
        Today is \(Date().formatted(date: .complete, time: .omitted)).

        Who to look for (in the owner's words):
        \(brief)

        Find \(max(1, min(perWeek, 10))) new prospects.
        Already a client, a contact or pitched before, so skip these: \(avoid.isEmpty ? "none yet" : avoid.joined(separator: "; "))
        """
        do {
            let text = try await HelperAI.research(system: Self.prospectPrompt, payload: payload)
            guard let list = Self.prospectList(in: text), !list.isEmpty else {
                problem = "Lens looked, but didn't come back with prospects this time. Try again in a bit."
                return
            }
            let taken = Set(prospects.map { $0.organization.lowercased() })
            var added = 0
            for p in list where !taken.contains(p.organization.lowercased()) {
                prospects.insert(p, at: 0)
                added += 1
            }
            lastProspectRun = Date()
            problem = added == 0 ? "Lens only found organizations you've already seen this time." : nil
            save()
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Lens couldn't look for prospects just now."
        }
    }

    func putInGmail(_ prospect: Prospect, to: String, subject: String, body: String) async {
        guard let i = prospects.firstIndex(where: { $0.id == prospect.id }) else { return }
        prospects[i].contactEmail = to
        prospects[i].subject = subject
        prospects[i].body = body
        save()
        do {
            let id = try await makeDraft(to: to, subject: subject, body: body, threadID: nil)
            prospects[i].draftID = id
            prospects[i].status = .inGmail
            justPut = prospect.contactName.isEmpty ? prospect.organization : prospect.contactName
            problem = nil
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Lens couldn't put that in Gmail just now."
        }
        save()
    }

    func skip(_ prospect: Prospect) {
        guard let i = prospects.firstIndex(where: { $0.id == prospect.id }) else { return }
        prospects[i].status = .skipped
        save()
    }


    // MARK: Follow-ups, check-ins, thank-yous and past clients

    /// A moment worth a message, found in her own projects, quotes and People, before it's written.
    private struct Moment {
        var key: String
        var kind: Outreach.Kind
        var person: String
        var to: String
        var title: String
        var why: String
        var dealID: UUID? = nil
        var projectID: UUID? = nil
        var personID: UUID? = nil
        var threadID: String? = nil
        /// What Lens knows about the work, for Claude to write from.
        var facts: [String] = []
    }

    /// How many messages Lens writes in one hourly run, so a busy week arrives a few at a time.
    private static let perRun = 4
    /// How many past-client hellos Lens writes in a week.
    private static let pastClientsPerWeek = 3

    /// Finds the moments worth a message and writes the most pressing few.
    func draftOutreach() async {
        guard !drafting, hasClaude else { return }
        tidyOutreach()
        let moments = findMoments()
        guard !moments.isEmpty else { return }
        drafting = true
        defer { drafting = false }
        do {
            let token = gmailReady ? try? await logins?.googleAccessToken() : nil
            var written = 0
            for m in moments where written < Self.perRun {
                var facts = m.facts
                if let threadID = m.threadID, let token {
                    let thread = try? await GmailAPI.thread(threadID, token: token)
                    // They wrote last: she owes them a reply, which isn't a follow-up. Look again next time.
                    if let last = thread?.messages.last, m.kind != .pastClient, !(logins?.isOwner(GmailAPI.parseAddress(last.from).email) ?? true) {
                        continue
                    }
                    if let messages = thread?.messages.suffix(3), !messages.isEmpty {
                        facts.append("The latest emails, oldest first:\n" + messages.map {
                            "From: \($0.from)\nDate: \($0.date.formatted(date: .abbreviated, time: .omitted))\n\n\(String($0.text.prefix(1500)))"
                        }.joined(separator: "\n\n---\n\n"))
                    }
                }
                let payload = """
                \(ownerFacts())
                Today is \(Date().formatted(date: .complete, time: .omitted)).

                Write: \(Self.brief(for: m.kind))
                To: \(m.person)
                Why now: \(m.why)

                What Lens knows:
                \(facts.joined(separator: "\n"))
                """
                guard let answer = try await HelperAI.structured(system: Self.outreachPrompt, schema: Self.replySchema, payload: payload),
                      let body = answer["body"] as? String, !body.isEmpty else { continue }
                let subject = Self.clean((answer["subject"] as? String) ?? "")
                outreach.insert(Outreach(id: m.key, kind: m.kind, person: m.person, to: m.to, title: m.title, why: m.why,
                                         subject: subject.isEmpty ? m.title : subject, body: Self.clean(body),
                                         dealID: m.dealID, projectID: m.projectID, personID: m.personID, threadID: m.threadID), at: 0)
                written += 1
                save()
            }
            problem = nil
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Lens couldn't write messages just now. It tries again within the hour."
        }
    }

    /// Messages that no longer fit come off quietly: the quote was booked or lost, she's been in touch since,
    /// or the project or person is gone.
    private func tidyOutreach() {
        guard let deals, let projects else { return }
        var changed = false
        for i in outreach.indices where outreach[i].status == .ready {
            let o = outreach[i]
            var stale = false
            switch o.kind {
            case .proposalFollowUp, .quietLead:
                if let id = o.dealID, let d = deals.deal(id: id) {
                    stale = !d.stage.isOpen || d.lastTouch > o.made
                } else { stale = true }
            case .thankYou, .pastClient:
                if let id = o.projectID { stale = projects.project(id: id) == nil }
                if o.kind == .pastClient, let id = o.personID, let p = people?.person(id: id),
                   let last = people?.lastInTouch(p), last > o.made { stale = true }
            }
            if stale { outreach[i].status = .skipped; changed = true }
        }
        if changed { save() }
    }

    /// Every moment worth a message right now, most pressing first, minus ones already written.
    private func findMoments() -> [Moment] {
        guard let deals, let projects else { return [] }
        let taken = Set(outreach.map(\.id))
        // One message at a time per quote, project or person.
        let busyDeals = Set(outreach.filter { $0.status == .ready }.compactMap(\.dealID))
        let busyProjects = Set(outreach.filter { $0.status == .ready }.compactMap(\.projectID))
        let busyPeople = Set(outreach.filter { $0.status == .ready }.compactMap(\.personID))
        let now = Date()
        var found: [Moment] = []

        // Quotes: a follow-up after a few days without an answer, a check-in once it's gone quiet.
        for d in deals.open.sorted(by: { $0.lastTouch > $1.lastTouch }) where !busyDeals.contains(d.id) {
            let days = d.daysSinceTouch(now: now)
            let thread = (d.emails ?? []).max { $0.lastDate < $1.lastDate }
            if let thread, thread.lastDate > d.lastTouch, !wroteLast(thread) { continue }   // they answered
            let quoteOut = d.stage == .proposalOut || d.stage == .talking
            let kind: Outreach.Kind
            // A relationship gets a gentle check-in now and then, never a quote follow-up.
            if d.isRelationship {
                guard (Deal.checkInAfterDays..<180).contains(days) else { continue }
                kind = .quietLead
            } else if quoteOut && (4..<21).contains(days) { kind = .proposalFollowUp }
            else if quoteOut && (21..<120).contains(days) { kind = .quietLead }
            else if d.stage == .inquiry, (10..<120).contains(days), let thread, wroteLast(thread) { kind = .quietLead }
            else { continue }
            let key = "\(kind.rawValue):\(d.id.uuidString):\(Self.dayKey(d.lastTouch))"
            guard !taken.contains(key), let who = recipient(deal: d) else { continue }
            let project = projects.project(id: d.projectID)
            var m = Moment(key: key, kind: kind, person: who.name, to: who.email, title: d.title,
                           why: kind == .proposalFollowUp
                               ? "Your quote went out \(Self.daysText(days)) ago and they haven't answered yet."
                               : "No word for \(Self.daysText(days)). A short, friendly check-in keeps the door open.",
                           dealID: d.id, projectID: d.projectID, personID: who.person?.id, threadID: thread?.id)
            m.facts = dealFacts(d) + (project.map(projectFacts) ?? [])
            found.append(m)
        }

        // Projects that just wrapped: a thank-you, and a good moment to ask for a review.
        let recent = now.addingTimeInterval(-120 * 86400)
        for p in projects.projects where (p.stage == .paid || p.stage == .archived) && p.didntHappen != true
            && (p.testimonial ?? "").isEmpty && !busyProjects.contains(p.id) {
            guard let shot = p.shootEndDate ?? p.shootDate, shot > recent, shot < now else { continue }
            let key = "thankYou:\(p.id.uuidString)"
            guard !taken.contains(key), let who = recipient(project: p) else { continue }
            var m = Moment(key: key, kind: .thankYou, person: who.name, to: who.email, title: p.name,
                           why: "\(p.name) is wrapped up. A thank-you now, while it's fresh, is the best time to ask for a review.",
                           projectID: p.id, personID: who.person?.id, threadID: latestThread(p.emails)?.id)
            m.facts = projectFacts(p)
            found.append(m)
        }

        // Past clients worth hearing from again: work together six months to two and a half years ago, nothing
        // going on with them now, and not in touch lately. A few a week.
        let thisWeek = outreach.filter { $0.kind == .pastClient && $0.made > now.addingTimeInterval(-7 * 86400) }.count
        if thisWeek < Self.pastClientsPerWeek {
            let busyClients = Set((projects.active.map(\.client) + deals.open.map(\.client)).map(Person.nameKey).filter { !$0.isEmpty })
            var seenClients: Set<String> = []
            let past = projects.projects.filter { ($0.stage == .archived || $0.stage == .paid) && $0.didntHappen != true }
                .sorted { ($0.shootDate ?? .distantPast) > ($1.shootDate ?? .distantPast) }
            var added = 0
            for p in past where added < Self.pastClientsPerWeek - thisWeek {
                let client = Person.nameKey(p.client)
                guard !client.isEmpty, !seenClients.contains(client) else { continue }
                seenClients.insert(client)
                guard let shot = p.shootEndDate ?? p.shootDate else { continue }
                let months = Calendar.current.dateComponents([.month], from: shot, to: now).month ?? 0
                guard (6...30).contains(months), !busyClients.contains(client) else { continue }
                let key = "pastClient:\(client):\(Calendar.current.component(.year, from: now))"
                guard !taken.contains(key), let who = recipient(project: p), !who.email.isEmpty else { continue }
                if let person = who.person {
                    if busyPeople.contains(person.id) { continue }
                    if let quiet = people?.daysQuiet(person), quiet < 120 { continue }
                }
                var m = Moment(key: key, kind: .pastClient, person: who.name, to: who.email, title: p.name,
                               why: "You made \(p.name) together about \(months) months ago, and haven't been in touch since.",
                               projectID: p.id, personID: who.person?.id)
                m.facts = projectFacts(p)
                found.append(m)
                added += 1
            }
        }
        return found.sorted { Self.rank($0.kind) < Self.rank($1.kind) }
    }

    /// True when the latest message in a conversation is Emma's own.
    private func wroteLast(_ t: EmailThread) -> Bool {
        guard let logins, !logins.ownerEmail.isEmpty else { return true }
        return logins.isOwner(GmailAPI.parseAddress(t.from).email)
    }

    private func latestThread(_ list: [EmailThread]?) -> EmailThread? { (list ?? []).max { $0.lastDate < $1.lastDate } }

    private struct Recipient { var name: String; var email: String; var person: Person? }

    /// Who a quote's message goes to: its first contact with an email, else someone on it in People.
    private func recipient(deal d: Deal) -> Recipient? {
        if let c = d.contacts.first(where: { $0.email.contains("@") }) {
            let person = people?.sorted.first { $0.emails.contains(c.email.lowercased()) }
            return Recipient(name: c.name.isEmpty ? (person?.name ?? d.client) : c.name, email: c.email, person: person)
        }
        if let p = people?.people(onDeal: d.id).first(where: { !$0.primaryEmail.isEmpty }) {
            return Recipient(name: p.name, email: p.primaryEmail, person: p)
        }
        if let id = d.projectID, let p = projects?.project(id: id) { return recipient(project: p) }
        return nil
    }

    /// Who a project's message goes to: the client on its People list, else whoever in People is on it.
    private func recipient(project p: Project) -> Recipient? {
        let members = (p.people ?? []).filter { $0.email.contains("@") }
        if let m = members.first(where: { $0.role == "Client" }) ?? members.first {
            return Recipient(name: m.name, email: m.email, person: people?.person(for: m))
        }
        if let person = people?.people(onProject: p.id).first(where: { !$0.primaryEmail.isEmpty }) {
            return Recipient(name: person.name, email: person.primaryEmail, person: person)
        }
        return nil
    }

    private func dealFacts(_ d: Deal) -> [String] {
        var out = d.isRelationship
            ? ["A relationship she's building with \(d.client) (\(d.title)), not a job she has quoted. Keep the check-in warm and personal, with no talk of quotes or prices."]
            : ["Quote: \(d.title), for \(d.client). Stage: \(d.stage.label)."]
        if let date = d.eventDate { out.append("Their date: \(date.formatted(date: .long, time: .omitted)).") }
        if !d.location.isEmpty { out.append("Where: \(d.location).") }
        if let o = d.chosenOption ?? d.options.first, !o.pitch.isEmpty { out.append("What she offered: \(o.pitch)") }
        if !d.story.headline.isEmpty { out.append("The proposal's headline: \(d.story.headline)") }
        if !d.disc.goal.isEmpty { out.append("What they want it to do: \(d.disc.goal)") }
        if !d.callNotes.isEmpty { out.append("Her call notes: \(String(d.callNotes.prefix(800)))") }
        out += d.events.suffix(4).map { "\($0.date.formatted(date: .abbreviated, time: .omitted)): \($0.text)" }
        out += emailSummaries(d.emails)
        return out
    }

    private func projectFacts(_ p: Project) -> [String] {
        var out = ["Project: \(p.name), for \(p.client). Step: \(p.stage.label)."]
        if let shot = p.shootDate { out.append("Shot: \(shot.formatted(date: .long, time: .omitted)).") }
        if !p.location.isEmpty { out.append("Where: \(p.location).") }
        if let s = p.summary, !s.isEmpty { out.append("About it: \(String(s.prefix(800)))") }
        if let k = p.keywords, !k.isEmpty { out.append("Keywords: \(k.joined(separator: ", ")).") }
        if let url = p.portfolioURL, !url.isEmpty { out.append("Where it lives online: \(url)") }
        out += emailSummaries(p.emails)
        return out
    }

    /// What Lens already learned from their emails (email_history.json), newest conversations first.
    private func emailSummaries(_ threads: [EmailThread]?) -> [String] {
        guard let history else { return [] }
        return (threads ?? []).sorted { $0.lastDate > $1.lastDate }.prefix(3).compactMap { t in
            guard let s = history.summary(for: t.id), !s.summary.isEmpty else { return nil }
            let decided = s.decisions.isEmpty ? "" : " Decided: " + s.decisions.joined(separator: "; ")
            return "Email \"\(t.subject)\" (\(t.lastDate.formatted(date: .abbreviated, time: .omitted))): \(s.summary)\(decided)"
        }
    }

    private static func dayKey(_ d: Date) -> String { d.formatted(.iso8601.year().month().day()) }

    func putInGmail(_ item: Outreach, to: String, subject: String, body: String) async {
        guard let i = outreach.firstIndex(where: { $0.id == item.id }) else { return }
        outreach[i].to = to
        outreach[i].subject = subject
        outreach[i].body = body
        save()
        do {
            let id = try await makeDraft(to: to, subject: subject, body: body, threadID: item.threadID)
            outreach[i].draftID = id
            outreach[i].status = .inGmail
            justPut = item.person
            problem = nil
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Lens couldn't put that in Gmail just now."
        }
        save()
    }

    func skip(_ item: Outreach) {
        guard let i = outreach.firstIndex(where: { $0.id == item.id }) else { return }
        outreach[i].status = .skipped
        save()
    }

    private static func daysText(_ n: Int) -> String { n == 1 ? "a day" : "\(n) days" }

    /// What each kind of message is for, in a sentence Claude writes from.
    private static func brief(for kind: Outreach.Kind) -> String {
        switch kind {
        case .proposalFollowUp:
            return "a short follow-up on the quote she sent. Check they got it, offer to answer questions or adjust the plan, and suggest a quick call. No pressure and no discounts."
        case .quietLead:
            return "a light check-in to a lead who has gone quiet. Make it easy to answer: are they still planning this, has anything changed, is now still a good time. It's fine to say no hard feelings if plans changed."
        case .thankYou:
            return "a thank-you now that the project has wrapped. Name one specific thing she enjoyed about working together or about the result. Then ask, simply, whether they'd write a short review or a few words she can share, and say it helps a small business like hers. Leave a clear [review link] placeholder for her to fill in."
        case .pastClient:
            return "a warm hello to a past client she hasn't been in touch with for a while. Remember the project you made together in one specific line, ask how things are going for them, and mention lightly that she'd love to help with whatever is coming up next. Not a sales pitch."
        }
    }

    // MARK: Gmail drafts

    private func makeDraft(to: String, subject: String, body: String, threadID: String?) async throws -> String {
        guard let logins else { throw HelperAI.Failure("Lens isn't ready yet. Try again in a moment.") }
        guard logins.gmailCanDraft else {
            throw HelperAI.Failure("Lens needs permission to make Gmail drafts. In Log-ins, click Sign in with Google again and allow it.")
        }
        let token = try await logins.googleAccessToken()
        return try await GmailAPI.createDraft(to: to, subject: subject, body: body, threadID: threadID, token: token)
    }

    static func openGmailDrafts() {
        if let url = URL(string: "https://mail.google.com/mail/u/0/#drafts") { NSWorkspace.shared.open(url) }
    }

    // MARK: Prompts

    /// Who she is, from her own Rates & profile: name, what she does, where, business and website, so the
    /// writing sounds like her. Nothing about a person or a place is ever assumed.
    private func ownerFacts() -> String {
        let r = deals?.rates ?? RateCard()
        func clean(_ s: String?) -> String { (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        let name = clean(r.ownerName), work = clean(r.ownerWork), city = clean(r.ownerCity)
        var parts: [String] = []
        parts.append(name.isEmpty ? "The owner's name isn't set, so sign off without a name." : "The owner is \(name). Sign off with \(name.split(separator: " ").first.map(String.init) ?? name).")
        parts.append("What they do: \(work.isEmpty ? "photo and video work for clients" : work).")
        if !city.isEmpty { parts.append("Where they work: \(city).") }
        if !clean(r.businessName).isEmpty { parts.append("Business: \(clean(r.businessName)).") }
        if !clean(r.website).isEmpty { parts.append("Website: \(clean(r.website)).") }
        if !clean(r.email).isEmpty { parts.append("Email: \(clean(r.email)).") }
        return parts.joined(separator: " ")
    }

    private static let voice = """
    Write in the owner's own voice (who they are is in the facts you're given): warm, sincere, plain-spoken and curious, first person, short paragraphs. \
    Sound like a real person, not marketing. No hype, no corporate jargon, no airy or spiritual business language, \
    no exaggerated claims, no exclamation-mark gushing, no em dashes. Never invent facts, results, testimonials \
    or anything the other person said. Sign off with their first name only.
    """

    private static let replyPrompt = """
    You draft the first reply to a new inquiry for the small creative business described in the facts you're \
    given. The owner reviews it before it goes anywhere. \(voice)
    The reply: thank them by first name, show you understood what they want in one specific sentence, ask the \
    two or three questions that matter most for scoping (what it's for and where it will be used, the date or \
    timeline, the budget range if they didn't give one), and invite a short call to talk it through. \
    Don't quote prices or promise availability. Under 150 words. subject: keep their subject with "Re: " in front.
    """

    private static let replySchema: [String: Any] = [
        "type": "object",
        "properties": ["subject": ["type": "string"], "body": ["type": "string"]],
        "required": ["subject", "body"],
        "additionalProperties": false,
    ]

    private static let prospectPrompt = """
    You research new client prospects for the small creative business described in the facts you're given, and \
    write a first pitch email to each for the owner to review. Nothing is sent without them reading it first.
    Use web search and fetch to find real, currently active organizations that match who she's looking for. \
    For each, read their own website. Prefer ones with a concrete reason to need visuals now (a launch, anniversary, \
    event, campaign, new location or program) and say what it is. Find a contact on their own site when you can: \
    a named person in marketing, communications, development or the founder, and a public email address. \
    If you can't find an email, leave it "". Never guess an address.
    The pitch: \(voice) 90 to 150 words. Open with something specific and true about them from your research, \
    connect it to one concrete idea for photo or video she could make with them, say in a line who she is, and \
    end with a soft, low-pressure ask for a short call. No prices.
    When you're done, reply with only this, with nothing before or after:
    <prospects>[{"organization": "", "website": "", "contact_name": "", "contact_email": "", "why": "one or two \
    sentences on why they fit, with the timely reason", "idea": "the one idea the pitch leads with", \
    "sources": ["urls you read"], "subject": "", "body": ""}]</prospects>
    """


    private static let outreachPrompt = """
    You write sales and marketing emails for the small creative business described in the facts you're given: \
    follow-ups on quotes, check-ins, thank-yous and notes to past clients. The owner reads every one before it \
    goes anywhere. \(voice)
    Write from what you're given about the work and the emails, and mention one real, specific detail from it. \
    Never quote prices, promise dates, or claim anything you weren't told. Under 120 words. \
    subject: when it answers an existing conversation, keep that subject with "Re: " in front; otherwise short and plain.
    """

    // MARK: Reading answers

    static func prospectList(in text: String) -> [Prospect]? {
        var raw = text
        if let start = text.range(of: "<prospects>"), let end = text.range(of: "</prospects>", range: start.upperBound..<text.endIndex) {
            raw = String(text[start.upperBound..<end.lowerBound])
        } else if let open = text.firstIndex(of: "["), let close = text.lastIndex(of: "]"), open < close {
            raw = String(text[open...close])
        }
        guard let rows = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [[String: Any]] else { return nil }
        return rows.compactMap { row in
            func s(_ k: String) -> String { ((row[k] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
            guard !s("organization").isEmpty, !s("body").isEmpty else { return nil }
            let email = s("contact_email")
            return Prospect(organization: s("organization"), website: s("website"), contactName: s("contact_name"),
                            contactEmail: email.contains("@") ? email : "", why: clean(s("why")), idea: clean(s("idea")),
                            sources: (row["sources"] as? [String]) ?? [], subject: clean(s("subject")), body: clean(s("body")))
        }
    }

    /// No em dashes in anything she sends.
    static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: " — ", with: ", ").replacingOccurrences(of: "—", with: ", ")
    }

    // MARK: Saving

    private static var fileURL: URL { DealStore.url("helper.json") }

    private static func read() -> HelperData {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let raw = try? Data(contentsOf: fileURL) else { return HelperData() }
        do { return try decoder.decode(HelperData.self, from: raw) }
        catch { NSLog("Lens: couldn't read helper.json: \(error)"); return HelperData() }
    }

    private func save() {
        // Keep the lists from growing forever: the newest 200 of each.
        let data = HelperData(prospects: Array(prospects.prefix(200)), replies: Array(replies.prefix(200)),
                              zelle: oldZelle, zelleSeen: oldZelleSeen,
                              lastProspectRun: lastProspectRun, brief: brief, perWeek: perWeek, weekly: weekly,
                              payers: oldPayers, outreach: Array(outreach.prefix(300)))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .prettyPrinted
        if let raw = try? encoder.encode(data) { try? raw.write(to: Self.fileURL, options: .atomic) }
    }
}

// MARK: - Claude, for the Helper

/// The Helper's own calls to Claude: one that answers in JSON, and one that can search the web.
enum HelperAI {
    struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    private static func post(_ body: [String: Any]) async throws -> [String: Any] {
        guard let key = Keychain.get("anthropic.apiKey"), !key.isEmpty else { throw Failure("Connect Claude in Log-ins first.") }
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 600
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data: Data
        let response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) }
        catch { throw Failure("Lens couldn't reach Claude just now. It tries again within the hour.") }
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let message = ((json["error"] as? [String: Any])?["message"] as? String) ?? "HTTP \(status)"
            switch status {
            case 401: throw Failure("The Claude API key isn't valid. Check it in Log-ins.")
            case 429: throw Failure("Claude is busy or the monthly limit was hit. Lens will try again later.")
            case 529, 500...599: throw Failure("Claude is having a moment. Lens will try again shortly.")
            default:
                if message.lowercased().contains("credit") {
                    throw Failure("Your Claude account is out of credit. Add credit at console.anthropic.com, then try again.")
                }
                throw Failure("Claude couldn't answer: \(message)")
            }
        }
        return json
    }

    private static func text(_ content: [[String: Any]]) -> String {
        content.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
    }

    /// One request that answers in JSON matching `schema`. Nil when the answer can't be read.
    static func structured(system: String, schema: [String: Any], payload: String) async throws -> [String: Any]? {
        let body: [String: Any] = [
            "model": LensAI.model,
            "max_tokens": 16000,
            "system": [["type": "text", "text": system, "cache_control": ["type": "ephemeral"]]],
            "messages": [["role": "user", "content": payload]],
            "output_config": ["effort": "low", "format": ["type": "json_schema", "schema": schema]],
            "fallbacks": "default",
        ]
        let json = try await post(body)
        guard (json["stop_reason"] as? String) != "refusal" else { return nil }
        let answer = text(json["content"] as? [[String: Any]] ?? [])
        return try? JSONSerialization.jsonObject(with: Data(answer.utf8)) as? [String: Any]
    }

    /// A request that can search and read the web, carrying on through long searches. Returns all the text it wrote.
    static func research(system: String, payload: String) async throws -> String {
        var messages: [[String: Any]] = [["role": "user", "content": payload]]
        var written = ""
        for _ in 0..<6 {
            let body: [String: Any] = [
                "model": LensAI.model,
                "max_tokens": 32000,
                "system": [["type": "text", "text": system, "cache_control": ["type": "ephemeral"]]],
                "messages": messages,
                "tools": [["type": "web_search_20260209", "name": "web_search", "max_uses": 15],
                          ["type": "web_fetch_20260209", "name": "web_fetch", "max_uses": 12]],
                "output_config": ["effort": "medium"],
                "fallbacks": "default",
            ]
            let json = try await post(body)
            let content = json["content"] as? [[String: Any]] ?? []
            written += text(content)
            guard (json["stop_reason"] as? String) == "pause_turn" else { break }
            messages.append(["role": "assistant", "content": content])
        }
        return written
    }
}

// MARK: - Gmail drafts

extension GmailAPI {
    /// Puts an email in Gmail drafts (never sends). With a thread id, it sits in that conversation as a reply.
    /// Returns the draft's id.
    static func createDraft(to: String, subject: String, body: String, threadID: String?, token: String) async throws -> String {
        func encodedHeader(_ s: String) -> String {
            s.allSatisfy(\.isASCII) ? s : "=?UTF-8?B?\(Data(s.utf8).base64EncodedString())?="
        }
        var lines: [String] = []
        if !to.trimmingCharacters(in: .whitespaces).isEmpty { lines.append("To: \(to)") }
        lines += [
            "Subject: \(encodedHeader(subject))",
            "MIME-Version: 1.0",
            "Content-Type: text/plain; charset=UTF-8",
            "Content-Transfer-Encoding: base64",
            "",
            Data(body.utf8).base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed]),
        ]
        let raw = Data(lines.joined(separator: "\r\n").utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        var message: [String: Any] = ["raw": raw]
        if let threadID, !threadID.isEmpty { message["threadId"] = threadID }

        var request = URLRequest(url: URL(string: "https://gmail.googleapis.com/gmail/v1/users/me/drafts")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["message": message])
        let data: Data
        let response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) } catch { throw GoogleAuth.explain(error) }
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 403 {
            throw HelperAI.Failure("Lens needs permission to make Gmail drafts. In Log-ins, click Sign in with Google again and allow it.")
        }
        guard status == 200, let id = json["id"] as? String else {
            throw HelperAI.Failure("Gmail didn't take the draft just now. Try again in a moment.")
        }
        return id
    }
}

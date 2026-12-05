import Foundation

// MARK: - Gmail (read-only)

/// Reads the user's Gmail through Google's Gmail API, using the read-only permission from Google sign-in.
enum GmailAPI {
    struct Message {
        let from: String
        let to: String
        let replyTo: String
        let subject: String
        let date: Date
        let text: String
        /// Sent to a mailing list (it has an unsubscribe header). A hint for sorting, never a verdict by itself.
        var bulk = false
        /// File names of anything attached.
        var attachments: [String] = []
    }

    struct Thread {
        let id: String
        let messages: [Message]
        let snippet: String
    }

    private static func get(_ path: String, query: [URLQueryItem] = [], token: String) async throws -> [String: Any] {
        var components = URLComponents(string: "https://gmail.googleapis.com/gmail/v1/users/me/" + path)!
        components.queryItems = query.isEmpty ? nil : query
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let data: Data
        do { (data, _) = try await URLSession.shared.data(for: request) } catch { throw GoogleAuth.explain(error) }
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        if json["error"] != nil { throw GoogleAuth.Failure(message: "Gmail didn't answer just now. Lens will try again in a while.") }
        return json
    }

    /// Thread ids (with Gmail's change counter) matching a Gmail search, newest first.
    static func threadIDs(matching q: String, max: Int, token: String) async throws -> [(id: String, history: String)] {
        let json = try await get("threads", query: [URLQueryItem(name: "q", value: q),
                                                    URLQueryItem(name: "maxResults", value: String(max))], token: token)
        return (json["threads"] as? [[String: Any]] ?? []).compactMap {
            guard let id = $0["id"] as? String else { return nil }
            return (id, ($0["historyId"] as? String) ?? "")
        }
    }

    /// One page of thread ids for a Gmail search, and the token for the next page (nil on the last).
    static func threadPage(matching q: String, pageToken: String?, max: Int, token: String) async throws
        -> (threads: [(id: String, history: String)], next: String?) {
        var query = [URLQueryItem(name: "q", value: q), URLQueryItem(name: "maxResults", value: String(max))]
        if let pageToken, !pageToken.isEmpty { query.append(URLQueryItem(name: "pageToken", value: pageToken)) }
        let json = try await get("threads", query: query, token: token)
        let threads: [(id: String, history: String)] = (json["threads"] as? [[String: Any]] ?? []).compactMap {
            guard let id = $0["id"] as? String else { return nil }
            return (id, ($0["historyId"] as? String) ?? "")
        }
        let next = json["nextPageToken"] as? String
        return (threads, (next?.isEmpty ?? true) ? nil : next)
    }

    static func thread(_ id: String, token: String) async throws -> Thread {
        let json = try await get("threads/\(id)", query: [URLQueryItem(name: "format", value: "full")], token: token)
        let messages = (json["messages"] as? [[String: Any]] ?? []).map(message)
        let snippet = ((json["messages"] as? [[String: Any]])?.last?["snippet"] as? String) ?? ""
        return Thread(id: id, messages: messages, snippet: decodeEntities(snippet))
    }

    private static func message(_ m: [String: Any]) -> Message {
        let payload = m["payload"] as? [String: Any] ?? [:]
        var headers: [String: String] = [:]
        for h in payload["headers"] as? [[String: Any]] ?? [] {
            if let name = (h["name"] as? String)?.lowercased(), let value = h["value"] as? String { headers[name] = value }
        }
        let millis = Double((m["internalDate"] as? String) ?? "") ?? 0
        return Message(from: headers["from"] ?? "", to: [headers["to"], headers["cc"]].compactMap { $0 }.joined(separator: ", "),
                       replyTo: headers["reply-to"] ?? "", subject: headers["subject"] ?? "",
                       date: millis > 0 ? Date(timeIntervalSince1970: millis / 1000) : Date(),
                       text: bodyText(payload), bulk: headers["list-unsubscribe"] != nil, attachments: attachmentNames(payload))
    }

    /// The names of attached files (inline pictures in a signature have no file name, so they don't count).
    private static func attachmentNames(_ payload: [String: Any]) -> [String] {
        var names: [String] = []
        func walk(_ part: [String: Any]) {
            if let name = part["filename"] as? String, !name.isEmpty,
               (part["body"] as? [String: Any])?["attachmentId"] != nil { names.append(name) }
            for child in part["parts"] as? [[String: Any]] ?? [] { walk(child) }
        }
        walk(payload)
        return names
    }

    /// The readable text of a message: the plain part when there is one, otherwise the HTML with tags removed.
    private static func bodyText(_ payload: [String: Any]) -> String {
        var plain: String?
        var html: String?
        func walk(_ part: [String: Any]) {
            let type = (part["mimeType"] as? String) ?? ""
            if let data = (part["body"] as? [String: Any])?["data"] as? String, let text = decode(data) {
                if type == "text/plain", plain == nil { plain = text }
                if type == "text/html", html == nil { html = text }
            }
            for child in part["parts"] as? [[String: Any]] ?? [] { walk(child) }
        }
        walk(payload)
        if let plain { return plain }
        guard let html else { return "" }
        let stripped = html
            .replacingOccurrences(of: "<(style|script)[^>]*>[\\s\\S]*?</\\1>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "<br\\s*/?>|</p>|</div>|</tr>", with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        return decodeEntities(stripped)
    }

    private static func decode(_ base64url: String) -> String? {
        var s = base64url.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        return Data(base64Encoded: s).flatMap { String(data: $0, encoding: .utf8) }
    }

    private static func decodeEntities(_ s: String) -> String {
        s.replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\n\\s*\\n+", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "Jane Doe <jane@x.com>" → ("Jane Doe", "jane@x.com").
    static func parseAddress(_ raw: String) -> (name: String, email: String) {
        let first = raw.split(separator: ",").first.map(String.init) ?? raw
        if let open = first.firstIndex(of: "<"), let close = first.firstIndex(of: ">"), open < close {
            let email = String(first[first.index(after: open)..<close]).trimmingCharacters(in: .whitespaces).lowercased()
            let name = String(first[..<open]).trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            return (name.isEmpty ? email : name, email)
        }
        let email = first.trimmingCharacters(in: .whitespaces).lowercased()
        return (email, email)
    }

    /// Every email address in a header like To or Cc.
    static func addresses(_ raw: String) -> [String] {
        raw.split(separator: ",").map { parseAddress(String($0)).email }.filter { $0.contains("@") }
    }
}

// MARK: - Suggestions

/// Something Lens found in Gmail that the user decides on: a new inquiry, new booked work (Add project),
/// or a conversation Lens wasn't sure about ("Which project is this for?").
struct EmailSuggestion: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case inquiry, project, attach }

    var id: String { thread.id }
    var kind: Kind
    var person: String
    var email: String
    var client: String
    var title: String
    var wants: String
    var eventDate: Date?
    var location: String
    var budget: String
    var source: String
    /// For `.attach`: the deal or project this conversation belongs to. On Projects this is only Lens's best
    /// guess (sure ones are filed by themselves); both empty means Lens has no guess.
    var targetDealID: UUID?
    var targetProjectID: UUID?
    var targetName: String?
    var thread: EmailThread
    /// The real sender (the From address, not Reply-To). Optional so older saved suggestions still load.
    var senderEmail: String? = nil
    var senderName: String? = nil
    /// The sender is tied to more than one project and Lens couldn't tell which: "Which project?" offers only
    /// these. Optional so older saved suggestions still load.
    var candidates: [UUID]? = nil

    var displayTitle: String {
        if !title.isEmpty { return title }
        if !client.isEmpty { return client }
        return thread.subject.isEmpty ? "An email" : thread.subject
    }
}

/// One thing the user decided about a suggestion, kept so Lens can learn what is relevant to her.
struct EmailDecision: Codable, Hashable {
    var senderEmail: String
    var senderName: String
    var subject: String
    var source: String
    var kind: String        // what Lens guessed: inquiry, project or attach
    var verdict: String     // "added" or "ignored"
    var reason: String?
    var date: Date
}

/// A conversation Lens decided isn't work. Kept in Email under "Set aside" so she can look, and rescue
/// one with a click (which files it and teaches Lens). Never deleted from Gmail.
struct SetAsideEmail: Codable, Identifiable, Hashable {
    var thread: EmailThread
    var senderName: String
    var senderEmail: String
    /// Why, in plain words: "Sent automatically", "Lens didn't think it's work", "You said it isn't work".
    var why: String
    /// She set it aside herself (Lens never puts it back by itself). Optional so older lists still load.
    var byYou: Bool?
    var date: Date
    var id: String { thread.id }
}

/// One conversation in the Email home: the thread, and the project it belongs to (nil when Lens isn't sure).
/// What matters in a conversation, pulled out so the Email page can show it at a glance. Claude fills the
/// first four in the same call that sorts the mail; Lens fills the excerpt and attachments as it reads.
/// Every field is optional: nil means the email didn't mention it, and no tag is shown.
struct MailDetails: Codable, Hashable {
    var dates: String? = nil
    var money: String? = nil
    var place: String? = nil
    var deadline: String? = nil
    /// The newest message, without the quoted thread under it.
    var excerpt: String? = nil
    /// Attached file names in the conversation.
    var attachments: [String]? = nil

    /// "2 PDFs", "3 photos", "1 file".
    var attachmentText: String? {
        guard let names = attachments, !names.isEmpty else { return nil }
        let exts = names.map { ($0 as NSString).pathExtension.lowercased() }
        let photos = ["jpg", "jpeg", "png", "heic", "gif", "webp", "tif", "tiff"], videos = ["mov", "mp4", "m4v"]
        let n = names.count
        if exts.allSatisfy({ $0 == "pdf" }) { return n == 1 ? "1 PDF" : "\(n) PDFs" }
        if exts.allSatisfy(photos.contains) { return n == 1 ? "1 photo" : "\(n) photos" }
        if exts.allSatisfy(videos.contains) { return n == 1 ? "1 video" : "\(n) videos" }
        return n == 1 ? "1 file" : "\(n) files"
    }
}

struct EmailItem: Identifiable, Hashable {
    var thread: EmailThread
    var projectID: UUID?
    var dealID: UUID?
    /// The project's (or lead's) name, or nil when Lens doesn't know where it goes.
    var place: String?
    /// The waiting suggestion, when it isn't on a project yet.
    var suggestion: EmailSuggestion?
    var id: String { thread.id }
    var fromYou: Bool { thread.from == "You" }
}

/// Reads all new Gmail when Lens opens and every hour after, a page at a time, so nothing is dropped on a busy
/// day. Conversations that clearly belong to a project (people on it, the user's earlier choices, or Claude is
/// sure) are filed there. New inquiries and booked work wait for her say-so. Everything judged not work is kept
/// under Set aside, where she can rescue it. Lens never sends anything.
@MainActor
final class GmailSync: ObservableObject {
    @Published private(set) var suggestions: [EmailSuggestion] = []
    @Published private(set) var checking = false
    @Published private(set) var lastChecked: Date?
    /// A plain sentence when the last check didn't work.
    @Published private(set) var problem: String?
    /// While a check runs: how far it has got, in plain words.
    @Published private(set) var progress: String?
    /// What went wrong reading Instagram or Facebook messages, if anything.
    @Published private(set) var socialProblem: String?
    @Published private(set) var socialChecked: Date?
    /// Google reviews, from the emails Google sends when someone leaves one. Newest first.
    @Published private(set) var reviews: [Review] = []
    /// Conversations judged not work, newest first.
    @Published private(set) var setAside: [SetAsideEmail] = []
    /// One short line on what each conversation says, from the work check.
    @Published private(set) var lines: [String: String] = [:]
    /// Dates, money, place, deadline, attachments and the latest message for each conversation (see MailDetails).
    @Published private(set) var details: [String: MailDetails] = [:]
    /// Conversations she marked "No reply needed", with the date of the message she saw then.
    @Published private(set) var handled: [String: Date] = [:]

    struct Review: Identifiable, Hashable {
        let id: String
        let title: String
        let snippet: String
        let date: Date
        let link: String
    }

    private weak var deals: DealStore?
    private weak var projects: ProjectStore?
    private weak var logins: ConnectionStore?
    private weak var ai: LensAI?
    private weak var people: PeopleStore?
    private var ignored: Set<String> = []
    /// Choices the user made on suggestions (newest last, at most 300). Fed to Claude when sorting and reading history.
    private var decisions: [EmailDecision] = []
    /// Senders and domains the user said to always ignore.
    @Published private(set) var blockedSenders: [String] = []
    @Published private(set) var blockedDomains: [String] = []
    /// Gmail's change counter for each conversation already looked at, so it's only read again when something new arrives.
    private var seen: [String: String] = [:]
    /// the user's own choices: "person:<email>" → project, so their next emails go to the same place.
    private var remembered: [String: UUID] = [:]
    /// Conversations the user said aren't for a project: thread id → those projects, so Lens doesn't put them back.
    private var notFor: [String: [UUID]] = [:]
    private var loop: Task<Void, Never>?
    /// Conversations gone through in the old Teach Lens. Kept so the saved file stays the same shape.
    private var taught: Set<String> = []
    /// Who to answer in each conversation: the last person who wrote (Reply-To first), or the client in a form email.
    private var replyTo: [String: String] = [:]
    /// Senders she rescued from Set aside: never set aside by the robot rule again.
    private var trusted: Set<String> = []
    /// When the last full read of new mail began. Nil until the first one finishes.
    private var pagedSince: Date?

    init() { load() }

    func attach(deals: DealStore, projects: ProjectStore, logins: ConnectionStore, ai: LensAI, people: PeopleStore? = nil) {
        self.people = people
        self.deals = deals
        self.projects = projects
        self.logins = logins
        self.ai = ai
    }

    var ready: Bool { logins?.gmailReady ?? false }
    var canSortWithClaude: Bool { ai?.hasKey ?? false }

    /// Checks now, then every hour while Lens is open.
    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.check()
                await self?.checkSocial()
                await self?.checkReviews()
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    // MARK: Checking

    /// How far back the very first read goes. After that, every read starts where the last one began.
    static let firstWindowDays = 30
    /// Conversations sent to Claude in one go.
    static let batchSize = 12

    func check() async {
        guard !checking, ready, let logins, let deals, let projects else { return }
        checking = true
        defer { checking = false; progress = nil }
        let started = Date()
        do {
            let me = logins.ownerEmail
            // Everything since the last read (with an hour's overlap), every category, a page at a time.
            let since = pagedSince.map { $0.addingTimeInterval(-3600) }
                ?? Date().addingTimeInterval(-Double(Self.firstWindowDays) * 86400)
            let q = "after:\(Int(since.timeIntervalSince1970)) -in:chats -in:spam -in:trash -in:drafts"
            var found: [(id: String, history: String)] = []
            var page: String?
            repeat {
                let r = try await GmailAPI.threadPage(matching: q, pageToken: page, max: 100, token: try await logins.googleAccessToken())
                for t in r.threads where !found.contains(where: { $0.id == t.id }) { found.append(t) }
                page = r.next
            } while page != nil
            // Only conversations with something new since Lens last read them.
            let changed = found.filter { seen[$0.id] != $0.history }

            var fresh: [(GmailAPI.Thread, EmailThread)] = []
            var histories: [String: String] = [:]
            var candidates: [String: [UUID]] = [:]
            var filedOnly: Set<String> = []
            for (n, item) in changed.enumerated() {
                if n % 20 == 0 { progress = "Reading new email… \(n) of \(changed.count)" }
                let thread = try await GmailAPI.thread(item.id, token: try await logins.googleAccessToken())
                guard !thread.messages.isEmpty else { seen[item.id] = item.history; continue }
                // Someone messaged the user on Instagram or Facebook: they go in People.
                if Self.isSocial(thread) {
                    people?.noteSocial(thread)
                    // And the message itself waits under inquiries, so she can answer it or turn it into work.
                    if !ignored.contains(item.id), !suggestions.contains(where: { $0.id == item.id }),
                       let s = socialInquiry(thread, me: me) {
                        suggestions.insert(s, at: 0)
                    }
                    seen[item.id] = item.history
                    continue
                }
                let link = threadLink(thread, me: me)
                noteReplyAddress(thread, me: me)
                noteExcerpt(thread)
                // She said this isn't work: it stays set aside (with the newest message) until she rescues it.
                if ignored.contains(item.id) {
                    keepSetAside(link, thread: thread, me: me, why: "You said it isn't work", byYou: true)
                    seen[item.id] = item.history; continue
                }
                // Already filed: later replies stay with it. Otherwise the sender rules (People on a project, or
                // mail she said always goes there) file it, then what Lens remembers, then contacts on a quote.
                let known = linkKnown(link, deals: deals, projects: projects)
                let rule = known ? .none : fileByRule(link)
                if case .several(let ids) = rule {
                    // Tied to several projects: the work check picks among only those.
                    candidates[item.id] = ids
                    people?.noteThread(thread, link: link, me: me, onFile: false)
                    fresh.append((thread, link))
                    histories[item.id] = item.history
                    continue
                }
                if known || rule == .filed || linkByMemory(link, deals: deals, projects: projects)
                    || linkByContact(thread, link, me: me, deals: deals, projects: projects) {
                    people?.noteThread(thread, link: link, me: me, onFile: true)
                    suggestions.removeAll { $0.id == item.id && $0.kind != .attach }
                    setAside.removeAll { $0.id == item.id }
                    // Someone wrote and it waits on her: the same sorting call reads what they want, in the same batch.
                    if canSortWithClaude, link.from != "You" {
                        filedOnly.insert(item.id)
                        fresh.append((thread, link))
                        histories[item.id] = item.history
                    } else {
                        seen[item.id] = item.history
                    }
                    continue
                }
                // Put the conversation on the page of anyone in People, and suggest new people from real two-way conversations.
                people?.noteThread(thread, link: link, me: me, onFile: false)
                if isBlocked(thread, me: me) {
                    keepSetAside(link, thread: thread, me: me, why: "You said to always ignore this sender", byYou: true)
                    seen[item.id] = item.history; continue
                }
                if isRobot(thread, me: me) {
                    keepSetAside(link, thread: thread, me: me, why: "Sent automatically", byYou: false)
                    seen[item.id] = item.history; continue
                }
                fresh.append((thread, link))
                histories[item.id] = item.history
            }

            // The work check, a batch at a time, saving as it goes so a hiccup loses nothing.
            var done = 0
            for start in stride(from: 0, to: fresh.count, by: Self.batchSize) {
                let chunk = Array(fresh[start..<min(start + Self.batchSize, fresh.count)])
                progress = "Sorting new email… \(done) of \(fresh.count)"
                let sorted: [EmailSuggestion]
                var answered = Set(chunk.map { $0.0.id })
                if canSortWithClaude {
                    let result = try await sortWithClaude(chunk, deals: deals, projects: projects, me: me, candidates: candidates,
                                                          filedOnly: filedOnly)
                    sorted = result.suggestions
                    answered = result.answered
                } else {
                    // Tied to several projects: she picks among them. Everything else: lead forms by rule.
                    sorted = chunk.compactMap { thread, link in
                        guard let c = candidates[thread.id] else { return leadByRules(thread, link, me: me) }
                        var s = attachSuggestion(link, sender: Self.realSender(thread, me: me))
                        s.candidates = c
                        return s
                    }
                    for (thread, link) in chunk where !filedOnly.contains(thread.id) && !sorted.contains(where: { $0.id == thread.id }) {
                        keepSetAside(link, thread: thread, me: me, why: "Not sorted yet. Connect Claude in Log-ins and Lens reads these too.", byYou: false)
                    }
                }
                for s in sorted {
                    suggestions.removeAll { $0.id == s.id }
                    suggestions.append(s)
                    setAside.removeAll { $0.id == s.id }
                }
                // A conversation Claude skipped is read again next time.
                for (thread, _) in chunk where answered.contains(thread.id) { seen[thread.id] = histories[thread.id] ?? "" }
                done += chunk.count
                save()
            }
            suggestions.sort { $0.thread.lastDate > $1.thread.lastDate }
            pagedSince = started
            lastChecked = Date()
            problem = nil
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Lens couldn't check your email just now."
        }
        save()
    }

    /// A robot sent it (no-reply, bounce, newsletter service) and she never wrote in it, and she hasn't said
    /// that sender matters. Role addresses like support@ or billing@ are not robots: the work check reads those.
    private func isRobot(_ thread: GmailAPI.Thread, me: String) -> Bool {
        guard let sender = Self.realSender(thread, me: me), !trusted.contains(sender.email) else { return false }
        if thread.messages.contains(where: { Self.isOwn(GmailAPI.parseAddress($0.from).email) || GmailAPI.parseAddress($0.from).email == me }) { return false }
        return Senders.isRobot(sender.email)
    }

    /// The newest message (without the quoted thread) and every attachment, kept for the Email page.
    private func noteExcerpt(_ thread: GmailAPI.Thread) {
        guard let last = thread.messages.last else { return }
        var d = details[thread.id] ?? MailDetails()
        let text = Self.newPart(last.text)
            .replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\n\\s*\\n+", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        d.excerpt = text.isEmpty ? nil : String(text.prefix(700))
        let files = thread.messages.flatMap(\.attachments)
        d.attachments = files.isEmpty ? nil : files
        details[thread.id] = d
    }

    /// Who she'd answer: the last person who wrote (their Reply-To first). For a form or directory email, the client in it.
    private func noteReplyAddress(_ thread: GmailAPI.Thread, me: String) {
        guard let last = thread.messages.last(where: { !Self.isOwn(GmailAPI.parseAddress($0.from).email) && GmailAPI.parseAddress($0.from).email != me })
        else { return }
        let from = GmailAPI.parseAddress(last.from).email
        var to = last.replyTo.isEmpty ? from : GmailAPI.parseAddress(last.replyTo).email
        if Senders.isLeadSender(to) || Senders.isRobot(to), let client = Self.clientEmail(in: last.text, me: me, sender: from) { to = client }
        guard to.contains("@") else { return }
        replyTo[thread.id] = to
    }

    /// Puts a conversation under Set aside (or refreshes it there), and takes it off the waiting suggestions.
    private func keepSetAside(_ link: EmailThread, thread: GmailAPI.Thread?, me: String, why: String, byYou: Bool,
                              sender: (name: String, email: String)? = nil) {
        let who = sender ?? thread.flatMap { Self.realSender($0, me: me) } ?? (name: link.from, email: "")
        let old = setAside.first { $0.id == link.id }
        setAside.removeAll { $0.id == link.id }
        // Her own choice is kept, even when a later rule would say something else.
        let mine = old?.byYou == true && !byYou
        setAside.insert(SetAsideEmail(thread: link, senderName: who.name, senderEmail: who.email,
                                      why: mine ? old!.why : why, byYou: mine ? true : byYou, date: Date()), at: 0)
        setAside.sort { $0.thread.lastDate > $1.thread.lastDate }
        if setAside.count > 400 { setAside.removeLast(setAside.count - 400) }
        suggestions.removeAll { $0.id == link.id }
    }

    // MARK: Instagram and Facebook messages

    /// Reads Instagram DMs and Facebook Page messages (when connected in Log-ins). New conversations go
    /// through the same sorting as email: real inquiries become suggestions on Pipeline, and the people
    /// who wrote go in People.
    func checkSocial() async {
        guard let deals, let projects else { return }
        var conversations: [MetaMessages.Conversation] = []
        var problems: [String] = []
        for site in MetaMessages.Site.allCases where MetaMessages.isConnected(site) {
            do { conversations += try await MetaMessages.conversations(site) } catch {
                problems.append((error as? LocalizedError)?.errorDescription ?? "Lens couldn't read \(site.rawValue) just now.")
            }
        }
        socialProblem = problems.isEmpty ? nil : problems.joined(separator: " ")
        let me = logins?.ownerEmail ?? ""
        // Her own messages are labelled with her name from Rates & profile (or "You"), never a hard-coded name.
        let owner = deals.rates.ownerName.trimmingCharacters(in: .whitespaces)
        let mine = "\(owner.isEmpty ? "You" : owner) <\(me)>"
        var fresh: [(GmailAPI.Thread, EmailThread)] = []
        var versions: [String: String] = [:]
        for c in conversations {
            let key = c.site.rawValue.lowercased() + ":" + c.id
            guard seen[key] != c.updated else { continue }
            versions[key] = c.updated
            guard let them = c.messages.first(where: { !$0.mine }), let last = c.messages.last else { seen[key] = c.updated; continue }
            let name = them.fromName.isEmpty ? (them.handle.isEmpty ? "Someone" : them.handle) : them.fromName
            let address = "\(name) <\(c.site.rawValue.lowercased()):\(them.handle.isEmpty ? name : them.handle)>"
            let subject = "\(c.site.rawValue) message from \(name)"
            let messages = c.messages.map { m in
                GmailAPI.Message(from: m.mine ? mine : address, to: m.mine ? address : mine,
                                 replyTo: "", subject: subject, date: m.date, text: m.text)
            }
            let thread = GmailAPI.Thread(id: key, messages: messages, snippet: String(last.text.prefix(220)))
            let link = EmailThread(id: key, subject: subject, from: last.mine ? "You" : name,
                                   snippet: String(last.text.prefix(220)), lastDate: last.date,
                                   messageCount: c.messages.count, link: c.site.inbox,
                                   people: ["\(name)" + (them.handle.isEmpty ? "" : " (@\(them.handle))")])
            people?.noteDM(name: name, handle: them.handle, site: c.site.rawValue)
            // Already on a deal or project: bring it up to date there.
            if linkKnown(link, deals: deals, projects: projects) || ignored.contains(key) || isBlocked(thread, me: me) { seen[key] = c.updated; continue }
            fresh.append((thread, link))
        }
        if !fresh.isEmpty {
            var sorted: [EmailSuggestion] = []
            if canSortWithClaude, let found = try? await sortWithClaude(fresh, deals: deals, projects: projects, me: me) {
                sorted = found.suggestions
            } else {
                sorted = fresh.compactMap { Self.dmByRules($0.0, $0.1, me: me) }
            }
            for var s in sorted {
                // Say where it came from, not "Email".
                if s.source.isEmpty || s.source == "Email" { s.source = s.id.hasPrefix("instagram:") ? "Instagram" : "Facebook" }
                suggestions.removeAll { $0.id == s.id }
                suggestions.append(s)
            }
            suggestions.sort { $0.thread.lastDate > $1.thread.lastDate }
        }
        for (key, version) in versions where fresh.contains(where: { $0.0.id == key }) { seen[key] = version }
        socialChecked = Date()
        save()
    }

    /// Without Claude: a DM that talks about booking, prices or a shoot becomes an inquiry suggestion.
    private static func dmByRules(_ thread: GmailAPI.Thread, _ link: EmailThread, me: String) -> EmailSuggestion? {
        guard let first = thread.messages.first(where: { GmailAPI.parseAddress($0.from).email != me }) else { return nil }
        let text = thread.messages.map(\.text).joined(separator: " ").lowercased()
        let asks = ["book", "available", "availability", "price", "pricing", "rate", "quote", "wedding", "shoot", "film",
                    "video", "videographer", "photograph", "hire", "project", "budget", "date"]
        guard asks.contains(where: text.contains) else { return nil }
        let person = GmailAPI.parseAddress(first.from).name
        return EmailSuggestion(kind: .inquiry, person: person, email: "", client: person, title: "",
                               wants: String(first.text.prefix(300)), eventDate: nil, location: "", budget: "",
                               source: link.id.hasPrefix("instagram:") ? "Instagram" : "Facebook", thread: link)
    }

    // MARK: Google reviews

    /// Google emails the owner whenever someone reviews her Business Profile. Lens lists those reviews.
    func checkReviews() async {
        guard let logins, logins.gmailReady else { return }
        do {
            let token = try await logins.googleAccessToken()
            let q = "from:google.com {subject:review subject:reviewed} newer_than:2y -in:spam -in:trash"
            var found: [Review] = []
            for item in try await GmailAPI.threadIDs(matching: q, max: 25, token: token) {
                if let known = reviews.first(where: { $0.id == item.id }) { found.append(known); continue }
                let thread = try await GmailAPI.thread(item.id, token: token)
                guard let m = thread.messages.first, m.subject.lowercased().contains("review") else { continue }
                let account = logins.ownerEmail.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                found.append(Review(id: item.id, title: m.subject, snippet: String(thread.snippet.prefix(200)), date: m.date,
                                    link: "https://mail.google.com/mail/?authuser=\(account)#all/\(item.id)"))
            }
            reviews = found.sorted { $0.date > $1.date }
        } catch {
            // Reviews are a nice extra; the next hourly check tries again.
        }
    }

    /// An Instagram or Facebook notification email.
    static func isSocial(_ thread: GmailAPI.Thread) -> Bool {
        guard let first = thread.messages.first else { return false }
        let domain = GmailAPI.parseAddress(first.from).email.split(separator: "@").last.map { String($0).lowercased() } ?? ""
        return domain == "facebookmail.com" || domain.hasSuffix(".facebookmail.com")
            || domain == "instagram.com" || domain.hasSuffix(".instagram.com")
            || ((domain == "linkedin.com" || domain.hasSuffix(".linkedin.com"))
                && first.subject.lowercased().contains("message"))
    }

    /// A message someone sent her on Instagram, Facebook or LinkedIn, as an inquiry to look at (Lens can't
    /// tell from the notification alone whether it's work, so she decides). Nil when it isn't a message.
    private func socialInquiry(_ thread: GmailAPI.Thread, me: String) -> EmailSuggestion? {
        guard let first = thread.messages.first else { return nil }
        let from = GmailAPI.parseAddress(first.from)
        let domain = from.email.split(separator: "@").last.map { String($0).lowercased() } ?? ""
        let site = domain.contains("instagram") ? "Instagram" : domain.contains("linkedin") ? "LinkedIn" : "Facebook"
        guard let found = PeopleStore.socialSender(subject: first.subject, fromName: from.name == from.email ? "" : from.name)
        else { return nil }
        let link = threadLink(thread, me: me)
        return EmailSuggestion(kind: .inquiry, person: found.name, email: "", client: found.name,
                               title: "\(site) message from \(found.name)", wants: String(thread.snippet.prefix(300)),
                               eventDate: nil, location: "", budget: "", source: site, thread: link)
    }

    func threadLink(_ thread: GmailAPI.Thread, me: String) -> EmailThread {
        let last = thread.messages.last!
        let subject = thread.messages.first(where: { !$0.subject.isEmpty })?.subject ?? ""
        let from = GmailAPI.parseAddress(last.from)
        let account = me.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? me
        var people: [String] = [], seen = Set<String>()
        for m in thread.messages {
            for raw in [m.from, m.to, m.replyTo].flatMap({ $0.split(separator: ",").map(String.init) }) {
                let a = GmailAPI.parseAddress(raw)
                guard a.email.contains("@"), a.email != me, seen.insert(a.email).inserted else { continue }
                people.append(a.name == a.email ? a.email : "\(a.name) <\(a.email)>")
            }
        }
        return EmailThread(id: thread.id, subject: subject, from: from.email == me || Self.isOwn(from.email) ? "You" : from.name,
                           snippet: String(thread.snippet.prefix(220)), lastDate: last.date,
                           messageCount: thread.messages.count,
                           link: "https://mail.google.com/mail/?authuser=\(account)#all/\(thread.id)",
                           people: people.isEmpty ? nil : people)
    }

    /// The conversation is already on a deal or project (added from email earlier): refresh it there.
    private func linkKnown(_ link: EmailThread, deals: DealStore, projects: ProjectStore) -> Bool {
        var linked = false
        for d in deals.deals where (d.emails ?? []).contains(where: { $0.id == link.id }) {
            deals.attachEmail(link, to: d.id); linked = true
        }
        for p in projects.projects where (p.emails ?? []).contains(where: { $0.id == link.id }) {
            projects.attachEmail(link, to: p.id); linked = true
        }
        return linked
    }

    /// Someone already listed on a deal is in the conversation: link it to that deal (and its project, once booked).
    private func linkByContact(_ thread: GmailAPI.Thread, _ link: EmailThread, me: String, deals: DealStore, projects: ProjectStore) -> Bool {
        var people = Set<String>()
        for m in thread.messages {
            people.formUnion(GmailAPI.addresses(m.from) + GmailAPI.addresses(m.to) + GmailAPI.addresses(m.replyTo))
        }
        people.remove(me)
        guard !people.isEmpty else { return false }
        var linked = false
        let declined = notFor[link.id] ?? []
        let matches = deals.deals.filter { d in
            !(d.projectID.map(declined.contains) ?? false) && d.contacts.contains { people.contains($0.email.lowercased()) }
        }
        // A person on several deals: only link when it's clear which one (a single open deal).
        let open = matches.filter { $0.stage.isOpen }
        let pick = open.count == 1 ? open : (open.isEmpty && matches.count == 1 ? matches : [])
        if let deal = pick.first {
            deals.attachEmail(link, to: deal.id)
            if let projectID = deal.projectID { fileOnProject(link, projectID, deals: deals, projects: projects) }
            linked = true
        }
        // Someone on a project's People list is handled by the sender rules (ruleProjects).
        return linked
    }

    /// the user put an earlier email with the same people on a project: this one goes there too.
    private func linkByMemory(_ link: EmailThread, deals: DealStore, projects: ProjectStore) -> Bool {
        // Her own address was once remembered too, which sent her other email to that project.
        for key in remembered.keys where Self.isOwn(String(key.dropFirst("person:".count))) { remembered.removeValue(forKey: key) }
        let declined = notFor[link.id] ?? []
        let picks = Set(Self.emails(in: link).compactMap { remembered["person:" + $0] }
            .filter { id in !declined.contains(id) && projects.active.contains { $0.id == id } })
        guard picks.count == 1, let id = picks.first else { return false }
        fileOnProject(link, id, deals: deals, projects: projects)
        return true
    }

    enum RuleResult: Equatable { case none, filed, several([UUID]) }

    /// Files a new conversation by the sender rules: on the one project it matches, or, when it matches several,
    /// returns those for the work check to choose between.
    func fileByRule(_ link: EmailThread) -> RuleResult {
        guard let deals, let projects else { return .none }
        let tied = ruleProjects(link)
        if tied.count > 1 { return .several(tied.map(\.id)) }
        guard let only = tied.first else { return .none }
        fileOnProject(link, only.id, deals: deals, projects: projects)
        return (projects.project(id: only.id)?.emails ?? []).contains { $0.id == link.id } ? .filed : .none
    }

    /// The projects still going whose sender rules this conversation matches: someone on the project's People
    /// list, or a sender or organisation she said always goes there. Not ones she took it off.
    func ruleProjects(_ link: EmailThread) -> [Project] {
        guard let projects else { return [] }
        let declined = notFor[link.id] ?? []
        return projects.active.filter { !declined.contains($0.id) && ProjectRelevance.belongs(link, to: $0) }
    }

    /// Files the conversation on the project (and the deal it came from) by itself, and lists it under
    /// "Filed automatically" so the user can see it and undo it.
    private func fileOnProject(_ link: EmailThread, _ projectID: UUID, deals: DealStore, projects: ProjectStore) {
        // Only conversations with someone on the project's People list go on a project.
        guard let project = projects.project(id: projectID), ProjectRelevance.belongs(link, to: project) else { return }
        let already = (projects.project(id: projectID)?.emails ?? []).contains { $0.id == link.id }
        projects.attachEmail(link, to: projectID)
        if let deal = deals.deals.first(where: { $0.projectID == projectID }) { deals.attachEmail(link, to: deal.id) }
        suggestions.removeAll { $0.id == link.id }
        setAside.removeAll { $0.id == link.id }
        if !already {
            projects.logAutoFiled(AutoFiled(kind: .email, itemID: link.id, title: link.subject.isEmpty ? "An email" : link.subject,
                                            source: "Email"), on: projectID)
        }
    }

    /// Every conversation with the people on a project, however old, filed on that project. Runs when
    /// people are added to a project, so its whole email history shows up, not just the last few weeks.
    /// Every conversation with the people on a deal, however old, filed on that deal (and its project).
    func backfill(deal: Deal) async {
        guard let logins, let deals, let projects, logins.googleConnected else { return }
        let me = logins.ownerEmail.lowercased()
        var emails = Set(deal.contacts.map { $0.email.lowercased().trimmingCharacters(in: .whitespaces) }.filter { $0.contains("@") && $0 != me })
        // The people on emails already on the deal count too (the one email it came from, say).
        for t in deal.emails ?? [] { for e in Self.emails(in: t) where e != me { emails.insert(e.lowercased()) } }
        guard !emails.isEmpty else { return }
        do {
            let token = try await logins.googleAccessToken()
            let terms = emails.sorted().prefix(20).flatMap { ["from:\($0)", "to:\($0)", "cc:\($0)"] }.joined(separator: " ")
            let found = try await GmailAPI.threadIDs(matching: "{\(terms)} -in:spam -in:trash -in:chats", max: 150, token: token)
            for item in found {
                if (deals.deal(id: deal.id)?.emails ?? []).contains(where: { $0.id == item.id }) { continue }
                let thread = try await GmailAPI.thread(item.id, token: token)
                guard !thread.messages.isEmpty else { continue }
                let link = threadLink(thread, me: logins.ownerEmail)
                // A deal's emails are its client's: keep only conversations that mention the client or the job.
                let text = thread.messages.map { m -> String in m.subject + " " + String(m.text.prefix(4000)) }.joined(separator: " ").lowercased()
                let names = [deal.client, deal.title].map { $0.lowercased() }.filter { $0.count >= 4 }
                let fromContact = Self.emails(in: link).contains { e in deal.contacts.contains { $0.email.lowercased() == e.lowercased() } }
                guard fromContact || names.contains(where: text.contains) else { continue }
                deals.attachEmail(link, to: deal.id)
                if let projectID = deals.deal(id: deal.id)?.projectID, let p = projects.project(id: projectID),
                   ProjectRelevance.belongs(link, to: p) {
                    projects.attachEmail(link, to: projectID)
                }
                suggestions.removeAll { $0.id == link.id }
                seen[item.id] = item.history
            }
            save()
        } catch {
            // The next check tries again.
        }
    }

    func backfill(_ project: Project) async {
        guard let logins, let deals, let projects, logins.googleConnected else { return }
        let me = logins.ownerEmail.lowercased()
        // Its People and its mail rules ("@bloomco.example" searches as the domain).
        let emails = Set((project.people ?? []).map { $0.email.lowercased().trimmingCharacters(in: .whitespaces) }
            .filter { $0.contains("@") && $0 != me })
            .union((project.mailFrom ?? []).map { $0.hasPrefix("@") ? String($0.dropFirst()) : $0 })
        guard !emails.isEmpty else { return }
        do {
            let token = try await logins.googleAccessToken()
            let terms = emails.sorted().flatMap { ["from:\($0)", "to:\($0)", "cc:\($0)"] }.joined(separator: " ")
            let found = try await GmailAPI.threadIDs(matching: "{\(terms)} -in:spam -in:trash -in:chats", max: 150, token: token)
            for item in found {
                if (notFor[item.id] ?? []).contains(project.id) { continue }
                if (projects.project(id: project.id)?.emails ?? []).contains(where: { $0.id == item.id }) { continue }
                let thread = try await GmailAPI.thread(item.id, token: token)
                guard !thread.messages.isEmpty else { continue }
                let link = threadLink(thread, me: logins.ownerEmail)
                // Only conversations with someone on the project's People list.
                guard let current = projects.project(id: project.id), ProjectRelevance.belongs(link, to: current) else { continue }
                // Older history: filed quietly, not listed one by one under "Filed automatically".
                projects.attachEmail(link, to: project.id)
                if let deal = deals.deals.first(where: { $0.projectID == project.id }) { deals.attachEmail(link, to: deal.id) }
                suggestions.removeAll { $0.id == link.id }
                people?.noteThread(thread, link: link, me: logins.ownerEmail, onFile: true)
                seen[item.id] = item.history
            }
            save()
        } catch {
            // The next regular check tries again.
        }
    }

    /// The email addresses in a conversation (not the user's).
    static func emails(in link: EmailThread) -> [String] {
        (link.people ?? []).map { GmailAPI.parseAddress($0).email }.filter { $0.contains("@") && !isOwn($0) }
    }

    /// One of the user's own addresses (the one she signed in with, or another she sends from).
    static func isOwn(_ email: String) -> Bool {
        let e = email.lowercased().trimmingCharacters(in: .whitespaces)
        let me = ProjectRelevance.me.lowercased()
        return (!me.isEmpty && e == me) || ProjectRelevance.mine.contains(e)
    }

    /// Without Claude: website forms, directories and emails that say "inquiry" become inquiry suggestions.
    private func leadByRules(_ thread: GmailAPI.Thread, _ link: EmailThread, me: String) -> EmailSuggestion? {
        guard let first = thread.messages.first else { return nil }
        let sender = GmailAPI.parseAddress(first.from)
        guard sender.email != me else { return nil }
        let domain = sender.email.split(separator: "@").last.map(String.init) ?? ""
        let directory = Senders.leadSenders.first { domain == $0.domain || domain.hasSuffix("." + $0.domain) }
        let subject = first.subject.lowercased()
        let asks = ["inquiry", "enquiry", "form submission", "new lead", "new appointment", "videographer", "availability", "quote"]
        guard directory != nil || asks.contains(where: subject.contains) else { return nil }
        var person = first.replyTo.isEmpty ? sender : GmailAPI.parseAddress(first.replyTo)
        // Booking forms like Acuity send from their own no-reply address: the client's email is in the message.
        if directory != nil, person.email == sender.email, let client = Self.clientEmail(in: first.text, me: me, sender: sender.email) {
            person = (name: Self.clientName(in: first.text) ?? client, email: client)
        }
        return EmailSuggestion(kind: .inquiry, person: person.name, email: person.email, client: person.name,
                               title: "", wants: String(first.text.prefix(300)), eventDate: nil, location: "",
                               budget: "", source: directory?.source ?? "Email", thread: link)
    }

    /// The first email address in a form or booking email that isn't the owner's or the form service's.
    static func clientEmail(in text: String, me: String, sender: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: "[A-Za-z0-9._%+\\-]+@[A-Za-z0-9.\\-]+\\.[A-Za-z]{2,}") else { return nil }
        let senderDomain = sender.split(separator: "@").last.map(String.init) ?? ""
        for m in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let r = Range(m.range, in: text) else { continue }
            let email = text[r].lowercased()
            if email == me.lowercased() || email.hasSuffix("@" + senderDomain) || email.contains("no-reply") || email.contains("noreply") { continue }
            if Senders.leadSenders.contains(where: { email.hasSuffix("@" + $0.domain) || email.hasSuffix("." + $0.domain) }) { continue }
            return email
        }
        return nil
    }

    /// "Name: Jane Smith" (or "Client: …") in a form or booking email.
    static func clientName(in text: String) -> String? {
        for line in text.split(whereSeparator: \.isNewline) {
            let l = line.trimmingCharacters(in: .whitespaces)
            for label in ["Name:", "Client:", "Full name:", "Client name:"] where l.lowercased().hasPrefix(label.lowercased()) {
                let v = l.dropFirst(label.count).trimmingCharacters(in: .whitespaces)
                if !v.isEmpty && v.count < 60 { return v }
            }
        }
        return nil
    }

    /// What she has taught Lens about her email: rules she gave Ask Lens, and her past choices (corrections
    /// first). The one teaching both the work check on new mail and the reading of her email history use.
    var teaching: [String: Any] {
        let rules = ai?.notes.map(\.text) ?? []
        // Her corrections matter most, so more of those go in than plain "right" answers.
        let corrections = decisions.filter { $0.verdict != "right" }.suffix(50)
        let confirmed = decisions.filter { $0.verdict == "right" }.suffix(20)
        let past: [[String: Any]] = (Array(corrections) + Array(confirmed)).map { d in
            var item: [String: Any] = ["sender": d.senderEmail, "sender_name": d.senderName, "subject": d.subject,
                                       "source": d.source, "lens_guessed": d.kind, "she": d.verdict]
            if let r = d.reason, !r.isEmpty { item["reason"] = r }
            return item
        }
        return ["emma_rules": rules, "emma_past_choices": past]
    }

    /// What she said about one conversation, if anything: true when she filed, moved or rescued it (or it's
    /// on a project), false when she said it isn't work. Nil when she hasn't said.
    func saidWork(_ threadID: String) -> Bool? {
        if ignored.contains(threadID) { return false }
        if projects?.projects.contains(where: { ($0.emails ?? []).contains { $0.id == threadID } }) == true { return true }
        if deals?.deals.contains(where: { ($0.emails ?? []).contains { $0.id == threadID } }) == true { return true }
        return nil
    }

    /// Reading her history found that a conversation Lens had set aside is about work after all: it comes back
    /// as "Which project?" (never over her own No).
    func historyFoundWork(_ link: EmailThread) {
        guard let item = setAside.first(where: { $0.id == link.id }), item.byYou != true else { return }
        setAside.removeAll { $0.id == link.id }
        if !suggestions.contains(where: { $0.id == link.id }) {
            suggestions.insert(attachSuggestion(link, sender: (item.senderName, item.senderEmail)), at: 0)
        }
        save()
    }

    /// Only the newest part of a message: quoted earlier replies are cut, so Claude reads (and costs) less.
    static func newPart(_ text: String) -> String {
        var t = text
        for marker in ["\nOn ", "\n-----Original Message", "\nFrom: ", "\n________________________________"] {
            if let r = t.range(of: marker), t.distance(from: t.startIndex, to: r.lowerBound) > 40 {
                if marker != "\nOn " || t[r.lowerBound...].prefix(300).contains("wrote:") { t = String(t[..<r.lowerBound]) }
            }
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The work check on a batch of conversations. Inquiries and booked work come back as suggestions, sure ones
    /// are filed on their project, and everything Claude calls not work goes under Set aside with what it is.
    /// `answered` is every conversation Claude gave a verdict on.
    private func sortWithClaude(_ fresh: [(GmailAPI.Thread, EmailThread)], deals: DealStore, projects: ProjectStore,
                                me: String, candidates: [String: [UUID]] = [:], filedOnly: Set<String> = [])
        async throws -> (suggestions: [EmailSuggestion], answered: Set<String>) {
        guard let ai else { return ([], []) }
        let day = Date().formatted(.iso8601.year().month().day())
        let known: [[String: Any]] = deals.deals.filter { $0.stage != .lost }.map {
            ["id": $0.id.uuidString, "type": "deal", "client": $0.client, "title": $0.title,
             "people": $0.contacts.map { "\($0.name) \($0.email)" }]
        } + projects.projects.filter { $0.stage != .archived }.map {
            ["id": $0.id.uuidString, "type": "project", "client": $0.client, "title": $0.name,
             "keywords": $0.keywords ?? [], "people": ($0.people ?? []).map { "\($0.name) (\($0.role)) \($0.email)" }]
        }
        // The same for every batch in a check, so Claude's cache covers it after the first.
        var context = teaching
        context["today"] = day
        context["emma_email"] = me
        context["already_in_lens"] = known
        // Only the last three messages, the newest part of each, and less of older ones.
        let conversations: [[String: Any]] = fresh.map { thread, link in
            let recent = Array(thread.messages.suffix(3))
            var c: [String: Any] = ["thread_id": thread.id, "subject": link.subject,
             "messages": recent.enumerated().map { i, m -> [String: Any] in
                 ["from": m.from, "to": m.to, "reply_to": m.replyTo, "date": m.date.formatted(.iso8601),
                  "text": String(Self.newPart(m.text).prefix(i == recent.count - 1 ? 2000 : 700))]
             }]
            if thread.messages.contains(where: \.bulk) { c["mailing_list"] = true }
            if let only = candidates[thread.id] { c["only_these_projects"] = only.map(\.uuidString) }
            if filedOnly.contains(thread.id) { c["already_filed"] = true }
            return c
        }
        let contextData = try JSONSerialization.data(withJSONObject: context, options: [.sortedKeys])
        let data = try JSONSerialization.data(withJSONObject: ["conversations": conversations], options: [.sortedKeys])
        let answers = try await ai.sortEmails(context: String(decoding: contextData, as: UTF8.self),
                                              conversations: String(decoding: data, as: UTF8.self))

        let links = Dictionary(fresh.map { ($0.0.id, $0.1) }, uniquingKeysWith: { a, _ in a })
        let threads = Dictionary(fresh.map { ($0.0.id, $0.0) }, uniquingKeysWith: { a, _ in a })
        let dayFormat = DateFormatter()
        dayFormat.dateFormat = "yyyy-MM-dd"
        dayFormat.locale = Locale(identifier: "en_US_POSIX")
        var answered = Set<String>()
        let found: [EmailSuggestion] = answers.compactMap { a in
            func s(_ k: String) -> String { ((a[k] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
            guard let link = links[s("thread_id")] else { return nil }
            answered.insert(link.id)
            func clean(_ v: String) -> String? {
                let t = v.replacingOccurrences(of: " — ", with: ", ").replacingOccurrences(of: "—", with: ", ")
                return t.isEmpty ? nil : t
            }
            if let line = clean(s("summary")) { lines[link.id] = line }
            // The details she sees as tags. Nil when the email didn't say.
            var d = details[link.id] ?? MailDetails()
            d.dates = clean(s("dates"))
            d.money = clean(s("money"))
            d.place = clean(s("location"))
            d.deadline = clean(s("deadline"))
            details[link.id] = d
            // Already on a project: only what it says was needed.
            if filedOnly.contains(link.id) { return nil }
            var suggestion = EmailSuggestion(kind: .inquiry, person: s("person"), email: s("email").lowercased(),
                                             client: s("client"), title: s("title"), wants: s("wants"),
                                             eventDate: dayFormat.date(from: s("event_date")), location: s("location"),
                                             budget: s("budget"), source: s("source").isEmpty ? "Email" : s("source"),
                                             thread: link)
            if let sender = threads[link.id].flatMap({ Self.realSender($0, me: me) }) {
                suggestion.senderEmail = sender.email
                suggestion.senderName = sender.name
            }
            // Tied to several projects: file it when Claude is sure which, otherwise ask with only those.
            if let only = candidates[link.id] {
                let id = UUID(uuidString: s("existing_id"))
                let pick = (projects.project(id: id)?.id ?? deals.deal(id: id)?.projectID).flatMap { only.contains($0) ? $0 : nil }
                if let pick, s("kind") == "existing", (a["sure"] as? Bool) == true {
                    fileOnProject(link, pick, deals: deals, projects: projects)
                    if (projects.project(id: pick)?.emails ?? []).contains(where: { $0.id == link.id }) { return nil }
                }
                suggestion.kind = .attach
                suggestion.candidates = only
                if let pick, let p = projects.project(id: pick) { suggestion.targetProjectID = p.id; suggestion.targetName = p.name }
                return suggestion
            }
            switch s("kind") {
            case "inquiry": return suggestion
            case "project": suggestion.kind = .project; return suggestion
            case "existing":
                let id = UUID(uuidString: s("existing_id"))
                suggestion.kind = .attach
                let sure = (a["sure"] as? Bool) == true
                // A booked deal counts as its project.
                let projectID = projects.project(id: id)?.id ?? deals.deal(id: id)?.projectID
                if let projectID, let project = projects.project(id: projectID) {
                    if sure && !(notFor[link.id] ?? []).contains(projectID) {
                        fileOnProject(link, projectID, deals: deals, projects: projects)
                        // Not every conversation passes the People check: one that didn't asks where it goes.
                        if (projects.project(id: projectID)?.emails ?? []).contains(where: { $0.id == link.id }) { return nil }
                    }
                    // Not sure: Lens asks, with this project as its best guess.
                    suggestion.targetProjectID = project.id
                    suggestion.targetName = project.name
                    return suggestion
                }
                if let deal = deals.deal(id: id) {
                    suggestion.targetDealID = deal.id
                    suggestion.targetName = deal.title
                    return suggestion
                }
                // Work, but Lens doesn't know which job: it asks.
                return suggestion
            default:
                keepSetAside(link, thread: threads[link.id], me: me, why: "Lens didn't think it's work", byYou: false)
                return nil
            }
        }
        return (found, answered)
    }

    // MARK: the user's choices

    /// Adds the suggestion where it belongs. Returns the new deal or project, so the screen can open it.
    @discardableResult
    func add(_ s: EmailSuggestion) -> UUID? {
        guard let deals, let projects else { return nil }
        suggestions.removeAll { $0.id == s.id }
        setAside.removeAll { $0.id == s.id }
        ignored.remove(s.id)
        record(s, verdict: "added", reason: nil)
        defer { save() }
        let name = s.client.isEmpty ? s.person : s.client
        switch s.kind {
        case .inquiry:
            var deal = Deal(client: name.isEmpty ? "New client" : name, title: s.displayTitle, source: s.source, stage: .inquiry,
                            contacts: s.email.isEmpty ? [] : [Contact(name: s.person.isEmpty ? s.email : s.person, role: "", email: s.email)],
                            location: s.location, eventDate: s.eventDate, budgetHint: s.budget, callNotes: s.wants,
                            lastTouch: s.thread.lastDate, createdAt: Date())
            deal.events = [ProjectEvent(text: "Inquiry came in by \(s.source == "Email" ? "email" : s.source)")]
            deal.options = [ScopeOption.starter()]
            deal.emails = [s.thread]
            deals.add(deal)
            return deal.id
        case .project:
            var project = Project(name: s.displayTitle, client: name, shootDate: s.eventDate, location: s.location, stage: .booked)
            project.events = [ProjectEvent(text: "Added from your email: \(s.thread.subject)")]
            project.emails = [s.thread]
            projects.add(project)
            return project.id
        case .attach:
            if let id = s.targetDealID { deals.attachEmail(s.thread, to: id); return id }
            if let id = s.targetProjectID { projects.attachEmail(s.thread, to: id); return id }
            return nil
        }
    }

    /// the user answered "Which project is this for?". The email goes there (and on its deal), and Lens
    /// remembers the people in it for next time.
    func file(_ s: EmailSuggestion, into projectID: UUID, verdict: String = "added", guessed: String? = nil) {
        guard let deals, let projects else { return }
        suggestions.removeAll { $0.id == s.id }
        setAside.removeAll { $0.id == s.id }
        ignored.remove(s.id)
        record(s, verdict: verdict, reason: nil, guessed: guessed)
        projects.attachEmail(s.thread, to: projectID)
        if let deal = deals.deals.first(where: { $0.projectID == projectID }) { deals.attachEmail(s.thread, to: deal.id) }
        notFor[s.id]?.removeAll { $0 == projectID }
        for e in Self.emails(in: s.thread) { remembered["person:" + e] = projectID }
        save()
    }

    /// A new project for booked work Lens spotted, filled in with what the email says.
    func draft(for s: EmailSuggestion) -> Project {
        let name = s.client.isEmpty ? s.person : s.client
        var p = Project(name: s.displayTitle, client: name, shootDate: s.eventDate, location: s.location, stage: .booked)
        p.events = [ProjectEvent(text: "Added from your email: \(s.thread.subject)")]
        var people: [ProjectPerson] = []
        var seen = Set<String>()
        if s.email.contains("@") {
            seen.insert(s.email.lowercased())
            people.append(ProjectPerson(name: s.person.isEmpty ? s.email : s.person, email: s.email.lowercased(), role: "Client"))
        }
        for raw in s.thread.people ?? [] {
            let a = GmailAPI.parseAddress(raw)
            guard a.email.contains("@"), !Senders.isAutomated(a.email), seen.insert(a.email).inserted else { continue }
            people.append(ProjectPerson(name: a.name, email: a.email, role: ""))
        }
        p.people = people.isEmpty ? nil : people
        return p
    }

    /// A project was just made: emails waiting for an answer from the same people go on it by themselves.
    func refile(into projectID: UUID) {
        guard let deals, let projects, let project = projects.project(id: projectID) else { return }
        let people = Set((project.people ?? []).map { $0.email.lowercased() }.filter { $0.contains("@") })
        guard !people.isEmpty else { return }
        for s in suggestions where s.kind == .project || (s.kind == .attach && (s.targetProjectID != nil || s.targetDealID == nil)) {
            guard !(notFor[s.id] ?? []).contains(projectID),
                  !people.isDisjoint(with: Self.emails(in: s.thread) + [s.email.lowercased()]) else { continue }
            fileOnProject(s.thread, projectID, deals: deals, projects: projects)
        }
        save()
    }

    /// From "Filed automatically": Lens put this email on the wrong project. Take it off there (and its
    /// deal), forget what pointed there, and ask "Which project is this for?" again.
    func notThisProject(_ threadID: String, from projectID: UUID) {
        guard let thread = unfile(threadID, from: projectID) else { return }
        notFor[threadID, default: []].append(projectID)
        if !suggestions.contains(where: { $0.id == threadID }) { suggestions.insert(attachSuggestion(thread), at: 0) }
        save()
    }

    /// On the project's Emails tab: this conversation isn't about the project. Take it off and never file it there again.
    func removeFromProject(_ threadID: String, projectID: UUID) {
        _ = unfile(threadID, from: projectID)
        notFor[threadID, default: []].append(projectID)
        save()
    }

    /// From "Filed automatically": put this email on another project instead. Lens remembers.
    func move(_ threadID: String, from: UUID, to: UUID) {
        guard let thread = unfile(threadID, from: from) else { return }
        notFor[threadID, default: []].append(from)
        file(attachSuggestion(thread), into: to, verdict: "moved it to \(projects?.project(id: to)?.name ?? "another project")")
    }

    private func unfile(_ threadID: String, from projectID: UUID) -> EmailThread? {
        guard let deals, let projects else { return nil }
        projects.dropAutoFiled(.email, itemID: threadID, from: projectID)
        guard let thread = projects.project(id: projectID)?.emails?.first(where: { $0.id == threadID }) else { return nil }
        projects.removeEmail(threadID, from: projectID)
        for d in deals.deals where d.projectID == projectID { deals.removeEmail(threadID, from: d.id) }
        for e in Self.emails(in: thread) where remembered["person:" + e] == projectID { remembered.removeValue(forKey: "person:" + e) }
        return thread
    }

    /// Why the user ignored a suggestion. Lens learns from the reason.
    enum IgnoreReason: String, CaseIterable {
        case notWork = "Not work"
        case spam = "Sales pitch or spam"
        case handled = "Already handled"
        case notForMe = "Not for me"
    }

    func ignore(_ s: EmailSuggestion, reason: IgnoreReason? = nil, blockSender: Bool = false, blockDomain: Bool = false) {
        let why = reason?.rawValue ?? (blockSender ? "Always ignore this sender" : blockDomain ? "Always ignore this domain" : nil)
        // Off any project or deal it was on, and never filed there again.
        if let deals, let projects {
            for p in projects.projects where (p.emails ?? []).contains(where: { $0.id == s.id }) {
                _ = unfile(s.id, from: p.id)
                notFor[s.id, default: []].append(p.id)
            }
            for d in deals.deals where (d.emails ?? []).contains(where: { $0.id == s.id }) { deals.removeEmail(s.id, from: d.id) }
        }
        ignored.insert(s.id)
        record(s, verdict: "said it is not work", reason: why)
        if let email = senderAddress(of: s) {
            if blockSender, !blockedSenders.contains(email) { blockedSenders.append(email) }
            if blockDomain, let d = Self.domain(of: email), !blockedDomains.contains(d) { blockedDomains.append(d) }
        }
        keepSetAside(s.thread, thread: nil, me: logins?.ownerEmail ?? "",
                     why: why.map { "You said it isn't work (\($0.lowercased()))" } ?? "You said it isn't work", byYou: true,
                     sender: (s.senderName ?? s.person, s.senderEmail ?? s.email))
        // Drop other waiting suggestions from what was just blocked.
        suggestions.removeAll { other in
            guard let e = senderAddress(of: other) else { return false }
            return blockedSenders.contains(e) || (Self.domain(of: e).map(blockedDomains.contains) ?? false)
        }
        save()
    }

    /// A conversation as a "Which project is this for?" suggestion.
    func attachSuggestion(_ link: EmailThread, sender: (name: String, email: String)? = nil) -> EmailSuggestion {
        var s = EmailSuggestion(kind: .attach, person: sender?.name ?? link.from, email: "", client: "", title: "", wants: "",
                                eventDate: nil, location: "", budget: "", source: "Email", thread: link)
        s.senderName = sender?.name
        s.senderEmail = (sender?.email).flatMap { $0.isEmpty ? nil : $0 }
        return s
    }

    // MARK: The Email home

    /// Every work conversation, in the four groups of the Email page, newest first.
    struct Inbox {
        var inquiries: [EmailItem] = []
        /// The last message is from someone else and she hasn't replied (or said no reply is needed).
        var waitingOnYou: [EmailItem] = []
        /// She wrote last.
        var waitingOnThem: [EmailItem] = []
        /// On a project, nothing waiting.
        var filed: [EmailItem] = []
    }

    /// How long a conversation counts as waiting. Older ones are under Filed.
    static let waitingDays = 30

    func inbox() -> Inbox {
        var box = Inbox()
        var unsorted: [EmailItem] = []
        for s in suggestions {
            switch s.kind {
            case .inquiry, .project: box.inquiries.append(EmailItem(thread: s.thread, suggestion: s))
            case .attach: unsorted.append(EmailItem(thread: s.thread, suggestion: s))
            }
        }
        var onFile: [String: EmailItem] = [:]
        for p in projects?.projects ?? [] where p.stage != .archived {
            for t in p.emails ?? [] where (onFile[t.id]?.thread.lastDate ?? .distantPast) < t.lastDate {
                onFile[t.id] = EmailItem(thread: t, projectID: p.id, place: p.name)
            }
        }
        for d in deals?.deals ?? [] where d.stage != .lost {
            for t in d.emails ?? [] where onFile[t.id] == nil {
                let p = d.projectID.flatMap { projects?.project(id: $0) }
                onFile[t.id] = EmailItem(thread: t, projectID: p?.id, dealID: d.id, place: p?.name ?? (d.title.isEmpty ? d.client : d.title))
            }
        }
        let asked = Set(unsorted.map(\.id) + box.inquiries.map(\.id))
        let parked = Set(setAside.map(\.id))
        let cutoff = Date().addingTimeInterval(-Double(Self.waitingDays) * 86400)
        // Not on a project yet: always waiting, so she decides where it goes.
        for item in unsorted {
            if item.fromYou { box.waitingOnThem.append(item) } else { box.waitingOnYou.append(item) }
        }
        for item in onFile.values where !asked.contains(item.id) && !parked.contains(item.id) {
            let recent = item.thread.lastDate > cutoff
            let answered = handled[item.id].map { $0 >= item.thread.lastDate } ?? false
            if !recent || answered { box.filed.append(item) }
            else if item.fromYou { box.waitingOnThem.append(item) }
            else { box.waitingOnYou.append(item) }
        }
        box.inquiries.sort { $0.thread.lastDate > $1.thread.lastDate }
        box.waitingOnYou.sort { $0.thread.lastDate > $1.thread.lastDate }
        box.waitingOnThem.sort { $0.thread.lastDate > $1.thread.lastDate }
        box.filed.sort { $0.thread.lastDate > $1.thread.lastDate }
        return box
    }

    /// New inquiries, newest first: the one list Email's New inquiries and Helper's inquiry replies both come from.
    var newInquiries: [EmailSuggestion] {
        suggestions.filter { $0.kind == .inquiry }.sorted { $0.thread.lastDate > $1.thread.lastDate }
    }

    /// True when she (or Lens) decided this conversation isn't work, so nothing else should write a reply to it.
    func isSetAside(_ threadID: String) -> Bool {
        ignored.contains(threadID) || setAside.contains { $0.id == threadID }
    }

    /// New inquiries plus conversations waiting on her: the number on the top bar.
    var needsYou: Int {
        let box = inbox()
        return box.inquiries.count + box.waitingOnYou.count
    }

    /// One short line on what the conversation says: the work check's line, the history summary's first
    /// sentence, or the start of the latest message.
    func line(for item: EmailItem, history: EmailHistory) -> String {
        if let l = lines[item.id], !l.isEmpty { return l }
        if let s = item.suggestion, s.kind != .attach, !s.wants.isEmpty { return s.wants }
        if let s = history.summary(for: item.id)?.summary {
            let first = s.split(separator: ".", maxSplits: 1).first.map(String.init) ?? s
            return first.trimmingCharacters(in: .whitespaces) + "."
        }
        return item.thread.snippet
    }

    /// Who a reply goes to: the last person who wrote (or the client in a form email).
    func replyAddress(for item: EmailItem) -> String {
        if let s = item.suggestion, s.kind != .attach, s.email.contains("@") { return s.email }
        if let e = replyTo[item.id] { return e }
        let everyone = Self.emails(in: item.thread)
        return everyone.first { !Senders.isAutomated($0) } ?? everyone.first ?? ""
    }

    /// The conversation came from Instagram, Facebook or LinkedIn, so it's answered there, not in Gmail.
    func isSocialMessage(_ item: EmailItem) -> Bool {
        if item.id.contains(":") { return true }
        return ["Instagram", "Facebook", "LinkedIn"].contains(item.suggestion?.source ?? "")
    }

    /// Move: the conversation goes on this project (and its deal), off wherever it was. Lens remembers the people.
    func move(_ item: EmailItem, to projectID: UUID) {
        guard let projects, projects.project(id: projectID) != nil else { return }
        takeOffOthers(item.id, keeping: projectID)
        let name = projects.project(id: projectID)?.name ?? "another project"
        let sender = senderOf(item)
        file(item.suggestion ?? attachSuggestion(item.thread, sender: sender), into: projectID,
             verdict: item.projectID == nil ? "said it belongs to \(name)" : "moved it to \(name)")
        tieSender(item.suggestion?.senderEmail ?? sender.email, name: item.suggestion?.senderName ?? sender.name, to: projectID)
    }

    // MARK: Sender rules

    /// After she moves or rescues an email: what Lens offers next (file their past mail too, or everyone at
    /// their organisation). Not saved: it's a one-time note on the Email page.
    struct RuleOffer: Equatable {
        let projectID: UUID
        let projectName: String
        let senderName: String
        let senderEmail: String
        let domain: String?
        /// How many past emails the last yes filed, once she said yes.
        var filed: Int? = nil
    }
    @Published var ruleOffer: RuleOffer?

    /// She put this sender's email on a project: their future mail files there too (one rule, listed on the
    /// project's Emails tab, where she can take it off).
    private func tieSender(_ email: String, name: String, to projectID: UUID) {
        guard let projects, let p = projects.project(id: projectID),
              let rule = ProjectRelevance.rule(for: email, everyone: false) else { ruleOffer = nil; return }
        if !ProjectRelevance.personEmails(p).contains(rule) { projects.addMailRule(rule, to: projectID) }
        ruleOffer = RuleOffer(projectID: projectID, projectName: p.name, senderName: name.isEmpty || name == "You" ? rule : name,
                              senderEmail: rule, domain: Senders.orgDomain(of: rule))
    }

    /// Yes to the offer: the rule (the sender, or everyone at their organisation) and every past conversation
    /// it matches goes on the project, from what Lens has here and from Gmail.
    func acceptRule(everyone: Bool) {
        guard let offer = ruleOffer, let projects, let deals,
              let rule = ProjectRelevance.rule(for: offer.senderEmail, everyone: everyone) else { return }
        projects.addMailRule(rule, to: offer.projectID)
        guard let p = projects.project(id: offer.projectID) else { return }
        var filed = 0
        let waiting = suggestions.filter { $0.kind == .attach }.map(\.thread)
            + setAside.filter { $0.byYou != true }.map(\.thread)
        for t in waiting where !(notFor[t.id] ?? []).contains(p.id) && ProjectRelevance.ruleMatch(t, p) != nil {
            fileOnProject(t, p.id, deals: deals, projects: projects)
            filed += 1
        }
        ruleOffer?.filed = filed
        save()
        if let current = projects.project(id: offer.projectID) { Task { await backfill(current) } }
    }

    /// What the Email page says under a row a rule filed: "Filed by your rule: mail from sam@…".
    func ruleHint(for item: EmailItem) -> String? {
        guard let id = item.projectID, let p = projects?.project(id: id), let rule = ProjectRelevance.ruleMatch(item.thread, p) else { return nil }
        // Someone on the project's People list explains it already.
        let people = ProjectRelevance.personEmails(p)
        if ProjectRelevance.addresses(item.thread).contains(where: people.contains) { return nil }
        return rule.hasPrefix("everyone at ") ? "Filed by your rule: \(rule)" : "Filed by your rule: mail from \(rule)"
    }

    /// Turns a conversation into a new lead (a project at its Quoting step). Returns the new deal.
    @discardableResult
    func newLead(from item: EmailItem) -> UUID? {
        takeOffOthers(item.id, keeping: nil)
        var s = item.suggestion ?? attachSuggestion(item.thread, sender: senderOf(item))
        if s.kind != .project { s.kind = .inquiry }
        if !s.email.contains("@") { s.email = replyAddress(for: item) }
        if s.person.isEmpty || s.person == "You" { s.person = senderOf(item).name }
        if s.wants.isEmpty { s.wants = lines[item.id] ?? item.thread.snippet }
        return add(s)
    }

    /// She has dealt with it, no answer needed. It moves to Filed until someone writes again.
    func noReplyNeeded(_ item: EmailItem) {
        handled[item.id] = item.thread.lastDate
        if handled.count > 3000, let oldest = handled.min(by: { $0.value < $1.value })?.key { handled.removeValue(forKey: oldest) }
        save()
    }

    /// Not work, from any group: the conversation goes under Set aside, and Lens learns from it.
    func notWork(_ item: EmailItem, reason: IgnoreReason? = nil, blockSender: Bool = false, blockDomain: Bool = false) {
        var s = item.suggestion ?? attachSuggestion(item.thread, sender: senderOf(item))
        if s.senderEmail == nil, let e = replyTo[item.id] { s.senderEmail = e }
        ignore(s, reason: reason, blockSender: blockSender, blockDomain: blockDomain)
    }

    /// The suggestion behind a row, for the Not work menu's "always ignore" choices.
    func suggestion(for item: EmailItem) -> EmailSuggestion {
        var s = item.suggestion ?? attachSuggestion(item.thread, sender: senderOf(item))
        if s.senderEmail == nil, let e = replyTo[item.id] { s.senderEmail = e }
        return s
    }

    enum RescueTo { case project(UUID), newInquiry }

    /// "It's work" on something set aside: it comes back where she says, and Lens remembers that sender matters.
    func rescue(_ item: SetAsideEmail, to place: RescueTo) {
        setAside.removeAll { $0.id == item.id }
        ignored.remove(item.id)
        if !item.senderEmail.isEmpty {
            trusted.insert(item.senderEmail)
            blockedSenders.removeAll { $0 == item.senderEmail }
        }
        var s = attachSuggestion(item.thread, sender: (item.senderName, item.senderEmail))
        let guessed = item.byYou == true ? "she had said it is not work" : "set it aside as not work (\(item.why))"
        switch place {
        case .project(let id):
            let name = projects?.project(id: id)?.name ?? "a project"
            file(s, into: id, verdict: "said it is work: it belongs to \(name)", guessed: guessed)
            tieSender(item.senderEmail, name: item.senderName, to: id)
        case .newInquiry:
            s.kind = .inquiry
            s.person = item.senderName
            s.client = item.senderName
            s.email = replyTo[item.id] ?? item.senderEmail
            s.wants = lines[item.id] ?? item.thread.snippet
            suggestions.insert(s, at: 0)
            record(s, verdict: "said it is a new inquiry", reason: nil, guessed: guessed)
        }
        save()
    }

    private func senderOf(_ item: EmailItem) -> (name: String, email: String) {
        let email = replyTo[item.id] ?? Self.emails(in: item.thread).first ?? ""
        let name = item.thread.from == "You"
            ? (item.thread.people?.first.map { GmailAPI.parseAddress($0).name } ?? email)
            : item.thread.from
        return (name, email)
    }

    /// Off every project and deal except `keeping` (and off the waiting suggestions and Set aside).
    private func takeOffOthers(_ threadID: String, keeping: UUID?) {
        guard let deals, let projects else { return }
        for p in projects.projects where p.id != keeping && (p.emails ?? []).contains(where: { $0.id == threadID }) {
            _ = unfile(threadID, from: p.id)
            notFor[threadID, default: []].append(p.id)
        }
        for d in deals.deals where (keeping == nil || d.projectID != keeping) && (d.emails ?? []).contains(where: { $0.id == threadID }) {
            deals.removeEmail(threadID, from: d.id)
        }
        setAside.removeAll { $0.id == threadID }
        ignored.remove(threadID)
    }

    func unblockSender(_ email: String) { blockedSenders.removeAll { $0 == email }; save() }
    func unblockDomain(_ domain: String) { blockedDomains.removeAll { $0 == domain }; save() }

    static func domain(of email: String) -> String? { Senders.domain(of: email) }

    /// The sender address a user can choose to block, or nil when it shouldn't be offered.
    func senderAddress(of s: EmailSuggestion) -> String? {
        guard let e = s.senderEmail, !e.isEmpty else { return nil }
        return e
    }

    /// Lead emails from directories and website forms are never offered: they come from no-reply addresses shared by every lead.
    func canBlockSender(_ s: EmailSuggestion) -> Bool {
        guard let e = senderAddress(of: s) else { return false }
        return !Senders.isLeadSender(e)
    }

    /// The domain to offer "Always ignore", or nil for personal mail providers, directories and Instagram/Facebook.
    func blockableDomain(_ s: EmailSuggestion) -> String? {
        guard canBlockSender(s), let e = senderAddress(of: s), let d = Self.domain(of: e), !Senders.personalProviders.contains(d) else { return nil }
        return d
    }

    /// The person who wrote to the user: the From of the first message that isn't hers. Never Reply-To.
    static func realSender(_ thread: GmailAPI.Thread, me: String) -> (name: String, email: String)? {
        let mine = me.lowercased()
        for m in thread.messages {
            let a = GmailAPI.parseAddress(m.from)
            if a.email.isEmpty || a.email == mine || isOwn(a.email) { continue }
            return a
        }
        return nil
    }

    /// True when the conversation is from a sender or domain the user said to always ignore. Only the real
    /// From address counts, so lead emails from directories (no-reply addresses) are never blocked this way.
    private func isBlocked(_ thread: GmailAPI.Thread, me: String) -> Bool {
        guard !blockedSenders.isEmpty || !blockedDomains.isEmpty,
              let sender = Self.realSender(thread, me: me), !trusted.contains(sender.email) else { return false }
        if blockedSenders.contains(sender.email) { return true }
        if let d = Self.domain(of: sender.email), blockedDomains.contains(where: { d == $0 || d.hasSuffix("." + $0) }) { return true }
        return false
    }

    private func record(_ s: EmailSuggestion, verdict: String, reason: String?, guessed: String? = nil) {
        decisions.append(EmailDecision(senderEmail: s.senderEmail ?? s.email, senderName: s.senderName ?? s.person,
                                       subject: s.thread.subject, source: s.source, kind: guessed ?? s.kind.rawValue,
                                       verdict: verdict, reason: reason, date: Date()))
        if decisions.count > 300 { decisions.removeFirst(decisions.count - 300) }
    }

    // MARK: Saving (gmail.json; only thread ids and what the user will see, never passwords)

    private struct Saved: Codable {
        var suggestions: [EmailSuggestion]?
        var ignored: [String]?
        var seen: [String: String]?
        var lastChecked: Date?
        var remembered: [String: UUID]?
        var notFor: [String: [UUID]]?
        var decisions: [EmailDecision]?
        var blockedSenders: [String]?
        var blockedDomains: [String]?
        var taught: [String]?
        // Added for the Email home. Optional so older files still load.
        var setAside: [SetAsideEmail]?
        var lines: [String: String]?
        var handled: [String: Date]?
        var replyTo: [String: String]?
        var trusted: [String]?
        var pagedSince: Date?
        var details: [String: MailDetails]?
    }

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: DealStore.url("gmail.json")),
              let saved = try? decoder.decode(Saved.self, from: data) else { return }
        suggestions = saved.suggestions ?? []
        ignored = Set(saved.ignored ?? [])
        seen = saved.seen ?? [:]
        lastChecked = saved.lastChecked
        remembered = saved.remembered ?? [:]
        notFor = saved.notFor ?? [:]
        decisions = saved.decisions ?? []
        blockedSenders = saved.blockedSenders ?? []
        blockedDomains = saved.blockedDomains ?? []
        taught = Set(saved.taught ?? [])
        setAside = saved.setAside ?? []
        lines = saved.lines ?? [:]
        handled = saved.handled ?? [:]
        replyTo = saved.replyTo ?? [:]
        trusted = Set(saved.trusted ?? [])
        pagedSince = saved.pagedSince
        details = saved.details ?? [:]
        // Once: in Teach Lens, Return in the note box used to press "That's right", so a note saying "no" was
        // saved as a yes. Those answers mean "not work".
        if !UserDefaults.standard.bool(forKey: "teachReturnFix.v1") {
            UserDefaults.standard.set(true, forKey: "teachReturnFix.v1")
            var fixed = false
            for i in decisions.indices where decisions[i].verdict == "right" && Self.saysNo(decisions[i].reason ?? "") {
                decisions[i].verdict = "said it is not work"
                fixed = true
            }
            if fixed { save() }
        }
        // Suggestions from machines (app alerts, receipts) that got through before Lens knew better.
        suggestions.removeAll { s in s.senderEmail.map(Senders.isRobot) ?? false }
    }

    /// A note that says no ("no", "nope", "na", "not it", "not relevant").
    static func saysNo(_ note: String) -> Bool {
        let t = note.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        let first = t.split(whereSeparator: { !$0.isLetter }).first.map(String.init) ?? ""
        if ["no", "nope", "na", "nah", "nothing", "not", "wrong"].contains(first) || first.hasPrefix("noo") { return true }
        return [" not ", "not relevant", "not it", "not work", "clearly"].contains { (" " + t + " ").contains($0) }
    }

    private func save() {
        // Each read starts where the last began, so older bookkeeping can go once the lists get long.
        if seen.count > 8000 { seen = [:] }
        // Lines and reply addresses only matter for conversations Lens still shows.
        if lines.count > 4000 || replyTo.count > 4000 || details.count > 4000 {
            var keep = Set(suggestions.map(\.id) + setAside.map(\.id))
            for p in projects?.projects ?? [] { for t in p.emails ?? [] { keep.insert(t.id) } }
            for d in deals?.deals ?? [] { for t in d.emails ?? [] { keep.insert(t.id) } }
            lines = lines.filter { keep.contains($0.key) }
            replyTo = replyTo.filter { keep.contains($0.key) }
            details = details.filter { keep.contains($0.key) }
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .prettyPrinted
        let saved = Saved(suggestions: suggestions, ignored: Array(ignored.suffix(3000)), seen: seen, lastChecked: lastChecked,
                          remembered: remembered, notFor: notFor,
                          decisions: decisions, blockedSenders: blockedSenders, blockedDomains: blockedDomains,
                          taught: Array(taught.suffix(3000)), setAside: setAside, lines: lines, handled: handled,
                          replyTo: replyTo, trusted: Array(trusted), pagedSince: pagedSince, details: details)
        if let data = try? encoder.encode(saved) { try? data.write(to: DealStore.url("gmail.json"), options: .atomic) }
    }
}

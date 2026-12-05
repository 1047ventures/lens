import Foundation

/// Goes through every work conversation in Emma's Gmail (the ones she replied to, going back three years),
/// and for each one keeps a short summary of what was discussed and decided. It fills in the people's
/// details (phone, company, role) in People, and adds any price she quoted to her quote history.
/// After the first pass it keeps up with new replies every hour. Saved in email_history.json.
@MainActor
final class EmailHistory: ObservableObject {
    struct Summary: Codable, Hashable {
        var summary: String
        var decisions: [String]
        var updated: Date
        /// Gmail's change counter when Lens read it, so it's only read again when something new arrives.
        var history: String
        // Added for finding Emma's current work. Optional so older saved summaries still load.
        var subject: String?
        var lastDate: Date?
        var client: String?
        var kind: String?
        /// "booked", "ongoing", "upcoming", "potential", "done" or "other".
        var status: String?
        var projectName: String?
        var people: [String]?
        /// People, dates, places, budget and deliverables the emails state. Optional so older saved summaries still load.
        var details: [Detail]?
        /// True once read with details, so older summaries are read again once for them.
        var detailsRead: Bool?
    }

    /// One fact from a conversation that could go on its project.
    struct Detail: Codable, Hashable {
        var kind: String        // person, date, location, budget, deliverable
        var value: String
        var text: String
        var email: String?
        var role: String?
        var date: String?       // YYYY-MM-DD
        var dateType: String?
        var amount: Double?
    }

    @Published private(set) var summaries: [String: Summary] = [:]
    @Published private(set) var progress: String?
    @Published private(set) var done = false

    private weak var logins: ConnectionStore?
    private weak var gmail: GmailSync?
    private weak var people: PeopleStore?
    private weak var quotes: QuoteStore?
    private weak var ai: LensAI?
    private var pageToken: String?
    private var running = false
    private var loop: Task<Void, Never>?

    static let query = "in:sent newer_than:3y -in:chats"

    init() { load() }

    func attach(logins: ConnectionStore, gmail: GmailSync, people: PeopleStore, quotes: QuoteStore, ai: LensAI) {
        self.logins = logins
        self.gmail = gmail
        self.people = people
        self.quotes = quotes
        self.ai = ai
    }

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            // Let the regular email check go first.
            try? await Task.sleep(for: .seconds(90))
            while !Task.isCancelled {
                await self?.run()
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    /// The summary of one conversation, if Lens has read it and it's about work.
    func summary(for threadID: String) -> Summary? {
        guard let s = summaries[threadID], !s.summary.isEmpty else { return nil }
        return s
    }

    var workCount: Int { summaries.values.filter { !$0.summary.isEmpty }.count }

    func run() async {
        guard !running, let logins, logins.gmailReady, ai?.hasKey == true else { return }
        running = true
        defer { running = false; progress = nil }
        do {
            let token = try await logins.googleAccessToken()
            // New replies in the last few days.
            let recent = try await GmailAPI.threadPage(matching: "in:sent newer_than:3d", pageToken: nil, max: 50, token: token)
            try await process(recent.threads)
            // Emails on projects that haven't been read for details yet (inbound ones too), a few at a time.
            try await fillDetails()
            // The first time: everything she replied to, a page at a time, saving as it goes.
            while !done {
                let page = try await GmailAPI.threadPage(matching: Self.query, pageToken: pageToken, max: 40,
                                                         token: try await logins.googleAccessToken())
                try await process(page.threads)
                pageToken = page.next
                if page.next == nil { done = true }
                save()
                // Gmail gives the newest first, so after a few hundred conversations Lens knows the current work.
                if lastFind == nil && summaries.count >= 200 { await findWork(force: true) }
            }
        } catch {
            // Gmail or Claude didn't answer: carry on from here next hour.
        }
        save()
        await findWork()
        offerDetails()
    }

    /// Reads, once, the emails filed on projects that Lens hasn't pulled details from yet: older summaries
    /// from before details, and emails she never replied to (a client's first message, a date change).
    private func fillDetails(max: Int = 40) async throws {
        guard let logins, let ai, let gmail, let projects else { return }
        let me = logins.ownerEmail
        let onProjects = projects.projects.filter { $0.stage != .archived }.flatMap { $0.emails ?? [] }
            .sorted { $0.lastDate > $1.lastDate }
        var todo: [String] = []
        for t in onProjects where summaries[t.id]?.detailsRead != true && !todo.contains(t.id) {
            todo.append(t.id)
            if todo.count >= max { break }
        }
        var batch: [(GmailAPI.Thread, String)] = []
        for id in todo {
            let thread = try await GmailAPI.thread(id, token: try await logins.googleAccessToken())
            guard !thread.messages.isEmpty else { continue }
            batch.append((thread, summaries[id]?.history ?? ""))
            if batch.count == 8 { try await read(batch, me: me, ai: ai, gmail: gmail); batch = [] }
        }
        if !batch.isEmpty { try await read(batch, me: me, ai: ai, gmail: gmail) }
    }

    /// Offers on each project what its emails say: dates go to Key dates, and people, the place, the budget
    /// and deliverables wait under "Found in emails" for her to Add or Skip. Nothing is changed by itself.
    func offerDetails() {
        guard let projects else { return }
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        day.locale = Locale(identifier: "en_US_POSIX")
        for p in projects.projects where p.stage != .archived {
            for t in p.emails ?? [] {
                guard let s = summaries[t.id], let details = s.details, !details.isEmpty else { continue }
                for d in details {
                    if d.kind == "date" {
                        guard let date = day.date(from: d.date ?? "") else { continue }
                        var k = KeyDate(kind: KeyDateKind(rawValue: d.dateType ?? "") ?? .other, date: date)
                        k.source = "email"
                        k.note = d.text.isEmpty ? nil : d.text
                        guard k.isAhead, let now = projects.project(id: p.id), !now.knows(k),
                              !(now.suggestedDates ?? []).contains(where: { $0.kind == k.kind && Calendar.current.isDate($0.date, inSameDayAs: k.date) })
                        else { continue }
                        projects.edit(p.id) { $0.suggest(k) }
                        continue
                    }
                    guard let kind = FoundDetail.Kind(rawValue: d.kind) else { continue }
                    let value = d.value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if kind != .budget && value.isEmpty { continue }
                    let found = FoundDetail(kind: kind, value: value, text: d.text, email: d.email?.lowercased(),
                                            role: d.role, amount: d.amount, threadID: t.id, subject: t.subject, link: t.link)
                    projects.offer(found, on: p.id)
                }
            }
        }
    }

    // MARK: Finding Emma's current work

    private weak var deals: DealStore?
    private weak var projects: ProjectStore?
    private weak var zoom: ZoomNotes?
    /// Projects and inquiries Lens added by itself, newest first, so Emma can see and undo them.
    @Published private(set) var found: [Found] = []
    /// Names Lens has already added, or Emma removed ("removed:<name>"), so they aren't added again.
    private var known: Set<String> = []
    private var lastFind: Date?

    struct Found: Codable, Identifiable, Hashable {
        var id: UUID           // the project or deal
        var name: String
        var isProject: Bool
        var why: String
        var added: Date
    }

    func attachWork(deals: DealStore, projects: ProjectStore, zoom: ZoomNotes) {
        self.deals = deals
        self.projects = projects
        self.zoom = zoom
    }

    /// Looks at recent work email (summaries) and call notes, works out Emma's current, upcoming and
    /// possible projects, and puts each one in Lens: booked work becomes a project with its people and
    /// keywords (so its emails and calls are pulled in), possible work becomes an inquiry on Pipeline.
    /// Things already in Lens get any missing people and keywords. Runs at most every six hours.
    func findWork(force: Bool = false) async {
        guard let ai, ai.hasKey, let deals, let projects else { return }
        if !force, let lastFind, Date().timeIntervalSince(lastFind) < 6 * 3600 { return }
        let since = Date().addingTimeInterval(-270 * 86400)
        var recent: [Summary] = []
        for s in summaries.values where !s.summary.isEmpty && s.status != "other" {
            if let last = s.lastDate, last > since { recent.append(s) }
        }
        recent.sort { ($0.lastDate ?? .distantPast) > ($1.lastDate ?? .distantPast) }
        var mail: [[String: Any]] = []
        for s in recent.prefix(250) {
            var d: [String: Any] = ["summary": s.summary, "decisions": s.decisions]
            d["date"] = (s.lastDate ?? Date()).formatted(.iso8601.year().month().day())
            d["subject"] = s.subject ?? ""
            d["project"] = s.projectName ?? ""
            d["client"] = s.client ?? ""
            d["kind"] = s.kind ?? ""
            d["status"] = s.status ?? ""
            d["people"] = s.people ?? []
            mail.append(d)
        }
        let calls: [[String: Any]] = (zoom?.allNotes(deals: deals, projects: projects) ?? [])
            .filter { $0.date > since }
            .sorted { $0.date > $1.date }
            .prefix(120)
            .map { n -> [String: Any] in
                let names: [String] = (n.people ?? []).map(\.name) + (n.attendees ?? [])
                return ["date": n.date.formatted(.iso8601.year().month().day()), "title": n.title,
                 "people": names, "summary": String(n.fullText.prefix(1200))]
            }
        guard !mail.isEmpty || !calls.isEmpty else { return }
        var existing: [[String: Any]] = []
        for p in projects.projects where p.stage != .archived {
            let people: [String] = (p.people ?? []).map { "\($0.name) \($0.email)" }
            existing.append(["id": p.id.uuidString, "type": "project", "name": p.name, "client": p.client,
                             "people": people, "keywords": p.keywords ?? []])
        }
        for d in deals.deals where d.stage != .lost && d.projectID == nil {
            let people: [String] = d.contacts.map { "\($0.name) \($0.email)" }
            existing.append(["id": d.id.uuidString, "type": "deal", "name": d.title, "client": d.client, "people": people])
        }
        let removed = known.filter { $0.hasPrefix("removed:") }.map { String($0.dropFirst(8)) }
        let payload: [String: Any] = ["today": Date().formatted(.iso8601.year().month().day()), "already_in_lens": existing,
                                      "email_conversations": mail, "calls": calls, "removed_before": removed]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              let work = try? await ai.findWork(String(decoding: data, as: UTF8.self)) else { return }
        lastFind = Date()
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        day.locale = Locale(identifier: "en_US_POSIX")

        for w in work {
            func s(_ k: String) -> String { ((w[k] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
            let name = s("name")
            let status = s("status")
            guard !name.isEmpty, ["booked", "ongoing", "upcoming", "potential"].contains(status) else { continue }
            let people: [ProjectPerson] = (w["people"] as? [[String: Any]] ?? []).compactMap { p in
                let n = ((p["name"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
                let e = ((p["email"] as? String) ?? "").trimmingCharacters(in: .whitespaces).lowercased()
                guard !n.isEmpty || e.contains("@"), !GmailSync.isOwn(e) else { return nil }
                return ProjectPerson(name: n.isEmpty ? e : n, email: e, role: (p["role"] as? String) ?? "")
            }
            let keywords = (w["keywords"] as? [String] ?? []).map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.count >= 2 }
            let dates = (w["dates"] as? [String] ?? []).compactMap { day.date(from: $0) }.sorted()
            let upcoming = dates.first(where: { $0 > Date().addingTimeInterval(-86400) })
            // Each date with what it's for, offered on the project for her to say yes to (never put in as a shoot day by itself).
            var typed: [KeyDate] = (w["key_dates"] as? [[String: Any]] ?? []).compactMap { d in
                guard let date = day.date(from: (d["date"] as? String) ?? "") else { return nil }
                var k = KeyDate(kind: KeyDateKind(rawValue: (d["type"] as? String) ?? "") ?? .other, date: date)
                k.source = "email"
                return k
            }
            if typed.isEmpty {
                typed = dates.map { var k = KeyDate(kind: .other, date: $0); k.source = "email"; return k }
            }
            typed = typed.filter(\.isAhead)

            // Already in Lens: add keywords and the date. Emma decides who is on it, so no people are added.
            if let id = UUID(uuidString: s("existing_id")) {
                if projects.project(id: id) != nil {
                    projects.edit(id) { p in
                        var words = p.keywords ?? []
                        for k in keywords where !words.contains(where: { $0.lowercased() == k.lowercased() }) { words.append(k) }
                        p.keywords = words.isEmpty ? nil : words
                        for k in typed { p.suggest(k) }
                    }
                }
                continue
            }
            let key = name.lowercased()
            guard (w["sure"] as? Bool) == true, !known.contains(key), !known.contains("removed:" + key),
                  !projects.projects.contains(where: { $0.name.lowercased() == key }),
                  !deals.deals.contains(where: { $0.title.lowercased() == key }) else { continue }
            known.insert(key)
            let why = s("why")
            if status == "potential" {
                var deal = Deal(client: s("client").isEmpty ? name : s("client"), title: name, source: "Found in email", stage: .inquiry,
                                lastTouch: Date(), createdAt: Date())
                deal.contacts = people.map { Contact(name: $0.name, role: $0.role, email: $0.email) }
                deal.eventDate = upcoming
                deal.callNotes = why
                deals.add(deal)
                found.insert(Found(id: deal.id, name: name, isProject: false, why: why, added: Date()), at: 0)
            } else {
                var project = Project(name: name, client: s("client"), stage: status == "ongoing" ? .edit : .booked)
                for k in typed { project.suggest(k) }
                project.people = people.isEmpty ? nil : people
                project.keywords = keywords.isEmpty ? nil : keywords
                projects.add(project)
                found.insert(Found(id: project.id, name: name, isProject: true, why: why, added: Date()), at: 0)
            }
        }
        save()
    }

    /// Emma took something Lens added back out: remove it and don't add it again.
    func undo(_ item: Found) {
        if item.isProject, let p = projects?.project(id: item.id) { projects?.delete(p) }
        if !item.isProject, let d = deals?.deal(id: item.id) { deals?.delete(d) }
        found.removeAll { $0.id == item.id }
        known.insert("removed:" + item.name.lowercased())
        save()
    }

    /// Emma is happy with it: stop showing it in the "found" list.
    func keep(_ item: Found) {
        found.removeAll { $0.id == item.id }
        save()
    }


    private func process(_ items: [(id: String, history: String)]) async throws {
        guard let logins, let ai, let gmail else { return }
        let todo = items.filter { summaries[$0.id]?.history != $0.history }
        guard !todo.isEmpty else { return }
        let me = logins.ownerEmail
        var batch: [(GmailAPI.Thread, String)] = []
        for item in todo {
            let thread = try await GmailAPI.thread(item.id, token: try await logins.googleAccessToken())
            guard !thread.messages.isEmpty else { continue }
            batch.append((thread, item.history))
            if batch.count == 8 {
                try await read(batch, me: me, ai: ai, gmail: gmail)
                batch = []
            }
        }
        if !batch.isEmpty { try await read(batch, me: me, ai: ai, gmail: gmail) }
    }

    private func read(_ batch: [(GmailAPI.Thread, String)], me: String, ai: LensAI, gmail: GmailSync) async throws {
        let conversations: [[String: Any]] = batch.map { thread, _ in
            var c: [String: Any] = ["thread_id": thread.id,
             "subject": thread.messages.first(where: { !$0.subject.isEmpty })?.subject ?? "",
             "messages": thread.messages.suffix(10).map { m -> [String: Any] in
                 ["from": m.from, "to": m.to, "date": m.date.formatted(.iso8601), "text": String(m.text.prefix(3000))]
             }]
            // The same work check as new mail: what she said about this conversation wins.
            if let said = gmail.saidWork(thread.id) { c["emma_said"] = said ? "work" : "not work" }
            return c
        }
        var payload: [String: Any] = gmail.teaching
        payload["emma_email"] = me
        payload["today"] = Date().formatted(.iso8601.year().month().day())
        payload["conversations"] = conversations
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        let answers = try await ai.readConversations(String(decoding: data, as: UTF8.self))
        let byID = Dictionary(answers.compactMap { a in (a["thread_id"] as? String).map { ($0, a) } }, uniquingKeysWith: { a, _ in a })
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        day.locale = Locale(identifier: "en_US_POSIX")

        for (thread, history) in batch {
            // Her own No always wins.
            guard let a = byID[thread.id], (a["is_work"] as? Bool) == true, gmail.saidWork(thread.id) != false else {
                // Not about work (or Claude skipped it): remember it was read, keep nothing.
                var empty = Summary(summary: "", decisions: [], updated: Date(), history: history)
                empty.detailsRead = true
                summaries[thread.id] = empty
                continue
            }
            func s(_ k: String) -> String { ((a[k] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
            let link = gmail.threadLink(thread, me: me)
            gmail.historyFoundWork(link)
            var summary = Summary(summary: s("summary"), decisions: (a["decisions"] as? [String] ?? []).filter { !$0.isEmpty },
                                  updated: Date(), history: history)
            summary.subject = link.subject
            summary.lastDate = link.lastDate
            summary.client = s("client")
            summary.kind = s("kind_of_work")
            summary.status = s("work_status")
            summary.projectName = s("project_name")
            summary.people = link.people
            summary.detailsRead = true
            summary.details = (a["details"] as? [[String: Any]] ?? []).compactMap { d in
                func v(_ k: String) -> String { ((d[k] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
                let kind = v("kind")
                guard !kind.isEmpty else { return nil }
                var amount: Double?
                if let x = d["amount"] as? Double, x > 0 { amount = x } else if let x = d["amount"] as? Int, x > 0 { amount = Double(x) }
                let email = v("email").lowercased()
                // Never Emma herself.
                if kind == "person" && (GmailSync.isOwn(email) || email == me.lowercased()) { return nil }
                return Detail(kind: kind, value: v("value"), text: v("text"), email: email.isEmpty ? nil : email,
                              role: v("role").isEmpty ? nil : v("role"), date: v("date").isEmpty ? nil : v("date"),
                              dateType: v("date_type").isEmpty ? nil : v("date_type"), amount: amount)
            }
            if summary.details?.isEmpty == true { summary.details = nil }
            summaries[thread.id] = summary

            // The person: details go into People, and the conversation goes on their page.
            if let who = a["person"] as? [String: Any] {
                func p(_ k: String) -> String { ((who[k] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
                let email = p("email").lowercased()
                if !p("name").isEmpty || email.contains("@") {
                    var person = Person(name: p("name").isEmpty ? email : p("name"), emails: email.contains("@") ? [email] : [], automatic: true)
                    person.phone = p("phone")
                    person.company = p("company")
                    person.role = p("role")
                    person.met = "Email"
                    person.addedFrom = "Gmail"
                    person.addedOn = Date()
                    person.threads = [link]
                    people?.bringIn([person])
                }
            }
            people?.noteThread(thread, link: link, me: me, onFile: true)

            // Prices she quoted in the conversation go into her quote history.
            for q in a["quotes"] as? [[String: Any]] ?? [] {
                var amount: Double = 0
                if let d = q["amount"] as? Double { amount = d } else if let i = q["amount"] as? Int { amount = Double(i) }
                guard amount > 0, let quotes else { continue }
                if quotes.quotes.contains(where: { $0.location == link.link && $0.amount == amount }) { continue }
                let what: String = (q["what"] as? String) ?? ""
                let when: Date = day.date(from: (q["date"] as? String) ?? "") ?? link.lastDate
                var quote = Quote(date: when, client: s("client"), title: what.isEmpty ? link.subject : what)
                quote.amount = amount
                quote.source = "Email"
                quote.location = link.link
                quote.kind = s("kind_of_work")
                quote.status = (q["status"] as? String) ?? ""
                quotes.add(quote)
            }
        }
        progress = "Reading your email history… \(summaries.count) conversations so far"
        save()
    }

    // MARK: Saving (email_history.json)

    private struct Saved: Codable {
        var summaries: [String: Summary]?
        var pageToken: String?
        var done: Bool?
        var found: [Found]?
        var known: [String]?
        var lastFind: Date?
    }

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: DealStore.url("email_history.json")),
              let saved = try? decoder.decode(Saved.self, from: data) else { return }
        summaries = saved.summaries ?? [:]
        pageToken = saved.pageToken
        done = saved.done ?? false
        found = saved.found ?? []
        known = Set(saved.known ?? [])
        lastFind = saved.lastFind
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(Saved(summaries: summaries, pageToken: pageToken, done: done, found: found,
                                               known: Array(known), lastFind: lastFind)) {
            try? data.write(to: DealStore.url("email_history.json"), options: .atomic)
        }
    }
}

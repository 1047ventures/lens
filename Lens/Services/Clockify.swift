import Foundation

/// Reads Emma's Clockify time (read only) and puts it in the Hours of the matching Lens project, marked
/// "from Clockify". She pastes her Clockify API key once on the Log-ins card; it lives in the Keychain.
///
/// Each Clockify project (or, for time with no project, each description) is matched to a Lens project by
/// name or client. When Lens isn't sure, it asks once on the project's Hours ("Is the Clockify project
/// 'Training edit' this project?") and remembers the answer. New, changed and deleted entries are picked
/// up about every hour. Time Lens already counts (the timer, a Zoom call or calendar event added as time)
/// wins over a Clockify entry that covers the same time, so nothing is counted twice.
@MainActor
final class ClockifySync: ObservableObject {
    @Published private(set) var problem: String?
    @Published private(set) var lastSync: Date?
    @Published private(set) var busy = false
    @Published private(set) var report: String?
    /// Clockify projects Lens isn't sure about, each paired with a Lens project it might be.
    @Published private(set) var questions: [Question] = []

    struct Question: Identifiable, Hashable {
        /// "project:<Clockify id>" or "desc:<description>".
        let key: String
        let name: String
        let projectID: UUID
        let hours: Double
        var id: String { key + "|" + projectID.uuidString }
        var isProject: Bool { key.hasPrefix("project:") }
    }

    private static let apiKey = "clockify.apiKey"
    private static let base = "https://api.clockify.me/api/v1"
    private static let userKey = "clockify.userID", nameKey = "clockify.userName", fullKey = "clockify.lastFullRead"
    /// Her answers: Clockify key -> Lens project id.
    private static let linksKey = "clockify.links"
    /// "key|project id" pairs she said aren't the same.
    private static let notKey = "clockify.notThis"

    private var loop: Task<Void, Never>?
    private weak var projects: ProjectStore?

    var isConnected: Bool { !(Keychain.get(Self.apiKey) ?? "").isEmpty && UserDefaults.standard.string(forKey: Self.userKey) != nil }
    var userName: String? { UserDefaults.standard.string(forKey: Self.nameKey) }

    func attach(projects: ProjectStore) {
        self.projects = projects
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                if self?.isConnected == true { await self?.sync() }
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    /// When Lens comes to the front: check again if it's been a while.
    func syncSoon() async {
        guard isConnected, !busy, (lastSync ?? .distantPast) < Date().addingTimeInterval(-900) else { return }
        await sync()
    }

    // MARK: Connecting

    func connect(apiKey: String) async {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            let user = try await object("/user", key: key)
            guard let id = user["id"] as? String else { throw Failure("Clockify didn't say whose key that is. Copy it again and paste it here.") }
            Keychain.set(key, for: Self.apiKey)
            UserDefaults.standard.set(id, forKey: Self.userKey)
            UserDefaults.standard.set((user["name"] as? String) ?? (user["email"] as? String) ?? "Clockify", forKey: Self.nameKey)
            UserDefaults.standard.removeObject(forKey: Self.fullKey)
            problem = nil
            objectWillChange.send()
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "That didn't work. Check the key and try again."
            return
        }
        busy = false
        await sync()
    }

    /// Stops reading Clockify. Hours already brought in stay on their projects.
    func disconnect() {
        Keychain.delete(Self.apiKey)
        for k in [Self.userKey, Self.nameKey, Self.fullKey] { UserDefaults.standard.removeObject(forKey: k) }
        report = nil
        problem = nil
        questions = []
        objectWillChange.send()
    }

    /// Forgets which Clockify projects she said are which, so Lens asks again.
    func forgetAnswers() async {
        UserDefaults.standard.removeObject(forKey: Self.linksKey)
        UserDefaults.standard.removeObject(forKey: Self.notKey)
        await sync()
    }

    var hasAnswers: Bool { !links.isEmpty || !rejected.isEmpty }

    // MARK: Asking once

    func answer(_ q: Question, same: Bool) async {
        if same {
            var l = links
            l[q.key] = q.projectID.uuidString
            UserDefaults.standard.set(l, forKey: Self.linksKey)
            questions.removeAll { $0.key == q.key }
            await sync()
        } else {
            UserDefaults.standard.set(Array(rejected.union([q.id])), forKey: Self.notKey)
            questions.removeAll { $0.id == q.id }
        }
    }

    private var links: [String: String] { UserDefaults.standard.dictionary(forKey: Self.linksKey) as? [String: String] ?? [:] }
    private var rejected: Set<String> { Set(UserDefaults.standard.stringArray(forKey: Self.notKey) ?? []) }

    // MARK: Reading time

    private struct Entry {
        let id: String
        let start: Date
        let end: Date
        let description: String
        let projectID: String?
        let projectName: String
        let clientName: String
        let words: String   // tags and task, for guessing the type

        var hours: Double { end.timeIntervalSince(start) / 3600 }
        var key: String? {
            if let projectID { return "project:\(projectID)" }
            let d = description.trimmingCharacters(in: .whitespaces).lowercased()
            return d.isEmpty ? nil : "desc:\(d)"
        }
    }

    func sync() async {
        guard let key = Keychain.get(Self.apiKey), !key.isEmpty,
              let userID = UserDefaults.standard.string(forKey: Self.userKey), let projects, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            // Once a day Lens reads two years back so old edits and deletes are caught; otherwise the last 60 days.
            let lastFull = UserDefaults.standard.object(forKey: Self.fullKey) as? Date ?? .distantPast
            let full = lastFull < Date().addingTimeInterval(-86400)
            let since = Calendar.current.startOfDay(for: Date().addingTimeInterval(full ? -730 * 86400 : -60 * 86400))
            var entries: [Entry] = []
            for ws in try await array("/workspaces", key: key) {
                guard let wsID = ws["id"] as? String else { continue }
                // Project names and clients, for entries that don't carry them.
                var names: [String: (String, String)] = [:]
                for archived in ["false", "true"] {
                    let list = (try? await array("/workspaces/\(wsID)/projects?page-size=5000&archived=\(archived)", key: key)) ?? []
                    for p in list {
                        if let id = p["id"] as? String { names[id] = ((p["name"] as? String) ?? "", (p["clientName"] as? String) ?? "") }
                    }
                }
                var page = 1
                while page <= 40 {
                    let path = "/workspaces/\(wsID)/user/\(userID)/time-entries?hydrated=true&page-size=500&page=\(page)&start=\(Self.stamp(since))"
                    let list = try await array(path, key: key)
                    entries += list.compactMap { Self.entry($0, names: names) }
                    if list.count < 500 { break }
                    page += 1
                }
            }
            apply(entries, since: since, to: projects)
            if full { UserDefaults.standard.set(Date(), forKey: Self.fullKey) }
            lastSync = Date()
            problem = nil
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Clockify didn't answer just now. Lens tries again within the hour."
        }
    }

    private func apply(_ entries: [Entry], since: Date, to store: ProjectStore) {
        let all = store.projects
        let links = links, rejected = rejected
        var wanted: [UUID: [TimeEntry]] = [:]
        var asks: [String: (name: String, hours: Double, candidates: [UUID])] = [:]
        var loose = 0
        var decided: [String: (sure: UUID?, maybe: [UUID])] = [:]
        for e in entries {
            guard let key = e.key, e.hours > 0, e.hours <= 24 else { loose += 1; continue }
            let name = e.projectID != nil ? e.projectName : e.description
            let found = decided[key] ?? Self.match(key: key, name: name, client: e.clientName, in: all, links: links, rejected: rejected)
            decided[key] = found
            if let id = found.sure {
                let note = !e.description.isEmpty ? e.description : (e.projectName.isEmpty ? nil : e.projectName)
                wanted[id, default: []].append(TimeEntry(date: e.start, hours: (e.hours * 100).rounded() / 100,
                                                         kind: Self.kind(e), note: note, source: "clockify:\(e.id)"))
            } else if !found.maybe.isEmpty {
                asks[key, default: (name, 0, found.maybe)].hours += e.hours
            } else {
                loose += 1
            }
        }
        let seen = Set(entries.map { "clockify:\($0.id)" })
        let counted = store.applyClockify(wanted, seen: seen, since: since)
        questions = asks.flatMap { key, a in
            a.candidates.map { Question(key: key, name: a.name, projectID: $0, hours: a.hours) }
        }.sorted { $0.hours > $1.hours }
        var parts = ["Checked \(Date().formatted(date: .omitted, time: .shortened))",
                     counted.entries == 1 ? "1 entry on \(counted.projects) project" : "\(counted.entries) entries on \(counted.projects) \(counted.projects == 1 ? "project" : "projects")"]
        let unsure = Set(asks.keys).count
        if unsure > 0 { parts.append("\(unsure) to check on the project's Hours") }
        if loose > 0 { parts.append("\(loose) not on a Lens project") }
        report = parts.joined(separator: " · ")
    }

    /// Which Lens project a Clockify project (or description) is. Sure only on her answer or an exact name.
    private static func match(key: String, name: String, client: String, in projects: [Project],
                              links: [String: String], rejected: Set<String>) -> (sure: UUID?, maybe: [UUID]) {
        if let linked = links[key], let id = UUID(uuidString: linked), projects.contains(where: { $0.id == id }) { return (id, []) }
        let n = name.trimmingCharacters(in: .whitespaces).lowercased()
        let c = client.trimmingCharacters(in: .whitespaces).lowercased()
        let open = projects.filter { !rejected.contains(key + "|" + $0.id.uuidString) }
        if !n.isEmpty {
            let same = open.filter { $0.name.lowercased().trimmingCharacters(in: .whitespaces) == n }
            let sameClient = same.filter { c.isEmpty || $0.client.lowercased().trimmingCharacters(in: .whitespaces) == c }
            if sameClient.count == 1 { return (sameClient[0].id, []) }
            if same.count == 1 && c.isEmpty { return (same[0].id, []) }
            if !same.isEmpty { return (nil, Array(same.prefix(3).map(\.id))) }
        }
        var maybe = open.filter { p in
            (!c.isEmpty && p.client.lowercased().trimmingCharacters(in: .whitespaces) == c)
                || (!n.isEmpty && p.matches(name + " " + client))
        }
        // Live work first, then the newest.
        maybe.sort { ($0.stage == .archived ? 1 : 0, $1.createdAt) < ($1.stage == .archived ? 1 : 0, $0.createdAt) }
        return (nil, Array(maybe.prefix(3).map(\.id)))
    }

    /// Editing, unless the entry says otherwise.
    private static func kind(_ e: Entry) -> TimeKind {
        let t = (e.description + " " + e.words + " " + e.projectName).lowercased()
        func has(_ words: [String]) -> Bool { words.contains { t.contains($0) } }
        if has(["edit", "cut", "color", "colour", "grade", "sound mix", "export"]) { return .edit }
        if has(["shoot", "filming", "film day", "on set", "b-roll"]) { return .shoot }
        if has(["travel", "drive to", "driving", "flight"]) { return .travel }
        if has(["call", "zoom", "meeting"]) { return .calls }
        if has(["plan", "prep", "storyboard", "script", "scout"]) { return .planning }
        if has(["admin", "invoice", "email", "bookkeeping"]) { return .admin }
        return .edit
    }

    private static func entry(_ j: [String: Any], names: [String: (String, String)]) -> Entry? {
        guard let id = j["id"] as? String, let interval = j["timeInterval"] as? [String: Any],
              let start = (interval["start"] as? String).flatMap(date), let end = (interval["end"] as? String).flatMap(date) else { return nil }
        let project = j["project"] as? [String: Any]
        let projectID = (j["projectId"] as? String) ?? (project?["id"] as? String)
        let known = projectID.flatMap { names[$0] }
        let tags = (j["tags"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        let task = (j["task"] as? [String: Any])?["name"] as? String
        return Entry(id: id, start: start, end: end, description: (j["description"] as? String) ?? "",
                     projectID: projectID?.isEmpty == true ? nil : projectID,
                     projectName: (project?["name"] as? String) ?? known?.0 ?? "",
                     clientName: (project?["clientName"] as? String) ?? known?.1 ?? "",
                     words: (tags + [task ?? ""]).joined(separator: " "))
    }

    private static func date(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s)
    }

    private static func stamp(_ d: Date) -> String { ISO8601DateFormatter().string(from: d) }

    // MARK: Calling Clockify

    struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    private func data(_ path: String, key: String) async throws -> Any {
        guard let url = URL(string: Self.base + path) else { throw Failure("Lens couldn't reach Clockify.") }
        var request = URLRequest(url: url)
        request.setValue(key, forHTTPHeaderField: "X-Api-Key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (body, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 {
            throw Failure("Clockify didn't accept the key. In Clockify, open Profile settings, make a new API key and paste it here.")
        }
        guard (200..<300).contains(status) else { throw Failure("Clockify didn't answer just now. Lens tries again within the hour.") }
        return try JSONSerialization.jsonObject(with: body)
    }

    private func object(_ path: String, key: String) async throws -> [String: Any] {
        (try await data(path, key: key) as? [String: Any]) ?? [:]
    }

    private func array(_ path: String, key: String) async throws -> [[String: Any]] {
        (try await data(path, key: key) as? [[String: Any]]) ?? []
    }
}

extension TimeEntry {
    var isClockify: Bool { source?.hasPrefix("clockify:") == true }

    /// When this time was, for spotting the same hours counted twice.
    var interval: DateInterval { DateInterval(start: date, duration: max(0, hours) * 3600) }

    /// True when most of this time is already inside one of `others`.
    func mostlyInside(_ others: [TimeEntry]) -> Bool {
        let mine = interval
        guard mine.duration > 0 else { return false }
        return others.contains { o in
            guard let overlap = mine.intersection(with: o.interval) else { return false }
            return overlap.duration > mine.duration / 2
        }
    }
}

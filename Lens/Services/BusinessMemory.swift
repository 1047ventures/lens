import Foundation

/// The owner's business background (who she is, how she likes to work, voice, brand, pricing references,
/// priorities) lives in her private notes repo on GitHub, never in Lens's code: this repo is public.
/// Lens downloads those notes with a read-only token kept in the Keychain, keeps a copy in Application
/// Support so Ask Lens still has it offline, and refreshes it at most once an hour.
@MainActor
final class BusinessMemory {
    static let shared = BusinessMemory()

    /// Which repo to read. Saved on this Mac (UserDefaults) when it isn't the default.
    static let repoKey = "businessMemoryRepo"
    static let defaultRepo = "EmmaPion-Berlin/emma-hq"
    static let tokenKey = "github.memoryToken"
    private static let fileName = "business_memory.md"
    private static let maxCharacters = 150_000
    private static let refreshAfter: TimeInterval = 60 * 60

    private(set) var text: String
    private(set) var syncedAt: Date?
    private(set) var problem: String?
    private var syncing = false

    var repo: String {
        let saved = UserDefaults.standard.string(forKey: Self.repoKey) ?? ""
        return saved.isEmpty ? Self.defaultRepo : saved
    }

    var hasToken: Bool { !(Keychain.get(Self.tokenKey) ?? "").isEmpty }

    private init() {
        let url = DealStore.url(Self.fileName)
        text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        syncedAt = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    func saveToken(_ token: String) {
        Keychain.set(token.trimmingCharacters(in: .whitespacesAndNewlines), for: Self.tokenKey)
        syncedAt = nil
        problem = nil
    }

    /// Refreshes when the copy is over an hour old (or missing). Quiet when no token is saved.
    func refreshIfStale() async {
        guard hasToken else { return }
        if let syncedAt, !text.isEmpty, Date().timeIntervalSince(syncedAt) < Self.refreshAfter { return }
        await refresh()
    }

    func refresh() async {
        guard !syncing, let token = Keychain.get(Self.tokenKey), !token.isEmpty else { return }
        syncing = true
        defer { syncing = false }
        do {
            let treeData = try await get("git/trees/main?recursive=1", token: token, raw: false)
            guard let json = try JSONSerialization.jsonObject(with: treeData) as? [String: Any],
                  let entries = json["tree"] as? [[String: Any]] else {
                throw MemoryError("GitHub sent something unexpected. Lens will try again later.")
            }
            let paths = entries.compactMap { entry -> String? in
                guard entry["type"] as? String == "blob", let path = entry["path"] as? String, Self.wanted(path) else { return nil }
                return path
            }.sorted { a, b in Self.rank(a) == Self.rank(b) ? a < b : Self.rank(a) < Self.rank(b) }

            var parts: [String] = []
            var total = 0
            for path in paths {
                let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
                let data = try await get("contents/\(encoded)", token: token, raw: true)
                guard let body = String(data: data, encoding: .utf8) else { continue }
                let part = "<file path=\"\(path)\">\n\(body)\n</file>"
                if total + part.count > Self.maxCharacters { break }
                parts.append(part)
                total += part.count
            }
            text = parts.joined(separator: "\n\n")
            try? text.write(to: DealStore.url(Self.fileName), atomically: true, encoding: .utf8)
            syncedAt = Date()
            problem = nil
        } catch let error as MemoryError {
            problem = error.message
        } catch {
            problem = "Couldn't reach GitHub (\(error.localizedDescription)). Lens uses its saved copy for now."
        }
    }

    /// One line for Log-ins.
    var status: String {
        if !hasToken { return "Not connected. Ask Lens doesn't know your business background yet." }
        if let problem { return problem }
        guard let syncedAt, !text.isEmpty else { return "Connected. Reading your notes…" }
        return "Connected · updated \(syncedAt.formatted(date: .abbreviated, time: .shortened))"
    }

    /// The notes only: Markdown files, not Claude's own settings folders or the visual guides.
    private static func wanted(_ path: String) -> Bool {
        path.hasSuffix(".md") && !path.hasPrefix(".") && !path.contains("/.") &&
            !path.hasPrefix("guides/") && path != "README.md"
    }

    private static func rank(_ path: String) -> Int {
        switch path {
        case "CLAUDE.md": return 0
        case "now.md": return 1
        case "workflows.md": return 2
        default: return 3
        }
    }

    private func get(_ path: String, token: String, raw: Bool) async throws -> Data {
        guard let url = URL(string: "https://api.github.com/repos/\(repo)/\(path)") else {
            throw MemoryError("The notes repo name looks wrong.")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(raw ? "application/vnd.github.raw" : "application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Lens", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200:
            return data
        case 401:
            throw MemoryError("GitHub didn't accept the notes token. Make a new one and paste it here.")
        case 403, 404:
            throw MemoryError("The notes token can't read \(repo). It needs Contents: Read-only on that repo.")
        default:
            throw MemoryError("GitHub answered \(status). Lens uses its saved copy and tries again later.")
        }
    }
}

struct MemoryError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

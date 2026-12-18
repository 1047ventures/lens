import Foundation
import AppKit
import CryptoKit

// MARK: - Zoom sign-in

/// Zoom's own sign-in: Lens opens Zoom's page in the browser, the user signs in there and presses Allow.
/// Zoom only sends people back to secure web addresses (it refuses http://127.0.0.1), so the app on
/// Zoom points at a page on Emma's own website, `https://<her site>/lens/zoom`. That page doesn't need to
/// exist: she copies the address Zoom lands on and pastes it into Lens, the same way as FreshBooks.
/// Lens never sees her password. The Zoom app Lens uses only has read permissions (see ZOOM-SETUP.md).
enum ZoomAuth {
    static let redirectPath = "/lens/zoom"

    /// "https://yourname.com/lens/zoom" from whatever she typed on the Website card
    /// ("yourname.com", "https://www.yourname.com/", …). Nil until there's a website.
    static func redirect(forWebsite website: String) -> String? {
        var text = website.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefix in ["https://", "http://"] where text.hasPrefix(prefix) { text.removeFirst(prefix.count) }
        let host = text.split(whereSeparator: { "/?#".contains($0) }).first.map(String.init) ?? ""
        guard host.contains("."), !host.contains(" "), !host.contains("@"), URL(string: "https://\(host)") != nil else { return nil }
        return "https://\(host)\(redirectPath)"
    }

    /// What Lens remembers between opening Zoom's Allow page and Emma pasting the address back.
    struct Pending {
        let redirect: String
        let verifier: String
        let state: String
    }

    struct Failure: LocalizedError {
        let message: String
        var code: String? = nil
        /// Zoom's own words, for example "HTTP 401, code 4711: Invalid access token, does not contain scopes".
        var detail: String? = nil
        var errorDescription: String? { message }
        /// The plain sentence plus what Zoom actually said, for the card and for Get help.
        var full: String {
            guard let detail, !detail.isEmpty else { return message }
            return message + " Zoom said: \"" + detail + "\""
        }
    }

    /// "HTTP 401, code 124: Invalid access token." from Zoom's answer.
    static func zoomWords(status: Int, json: [String: Any]) -> String {
        var parts: [String] = []
        if status > 0 { parts.append("HTTP \(status)") }
        if let code = json["code"] { parts.append("code \(code)") }
        if let error = json["error"] as? String, !error.isEmpty { parts.append(error) }
        let head = parts.joined(separator: ", ")
        let words = [json["reason"], json["error_description"], json["message"]]
            .compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
        guard let words else { return head }
        return head.isEmpty ? words : head + ": " + words
    }

    /// One plain sentence plus the one thing to try.
    static func explain(code: String, detail: String?) -> Failure {
        var failure = explain(code: code)
        failure.detail = detail
        return failure
    }

    static func explain(code: String) -> Failure {
        switch code {
        case "access_denied":
            return Failure(message: "Zoom didn't let Lens in. Click Connect Zoom and press Allow.", code: code)
        case "invalid_client", "unauthorized_client":
            return Failure(message: "Zoom didn't accept the keys. Click Use different keys on the Zoom card and paste the Client ID and Client Secret again.", code: code)
        case "redirect_uri_mismatch", "invalid_request":
            return Failure(message: "Zoom says the address doesn't match. In your Lens app on Zoom, make sure OAuth Redirect URL and OAuth Allow List both have exactly the address shown on the Zoom card, then click Connect Zoom again.", code: code)
        case "state_mismatch":
            return Failure(message: "That address is from an older try. Click Connect Zoom again, press Allow, and paste the new address.", code: code)
        case "no_code":
            return Failure(message: "Lens couldn't find Zoom's code in that. Copy the whole address from the top of the browser, the one with code= in it, and paste it again.", code: code)
        case "code_refused":
            return Failure(message: "Zoom didn't accept that code. Each code works once, and only for a few minutes. Click Connect Zoom, press Allow, and paste the new address straight away.", code: code)
        case "invalid_grant", "not_connected":
            return Failure(message: "Your Zoom sign-in has run out. Click Connect Zoom to connect again.", code: code)
        case "missing_scope":
            return Failure(message: "Zoom isn't letting Lens read your summaries yet. In your Lens app on Zoom, check the permissions in step 4 on the Zoom card, then click Disconnect and Connect Zoom again.", code: code)
        case "token_rejected":
            return Failure(message: "Zoom is connected, but it turned Lens away when reading your summaries. Tap Get help and send what Zoom said.", code: code)
        case "rate_limited":
            return Failure(message: "Zoom asked Lens to slow down. Lens will carry on by itself in a little while.", code: code)
        case "network":
            return Failure(message: "Lens couldn't reach Zoom. Check your internet connection, then try again.", code: code)
        default:
            return Failure(message: "Zoom didn't answer the way Lens expected. Try again, or tap Get help.", code: code)
        }
    }

    static func explain(_ error: Error) -> Failure {
        if let failure = error as? Failure { return failure }
        if error is URLError { return explain(code: "network") }
        return explain(code: "unknown")
    }

    struct Tokens {
        let access: String
        let refresh: String
        let expires: Date
        let scope: String
    }

    /// Opens Zoom's Allow page. The redirect sent here must match the app's OAuth Redirect URL exactly.
    static func openAllowPage(clientID: String, redirect: String) async throws -> Pending {
        let pending = Pending(redirect: redirect, verifier: randomString(64), state: randomString(24))
        let challenge = base64URL(Data(SHA256.hash(data: Data(pending.verifier.utf8))))
        var components = URLComponents(string: "https://zoom.us/oauth/authorize")!
        components.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: pending.state),
        ]
        guard let url = components.url else { throw explain(code: "unknown") }
        _ = await MainActor.run { NSWorkspace.shared.open(url) }
        return pending
    }

    /// Emma pasted the address of the page Zoom sent her to (or just the code in it).
    static func finish(pasted: String, pending: Pending, clientID: String, clientSecret: String) async throws -> Tokens {
        let text = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        var code = text
        if let items = URLComponents(string: text)?.queryItems, !items.isEmpty {
            if let error = items.first(where: { $0.name == "error" })?.value { throw explain(code: error) }
            guard let found = items.first(where: { $0.name == "code" })?.value else { throw explain(code: "no_code") }
            if let state = items.first(where: { $0.name == "state" })?.value, state != pending.state {
                throw explain(code: "state_mismatch")
            }
            code = found
        }
        guard !code.isEmpty, !code.contains(" "), !code.contains("/") else { throw explain(code: "no_code") }
        do {
            return try await token([
                "grant_type": "authorization_code", "code": code,
                "redirect_uri": pending.redirect, "code_verifier": pending.verifier,
            ], clientID: clientID, clientSecret: clientSecret)
        } catch let failure as Failure where failure.code == "invalid_grant" || failure.code == "invalid_request" {
            // Here these mean Zoom refused the code from the address, not that a sign-in ran out.
            let said = (failure.detail ?? "").lowercased()
            let code = said.contains("redirect") ? "redirect_uri_mismatch" : "code_refused"
            throw explain(code: code, detail: failure.detail)
        }
    }

    /// A fresh access token. Zoom hands out a new refresh token every time, so the caller must save it.
    static func refresh(_ refreshToken: String, clientID: String, clientSecret: String) async throws -> Tokens {
        try await token(["grant_type": "refresh_token", "refresh_token": refreshToken],
                        clientID: clientID, clientSecret: clientSecret)
    }

    private static func token(_ fields: [String: String], clientID: String, clientSecret: String) async throws -> Tokens {
        var request = URLRequest(url: URL(string: "https://zoom.us/oauth/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("Basic " + Data("\(clientID):\(clientSecret)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        request.httpBody = formBody(fields)
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) } catch { throw explain(error) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard let access = json["access_token"] as? String, let refresh = json["refresh_token"] as? String else {
            var detail = zoomWords(status: status, json: json)
            if json.isEmpty, let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                detail += (detail.isEmpty ? "" : ": ") + String(text.prefix(200))
            }
            throw explain(code: (json["error"] as? String) ?? "unknown", detail: detail)
        }
        let lifetime = (json["expires_in"] as? Double) ?? 3000
        return Tokens(access: access, refresh: refresh, expires: Date().addingTimeInterval(lifetime),
                      scope: (json["scope"] as? String) ?? "")
    }

    /// Tells Zoom to forget Lens's access. Best effort: the local tokens are removed either way.
    static func revoke(_ token: String, clientID: String, clientSecret: String) async {
        var request = URLRequest(url: URL(string: "https://zoom.us/oauth/revoke")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("Basic " + Data("\(clientID):\(clientSecret)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        request.httpBody = formBody(["token": token])
        _ = try? await URLSession.shared.data(for: request)
    }

    private static func formBody(_ fields: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return fields.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&").data(using: .utf8) ?? Data()
    }

    private static func randomString(_ length: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: length)
        _ = SecRandomCopyBytes(kSecRandomDefault, length, &bytes)
        return base64URL(Data(bytes))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// Finds the small Zoom file Claude puts in Downloads while setting Zoom up (the Zoom app's
/// Client ID and Client Secret), keeps both in the Keychain, and trashes the file.
enum ZoomClientFile {
    @discardableResult
    static func importIfNeeded() -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let folders = [home.appendingPathComponent("Downloads"), home.appendingPathComponent("Library/Application Support/Lens")]
        for folder in folders {
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
            for name in names where name.lowercased().hasSuffix(".json")
                && (name.hasPrefix("lens_zoom") || name.hasPrefix("zoom_client")) {
                let url = folder.appendingPathComponent(name)
                guard let data = try? Data(contentsOf: url),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                let block = (json["installed"] as? [String: Any]) ?? json
                guard let id = (block["client_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty,
                      let secret = (block["client_secret"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !secret.isEmpty
                else { continue }
                Keychain.set(id, for: "zoom.clientID")
                Keychain.set(secret, for: "zoom.clientSecret")
                try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
                return true
            }
        }
        return false
    }
}

// MARK: - Zoom API (read only)

/// Reads the user's Zoom AI Companion meeting summaries. Nothing here changes anything in Zoom.
enum ZoomAPI {
    /// One meeting that has a summary (or might have one).
    struct Ref {
        let uuid: String
        let meetingID: String
        let topic: String
        let start: Date?
    }

    struct Summary {
        let title: String
        let date: Date
        let overview: String
        let sections: [MeetingNoteSection]
        let nextSteps: [String]
        let link: String?
        let hostEmail: String?
    }

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        if let d = iso.date(from: text) { return d }
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return frac.date(from: text)
    }

    /// Meeting uuids can contain "/" and "="; Zoom wants them encoded, and encoded twice when
    /// they start with "/" or contain "//".
    static func encodeUUID(_ uuid: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let once = uuid.addingPercentEncoding(withAllowedCharacters: allowed) ?? uuid
        if uuid.hasPrefix("/") || uuid.contains("//") {
            return once.addingPercentEncoding(withAllowedCharacters: allowed) ?? once
        }
        return once
    }

    /// GET a Zoom API path. Returns nil when Zoom has nothing there (no summary for that meeting).
    private static func get(_ path: String, query: [URLQueryItem] = [], token: String) async throws -> [String: Any]? {
        var text = "https://api.zoom.us/v2/" + path
        if !query.isEmpty {
            var c = URLComponents()
            c.queryItems = query
            text += "?" + (c.percentEncodedQuery ?? "")
        }
        guard let url = URL(string: text) else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) } catch { throw ZoomAuth.explain(error) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        let code = json["code"] as? Int
        if let refused = refusal(status: status, json: json, path: path) { throw refused }
        if status == 404 || code == 3001 || code == 3322 || code == 1001 { return nil }
        guard (200..<300).contains(status) else {
            // Some meetings simply have no summary (for example, AI Companion was off that day).
            if status == 400 { return nil }
            throw ZoomAuth.explain(code: "unknown", detail: ZoomAuth.zoomWords(status: status, json: json) + " (" + path + ")")
        }
        return json
    }

    /// Zoom said no. A 401 from the API is never "the sign-in ran out": that only comes from the token
    /// endpoint (`invalid_grant`). Zoom also answers 401 for a missing permission (4711, 4700…) or a
    /// list this kind of app can't see, so Lens says which, with Zoom's own words.
    private static func refusal(status: Int, json: [String: Any], path: String) -> ZoomAuth.Failure? {
        let code = json["code"] as? Int
        let words = ZoomAuth.zoomWords(status: status, json: json) + " (" + path + ")"
        if status == 429 { return ZoomAuth.explain(code: "rate_limited", detail: words) }
        let said = ((json["message"] as? String) ?? "").lowercased()
        let scopeCodes: Set<Int> = [4700, 4701, 4702, 4703, 4704, 4705, 4706, 4707, 4708, 4709, 4710, 4711]
        let aboutPermission = code.map { scopeCodes.contains($0) } == true || said.contains("scope")
            || (status != 400 && said.contains("permission"))
        if (status == 400 || status == 401 || status == 403) && aboutPermission {
            return ZoomAuth.explain(code: "missing_scope", detail: words)
        }
        if status == 403 { return ZoomAuth.explain(code: "missing_scope", detail: words) }
        if status == 401 { return ZoomAuth.explain(code: "token_rejected", detail: words) }
        return nil
    }

    /// POST to a Zoom API path with a JSON body. Same error handling as `get`.
    private static func post(_ path: String, body: [String: Any], token: String) async throws -> [String: Any]? {
        guard let url = URL(string: "https://api.zoom.us/v2/" + path) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) } catch { throw ZoomAuth.explain(error) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        if let refused = refusal(status: status, json: json, path: path) { throw refused }
        if status == 404 || status == 400 { return nil }
        guard (200..<300).contains(status) else {
            throw ZoomAuth.explain(code: "unknown", detail: ZoomAuth.zoomWords(status: status, json: json) + " (" + path + ")")
        }
        return json
    }

    // MARK: My Notes (calls Emma recorded with Zoom's My Notes, including phone calls)

    struct MyNoteRef {
        let id: String
        let name: String
        let link: String
    }

    struct MyNote {
        let name: String
        let link: String
        let content: String          // Zoom's AI notes (Markdown), or what Emma typed
        let transcript: String       // "Jason: …" lines, empty when there's none
        let speakers: [String]
    }

    /// Her My Notes notes created between two dates (one page).
    static func myNotes(from: Date, to: Date, pageToken: String?, token: String) async throws -> (notes: [MyNoteRef], next: String?) {
        var body: [String: Any] = ["file_types": ["note"], "page_size": 50,
                                   "created_time_from": utc(from), "created_time_to": utc(to)]
        if let pageToken, !pageToken.isEmpty { body["next_page_token"] = pageToken }
        let json = try await post("docs/file_search", body: body, token: token) ?? [:]
        let notes: [MyNoteRef] = (json["files"] as? [[String: Any]] ?? []).compactMap { f in
            guard let id = f["file_id"] as? String, !id.isEmpty else { return nil }
            return MyNoteRef(id: id, name: (f["file_name"] as? String) ?? "", link: (f["file_link"] as? String) ?? "")
        }
        let next = json["next_page_token"] as? String
        return (notes, (next?.isEmpty ?? true) ? nil : next)
    }

    /// One My Notes note: Zoom's AI notes and the full transcript. Nil if Zoom has nothing for it.
    static func myNote(_ ref: MyNoteRef, token: String) async throws -> MyNote? {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let id = ref.id.addingPercentEncoding(withAllowedCharacters: allowed) ?? ref.id
        guard let json = try await get("my_notes/notes/\(id)/content", query: [URLQueryItem(name: "include", value: "transcript")], token: token)
        else { return nil }
        let generated = ((json["generated_note_content"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let manual = ((json["manual_note_content"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let transcript = json["transcript"] as? [String: Any] ?? [:]
        var names: [String: String] = [:]
        for s in transcript["speakers"] as? [[String: Any]] ?? [] {
            if let sid = s["speaker_id"] as? String { names[sid] = (s["display_name"] as? String) ?? "" }
        }
        var lines: [String] = []
        var last = ""
        for item in transcript["items"] as? [[String: Any]] ?? [] {
            let text = ((item["text"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let who = names[(item["speaker_id"] as? String) ?? ""] ?? ""
            if who == last, !lines.isEmpty { lines[lines.count - 1] += " " + text } else { lines.append(who.isEmpty ? text : "\(who): \(text)") }
            last = who
        }
        let content = [generated, manual].filter { !$0.isEmpty }.joined(separator: "\n\n")
        guard !content.isEmpty || !lines.isEmpty else { return nil }
        let name = ((json["note_name"] as? String) ?? ref.name).trimmingCharacters(in: .whitespacesAndNewlines)
        let speakers = Array(Set(names.values.filter { !$0.isEmpty && !$0.lowercased().hasPrefix("speaker ") })).sorted()
        return MyNote(name: name.isEmpty ? "Call" : name, link: (json["note_url"] as? String) ?? ref.link,
                      content: content, transcript: lines.joined(separator: "\n"), speakers: speakers)
    }

    /// Who is signed in.
    static func me(token: String) async throws -> (email: String, name: String) {
        let json = try await get("users/me", token: token) ?? [:]
        let name = [(json["first_name"] as? String) ?? "", (json["last_name"] as? String) ?? ""]
            .joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return ((json["email"] as? String) ?? "", name.isEmpty ? ((json["display_name"] as? String) ?? "") : name)
    }

    private static func utc(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        return f.string(from: date)
    }

    /// Every AI Companion summary in her Zoom account between two dates (one page).
    /// `mine`: only her own meetings (`/users/me/meeting_summaries`, scope `meeting:read:list_summaries`),
    /// which works for a User-managed app. Otherwise the whole account's list (needs the `:admin` scope).
    static func summaries(from: Date, to: Date, pageToken: String?, mine: Bool = false, token: String) async throws -> (refs: [Ref], next: String?) {
        var query = [URLQueryItem(name: "page_size", value: "300"),
                     URLQueryItem(name: "from", value: utc(from)),
                     URLQueryItem(name: "to", value: utc(to))]
        if let pageToken, !pageToken.isEmpty { query.append(URLQueryItem(name: "next_page_token", value: pageToken)) }
        let json = try await get(mine ? "users/me/meeting_summaries" : "meetings/meeting_summaries", query: query, token: token) ?? [:]
        let refs: [Ref] = (json["summaries"] as? [[String: Any]] ?? []).compactMap { item in
            guard let uuid = item["meeting_uuid"] as? String else { return nil }
            return Ref(uuid: uuid, meetingID: "\(item["meeting_id"] ?? "")",
                       topic: (item["meeting_topic"] as? String) ?? "",
                       start: date(item["meeting_start_time"]) ?? date(item["summary_start_time"]))
        }
        let next = json["next_page_token"] as? String
        return (refs, (next?.isEmpty ?? true) ? nil : next)
    }

    /// Her past meetings (one page). Used when the Zoom app can only see her own meetings.
    static func pastMeetings(pageToken: String?, token: String) async throws -> (refs: [Ref], next: String?) {
        var query = [URLQueryItem(name: "type", value: "previous_meetings"), URLQueryItem(name: "page_size", value: "300")]
        if let pageToken, !pageToken.isEmpty { query.append(URLQueryItem(name: "next_page_token", value: pageToken)) }
        let json = try await get("users/me/meetings", query: query, token: token) ?? [:]
        let refs: [Ref] = (json["meetings"] as? [[String: Any]] ?? []).compactMap { item in
            let id = "\(item["id"] ?? "")"
            let uuid = (item["uuid"] as? String) ?? id
            guard !uuid.isEmpty else { return nil }
            return Ref(uuid: uuid, meetingID: id, topic: (item["topic"] as? String) ?? "", start: date(item["start_time"]))
        }
        let next = json["next_page_token"] as? String
        return (refs, (next?.isEmpty ?? true) ? nil : next)
    }

    /// The full AI Companion summary of one meeting, or nil if it doesn't have one.
    static func summary(_ ref: Ref, token: String) async throws -> Summary? {
        guard let json = try await get("meetings/\(encodeUUID(ref.uuid))/meeting_summary", token: token) else { return nil }
        // the user's own edits win over what the AI wrote.
        let edited = json["edited_summary"] as? [String: Any] ?? [:]
        func text(_ key: String) -> String {
            let e = (edited[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return e.isEmpty ? ((json[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") : e
        }
        func details(_ block: [String: Any]) -> [MeetingNoteSection] {
            (block["summary_details"] as? [[String: Any]] ?? []).compactMap { d in
                let body = ((d["summary"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !body.isEmpty else { return nil }
                return MeetingNoteSection(title: ((d["label"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines), text: body)
            }
        }
        func steps(_ block: [String: Any]) -> [String] {
            (block["next_steps"] as? [String] ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }

        var overview = text("summary_overview")
        var sections = details(edited).isEmpty ? details(json) : details(edited)
        var nextSteps = steps(edited).isEmpty ? steps(json) : steps(edited)

        // Newer summaries put everything in one Markdown text instead.
        let content = ((json["summary_content"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !content.isEmpty {
            let parsed = parseMarkdown(content)
            if overview.isEmpty { overview = parsed.overview }
            if sections.isEmpty { sections = parsed.sections }
            if nextSteps.isEmpty { nextSteps = parsed.nextSteps }
        }
        guard !overview.isEmpty || !sections.isEmpty || !nextSteps.isEmpty else { return nil }

        let title = [(json["meeting_topic"] as? String), (json["summary_title"] as? String), ref.topic]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? "Zoom call"
        let when = date(json["meeting_start_time"]) ?? date(json["summary_start_time"]) ?? ref.start ?? Date()
        return Summary(title: title, date: when, overview: overview, sections: sections, nextSteps: nextSteps,
                       link: json["summary_doc_url"] as? String, hostEmail: json["meeting_host_email"] as? String)
    }

    /// Who was in a meeting (best effort: Zoom only shows emails for people who were signed in).
    static func people(_ ref: Ref, token: String) async -> [MeetingPerson] {
        guard let json = try? await get("past_meetings/\(encodeUUID(ref.uuid))/participants",
                                        query: [URLQueryItem(name: "page_size", value: "300")], token: token) else { return [] }
        var seen = Set<String>()
        return (json["participants"] as? [[String: Any]] ?? []).compactMap { p in
            let name = ((p["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let email = ((p["user_email"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let key = email.isEmpty ? name.lowercased() : email
            guard !key.isEmpty, seen.insert(key).inserted else { return nil }
            return MeetingPerson(name: name.isEmpty ? email : name, email: email)
        }
    }

    /// Splits a Markdown summary into the opening overview, titled sections, and next steps.
    static func parseMarkdown(_ text: String) -> (overview: String, sections: [MeetingNoteSection], nextSteps: [String]) {
        var overview: [String] = []
        var sections: [MeetingNoteSection] = []
        var nextSteps: [String] = []
        var current: (title: String, lines: [String])?

        func heading(_ line: String) -> String? {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("#") { return t.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces) }
            if t.hasPrefix("**"), t.hasSuffix("**"), t.count > 4, !t.dropFirst(2).dropLast(2).contains("**") {
                return String(t.dropFirst(2).dropLast(2)).trimmingCharacters(in: CharacterSet(charactersIn: " :"))
            }
            return nil
        }
        func flush() {
            guard let c = current else { return }
            let body = c.lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if c.title.lowercased().contains("next step") || c.title.lowercased().contains("action item") {
                nextSteps += c.lines.map { $0.trimmingCharacters(in: .whitespaces) }
                    .map { $0.replacingOccurrences(of: "^([-*•]|\\d+[.)])\\s*", with: "", options: .regularExpression) }
                    .filter { !$0.isEmpty }
            } else if c.title.lowercased().contains("overview") || c.title.lowercased().contains("quick recap") {
                if !body.isEmpty { overview.append(body) }
            } else if !body.isEmpty {
                sections.append(MeetingNoteSection(title: c.title, text: body))
            }
        }
        for line in text.components(separatedBy: .newlines) {
            if let h = heading(line) {
                flush()
                current = (h, [])
            } else if current != nil {
                current?.lines.append(line)
            } else {
                overview.append(line)
            }
        }
        flush()
        return (overview.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), sections, nextSteps)
    }
}

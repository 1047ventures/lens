import Foundation

/// What Lens makes from a recorded call's transcript: a short summary, the full summary in set sections,
/// the action items, and suggested updates for the project. Claude writes it; nothing changes until she says Add.
struct CallWriteUp {
    var short = ""
    var sections: [MeetingNoteSection] = []
    var actionItems: [String] = []
    var people: [MeetingPerson] = []
    var whatsNext = ""
    var suggestions: [CallSuggestion] = []
    var email: (subject: String, body: String)?
}

/// One update Lens offers from a call. She taps Add (and can Undo), or leaves it.
struct CallSuggestion: Identifiable, Hashable {
    enum Kind: Hashable {
        case keyDate(KeyDate)
        case deliverable(Deliverable)
        case followUp(Date, String)
        case price(Double)
        case scope(String)
    }
    let id = UUID()
    let kind: Kind
    /// What it does, in plain words: "Add shoot day: Tue, Mar 3".
    let text: String
}

extension LensAI {
    /// The write-up of a call Lens recorded: summaries, action items and suggested updates for the project.
    /// `context` says which project it's for and what's already on it, so Lens doesn't suggest what's there.
    func writeUpCall(transcript: String, title: String, context: String) async throws -> CallWriteUp? {
        let today = Date().formatted(.iso8601.year().month().day())
        let payload = "Today is \(today).\nCall: \(title)\n\(context)\n\nTranscript:\n" + String(transcript.suffix(180_000))
        guard let a = try await structuredAnswer(system: Self.recordedCallPrompt, schema: Self.recordedCallSchema, payload: payload),
              !a.isEmpty else { return nil }
        return Self.readWriteUp(a)
    }

    nonisolated static func readWriteUp(_ a: [String: Any]) -> CallWriteUp {
        func s(_ v: Any?) -> String { clean((v as? String) ?? "") }
        func list(_ k: String) -> [String] { ((a[k] as? [String]) ?? []).map(clean).filter { !$0.isEmpty } }
        func bullets(_ items: [String]) -> String { items.map { "- " + $0 }.joined(separator: "\n") }

        var w = CallWriteUp()
        w.short = s(a["short_summary"])
        w.whatsNext = s(a["whats_next"])
        let people = (a["people"] as? [[String: Any]] ?? []).compactMap { p -> (String, String)? in
            let name = s(p["name"])
            return name.isEmpty ? nil : (name, s(p["role"]))
        }
        w.people = people.map { MeetingPerson(name: $0.1.isEmpty ? $0.0 : "\($0.0) (\($0.1))", email: "") }
        w.actionItems = (a["action_items"] as? [[String: Any]] ?? []).compactMap { item in
            let what = s(item["what"])
            guard !what.isEmpty else { return nil }
            let who = s(item["who"]), when = s(item["by_when"])
            return (who.isEmpty ? "" : "**\(who)**: ") + what + (when.isEmpty ? "" : " (by \(when))")
        }

        var sections: [MeetingNoteSection] = []
        func add(_ title: String, _ text: String) { if !text.isEmpty { sections.append(MeetingNoteSection(title: title, text: text)) } }
        add("Purpose of the call", s(a["purpose"]))
        add("Who was there", bullets(people.map { $0.1.isEmpty ? $0.0 : "\($0.0), \($0.1)" }))
        add("Areas covered", bullets(list("areas_covered")))
        add("Key outcomes", bullets(list("key_outcomes")))
        add("Decisions and agreements", bullets(list("decisions")))
        add("Waiting for confirmation", bullets(list("waiting_on")))
        add("Open questions", bullets(list("open_questions")))
        w.sections = sections

        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        let show: (Date) -> String = { $0.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) }
        let sug = a["suggestions"] as? [String: Any] ?? [:]
        for d in sug["key_dates"] as? [[String: Any]] ?? [] {
            guard let date = f.date(from: s(d["date"])) else { continue }
            let kind = KeyDateKind(rawValue: s(d["type"])) ?? .other
            var k = KeyDate(kind: kind, date: date)
            if kind == .other, !s(d["label"]).isEmpty { k.label = s(d["label"]) }
            if !s(d["note"]).isEmpty { k.note = s(d["note"]) }
            k.source = "call"
            w.suggestions.append(CallSuggestion(kind: .keyDate(k), text: "Add \(k.title.lowercased()): \(show(date))"))
        }
        for d in sug["deliverables"] as? [[String: Any]] ?? [] {
            let name = s(d["name"])
            guard !name.isEmpty else { continue }
            let due = f.date(from: s(d["due"]))
            w.suggestions.append(CallSuggestion(kind: .deliverable(Deliverable(name: name, due: due)),
                                                text: "Add to deliverables: \(name)" + (due.map { ", due \(show($0))" } ?? "")))
        }
        if let fu = sug["follow_up"] as? [String: Any], let date = f.date(from: s(fu["date"])) {
            let note = s(fu["note"])
            w.suggestions.append(CallSuggestion(kind: .followUp(date, note),
                                                text: "Follow up on \(show(date))" + (note.isEmpty ? "" : ": \(note)")))
        }
        let price = (sug["new_price"] as? Double) ?? Double((sug["new_price"] as? Int) ?? 0)
        if price > 0 {
            w.suggestions.append(CallSuggestion(kind: .price(price), text: "Change the price to \(Money.string(price))"))
        }
        let scope = s(sug["scope_change"])
        if !scope.isEmpty {
            w.suggestions.append(CallSuggestion(kind: .scope(scope), text: "Note the change in scope: \(scope)"))
        }
        if let e = sug["recap_email"] as? [String: Any], !s(e["body"]).isEmpty {
            w.email = (s(e["subject"]), (e["body"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return w
    }

    /// No em dashes in what she reads.
    nonisolated private static func clean(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " — ", with: ", ")
            .replacingOccurrences(of: "—", with: ", ")
    }

    static let recordedCallPrompt = """
    You write up a call that a freelance filmmaker and videographer recorded in their business app, Lens, from its \
    transcript. Write to them as "you". The transcript may label speakers "You" (the owner) and "Them" (everyone else \
    on the call); a phone call on speaker has no labels. Work out people's names and roles from what was said.

    Give:
    - short_summary: two or three short sentences with the most important agreements and next steps, \
    like "Agreed on 2 shoot days in March. They send the brief by Jan 10. You update the quote."
    - purpose: one or two sentences on why the call happened.
    - people: who was on the call and their role (client, director, producer…). Use "You" for the owner.
    - areas_covered, key_outcomes, decisions (decisions and agreements), waiting_on (things still waiting for \
    confirmation), open_questions: short plain lines each.
    - action_items: who does what, and by when ("" when no date was said).
    - whats_next: one sentence on what happens next on the project, from the action items.
    - suggestions for updating the project, only for things actually agreed on the call and not already on the \
    project: key_dates (type is one of discovery, shoot, delivery, review, revision, event, payment, other; date as \
    YYYY-MM-DD; label only for other), deliverables (with due as YYYY-MM-DD or ""), follow_up (the day to check in \
    with the client, date "" for none), new_price (0 unless a new total price was agreed), scope_change ("" unless \
    the work changed), and recap_email: a short, warm email from the owner to the client recapping the decisions \
    and next steps (subject and body, signed with the owner's first name when known).

    Use real dates from the call; when someone says "next Friday", work it out from the call's date. Never invent \
    facts, names or numbers. Plain English, no jargon, no em dashes. Leave lists empty when nothing fits.
    """

    static let recordedCallSchema: [String: Any] = {
        let str: [String: Any] = ["type": "string"]
        let strings: [String: Any] = ["type": "array", "items": str]
        func object(_ props: [String: Any]) -> [String: Any] {
            ["type": "object", "properties": props, "required": Array(props.keys).sorted(), "additionalProperties": false]
        }
        let suggestions = object([
            "key_dates": ["type": "array", "items": object(["type": str, "date": str, "label": str, "note": str])],
            "deliverables": ["type": "array", "items": object(["name": str, "due": str])],
            "follow_up": object(["date": str, "note": str]),
            "new_price": ["type": "number"],
            "scope_change": str,
            "recap_email": object(["subject": str, "body": str]),
        ])
        return object([
            "short_summary": str,
            "purpose": str,
            "people": ["type": "array", "items": object(["name": str, "role": str])],
            "areas_covered": strings,
            "key_outcomes": strings,
            "decisions": strings,
            "action_items": ["type": "array", "items": object(["who": str, "what": str, "by_when": str])],
            "waiting_on": strings,
            "open_questions": strings,
            "whats_next": str,
            "suggestions": suggestions,
        ])
    }()
}

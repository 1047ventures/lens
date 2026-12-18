import Foundation

/// What she learned on past projects, handed back when it fits: on a new project or quote for the same client
/// or the same kind of work (another training video, another photo day), before a shoot, in the pricing chat
/// and in Ask Lens. The lessons are her own words: her "How it went" notes first, then her project notes.
enum PastLessons {
    struct Lesson: Identifiable, Hashable {
        var id: UUID { project.id }
        let project: Project
        /// A short piece of her own words, a sentence or two.
        let text: String
        let sameClient: Bool
        /// Words the two jobs share ("training", "provider"), for similar work with another client.
        let shared: [String]

        var why: String {
            if sameClient { return "Same client" }
            return shared.isEmpty ? "Similar work" : "Similar work: " + shared.prefix(2).joined(separator: ", ")
        }
    }

    /// Up to `limit` lessons for `project`, the best fit first. `extra` adds words about the job that aren't in
    /// its name (the quote's title, what the client asked for).
    static func lessons(for project: Project, extra: String = "", in all: [Project], limit: Int = 3) -> [Lesson] {
        let mine = words(project.name + " " + extra)
        let client = ClientBook.key(project.client)
        let scored: [(Lesson, Int)] = all.compactMap { p in
            guard p.id != project.id, p.didntHappen != true else { return nil }
            let text = lessonText(p)
            guard !text.isEmpty else { return nil }
            let same = !client.isEmpty && ClientBook.key(p.client) == client
            let shared = mine.intersection(words(p.name)).sorted()
            guard same || !shared.isEmpty else { return nil }
            return (Lesson(project: p, text: text, sameClient: same, shared: shared), (same ? 3 : 0) + shared.count)
        }
        return scored
            .sorted { a, b in a.1 != b.1 ? a.1 > b.1 : ClientBook.when(a.0.project) > ClientBook.when(b.0.project) }
            .prefix(limit).map(\.0)
    }

    /// The most useful bit of what she wrote about a project: "How it went" first, else her newest note.
    static func lessonText(_ p: Project) -> String {
        let reflection = (p.reflection ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !reflection.isEmpty { return short(reflection) }
        // Notes only count once the work is done or she's well into it; a note from the first call isn't a lesson.
        guard p.stage.order >= ProjectStage.edit.order,
              let note = (p.notes ?? []).max(by: { $0.date < $1.date }) else { return "" }
        return short(note.text)
    }

    /// The first sentence or two, kept under about 220 letters.
    static func short(_ text: String, max: Int = 220) -> String {
        let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard flat.count > max else { return flat }
        var out = ""
        flat.enumerateSubstrings(in: flat.startIndex..., options: .bySentences) { s, _, _, stop in
            guard let s else { return }
            let next = out + s
            if next.count > max { stop = true; return }
            out = next
        }
        let trimmed = out.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty { return trimmed }
        return String(flat.prefix(max)).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// The words in a job's name that say what kind of work it is: no short words, numbers or words every job has.
    static func words(_ text: String) -> Set<String> {
        Set(text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 4 && !$0.allSatisfy(\.isNumber) && !common.contains($0) })
    }

    private static let common: Set<String> = [
        "video", "videos", "film", "films", "filming", "shoot", "shoots", "shooting", "project", "projects",
        "photo", "photos", "photography", "session", "sessions", "content", "with", "from", "this", "that",
        "part", "phase", "round", "edit", "editing", "inquiry", "quote", "proposal", "new", "the", "and", "for",
        "january", "february", "march", "april", "june", "july", "august", "september", "october", "november", "december",
        "spring", "summer", "fall", "autumn", "winter"
    ]
}

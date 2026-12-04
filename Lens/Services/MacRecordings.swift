import Foundation

/// Turns calls she recorded to this Mac with Zoom ("Record on this computer", saved in Documents › Zoom)
/// into meeting notes. Lens listens to each recording on this Mac with Apple speech recognition (the audio
/// never leaves it), sends only the words to Claude to write the note, and hands the note to ZoomNotes,
/// which files it on the right project or asks which project it's for. Calls Lens already has from Zoom
/// are skipped, and each recording is only ever read once.
@MainActor
final class MacRecordings: ObservableObject {
    /// "Listening to your recordings… 3 of 12" while Lens works.
    @Published private(set) var progress: String?
    @Published private(set) var problem: String?
    /// How many recordings Lens has written up.
    @Published private(set) var written = 0

    private weak var zoom: ZoomNotes?
    private weak var ai: LensAI?
    /// Recordings already read (or with nothing in them, or already in Lens from Zoom).
    private var done: Set<String> = []
    /// Listened to, waiting for Claude to write them up (for example, Claude wasn't connected yet).
    private var heard: [String: Heard] = [:]
    private var loop: Task<Void, Never>?
    private var working = false

    /// Where Zoom's "Record on this computer" saves.
    nonisolated static var zoomFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Zoom", isDirectory: true)
    }

    init() { load() }

    func attach(zoom: ZoomNotes, ai: LensAI) {
        self.zoom = zoom
        self.ai = ai
    }

    /// Looks a minute after Lens opens, then every hour while it's open.
    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            while !Task.isCancelled {
                await self?.check()
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    func check() async {
        guard !working, let zoom, let ai else { return }
        working = true
        defer { working = false; progress = nil }
        problem = nil

        let found = await Task.detached { Self.find(in: Self.zoomFolder) }.value
        let todo = found.filter { !done.contains($0.key) && heard[$0.key] == nil }.sorted { $0.date < $1.date }
        let total = todo.count + heard.count
        guard total > 0 else { return }
        var finished = 0
        progress = "Listening to your recordings… 0 of \(total)"

        for key in Array(heard.keys) {
            await writeUp(key, zoom: zoom, ai: ai)
            finished += 1
            progress = "Listening to your recordings… \(finished) of \(total)"
        }
        for r in todo {
            // Zoom already gave Lens this call (a summary or My Notes): nothing to add.
            if zoom.hasCall(title: r.title, date: r.date) {
                done.insert(r.key)
            } else {
                do {
                    guard await Transcriber.allowed() else { throw Transcriber.denied }
                    let words = try await Transcriber.transcribe(r.file).trimmingCharacters(in: .whitespacesAndNewlines)
                    if words.isEmpty {
                        done.insert(r.key)
                    } else {
                        heard[r.key] = Heard(title: r.title, date: r.date, link: r.file.absoluteString, transcript: words)
                        save()
                        await writeUp(r.key, zoom: zoom, ai: ai)
                    }
                } catch let failure as Transcriber.Failure
                            where failure.message == Transcriber.denied.message || failure.message == Transcriber.notOnThisMac.message {
                    problem = failure.message
                    save()
                    return
                } catch let failure as Transcriber.Failure {
                    problem = "Lens couldn't listen to \"\(r.title)\". \(failure.message)"
                    done.insert(r.key)
                } catch {
                    problem = "Lens couldn't listen to \"\(r.title)\" just now. It will try again later."
                }
            }
            save()
            finished += 1
            progress = "Listening to your recordings… \(finished) of \(total)"
        }
    }

    /// Claude writes the note from the words, then ZoomNotes files it.
    private func writeUp(_ key: String, zoom: ZoomNotes, ai: LensAI) async {
        guard let h = heard[key] else { return }
        guard ai.hasKey else {
            problem = "Connect Claude in Log-ins so Lens can write up your recordings. \(heard.count) \(heard.count == 1 ? "is" : "are") ready."
            return
        }
        do {
            let s = try await ai.summarizeCall(title: h.title, transcript: h.transcript)
            let overview = s?.overview ?? ""
            let sections = s?.sections ?? []
            let short = overview.isEmpty ? (sections.first?.text ?? String(h.transcript.prefix(400))) : overview
            let note = MeetingNote(id: "recording:" + key, title: h.title, date: h.date, summary: short, link: h.link,
                                   source: "recording", overview: overview, sections: sections, nextSteps: s?.nextSteps ?? [],
                                   transcript: h.transcript)
            if zoom.fileRecording(note) { written += 1 }
            heard.removeValue(forKey: key)
            done.insert(key)
            save()
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Claude couldn't write up your recordings just now. Lens will try again later."
        }
    }

    // MARK: Finding recordings

    struct Recording: Sendable {
        let key: String
        let title: String
        let date: Date
        let file: URL
    }

    /// One recording per Zoom recording folder ("2026-10-14 15.03.22 Riverbend check-in"), using its audio
    /// file, or the video when there's only that. Looks up to two folders deep.
    nonisolated static func find(in root: URL) -> [Recording] {
        var out: [Recording] = []
        let fm = FileManager.default
        func isDir(_ u: URL) -> Bool { (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        func size(_ u: URL) -> Int { (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
        func look(_ dir: URL, depth: Int) {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .creationDateKey],
                                                          options: [.skipsHiddenFiles]) else { return }
            let files = items.filter { !isDir($0) }
            let name = dir.lastPathComponent
            if let parsed = zoomName(name) {
                let audio = files.filter { $0.pathExtension.lowercased() == "m4a" }
                let video = files.filter { ["mp4", "mov"].contains($0.pathExtension.lowercased()) }
                if let pick = audio.max(by: { size($0) < size($1) }) ?? video.max(by: { size($0) < size($1) }) {
                    out.append(Recording(key: "mac:" + name, title: parsed.title, date: parsed.date, file: pick))
                }
                return   // its "Audio Record" folder (one file per person) is the same call
            }
            if depth < 2 { for d in items where isDir(d) { look(d, depth: depth + 1) } }
        }
        look(root, depth: 0)
        return out
    }

    /// "2026-10-14 15.03.22 Riverbend check-in 81234567890" → the date and "Riverbend check-in".
    nonisolated static func zoomName(_ folder: String) -> (date: Date, title: String)? {
        let pattern = "^(\\d{4})-(\\d{2})-(\\d{2}) (\\d{2})\\.(\\d{2})\\.(\\d{2}) (.+)$"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let m = regex.firstMatch(in: folder, range: NSRange(folder.startIndex..., in: folder)) else { return nil }
        func part(_ i: Int) -> String { Range(m.range(at: i), in: folder).map { String(folder[$0]) } ?? "" }
        var c = DateComponents()
        c.year = Int(part(1)); c.month = Int(part(2)); c.day = Int(part(3))
        c.hour = Int(part(4)); c.minute = Int(part(5)); c.second = Int(part(6))
        guard let date = Calendar.current.date(from: c) else { return nil }
        let title = part(7)
            .replacingOccurrences(of: "\\s+\\d{9,11}$", with: "", options: .regularExpression)   // the meeting ID Zoom adds
            .replacingOccurrences(of: "[_\\s]+", with: " ", options: .regularExpression)   // Zoom swaps ":" and "|" for "_"
            .trimmingCharacters(in: .whitespaces)
        return (date, title.isEmpty ? "Zoom call" : title)
    }

    // MARK: Saving (mac_recordings.json)

    private struct Heard: Codable {
        var title: String
        var date: Date
        var link: String
        var transcript: String
    }

    private struct Saved: Codable {
        var done: [String]?
        var heard: [String: Heard]?
        var written: Int?
    }

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: DealStore.url("mac_recordings.json")),
              let saved = try? decoder.decode(Saved.self, from: data) else { return }
        done = Set(saved.done ?? [])
        heard = saved.heard ?? [:]
        written = saved.written ?? 0
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .prettyPrinted
        let saved = Saved(done: Array(done), heard: heard, written: written)
        if let data = try? encoder.encode(saved) { try? data.write(to: DealStore.url("mac_recordings.json"), options: .atomic) }
    }
}

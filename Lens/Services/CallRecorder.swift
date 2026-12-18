import Foundation
import AVFoundation
import Speech
import ScreenCaptureKit
import CoreMedia

/// Emma's own call notetaker. Record call (on a project, a person, or from Ask Lens) records the Mac's microphone,
/// and for a call on this Mac (Zoom, Meet, Teams) the computer's sound too, so both sides are heard. A small floating
/// bar shows the time and the words as they come. When she taps Stop, Lens writes the whole transcript on this Mac
/// (Apple speech recognition, on the Mac), asks Claude for the summaries and action items, and files the call as a
/// meeting note on the project, where Ask Lens reads it. Suggested updates wait for her Add.
///
/// The recordings stay in Application Support/Lens/Calls. They're deleted once the transcript is written unless
/// she turned on Keep call recordings in Settings (or the transcript couldn't be written).
@MainActor
final class CallRecorder: ObservableObject {
    static let shared = CallRecorder()

    enum Phase: Equatable { case idle, recording, paused, writing }

    /// The two ways a call can happen.
    enum Kind: String {
        /// Her phone on speaker next to the Mac: the microphone hears both sides.
        case phone
        /// Zoom, Meet or Teams on this Mac: her microphone plus the computer's sound.
        case onThisMac
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var kind: Kind = .phone
    @Published private(set) var projectID: UUID?
    @Published private(set) var personID: UUID?
    /// Who the call is with, for the bar and the note's title ("Riverbend Land Trust").
    @Published private(set) var with = ""
    @Published private(set) var startedAt: Date?
    /// The last words heard on the microphone, for a glance.
    @Published private(set) var live = ""
    /// The computer's sound is being recorded too.
    @Published private(set) var hearingComputer = false
    /// While writing up: "Writing the transcript… 40%".
    @Published private(set) var progress = ""
    @Published var problem: String?
    /// A call that was just written up, with what Lens suggests from it. Shown until she closes it.
    @Published var finished: FinishedCall?

    /// Keep the audio once the transcript is written. Off: the recording is deleted (the transcript always stays).
    static var keepAudio: Bool {
        get { UserDefaults.standard.bool(forKey: "calls.keepAudio") }
        set { UserDefaults.standard.set(newValue, forKey: "calls.keepAudio") }
    }

    var isActive: Bool { phase != .idle }

    private weak var projects: ProjectStore?
    private weak var deals: DealStore?
    private weak var zoom: ZoomNotes?
    private weak var ai: LensAI?
    private weak var people: PeopleStore?

    private let engine = AVAudioEngine()
    private var mic: TrackWriter?
    private var computer: TrackWriter?
    private var system: SystemAudio?
    private var caption: LiveCaption?
    private var folder: URL?
    private var pausedAt: Date?
    private var pausedTotal: TimeInterval = 0

    func attach(projects: ProjectStore, deals: DealStore, zoom: ZoomNotes, ai: LensAI, people: PeopleStore) {
        self.projects = projects
        self.deals = deals
        self.zoom = zoom
        self.ai = ai
        self.people = people
    }

    /// Seconds recorded so far, leaving out pauses.
    func elapsed(at now: Date = Date()) -> TimeInterval {
        guard let startedAt else { return 0 }
        let pausedNow = pausedAt.map { now.timeIntervalSince($0) } ?? 0
        return max(0, now.timeIntervalSince(startedAt) - pausedTotal - pausedNow)
    }

    // MARK: Start, pause, stop

    /// Starts recording a call on a project or with a person (or neither: it goes to Not placed).
    func start(kind: Kind, projectID: UUID? = nil, personID: UUID? = nil) async {
        guard phase == .idle else { return }
        problem = nil
        guard await Self.allowed() else {
            problem = "Lens needs the microphone and speech recognition to record a call. Turn them on in System Settings > Privacy & Security, then try again."
            RecorderPanel.show()
            return
        }
        let project = projects?.project(id: projectID)
        let person = people?.person(id: personID)
        // A call with someone who's on just one open project goes on that project.
        var pid = project?.id
        if pid == nil, let person, let people {
            let open = people.projects(for: person).filter { $0.stage != .archived }
            if open.count == 1 { pid = open[0].id }
        }
        self.projectID = pid
        self.personID = person?.id
        self.kind = kind
        with = person?.name ?? project.map { $0.client.isEmpty ? $0.name : $0.client } ?? projects?.project(id: pid)?.client ?? ""

        let id = UUID().uuidString
        let folder = DealStore.url("Calls").appendingPathComponent(id, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        self.folder = folder
        let began = Date()
        let mic = TrackWriter(url: folder.appendingPathComponent("microphone.m4a"), began: began)
        self.mic = mic
        let caption = LiveCaption { [weak self] words in self?.live = words }
        self.caption = caption

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            if let mono = mic.append(buffer) { caption.append(mono) }
        }
        do {
            engine.prepare()
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            problem = "Couldn't use the microphone. Check that one is connected, then try again."
            RecorderPanel.show()
            cleanUp(deleteFolder: true)
            return
        }
        startedAt = began
        pausedAt = nil
        pausedTotal = 0
        live = ""
        phase = .recording
        caption.start()
        RecorderPanel.show()

        if kind == .onThisMac {
            let computer = TrackWriter(url: folder.appendingPathComponent("computer.m4a"), began: began)
            let system = SystemAudio(writer: computer)
            do {
                try await system.start()
                self.computer = computer
                self.system = system
                hearingComputer = true
            } catch {
                hearingComputer = false
                problem = "Lens is only hearing your microphone. To hear the other side too, allow Lens under System Settings > Privacy & Security > Screen & System Audio Recording, then start again."
            }
        }
    }

    func pause() {
        guard phase == .recording else { return }
        pausedAt = Date()
        mic?.setPaused(true)
        computer?.setPaused(true)
        caption?.paused = true
        phase = .paused
    }

    func resume() {
        guard phase == .paused else { return }
        if let pausedAt { pausedTotal += Date().timeIntervalSince(pausedAt) }
        pausedAt = nil
        mic?.setPaused(false)
        computer?.setPaused(false)
        caption?.paused = false
        phase = .recording
    }

    /// Throws the recording away: nothing is saved.
    func discard() {
        guard phase == .recording || phase == .paused else { return }
        stopAudio()
        cleanUp(deleteFolder: true)
        phase = .idle
        RecorderPanel.hide()
    }

    /// Stops and writes up the call: transcript, summaries, then the note on the project.
    func stop() {
        guard phase == .recording || phase == .paused else { return }
        if let pausedAt { pausedTotal += Date().timeIntervalSince(pausedAt) }
        pausedAt = nil
        let seconds = elapsed()
        stopAudio()
        phase = .writing
        progress = "Writing the transcript…"
        let tracks = [mic, computer].compactMap { $0 }
        let labelled = tracks.count > 1
        Task { await writeUp(tracks: tracks, labelled: labelled, seconds: seconds) }
    }

    private func stopAudio() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        caption?.stop()
        mic?.close()
        computer?.close()
        let system = self.system
        Task { await system?.stop() }
        self.system = nil
        hearingComputer = false
    }

    private func cleanUp(deleteFolder: Bool) {
        if deleteFolder, let folder { try? FileManager.default.removeItem(at: folder) }
        mic = nil
        computer = nil
        caption = nil
        folder = nil
        startedAt = nil
        live = ""
        progress = ""
    }

    // MARK: Writing up

    private func writeUp(tracks: [TrackWriter], labelled: Bool, seconds: TimeInterval) async {
        let began = startedAt ?? Date()
        let pid = projectID
        let minutes = max(1, Int((seconds / 60).rounded()))

        // Every word, on this Mac.
        var lines: [Utterance] = []
        var transcribed = true
        for (i, track) in tracks.enumerated() {
            guard let offset = track.startOffset else { continue }
            let speaker = labelled ? (i == 0 ? "You" : "Them") : ""
            let base = i * 100 / max(tracks.count, 1)
            let share = 100 / max(tracks.count, 1)
            let result = await Transcriber.transcribe(track.url, offset: offset, speaker: speaker) { [weak self] part in
                Task { @MainActor in self?.progress = "Writing the transcript… \(base + Int(part * Double(share)))%" }
            }
            if let result { lines += result } else { transcribed = false }
        }
        if labelled { lines = Transcriber.dropEchoes(lines) }
        lines.sort { $0.start < $1.start }
        let transcript = Transcriber.format(lines, labelled: labelled)

        // The summaries, from Claude.
        let project = projects?.project(id: pid)
        let title = with.isEmpty ? "Recorded call" : "Call with \(with)"
        var writeUp: CallWriteUp?
        var note = MeetingNote(id: "lens:" + UUID().uuidString, title: title, date: began, summary: "", link: "")
        note.source = "lens"
        note.minutes = minutes
        note.transcript = transcript.isEmpty ? nil : transcript
        if !transcript.isEmpty, let ai, ai.hasKey {
            progress = "Writing the summary…"
            writeUp = try? await ai.writeUpCall(transcript: transcript, title: title, context: Self.context(project))
        }
        if let w = writeUp {
            note.summary = w.short
            note.overview = w.short
            note.sections = w.sections
            note.nextSteps = w.actionItems
            note.people = w.people.isEmpty ? nil : w.people
            note.whatsNext = w.whatsNext.isEmpty ? nil : w.whatsNext
        } else if transcript.isEmpty {
            note.summary = transcribed
                ? "Lens didn't hear any words on this call."
                : "Lens couldn't write the transcript on this Mac. The recording is kept so nothing is lost."
        } else {
            note.summary = (ai?.hasKey ?? false)
                ? "The summary didn't come through. The full transcript is below."
                : "Connect Claude in Log-ins and Lens writes a summary of calls like this one. The full transcript is below."
        }

        // The recording: kept when she asked, or when the transcript couldn't be written.
        let keep = Self.keepAudio || (transcript.isEmpty && !transcribed)
        if keep {
            note.audioPaths = tracks.filter { $0.startOffset != nil }.map(\.url.path)
            cleanUp(deleteFolder: false)
        } else {
            cleanUp(deleteFolder: true)
        }

        // Onto the project (and its quote), or Not placed when she didn't pick one.
        zoom?.addRecorded(note, projectID: pid)
        let placed = projects?.project(id: pid)
        finished = FinishedCall(note: note, projectID: placed?.id, projectName: placed?.name,
                                suggestions: writeUp?.suggestions ?? [], email: writeUp?.email.map { RecapEmail(subject: $0.subject, body: $0.body) },
                                to: Self.clientEmail(placed))
        phase = .idle
        progress = ""
        RecorderPanel.hide()
    }

    /// What Claude needs to know about the project so it doesn't suggest what's already there.
    private static func context(_ p: Project?) -> String {
        guard let p else { return "No project was picked for this call." }
        var parts = ["Project: \(p.name)", "Client: \(p.client)", "Step: \(p.stage.label)"]
        if let price = p.price { parts.append("Price: \(Money.string(price))") }
        let dates = p.dates.map { "\($0.title) \($0.date.formatted(.iso8601.year().month().day()))" }
        if !dates.isEmpty { parts.append("Key dates already set: " + dates.joined(separator: "; ")) }
        let things = p.deliverables?.map(\.name) ?? []
        if !things.isEmpty { parts.append("Deliverables already listed: " + things.joined(separator: "; ")) }
        let people = (p.people ?? []).map { $0.role.isEmpty ? $0.name : "\($0.name) (\($0.role))" }
        if !people.isEmpty { parts.append("People on the project: " + people.joined(separator: ", ")) }
        return parts.joined(separator: "\n")
    }

    private static func clientEmail(_ p: Project?) -> String {
        guard let p else { return "" }
        let people = p.people ?? []
        return (people.first { $0.role == "Client" && $0.email.contains("@") } ?? people.first { $0.email.contains("@") })?.email ?? ""
    }

    // MARK: Using what Lens suggests

    /// Puts one suggestion on the project. Returns how to undo it.
    func apply(_ s: CallSuggestion, to projectID: UUID) -> (() -> Void)? {
        guard let projects, let before = projects.project(id: projectID) else { return nil }
        var p = before
        switch s.kind {
        case .keyDate(let k):
            p.setKeyDates((p.keyDates ?? []) + [k])
        case .deliverable(let d):
            p.deliverables = (p.deliverables ?? []) + [d]
        case .followUp(let date, let note):
            var k = KeyDate(kind: .other, date: date, label: "Follow up")
            if !note.isEmpty { k.note = note }
            k.source = "call"
            p.setKeyDates((p.keyDates ?? []) + [k])
        case .price(let price):
            p.price = price
            p.events.append(ProjectEvent(text: "Price changed to \(Money.string(price)) after a call"))
        case .scope(let text):
            p.events.append(ProjectEvent(text: "Scope changed on a call: \(text)"))
        }
        projects.update(p)
        return { [weak projects] in
            guard let projects, var now = projects.project(id: projectID) else { return }
            switch s.kind {
            case .keyDate, .followUp:
                now.setKeyDates(before.keyDates ?? [])
            case .deliverable(let d):
                now.deliverables = (now.deliverables ?? []).filter { $0.id != d.id }
            case .price:
                now.price = before.price
                now.events = before.events
            case .scope:
                now.events = before.events
            }
            projects.update(now)
        }
    }

    // MARK: Permission

    private static func allowed() async -> Bool {
        let speech = await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        guard speech else { return false }
        return await AVCaptureDevice.requestAccess(for: .audio)
    }
}

/// A call that was just written up, shown once so she can use what Lens suggests.
struct FinishedCall: Identifiable {
    let id = UUID()
    let note: MeetingNote
    let projectID: UUID?
    let projectName: String?
    let suggestions: [CallSuggestion]
    let email: RecapEmail?
    /// The client's address, for the recap email.
    let to: String
}

struct RecapEmail: Hashable {
    var subject: String
    var body: String
}

// MARK: - Recording one side to a file

/// Writes one side of the call (the microphone, or the computer's sound) to a small audio file, as mono speech
/// quality. Sound arrives on its own thread, so everything is under a lock.
final class TrackWriter: @unchecked Sendable {
    static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!

    /// Where the sound goes. Starts as a small .m4a; if this Mac can't write that, plain .caf instead.
    private(set) var url: URL
    private let began: Date
    private var closed = false
    private let lock = NSLock()
    private var file: AVAudioFile?
    private var converter: AVAudioConverter?
    private var paused = false
    private var pauseStart: Date?
    private var pausedTotal: TimeInterval = 0
    private var _startOffset: TimeInterval?

    init(url: URL, began: Date) {
        self.url = url
        self.began = began
    }

    /// Seconds into the call (leaving out pauses) when this side's first sound arrived. Nil when nothing was heard.
    var startOffset: TimeInterval? { lock.lock(); defer { lock.unlock() }; return _startOffset }

    func setPaused(_ on: Bool) {
        lock.lock(); defer { lock.unlock() }
        guard on != paused else { return }
        paused = on
        if on { pauseStart = Date() } else if let pauseStart { pausedTotal += Date().timeIntervalSince(pauseStart); self.pauseStart = nil }
    }

    /// Writes the sound and hands back the speech-quality copy (nil while paused).
    @discardableResult
    func append(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        lock.lock(); defer { lock.unlock() }
        guard !paused, !closed, buffer.frameLength > 0, let mono = convert(buffer) else { return nil }
        if file == nil {
            let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16000,
                                           AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32000]
            file = try? AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            if file == nil {
                url = url.deletingPathExtension().appendingPathExtension("caf")
                file = try? AVAudioFile(forWriting: url, settings: Self.format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            }
            guard file != nil else { closed = true; return mono }
            _startOffset = max(0, Date().timeIntervalSince(began) - pausedTotal)
        }
        try? file?.write(from: mono)
        return mono
    }

    /// Finishes the file. Sound arriving after this is ignored.
    func close() {
        lock.lock(); defer { lock.unlock() }
        closed = true
        file = nil
    }

    private func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if converter == nil || converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: Self.format)
            converter?.downmix = true
        }
        guard let converter else { return nil }
        let ratio = Self.format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: capacity) else { return nil }
        var given = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, state in
            if given { state.pointee = .noDataNow; return nil }
            given = true
            state.pointee = .haveData
            return buffer
        }
        guard status != .error, out.frameLength > 0 else { return nil }
        return out
    }
}

// MARK: - The computer's sound

/// The sound coming out of the Mac (the other people on a Zoom, Meet or Teams call), through ScreenCaptureKit.
/// macOS asks once to allow it. Lens's own sounds are left out, and no picture is kept.
final class SystemAudio: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let writer: TrackWriter
    private var stream: SCStream?
    private let queue = DispatchQueue(label: "lens.callrecorder.system")

    init(writer: TrackWriter) { self.writer = writer }

    func start() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first else { throw CocoaError(.featureUnsupported) }
        let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48000
        config.channelCount = 2
        // Only the sound is wanted: the smallest picture, as rarely as allowed.
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        config.queueDepth = 3
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        self.stream = stream
    }

    func stop() async {
        try? await stream?.stopCapture()
        stream = nil
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid, let buffer = Self.pcm(sampleBuffer) else { return }
        writer.append(buffer)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {}

    /// The sample buffer's sound as a buffer AVFoundation can convert.
    private static func pcm(_ sample: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let description = sample.formatDescription,
              var asbd = description.audioStreamBasicDescription,
              let format = AVAudioFormat(streamDescription: &asbd) else { return nil }
        let frames = AVAudioFrameCount(sample.numSamples)
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList)
        return status == noErr ? buffer : nil
    }
}

// MARK: - Live words

/// The words on the microphone as they're spoken, for the floating bar. Apple's recognizer ends a session after a
/// pause or about a minute, so a new one starts quietly; only the latest words are shown. The full transcript is
/// written from the recording afterwards, so nothing here needs to be perfect.
final class LiveCaption: @unchecked Sendable {
    private let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var running = false
    private var kept = ""
    private let onWords: @MainActor (String) -> Void
    var paused = false

    init(onWords: @escaping @MainActor (String) -> Void) { self.onWords = onWords }

    func start() {
        lock.lock(); running = true; lock.unlock()
        begin()
    }

    func stop() {
        lock.lock()
        running = false
        let request = self.request, task = self.task
        self.request = nil
        self.task = nil
        lock.unlock()
        request?.endAudio()
        task?.cancel()
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard !paused else { return }
        lock.lock(); let request = self.request; lock.unlock()
        request?.append(buffer)
    }

    private func begin() {
        guard let recognizer, recognizer.isAvailable else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        // On this Mac only: the call's words don't leave it.
        guard recognizer.supportsOnDeviceRecognition else { return }
        request.requiresOnDeviceRecognition = true
        lock.lock()
        guard running else { lock.unlock(); return }
        self.request = request
        lock.unlock()
        let task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self else { return }
            if let words = result?.bestTranscription.formattedString {
                let shown = String((self.kept + " " + words).trimmingCharacters(in: .whitespaces).suffix(220))
                let onWords = self.onWords
                Task { @MainActor in onWords(shown) }
            }
            if error != nil || result?.isFinal == true {
                if let words = result?.bestTranscription.formattedString, !words.isEmpty {
                    self.kept = String((self.kept + " " + words).suffix(220))
                }
                self.lock.lock()
                let again = self.running && self.request === request
                self.lock.unlock()
                if again {
                    DispatchQueue.main.asyncAfter(deadline: .now() + (error != nil ? 0.5 : 0)) { self.begin() }
                }
            }
        }
        lock.lock(); self.task = task; lock.unlock()
    }
}

// MARK: - The full transcript

/// One stretch of speech: when it started (seconds into the call), who, and what was said.
struct Utterance {
    var start: TimeInterval
    var speaker: String
    var text: String
}

/// Writes the transcript from a recording on this Mac, in short pieces (Apple's recognizer works best on
/// a minute or less), keeping when each stretch of speech started so the two sides can be put in order.
enum Transcriber {
    private static let piece: TimeInterval = 50

    static func transcribe(_ url: URL, offset: TimeInterval, speaker: String,
                           progress: @escaping (Double) -> Void) async -> [Utterance]? {
        guard let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.supportsOnDeviceRecognition,
              let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        let total = file.length
        let step = AVAudioFramePosition(piece * format.sampleRate)
        var out: [Utterance] = []
        var position: AVAudioFramePosition = 0
        while position < total {
            let count = AVAudioFrameCount(min(step, total - position))
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { return nil }
            file.framePosition = position
            do { try file.read(into: buffer, frameCount: count) } catch { return out.isEmpty ? nil : out }
            let at = offset + Double(position) / format.sampleRate
            let segments = await recognize(buffer, with: recognizer)
            out += group(segments, at: at, speaker: speaker)
            position += AVAudioFramePosition(count)
            progress(Double(position) / Double(max(total, 1)))
        }
        return out
    }

    /// The words in one piece, each with when it was said.
    private static func recognize(_ buffer: AVAudioPCMBuffer, with recognizer: SFSpeechRecognizer) async -> [SFTranscriptionSegment] {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        request.requiresOnDeviceRecognition = true
        request.taskHint = .dictation
        request.append(buffer)
        request.endAudio()
        final class Once: @unchecked Sendable {
            let lock = NSLock()
            var done = false
            func first() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
        }
        let once = Once()
        return await withCheckedContinuation { (c: CheckedContinuation<[SFTranscriptionSegment], Never>) in
            let task = recognizer.recognitionTask(with: request) { result, error in
                if let result, result.isFinal {
                    if once.first() { c.resume(returning: result.bestTranscription.segments) }
                } else if error != nil {
                    if once.first() { c.resume(returning: result?.bestTranscription.segments ?? []) }
                }
            }
            // A recognizer that never answers mustn't hold up the call's notes.
            DispatchQueue.main.asyncAfter(deadline: .now() + 120) {
                if once.first() { task.cancel(); c.resume(returning: []) }
            }
        }
    }

    /// Words grouped into stretches of speech: a new line after a pause.
    private static func group(_ segments: [SFTranscriptionSegment], at: TimeInterval, speaker: String) -> [Utterance] {
        var out: [Utterance] = []
        var lastEnd: TimeInterval = -10
        for s in segments {
            let word = s.substring.trimmingCharacters(in: .whitespaces)
            guard !word.isEmpty else { continue }
            if s.timestamp - lastEnd > 1.5 || out.isEmpty || out[out.count - 1].text.count > 600 {
                out.append(Utterance(start: at + s.timestamp, speaker: speaker, text: word))
            } else {
                out[out.count - 1].text += " " + word
            }
            lastEnd = s.timestamp + s.duration
        }
        return out
    }

    /// On a call through speakers, the microphone also hears the other side. Those lines are dropped from "You"
    /// when the same words were heard from the computer at the same time.
    static func dropEchoes(_ lines: [Utterance]) -> [Utterance] {
        let them = lines.filter { $0.speaker == "Them" }
        func words(_ s: String) -> Set<String> {
            Set(s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count > 2 })
        }
        return lines.filter { line in
            guard line.speaker == "You" else { return true }
            let mine = words(line.text)
            guard mine.count >= 2 else { return true }
            let near = them.filter { abs($0.start - line.start) < 20 }.reduce(into: Set<String>()) { $0.formUnion(words($1.text)) }
            return Double(mine.intersection(near).count) / Double(mine.count) < 0.6
        }
    }

    /// "[03:12] Them: Could we do two days in March?"
    static func format(_ lines: [Utterance], labelled: Bool) -> String {
        lines.map { line in
            let t = Int(line.start)
            let stamp = t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%02d:%02d", t / 60, t % 60)
            return "[\(stamp)] " + (labelled && !line.speaker.isEmpty ? "\(line.speaker): " : "") + line.text
        }
        .joined(separator: "\n")
    }
}

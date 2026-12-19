import Foundation
import AVFoundation
import Speech

/// Talk instead of type. Listens on the Mac's microphone and turns speech into text as you go.
/// Uses Apple's speech recognition, on this Mac when it can, so nothing is sent to Lens's servers.
///
/// Apple's recognizer works in sessions: it ends one after a long pause or about a minute, and on some
/// Macs it quietly starts its words over after a pause without saying so. Lens keeps every word: what was
/// heard before a restart is kept in `kept`, only the live session's words change as they are refined,
/// and a new session starts in the background until she taps stop (or sends).
@MainActor
final class VoiceInput: ObservableObject {
    /// Ask Lens's microphone. One for the whole app, so it keeps listening on every page until she stops it.
    static let askLens = VoiceInput()

    @Published private(set) var listening = false
    @Published private(set) var text = ""
    @Published var problem: String?

    private let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let engine = AVAudioEngine()
    private let feed = AudioFeed()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    /// Words from earlier sessions, already final.
    private var kept = ""
    /// The live session's words, which can still change.
    private var live = ""
    /// True while she wants the mic on. Sessions that end on their own are restarted while this is set.
    private var wanted = false
    /// Sessions in a row that ended without hearing anything, so a broken recognizer can't loop forever.
    private var emptyRestarts = 0

    func toggle() {
        if listening { stop() } else { Task { await start() } }
    }

    func start() async {
        problem = nil
        guard await Self.allowed() else {
            problem = "Lens needs the microphone and speech recognition. Turn them on in System Settings > Privacy & Security, then try again."
            return
        }
        guard let recognizer, recognizer.isAvailable else {
            problem = "Speech recognition isn't available right now. Try again in a moment."
            return
        }
        kept = ""
        live = ""
        text = ""
        emptyRestarts = 0

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.removeTap(onBus: 0)
        let feed = self.feed
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            feed.append(buffer)
        }
        do {
            engine.prepare()
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            problem = "Couldn't use the microphone. Check that one is connected."
            return
        }
        wanted = true
        listening = true
        beginSession()
    }

    /// Stop listening. The last few words may still arrive a moment later.
    func stop() {
        guard listening else { return }
        wanted = false
        stopAudio()
        request?.endAudio()
    }

    /// Stop and throw away anything still coming (used when the message is sent).
    func cancel() {
        wanted = false
        task?.cancel()
        finish()
    }

    // MARK: Sessions

    private func beginSession() {
        guard wanted, let recognizer else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        self.request = request
        feed.request = request
        live = ""
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let words = result?.bestTranscription.formattedString
            let done = error != nil || result?.isFinal == true
            Task { @MainActor in
                guard let self, self.request === request else { return }
                if let words { self.heard(words) }
                if done { self.sessionEnded() }
            }
        }
    }

    /// A new guess for the live session. If the recognizer has started over without ending the session,
    /// the words so far are kept and the new ones go after them.
    private func heard(_ words: String) {
        if Self.startedOver(from: live, to: words) { keepLive() }
        live = words
        if !words.isEmpty { emptyRestarts = 0 }
        publish()
    }

    private func sessionEnded() {
        let heardSomething = !live.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        keepLive()
        publish()
        request = nil
        task = nil
        feed.request = nil
        guard wanted else { finish(); return }
        emptyRestarts = heardSomething ? 0 : emptyRestarts + 1
        if emptyRestarts > 20 {
            wanted = false
            finish()
            problem = "Lens stopped listening because it couldn't hear anything. Tap the microphone to try again."
            return
        }
        // Quietly start the next session; the microphone never stopped. If the last one heard nothing,
        // wait a moment first so a recognizer that keeps failing doesn't spin.
        if heardSomething { beginSession(); return }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard let self, self.wanted, self.request == nil else { return }
            self.beginSession()
        }
    }

    private func keepLive() {
        let words = live.trimmingCharacters(in: .whitespacesAndNewlines)
        live = ""
        guard !words.isEmpty else { return }
        kept = kept.isEmpty ? words : kept + " " + words
    }

    private func publish() {
        let current = live.trimmingCharacters(in: .whitespacesAndNewlines)
        text = kept.isEmpty ? current : current.isEmpty ? kept : kept + " " + current
    }

    /// True when `new` looks like the start of a fresh stretch of speech rather than a better guess at `old`.
    /// A better guess keeps roughly the same beginning and length; a fresh start is shorter and begins differently,
    /// or is much shorter than what came before.
    nonisolated static func startedOver(from old: String, to new: String) -> Bool {
        let oldWords = words(old), newWords = words(new)
        guard !oldWords.isEmpty, !newWords.isEmpty, newWords.count < oldWords.count else { return false }
        if new.count * 2 < old.count && oldWords.count >= 4 { return true }
        // A better guess can drop or change a word near the start ("Um, so the…" to "So the…").
        return !oldWords.prefix(3).contains(newWords[0])
    }

    private nonisolated static func words(_ s: String) -> [String] {
        s.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    private func stopAudio() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        listening = false
    }

    private func finish() {
        stopAudio()
        request = nil
        task = nil
        feed.request = nil
    }

    private static func allowed() async -> Bool {
        let speech = await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        guard speech else { return false }
        return await AVCaptureDevice.requestAccess(for: .audio)
    }
}

/// Passes microphone sound to whichever recognition session is current. The microphone calls in on its own
/// thread, so the session is swapped under a lock.
private final class AudioFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var _request: SFSpeechAudioBufferRecognitionRequest?

    var request: SFSpeechAudioBufferRecognitionRequest? {
        get { lock.lock(); defer { lock.unlock() }; return _request }
        set { lock.lock(); _request = newValue; lock.unlock() }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        request?.append(buffer)
    }
}

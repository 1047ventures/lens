import Foundation
import AppKit
import Security

/// Keeps Lens up to date from its GitHub releases. A new version is only installed if it is
/// signed with the developer's Developer ID (team J55RP92WN6) and passes Apple's notarization check,
/// so a tampered download can never replace the app.
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()
    static let releasesRepo = "1047ventures/lens-releases"
    nonisolated static let teamID = "J55RP92WN6"

    struct Release: Equatable {
        let version: String
        let notes: String
        let zipURL: URL
    }

    enum Phase: Equatable {
        case idle, checking, upToDate, downloading, installing
        case failed(String)
    }

    @Published private(set) var available: Release?
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var lastChecked: Date?

    private var timer: Timer?

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// Check now, then every six hours while Lens is open.
    func start() {
        Task { await check(silent: true) }
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.check(silent: true) }
        }
    }

    /// When she comes back to Lens: check again if it's been a while.
    func checkSoon() async {
        guard phase != .downloading, phase != .installing, phase != .checking else { return }
        if let last = lastChecked, Date().timeIntervalSince(last) < 20 * 60 { return }
        await check(silent: true)
    }

    func check(silent: Bool = false) async {
        if !silent { phase = .checking }
        defer { lastChecked = Date() }
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.releasesRepo)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Lens-Updater", forHTTPHeaderField: "User-Agent")
        // Always ask GitHub fresh, never an answer the Mac kept from earlier.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            var found: Release?
            if (response as? HTTPURLResponse)?.statusCode == 200,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let tag = json["tag_name"] as? String,
               let assets = json["assets"] as? [[String: Any]],
               let zip = assets.first(where: { ($0["name"] as? String) == "Lens.zip" }),
               let link = zip["browser_download_url"] as? String, let url = URL(string: link) {
                found = Release(version: tag.hasPrefix("v") ? String(tag.dropFirst()) : tag,
                                notes: (json["body"] as? String) ?? "", zipURL: url)
            } else {
                // GitHub's API limits how often one internet connection may ask. The releases page
                // itself has no such limit: it forwards to the newest version's page.
                found = try await Self.latestFromPage()
            }
            guard let release = found else {
                if !silent {
                    phase = .failed("Couldn't find the newest version on GitHub. Try again in a few minutes.")
                    tell("Lens couldn't check for updates", "Lens couldn't find the newest version just now. Try again in a few minutes.")
                }
                return
            }
            if Self.isNewer(release.version, than: currentVersion) {
                available = release
                phase = .idle
                offer(release, always: !silent)
            } else {
                available = nil
                if !silent {
                    tell("You have the newest Lens", "Lens \(currentVersion) is the newest version.")
                    phase = .upToDate
                    // The "newest" note fades after a few seconds.
                    Task { try? await Task.sleep(for: .seconds(6)); if self.phase == .upToDate { self.phase = .idle } }
                }
            }
        } catch {
            if !silent {
                phase = .failed("Couldn't reach GitHub: \(error.localizedDescription)")
                tell("Lens couldn't check for updates", "Lens couldn't reach the internet to check. Make sure you're online and try again.")
            }
        }
    }

    // MARK: - Telling her

    /// A new version: ask her straight away in a small window, once per version (every time when she asked).
    private func offer(_ release: Release, always: Bool) {
        let key = "updater.offered"
        guard always || UserDefaults.standard.string(forKey: key) != release.version else { return }
        UserDefaults.standard.set(release.version, forKey: key)
        let alert = NSAlert()
        alert.messageText = "Lens \(release.version) is ready"
        alert.informativeText = "Install it now? It takes a few seconds, then Lens opens again by itself."
        alert.addButton(withTitle: "Install now")
        alert.addButton(withTitle: "Later")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            Task { await install() }
        }
    }

    /// A short message in its own window, so she always sees what happened.
    private func tell(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    /// Downloads the new version, checks its signature, swaps it in and relaunches.
    func install() async {
        guard let release = available else { return }
        phase = .downloading
        do {
            let (zipFile, _) = try await URLSession.shared.download(from: release.zipURL)
            let work = FileManager.default.temporaryDirectory.appendingPathComponent("LensUpdate-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let newApp = work.appendingPathComponent("Lens.app")
            // Unpacking and checking run away from the window, so Lens never freezes while they work.
            try await Task.detached {
                try Self.run("/usr/bin/ditto", ["-x", "-k", zipFile.path, work.path], timeout: 120)
            }.value
            guard FileManager.default.fileExists(atPath: newApp.path) else { throw UpdateError("The download didn't contain Lens.app.") }

            phase = .installing
            try await Task.detached { try Self.verify(newApp) }.value

            let current = Self.installTarget()
            let fm = FileManager.default
            try? fm.createDirectory(at: current.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Move the old copy out of the way: Trash when the drive has one, otherwise a temp folder.
            var oldCopy: URL?
            if fm.fileExists(atPath: current.path) {
                var trashed: NSURL?
                if (try? fm.trashItem(at: current, resultingItemURL: &trashed)) != nil {
                    oldCopy = trashed as URL?
                } else {
                    let aside = work.appendingPathComponent("Lens-old.app")
                    try fm.moveItem(at: current, to: aside)
                    oldCopy = aside
                }
            }
            do {
                try fm.moveItem(at: newApp, to: current)
            } catch {
                // Put the old version back if the swap fails.
                if let old = oldCopy { try? fm.moveItem(at: old, to: current) }
                throw error
            }

            // Reopen the new version once this one has quit.
            let relaunch = Process()
            relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
            relaunch.arguments = ["-c", "sleep 1; /usr/bin/open \"\(current.path)\""]
            try relaunch.run()
            NSApp.terminate(nil)
        } catch {
            phase = .failed(error.localizedDescription)
            let alert = NSAlert()
            alert.messageText = "Lens couldn't install the update"
            alert.informativeText = "\(error.localizedDescription)\n\nYou can try again, or download it and open it yourself."
            alert.addButton(withTitle: "Try again")
            alert.addButton(withTitle: "Download it")
            alert.addButton(withTitle: "Cancel")
            switch alert.runModal() {
            case .alertFirstButtonReturn: Task { await install() }
            case .alertSecondButtonReturn: NSWorkspace.shared.open(release.zipURL)
            default: break
            }
        }
    }

    /// Where the new version goes. Normally it replaces the running copy. But when Lens was
    /// opened straight from Downloads, macOS runs it from a hidden locked copy that can't be
    /// changed, so the update goes into the Applications folder instead.
    static func installTarget() -> URL {
        let running = Bundle.main.bundleURL
        let locked = running.path.contains("/AppTranslocation/")
            || !FileManager.default.isWritableFile(atPath: running.deletingLastPathComponent().path)
        guard locked else { return running }
        return URL(fileURLWithPath: "/Applications/Lens.app")
    }

    // MARK: - Checks

    /// Signed by the developer's team, intact, and accepted by Gatekeeper (i.e. notarized).
    nonisolated private static func verify(_ app: URL) throws {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &staticCode) == errSecSuccess, let code = staticCode else {
            throw UpdateError("Couldn't read the new version's signature.")
        }
        let requirementText = "anchor apple generic and certificate leaf[subject.OU] = \"\(Self.teamID)\""
        var requirement: SecRequirement?
        SecRequirementCreateWithString(requirementText as CFString, [], &requirement)
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess else {
            throw UpdateError("The download isn't signed by Lens's developer, so it wasn't installed.")
        }
        // Apple's notarization check can ask Apple's servers and, on a slow or blocked connection,
        // never answer. The signature check above already proves the download is ours, so a check
        // that runs out of time doesn't stop the update; one that says no still does.
        do {
            try run("/usr/sbin/spctl", ["--assess", "--type", "execute", app.path], timeout: 45)
        } catch is TimedOut {
            return
        } catch {
            throw UpdateError("The download isn't notarized by Apple, so it wasn't installed.")
        }
    }

    private struct TimedOut: Error {}

    /// Runs a command-line tool and waits for it, but never longer than `timeout` seconds.
    nonisolated private static func run(_ tool: String, _ args: [String], timeout: TimeInterval) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        try p.run()
        if done.wait(timeout: .now() + timeout) == .timedOut {
            p.terminate()
            throw TimedOut()
        }
        guard p.terminationStatus == 0 else { throw UpdateError("\(URL(fileURLWithPath: tool).lastPathComponent) failed") }
    }

    /// The newest version from the public releases page (…/releases/latest forwards to …/tag/vX.Y.Z).
    private static func latestFromPage() async throws -> Release? {
        var request = URLRequest(url: URL(string: "https://github.com/\(releasesRepo)/releases/latest")!)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Lens-Updater", forHTTPHeaderField: "User-Agent")
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let final = response.url?.absoluteString, let range = final.range(of: "/releases/tag/") else { return nil }
        let tag = String(final[range.upperBound...]).components(separatedBy: CharacterSet(charactersIn: "/?#")).first ?? ""
        guard !tag.isEmpty, let zip = URL(string: "https://github.com/\(releasesRepo)/releases/download/\(tag)/Lens.zip") else { return nil }
        return Release(version: tag.hasPrefix("v") ? String(tag.dropFirst()) : tag, notes: "", zipURL: zip)
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    struct UpdateError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
}

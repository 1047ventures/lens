import Foundation
import AppKit

/// Lens's memory of every drive the user owns, including her Mac, so she can see and search all of
/// them even when they're unplugged in a drawer. It keeps only a light list per drive (each
/// photo and video file's folder, name, size and date): no footage, no thumbnails.
struct CatalogDrive: Codable, Identifiable, Hashable {
    /// The volume's own ID, so a drive is recognised whatever port or name it has.
    var id: String
    /// What the user calls it.
    var name: String
    var isMac: Bool
    var total: Int64
    var free: Int64
    var lastSeen: Date
    var lastScanned: Date?
    var videoCount: Int
    var videoBytes: Int64
    var photoCount: Int
    var photoBytes: Int64
    var projectCount: Int
    /// "photos" for the Mac's Photos app; nil for a real drive.
    var source: String? = nil
    /// For a website brought in: the folder its photos were saved to.
    var basePath: String? = nil
    /// Where the drive was last plugged in ("/Volumes/Footage SSD"), so a project's footage folder
    /// can be matched to it while it sits in the drawer. Optional so older saved lists still load.
    var mountPath: String? = nil
    /// Where the drive is kept when it's unplugged ("Blue box, top shelf"), as she typed it.
    var whereItLives: String? = nil

    var isPhotos: Bool { source == "photos" }
    var isWebsite: Bool { source == "web" }
    var fractionUsed: Double { total > 0 ? Double(max(0, total - free)) / Double(total) : 0 }
}

/// How far Lens is with reading a drive, shown on its tile and at the top of the Library.
struct DriveRead: Equatable {
    enum Stage: Equatable { case listing, details, done, stopped }
    var stage: Stage
    var found = 0
    var done = 0
    var total = 0
    /// True when this read had files to list or read (so "Safe to unplug" is news worth showing).
    var didWork = false

    var busy: Bool { stage == .listing || stage == .details }

    var line: String {
        switch stage {
        case .listing: return found > 0 ? "Listing files: \(found.formatted()) found" : "Listing files…"
        case .details: return "Reading details: \(done.formatted()) of \(total.formatted())"
        case .done: return "Done. Safe to unplug."
        case .stopped: return "Unplugged partway. Lens picks up where it left off next time."
        }
    }
}

/// One folder that matched a search, with the files in it that matched.
struct CatalogHit: Identifiable {
    let driveID: String
    let folder: String          // relative to the drive
    let files: Int
    let bytes: Int64
    let sample: String          // one matching file name
    var id: String { driveID + "|" + folder }
}

/// One line of a drive's file list.
struct CatalogRow {
    /// The file's path on the drive (relative to the top of the drive).
    let path: String
    let size: Int64
    /// Modified time, in seconds. For the Photos app, when the photo was taken.
    let modified: Int
    let kind: CatalogKind
    /// The Photos app's own id for the item.
    let assetID: String?
}

enum CatalogKind: String {
    case video = "v", photo = "p", project = "j"

    static let photoExtensions: Set<String> = [
        "cr2", "cr3", "nef", "nrw", "arw", "srf", "sr2", "raf", "orf", "rw2", "pef", "dng", "3fr", "iiq",
        "jpg", "jpeg", "heic", "heif", "png", "tif", "tiff", "psd", "psb"
    ]
    static let projectExtensions: Set<String> = ["prproj", "lrcat", "aep"]

    static func of(_ ext: String) -> CatalogKind? {
        if FileScanner.videoExtensions.contains(ext) { return .video }
        if photoExtensions.contains(ext) { return .photo }
        if projectExtensions.contains(ext) { return .project }
        return nil
    }
}

/// Writes the light file lists while a scan walks a drive. Each drive's list is written to a
/// temporary file as it goes (nothing piles up in memory) and swapped in when the scan finishes.
final class CatalogWriter {
    final class Session {
        let drive: CatalogDrive
        let volumeRoot: String
        let handle: FileHandle
        let tempURL: URL
        var buffer = Data()
        var video = 0, photo = 0, project = 0
        var videoBytes: Int64 = 0, photoBytes: Int64 = 0

        init(drive: CatalogDrive, volumeRoot: String, handle: FileHandle, tempURL: URL) {
            self.drive = drive; self.volumeRoot = volumeRoot; self.handle = handle; self.tempURL = tempURL
        }
    }

    private var sessions: [String: Session] = [:]
    /// Told how many files have been listed so far, every few hundred.
    var onProgress: ((Int) -> Void)?
    private var listed = 0
    /// Only the Mac scan writes the Mac's list, so a footage folder on the Mac can't replace it.
    private let includeMac: Bool

    init(includeMac: Bool = false) { self.includeMac = includeMac }

    /// Starts (or continues) the list for the drive this folder lives on.
    func begin(root: URL) -> Session? {
        guard let info = DriveCatalog.volume(for: root), includeMac || !info.drive.isMac else { return nil }
        if let existing = sessions[info.drive.id] { return existing }
        let temp = DriveCatalog.folder.appendingPathComponent("\(info.drive.id).tsv.tmp")
        try? FileManager.default.createDirectory(at: DriveCatalog.folder, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: temp.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: temp) else { return nil }
        let session = Session(drive: info.drive, volumeRoot: info.root, handle: handle, tempURL: temp)
        sessions[info.drive.id] = session
        return session
    }

    func add(_ session: Session, path: String, size: Int64, modified: Date, kind: CatalogKind) {
        var rel = path.hasPrefix(session.volumeRoot) ? String(path.dropFirst(session.volumeRoot.count)) : path
        if rel.hasPrefix("/") { rel.removeFirst() }
        let clean = rel.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ")
        session.buffer.append(Data("\(clean)\t\(size)\t\(Int(modified.timeIntervalSince1970))\t\(kind.rawValue)\n".utf8))
        switch kind {
        case .video: session.video += 1; session.videoBytes += size
        case .photo: session.photo += 1; session.photoBytes += size
        case .project: session.project += 1
        }
        if session.buffer.count > 256 * 1024 { flush(session) }
        listed += 1
        if listed % 250 == 0 { onProgress?(listed) }
    }

    /// Throws the half-made lists away (the drive was pulled out mid-way), keeping the last full ones.
    func discard() {
        for session in sessions.values {
            try? session.handle.close()
            try? FileManager.default.removeItem(at: session.tempURL)
        }
        sessions.removeAll()
    }

    private func flush(_ session: Session) {
        try? session.handle.write(contentsOf: session.buffer)
        session.buffer.removeAll(keepingCapacity: true)
    }

    /// Swaps in the finished lists and returns each drive's updated summary.
    func finish() -> [CatalogDrive] {
        var result: [CatalogDrive] = []
        for session in sessions.values {
            flush(session)
            try? session.handle.close()
            let final = DriveCatalog.folder.appendingPathComponent("\(session.drive.id).tsv")
            _ = try? FileManager.default.replaceItemAt(final, withItemAt: session.tempURL)
            if !FileManager.default.fileExists(atPath: final.path) {
                try? FileManager.default.moveItem(at: session.tempURL, to: final)
            }
            var drive = session.drive
            drive.lastScanned = Date()
            drive.videoCount = session.video; drive.videoBytes = session.videoBytes
            drive.photoCount = session.photo; drive.photoBytes = session.photoBytes
            drive.projectCount = session.project
            result.append(drive)
        }
        sessions.removeAll()
        return result
    }
}

@MainActor
final class DriveCatalog: ObservableObject {
    static let shared = DriveCatalog()

    @Published private(set) var drives: [CatalogDrive] = []
    /// IDs of the drives plugged in right now, with where each is mounted.
    @Published private(set) var mounted: [String: URL] = [:]
    /// An outside drive that's plugged in but Lens hasn't met yet.
    @Published private(set) var newDrive: URL?
    @Published private(set) var macScanning = false
    @Published private(set) var photosReading = false
    /// Drives being read right now (or just finished), by drive ID.
    @Published private(set) var reading: [String: DriveRead] = [:]
    /// She said no to Photos access (it can be turned on in System Settings).
    @Published private(set) var photosRefused = PhotosLibrary.refused
    /// Called when a drive Lens already knows is plugged back in, so it can be read again.
    var onKnownDrivePlugged: ((URL) -> Void)?

    nonisolated static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Lens/Catalog", isDirectory: true)
    }
    private static var storeURL: URL { folder.appendingPathComponent("drives.json") }

    /// The folders on her Mac where shoots tend to pile up.
    nonisolated static var macFolders: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return ["Desktop", "Downloads", "Documents", "Movies", "Pictures"].map { home.appendingPathComponent($0) }
    }

    private var observers: [NSObjectProtocol] = []

    private init() {
        load()
        refreshMounted()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshMounted() }
            })
        }
    }

    var mac: CatalogDrive? { drives.first(where: \.isMac) }
    var photos: CatalogDrive? { drives.first(where: \.isPhotos) }
    var sites: [CatalogDrive] { drives.filter(\.isWebsite).sorted { $0.name < $1.name } }
    var outside: [CatalogDrive] { drives.filter { !$0.isMac && !$0.isPhotos && !$0.isWebsite }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
    func isPlugged(_ drive: CatalogDrive) -> Bool {
        if let base = drive.basePath { return FileManager.default.fileExists(atPath: base) }
        return drive.isMac || drive.isPhotos || mounted[drive.id] != nil
    }

    /// Reads the Photos app (asking permission the first time).
    func readPhotos() {
        guard !photosReading else { return }
        photosReading = true
        Task {
            if let drive = await PhotosLibrary.read() {
                merge([drive])
                Task.detached(priority: .utility) {
                    var facts = FileFacts.load(drive.id)
                    if await FileFacts.namePlaces(&facts) {
                        FileFacts.save(facts, driveID: drive.id)
                        await LibraryIndex.shared.factsChanged()
                    }
                }
            } else { photosRefused = true }
            photosReading = false
        }
    }

    // MARK: Drives coming and going

    func refreshMounted() {
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
        var found: [String: URL] = [:]
        var unknown: URL?
        for url in urls {
            guard let info = Self.volume(for: url), !info.drive.isMac, info.drive.id != PhotosLibrary.driveID else { continue }
            found[info.drive.id] = url
            if let i = drives.firstIndex(where: { $0.id == info.drive.id }) {
                drives[i].free = info.drive.free
                drives[i].total = info.drive.total
                drives[i].lastSeen = Date()
                drives[i].mountPath = url.path
            } else if Self.looksLikeHerDrive(url) {
                unknown = url
            }
        }
        let known = Set(drives.map(\.id))
        let arrived = found.filter { mounted[$0.key] == nil && known.contains($0.key) }
        mounted = found
        newDrive = unknown
        for url in arrived.values { onKnownDrivePlugged?(url) }
        save()
    }

    /// Big outside drives only: not the Mac, not an installer or a camera's tiny boot volume.
    private static func looksLikeHerDrive(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeIsReadOnlyKey, .volumeIsInternalKey])
        guard values?.volumeIsReadOnly != true, values?.volumeIsInternal != true else { return false }
        return (values?.volumeTotalCapacity ?? 0) > 60_000_000_000
    }

    func dismissNewDrive() { newDrive = nil }

    func setWhereItLives(_ id: String, _ text: String) {
        guard let i = drives.firstIndex(where: { $0.id == id }) else { return }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        drives[i].whereItLives = clean.isEmpty ? nil : text
        save()
    }

    func rename(_ id: String, to name: String) {
        guard let i = drives.firstIndex(where: { $0.id == id }) else { return }
        drives[i].name = name
        save()
    }

    func forget(_ id: String) {
        drives.removeAll { $0.id == id }
        try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent("\(id).tsv"))
        FileFacts.forget(id)
        save()
        LibraryIndex.shared.catalogChanged()
    }

    /// Takes in the summaries a scan produced. A drive's name is kept if the user already set one.
    func merge(_ updated: [CatalogDrive]) {
        for var drive in updated {
            if let i = drives.firstIndex(where: { $0.id == drive.id }) {
                drive.name = drives[i].name
                if drive.mountPath == nil { drive.mountPath = drives[i].mountPath }
                if drive.whereItLives == nil { drive.whereItLives = drives[i].whereItLives }
                drives[i] = drive
            } else {
                drives.append(drive)
            }
        }
        refreshMounted()
        save()
        LibraryIndex.shared.catalogChanged()
    }

    /// Reads a whole outside drive: first the list of its photos and videos, then when, where and
    /// on what camera each was taken. Read-only; nothing on the drive is moved or changed. Progress
    /// shows on the drive's tile and at the top of the Library until it says it's safe to unplug.
    func read(_ url: URL) {
        guard let info = Self.volume(for: url), !info.drive.isMac else { return }
        let id = info.drive.id
        guard reading[id]?.busy != true else { return }
        reading[id] = DriveRead(stage: .listing, didWork: true)
        let root = URL(fileURLWithPath: info.root)
        Task.detached(priority: .userInitiated) {
            let writer = CatalogWriter()
            writer.onProgress = { count in
                Task { @MainActor in DriveCatalog.shared.reading[id]?.found = count }
            }
            _ = FileScanner.scan(roots: [root], catalog: writer)
            // Pulled out mid-way: keep the last full list rather than half of one.
            guard FileManager.default.fileExists(atPath: root.path) else {
                writer.discard()
                await MainActor.run { DriveCatalog.shared.reading[id]?.stage = .stopped }
                return
            }
            let updated = writer.finish()
            await MainActor.run {
                DriveCatalog.shared.merge(updated)
                DriveCatalog.shared.reading[id]?.stage = .details
                DriveCatalog.shared.readFacts(for: updated)
            }
        }
    }

    /// Reads again every drive Lens already knows that's plugged in now (when Lens opens). Only new
    /// or changed files are read in full; a drive it hasn't met waits for her to add it.
    func readKnownPlugged() {
        let known = Set(outside.map(\.id))
        for (id, url) in mounted where known.contains(id) { read(url) }
    }

    /// Reads camera, date and place for each drive's photos and videos in the background, so the
    /// Library can sort by them. Files already read are skipped. If the drive is already being
    /// read, that read goes round again to pick up the newest list.
    func readFacts(for updated: [CatalogDrive]) {
        for drive in updated {
            guard let base = base(of: drive) else { continue }
            let id = drive.id
            // Her Mac has its own "Looking…"; progress is for the drives she plugs in and out.
            let shown = !drive.isMac && !drive.isPhotos && !drive.isWebsite
            Task.detached(priority: .utility) {
                await FileFacts.update(drive: drive, base: base, progress: { done, total in
                    guard shown else { return }
                    await MainActor.run {
                        let catalog = DriveCatalog.shared
                        // A new list is being made: wait for it rather than report on the old one.
                        if catalog.reading[id]?.stage == .listing { return }
                        var state = catalog.reading[id] ?? DriveRead(stage: .details)
                        if done < total { state.didWork = true }
                        state.stage = .details
                        state.done = done
                        state.total = total
                        catalog.reading[id] = state
                    }
                }, finished: { outcome in
                    guard shown else { return }
                    await MainActor.run {
                        let catalog = DriveCatalog.shared
                        if catalog.reading[id]?.stage == .listing { return }
                        var state = catalog.reading[id] ?? DriveRead(stage: .done)
                        state.stage = outcome == .done ? .done : .stopped
                        catalog.reading[id] = state
                    }
                })
            }
        }
    }

    /// The full path a drive's file list is relative to, if Lens knows it. For a drive in the drawer
    /// this is where it was last plugged in.
    func base(of drive: CatalogDrive) -> String? {
        if let base = drive.basePath { return base }
        if drive.isMac { return "/" }
        if drive.isPhotos { return nil }
        return mounted[drive.id]?.path ?? drive.mountPath ?? "/Volumes/\(drive.name)"
    }

    // MARK: Her Mac

    /// Reads the usual folders on her Mac into the catalog. Lists only; nothing is moved or changed.
    func scanMac() {
        guard !macScanning else { return }
        macScanning = true
        let roots = Self.macFolders.filter { FileManager.default.fileExists(atPath: $0.path) }
        Task.detached(priority: .utility) {
            let writer = CatalogWriter(includeMac: true)
            _ = FileScanner.scan(roots: roots, catalog: writer)
            let updated = writer.finish()
            await MainActor.run {
                DriveCatalog.shared.merge(updated)
                DriveCatalog.shared.macScanning = false
                DriveCatalog.shared.readFacts(for: updated)
            }
        }
    }

    /// Where a folder on a drive is right now, if that drive is plugged in.
    func location(of folder: String, on drive: CatalogDrive) -> URL? {
        let base: URL? = drive.basePath.map { URL(fileURLWithPath: $0) } ?? (drive.isMac ? URL(fileURLWithPath: "/") : mounted[drive.id])
        guard let base else { return nil }
        let url = folder.isEmpty ? base : base.appendingPathComponent(folder)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// The photos and videos Lens remembers in one folder, for when its drive is unplugged.
    nonisolated static func files(in folderPath: String, on drive: CatalogDrive) -> [FolderItem] {
        guard let text = try? String(contentsOf: folder.appendingPathComponent("\(drive.id).tsv"), encoding: .utf8) else { return [] }
        var items: [FolderItem] = []
        text.enumerateLines { line, _ in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count >= 4, let kind = CatalogKind(rawValue: String(parts[3])), kind != .project else { return }
            let path = String(parts[0])
            guard (path as NSString).deletingLastPathComponent == folderPath else { return }
            items.append(FolderItem(name: (path as NSString).lastPathComponent, size: Int64(parts[1]) ?? 0,
                                    modified: Date(timeIntervalSince1970: TimeInterval(Int(parts[2]) ?? 0)), kind: kind, url: nil,
                                    assetID: parts.count >= 5 ? String(parts[4]) : nil))
        }
        return items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Every folder on a drive that holds photos or video, with totals, read from Lens's memory.
    nonisolated static func folders(on drive: CatalogDrive) -> [DriveFolder] {
        guard let text = try? String(contentsOf: folder.appendingPathComponent("\(drive.id).tsv"), encoding: .utf8) else { return [] }
        var byPath: [String: DriveFolder] = [:]
        text.enumerateLines { line, _ in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count >= 4, let kind = CatalogKind(rawValue: String(parts[3])), kind != .project else { return }
            let path = (String(parts[0]) as NSString).deletingLastPathComponent
            let size = Int64(parts[1]) ?? 0
            let date = Date(timeIntervalSince1970: TimeInterval(Int(parts[2]) ?? 0))
            var f = byPath[path] ?? DriveFolder(path: path)
            if kind == .video { f.videos += 1; f.videoBytes += size } else { f.photos += 1; f.photoBytes += size }
            if date > f.newest { f.newest = date }
            byPath[path] = f
        }
        return Array(byPath.values)
    }

    /// Every line of a drive's file list.
    nonisolated static func rows(on drive: CatalogDrive) -> [CatalogRow] {
        guard let text = try? String(contentsOf: folder.appendingPathComponent("\(drive.id).tsv"), encoding: .utf8) else { return [] }
        var rows: [CatalogRow] = []
        text.enumerateLines { line, _ in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count >= 4, let kind = CatalogKind(rawValue: String(parts[3])) else { return }
            rows.append(CatalogRow(path: String(parts[0]), size: Int64(parts[1]) ?? 0, modified: Int(parts[2]) ?? 0,
                                   kind: kind, assetID: parts.count >= 5 ? String(parts[4]) : nil))
        }
        return rows
    }

    // MARK: Search

    /// Finds folders and files whose path contains every word typed, on every drive, plugged in
    /// or not. Results are grouped by folder so a whole shoot shows as one line.
    nonisolated static func search(_ query: String, drives: [CatalogDrive]) -> [CatalogHit] {
        let words = query.lowercased().split(separator: " ").map(String.init).filter { !$0.isEmpty }
        guard !words.isEmpty else { return [] }
        var groups: [String: (drive: String, folder: String, files: Int, bytes: Int64, sample: String)] = [:]
        for drive in drives {
            autoreleasepool {
                guard let text = try? String(contentsOf: folder.appendingPathComponent("\(drive.id).tsv"), encoding: .utf8) else { return }
                text.enumerateLines { line, _ in
                    let lower = line.lowercased()
                    guard let tab = lower.firstIndex(of: "\t") else { return }
                    let path = lower[..<tab]
                    guard words.allSatisfy({ path.contains($0) }) else { return }
                    let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
                    guard parts.count >= 2 else { return }
                    let full = String(parts[0])
                    let folderPath = (full as NSString).deletingLastPathComponent
                    let key = drive.id + "|" + folderPath
                    var g = groups[key] ?? (drive.id, folderPath, 0, 0, (full as NSString).lastPathComponent)
                    g.files += 1
                    g.bytes += Int64(parts[1]) ?? 0
                    groups[key] = g
                }
            }
        }
        return groups.values
            .map { CatalogHit(driveID: $0.drive, folder: $0.folder, files: $0.files, bytes: $0.bytes, sample: $0.sample) }
            .sorted { $0.bytes > $1.bytes }
            .prefix(60)
            .map { $0 }
    }

    // MARK: Volumes

    /// The drive a folder lives on. Every folder on the Mac's own disk counts as "This Mac".
    nonisolated static func volume(for url: URL) -> (drive: CatalogDrive, root: String)? {
        let keys: Set<URLResourceKey> = [.volumeUUIDStringKey, .volumeNameKey, .volumeURLKey, .volumeIsInternalKey,
                                         .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        guard let v = try? url.resourceValues(forKeys: keys), let root = v.volume else { return nil }
        let isMac = v.volumeIsInternal ?? false
        let id = isMac ? "this-mac" : (v.volumeUUIDString ?? (v.volumeName ?? root.lastPathComponent))
        let drive = CatalogDrive(
            id: id, name: isMac ? "This Mac" : (v.volumeName ?? "Drive"), isMac: isMac,
            total: Int64(v.volumeTotalCapacity ?? 0), free: v.volumeAvailableCapacityForImportantUsage ?? 0,
            lastSeen: Date(), lastScanned: nil,
            videoCount: 0, videoBytes: 0, photoCount: 0, photoBytes: 0, projectCount: 0,
            mountPath: isMac ? "/" : root.path)
        return (drive, root.path)
    }

    // MARK: Persistence

    private func load() {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: Self.storeURL), let saved = try? decoder.decode([CatalogDrive].self, from: data) {
            drives = saved
        }
    }

    private func save() {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; encoder.outputFormatting = .prettyPrinted
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        if let data = try? encoder.encode(drives) { try? data.write(to: Self.storeURL, options: .atomic) }
    }
}

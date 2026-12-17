import Foundation
import SwiftUI

// MARK: - Everything Lens remembers, file by file

/// One photo or video Lens remembers, on any drive, with what's known about it.
struct LibraryItem: Identifiable, Hashable {
    let driveID: String
    /// Where it is on its drive.
    let path: String
    /// What it's grouped under: its folder on the drive, or for the Photos app, the day it was taken.
    let folder: String
    let size: Int64
    let modified: Date
    let kind: CatalogKind
    let assetID: String?
    let camera: String?
    let taken: Date?
    let place: String?
    let lat: Double?
    let lon: Double?
    /// Who is in it and which scene, only when the file's own notes say so.
    let people: [String]?
    let scene: String?

    var id: String { driveID + "|" + path + "|" + (assetID ?? "") }
    var name: String { (path as NSString).lastPathComponent }
    /// When it was shot, or failing that when the file was last changed.
    var date: Date { taken ?? modified }
}

/// A folder's worth of photos and video on one drive (for the Photos app, one day's worth).
struct LibraryFolder: Identifiable, Hashable {
    let driveID: String
    let folder: String
    var items: [Int] = []
    var photos = 0, videos = 0
    var bytes: Int64 = 0
    var first = Date.distantFuture
    var last = Date.distantPast
    /// The folder she'd call the shoot: this one, or one above it when this is only a part of it
    /// (a camera card's own folders, Raw, Selects, Exports). See `ShootFolder`.
    var root = ""

    var id: String { driveID + "|" + folder }
    var isPhotosDay: Bool { driveID == PhotosLibrary.driveID }
    var name: String {
        if isPhotosDay { return "Photos app, " + first.formatted(.dateTime.month(.wide).day().year()) }
        return ShootFolder.name(folder)
    }
    var parent: String { isPhotosDay ? "" : (folder as NSString).deletingLastPathComponent }

    /// Counts another folder's photos and videos in with this one's.
    mutating func add(_ other: LibraryFolder) {
        items += other.items
        photos += other.photos; videos += other.videos; bytes += other.bytes
        first = min(first, other.first); last = max(last, other.last)
    }
}

// MARK: - Which folder is the shoot

/// Works out which folder is the shoot and which are only parts of it. Cameras put clips deep inside
/// folders of their own (PRIVATE/M4ROOT/CLIP, DCIM/100CANON), and a shoot is often split into Raw,
/// Selects and Exports. Listing each of those on its own buried the shoots, so they count as the
/// folder they sit in.
enum ShootFolder {
    /// What to call a folder: its own name, or the shoot's when the folder is the camera's own.
    static func name(_ path: String) -> String {
        let top = withoutCameraFolders(path)
        if top.isEmpty { return "Top of the drive" }
        let last = (top as NSString).lastPathComponent
        return isCameraFolder(last) ? "Camera card" : last
    }

    /// How a folder shows inside its shoot: by her own folder right under the shoot ("RAW DAY 1"),
    /// so the deeper ones ("RAW DAY 1/RAW") and the camera's own folders join it.
    static func section(_ path: String, root: String) -> String {
        guard path != root, path.hasPrefix(root + "/") else { return withoutCameraFolders(path) }
        let first = path.dropFirst(root.count + 1).split(separator: "/").first.map(String.init) ?? ""
        return withoutCameraFolders(root + "/" + first)
    }

    /// The same folder with any camera-made folders at the end taken off.
    static func withoutCameraFolders(_ path: String) -> String { climb(path, past: isCameraFolder) }

    /// For every folder on a drive that holds photos or video, the folder that is the shoot.
    static func roots(_ folders: [(path: String, first: Date, last: Date)]) -> [String: String] {
        // First, up out of the folders that only sort a shoot's files.
        var start: [String: String] = [:]
        var span: [String: (first: Date, last: Date)] = [:]
        for f in folders {
            let root = aboveParts(f.path)
            start[f.path] = root
            let s = span[root] ?? (f.first, f.last)
            span[root] = (min(s.first, f.first), max(s.last, f.last))
        }
        // Then, a folder inside another one that holds footage from the same couple of weeks is part of it.
        let near: TimeInterval = 14 * 86_400
        var done: [String: String] = [:]
        for root in span.keys.sorted(by: { $0.count < $1.count }) {
            done[root] = root
            guard let mine = span[root] else { continue }
            var up = (root as NSString).deletingLastPathComponent
            while !isContainer(up) {
                if let theirs = span[up], !isSortingFolder((up as NSString).lastPathComponent) {
                    if mine.first.timeIntervalSince(theirs.last) <= near, theirs.first.timeIntervalSince(mine.last) <= near {
                        done[root] = done[up] ?? up
                    }
                    break
                }
                up = (up as NSString).deletingLastPathComponent
            }
        }
        // Last, a folder whose parts were all shot within the same couple of weeks is one shoot
        // ("Day 2/Sam", "Day 2/Alex"), unless its name says it holds a whole year or place.
        var under: [String: (first: Date, last: Date, parts: Int)] = [:]
        for root in Set(done.values) {
            guard let mine = span[root] else { continue }
            let parent = (root as NSString).deletingLastPathComponent
            guard !isContainer(parent), !isBroad(parent) else { continue }
            let s = under[parent] ?? (mine.first, mine.last, 0)
            under[parent] = (min(s.first, mine.first), max(s.last, mine.last), s.parts + 1)
        }
        var joined: [String: String] = [:]
        // A folder that only wraps one other ("Field Trip/Sam") is the same shoot too.
        for (parent, s) in under where (s.parts > 1 && s.last.timeIntervalSince(s.first) <= near) || (s.parts == 1 && span[parent] == nil) {
            for root in Set(done.values) where (root as NSString).deletingLastPathComponent == parent { joined[root] = parent }
        }
        return start.mapValues { r in let d = done[r] ?? r; return joined[d] ?? d }
    }

    /// A folder named for a year ("Colorado 2026", "Clients 2025-2026") holds many shoots.
    private static func isBroad(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        return name.split { !$0.isNumber }.contains { $0.count == 4 && ($0.hasPrefix("19") || $0.hasPrefix("20")) }
    }

    /// Photos that come with things she bought (LUT packs, presets, templates, their help pages), not shoots.
    static func isNotFootage(_ path: String) -> Bool {
        path.lowercased().split(separator: "/").contains { part in
            let words = part.split { !$0.isLetter }.map(String.init)
            return words.contains { ["lut", "luts", "presets", "help", "tutorial", "tutorials", "documentation", "template", "templates"].contains($0) }
        }
    }

    /// The folder above the highest part of a shoot in the path: "Gala/RAW DAY 2/Family Portraits" is the Gala.
    private static func aboveParts(_ path: String) -> String {
        var best = climb(path) { isCameraFolder($0) || isSortingFolder($0) }
        var up = path
        while !isContainer(up) {
            let parent = (up as NSString).deletingLastPathComponent
            if isContainer(parent) { break }
            let name = (up as NSString).lastPathComponent
            if isCameraFolder(name) || isSortingFolder(name) { best = parent }
            up = parent
        }
        return best
    }

    /// Goes up while the folder's name says it's only a part of something, stopping below a place
    /// that holds many shoots (the top of the drive, Downloads, a year).
    private static func climb(_ path: String, past isPart: (String) -> Bool) -> String {
        var path = path
        while !isContainer(path), isPart((path as NSString).lastPathComponent) {
            let up = (path as NSString).deletingLastPathComponent
            if isContainer(up) { break }
            path = up
        }
        return path
    }

    /// A place many shoots sit side by side, so never a shoot itself.
    private static func isContainer(_ path: String) -> Bool {
        if path.isEmpty || path == "/" || macPlaces.contains(path) { return true }
        let name = (path as NSString).lastPathComponent
        return name.count == 4 && (name.hasPrefix("19") || name.hasPrefix("20")) && name.allSatisfy(\.isNumber)
    }

    private static let macPlaces: Set<String> = {
        var out: Set<String> = ["Users"]
        let home = FileManager.default.homeDirectoryForCurrentUser
        for path in [home.path] + DriveCatalog.macFolders.map(\.path) {
            out.insert(String(path.drop { $0 == "/" }))
        }
        return out
    }()

    /// Folders a camera makes on its card: 100CANON, 101_PANA, 202605__ (iPhone), A001_0503.RDC and the fixed ones.
    static func isCameraFolder(_ name: String) -> Bool {
        let n = name.lowercased()
        if cameraNames.contains(n) || n.hasSuffix(".rdc") || n.hasSuffix(".rdm") { return true }
        let c = Array(n)
        guard c.count == 8 else { return false }
        let plain = c.allSatisfy { $0 == "_" || ($0.isASCII && ($0.isLetter || $0.isNumber)) }
        guard plain else { return false }
        if c[0..<3].allSatisfy(\.isNumber), !c[3].isNumber { return true }
        return c[0..<6].allSatisfy(\.isNumber) && c[6] == "_"
    }

    private static let cameraNames: Set<String> = [
        "dcim", "private", "m4root", "clip", "sub", "thmbnl", "avchd", "bdmv", "stream", "xdroot", "contents", "mp_root"
    ]

    /// Folders that split one shoot up: by kind of file, by step of the edit, or by card, camera or day.
    static func isSortingFolder(_ name: String) -> Bool {
        let words = name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard !words.isEmpty else { return true }
        if sortingNames.contains(words.joined(separator: " ")) { return true }
        // Made only of words that sort files ("ALL RAW", "BEST JPEGS", "RAW DAY 1", "Wide cam", "Canon R6 Mark3")
        if words.contains(where: { partWords.contains($0) || isCameraModel($0) }),
           words.allSatisfy({ partWords.contains($0) || $0.count <= 2 || $0.allSatisfy(\.isNumber) || isCameraModel($0) }) { return true }
        // A shooter's own pile: "Sam Raw", "Raw Alex", "Riley B-Roll"
        if words.count <= 3, words.contains(where: { ["raw", "raws", "jpegs", "jpeg", "jpg", "broll", "edits"].contains($0) }) { return true }
        // "Card 2", "A Cam", "cam B", "Day 1", "SD3"
        var rest = words.joined()
        for kind in ["camera", "card", "cam", "day", "reel", "roll", "sd"] {
            if rest.hasPrefix(kind) { rest = String(rest.dropFirst(kind.count)) }
            else if rest.hasSuffix(kind) { rest = String(rest.dropLast(kind.count)) }
            else { continue }
            return rest.count <= 1 || (rest.count <= 3 && rest.allSatisfy(\.isNumber))
        }
        return false
    }

    private static let partWords: Set<String> = [
        "all", "best", "raw", "raws", "jpeg", "jpegs", "jpg", "jpgs", "edits", "edit", "edited", "selects", "select",
        "from", "both", "days", "day", "cf", "sd", "card", "cards", "cam", "camera", "cameras", "closeup", "close", "wide",
        "tight", "medium", "angle", "broll", "roll", "final", "finals", "export", "exports", "proxy", "proxies",
        "photos", "videos", "video", "footage", "clips", "audio", "drone", "canon", "sony", "nikon", "fuji", "fujifilm",
        "panasonic", "lumix", "dji", "gopro", "iphone", "blackmagic", "bmpcc", "pocket", "mark", "mk", "mkii", "mkiii",
        "and", "the", "of", "originals", "unedited", "retouched", "web", "print", "hi", "res", "low", "full"
    ]

    /// Camera model words like A7S3, FX30, R6, GH5, Mark3, S5ii.
    private static func isCameraModel(_ w: String) -> Bool {
        guard w.count <= 6, w.contains(where: \.isNumber), w.first?.isLetter == true else { return false }
        return w.allSatisfy { $0.isLetter || $0.isNumber }
    }

    private static let sortingNames: Set<String> = [
        "raw", "raws", "raw files", "raw footage", "raw import", "raw photos", "raw video", "jpg", "jpgs", "jpeg", "jpegs", "heic", "tiff", "tiffs", "png",
        "photo", "photos", "stills", "images", "pics", "video", "videos", "clips", "footage", "media", "files",
        "originals", "select", "selects", "picks", "keepers", "rejects", "edit", "edits", "edited", "final", "finals",
        "export", "exports", "deliverables", "delivery", "proxy", "proxies", "preview", "previews", "cropped", "trimmed",
        "output", "render", "renders", "high res", "hi res", "low res", "full res", "web", "print",
        "a roll", "b roll", "aroll", "broll", "drone", "gopro", "audio", "graphics", "assets", "thumbnails", "covers",
        "bts", "social", "vertical", "horizontal", "untitled folder", "new folder"
    ]
}

/// Lens's memory of every drive, read into one list so the Library can show it by shoot. Built in
/// the background from each drive's file list and saved details; rebuilt when a drive is read again.
@MainActor
final class LibraryIndex: ObservableObject {
    static let shared = LibraryIndex()

    @Published private(set) var items: [LibraryItem] = []
    @Published private(set) var folders: [LibraryFolder] = []
    @Published private(set) var loading = false
    /// Goes up every time the lists change, so views can tell.
    @Published private(set) var version = 0

    private var pending: Task<Void, Never>?
    private var loadedOnce = false

    private init() {}

    /// Reads everything the first time the Library opens.
    func start() {
        guard !loadedOnce else { return }
        loadedOnce = true
        reload(after: 0)
        // Catch up on anything not read yet (such as who's in each photo, added in 2.0.2) for drives
        // that are plugged in, without waiting for her to scan them again. Files already read are skipped.
        let catalog = DriveCatalog.shared
        catalog.readFacts(for: catalog.drives.filter { catalog.isPlugged($0) && !$0.isPhotos && !$0.isWebsite })
    }

    func catalogChanged() { if loadedOnce { reload(after: 0.5) } }
    func factsChanged() { if loadedOnce { reload(after: 1.5) } }

    private func reload(after delay: Double) {
        pending?.cancel()
        let drives = DriveCatalog.shared.drives
        loading = true
        pending = Task {
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            guard !Task.isCancelled else { return }
            let built = await Task.detached(priority: .userInitiated) { Self.build(drives) }.value
            guard !Task.isCancelled else { return }
            items = built.items
            folders = built.folders
            version += 1
            loading = false
        }
    }

    nonisolated private static func build(_ drives: [CatalogDrive]) -> (items: [LibraryItem], folders: [LibraryFolder]) {
        var items: [LibraryItem] = []
        var byKey: [String: LibraryFolder] = [:]
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        for drive in drives {
            autoreleasepool {
                let facts = FileFacts.load(drive.id)
                for row in DriveCatalog.rows(on: drive) where row.kind != .project && !ShootFolder.isNotFootage(row.path) {
                    let fact = facts[row.path]
                    var place = fact?.place
                    if place == nil, let lat = fact?.lat, let lon = fact?.lon { place = PlaceBook.shared.cached(lat, lon) }
                    let modified = Date(timeIntervalSince1970: TimeInterval(row.modified))
                    let taken = fact?.taken
                    let folder = drive.isPhotos
                        ? "Photos app/" + day.string(from: taken ?? modified)
                        : (row.path as NSString).deletingLastPathComponent
                    let item = LibraryItem(driveID: drive.id, path: row.path, folder: folder, size: row.size,
                                           modified: modified, kind: row.kind, assetID: row.assetID,
                                           camera: fact?.camera, taken: taken, place: place,
                                           lat: fact?.lat, lon: fact?.lon,
                                           people: fact?.people, scene: fact?.scene)
                    let key = drive.id + "|" + folder
                    var f = byKey[key] ?? LibraryFolder(driveID: drive.id, folder: folder)
                    f.items.append(items.count)
                    if row.kind == .video { f.videos += 1 } else { f.photos += 1 }
                    f.bytes += row.size
                    f.first = min(f.first, item.date)
                    f.last = max(f.last, item.date)
                    byKey[key] = f
                    items.append(item)
                }
            }
        }
        var folders = Array(byKey.values)
        // Photos app days and websites have no shoot folders to find; everything else does.
        let plain = Set(drives.filter { $0.isPhotos || $0.isWebsite }.map(\.id))
        for (driveID, spots) in Dictionary(grouping: folders.indices, by: { folders[$0].driveID }) {
            if plain.contains(driveID) {
                for i in spots { folders[i].root = folders[i].folder }
            } else {
                let roots = ShootFolder.roots(spots.map { (folders[$0].folder, folders[$0].first, folders[$0].last) })
                for i in spots { folders[i].root = roots[folders[i].folder] ?? folders[i].folder }
            }
        }
        return (items, folders)
    }

    // MARK: Which shoot each folder belongs to

    private var shelfCache: (key: Int, shelf: Shelf)?

    /// Every folder, sorted onto its project or into the "not sorted yet" pile.
    func shelf(projects: [Project], links: LibraryLinks, catalog: DriveCatalog) -> Shelf {
        var hasher = Hasher()
        hasher.combine(version)
        hasher.combine(links.version)
        for p in projects { hasher.combine(p.id); hasher.combine(p.folderPath); hasher.combine(p.archivedPath) }
        for d in catalog.drives { hasher.combine(d.id); hasher.combine(catalog.base(of: d)) }
        let key = hasher.finalize()
        if let cached = shelfCache, cached.key == key { return cached.shelf }
        let shelf = Shelf.make(folders: folders, projects: projects, links: links.data.links,
                               bases: Dictionary(uniqueKeysWithValues: catalog.drives.map { ($0.id, catalog.base(of: $0)) }))
        shelfCache = (key, shelf)
        return shelf
    }
}

/// The result of sorting folders onto projects.
struct Shelf {
    /// Project → the folders (positions in `LibraryIndex.folders`) that hold its footage.
    var byProject: [UUID: [Int]] = [:]
    /// Footage that belongs to no project yet, one entry per shoot folder with its subfolders counted in.
    var loose: [LibraryFolder] = []
    /// Folder id → its project.
    var owner: [String: UUID] = [:]

    static func make(folders: [LibraryFolder], projects: [Project], links: [FolderLink], bases: [String: String?]) -> Shelf {
        // A project's footage folder, and where it went on the server, both count as its folders.
        var prefixes: [(path: String, id: UUID)] = []
        for p in projects {
            for raw in [p.folderPath, p.archivedPath].compactMap({ $0 }) where !raw.isEmpty {
                var path = raw
                while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
                prefixes.append((path, p.id))
            }
        }
        let projectIDs = Set(projects.map(\.id))
        var shelf = Shelf()
        var loose: [String: LibraryFolder] = [:]
        for (i, f) in folders.enumerated() {
            var best: (length: Int, id: UUID)?
            let base = bases[f.driveID] ?? nil
            if let base, !f.isPhotosDay {
                let full = join(base, f.folder)
                for (path, id) in prefixes where full == path || full.hasPrefix(path == "/" ? "/" : path + "/") {
                    if path.count > (best?.length ?? -1) { best = (path.count, id) }
                }
            }
            // A folder she matched by hand. It wins over a project's footage folder at the same spot or
            // above it, but never takes in another project's folder further down.
            for link in links where link.driveID == f.driveID && projectIDs.contains(link.projectID)
                && (f.folder == link.folder || f.folder.hasPrefix(link.folder + "/")) {
                let length = base.map { join($0, link.folder).count } ?? link.folder.count
                if length >= (best?.length ?? -1) { best = (length, link.projectID) }
            }
            if let best {
                shelf.byProject[best.id, default: []].append(i)
                shelf.owner[f.id] = best.id
            } else {
                let key = f.driveID + "|" + f.root
                var whole = loose[key] ?? LibraryFolder(driveID: f.driveID, folder: f.root, root: f.root)
                whole.add(f)
                loose[key] = whole
            }
        }
        shelf.loose = loose.values.sorted { $0.id < $1.id }
        return shelf
    }

    static func join(_ base: String, _ rel: String) -> String {
        if rel.isEmpty { return base }
        return base.hasSuffix("/") ? base + rel : base + "/" + rel
    }
}

// MARK: - Folders matched by hand

/// A folder Emma said belongs to a project (or doesn't).
struct FolderLink: Codable, Hashable {
    var driveID: String
    var folder: String
    var projectID: UUID
}

struct LibraryLinksData: Codable {
    var links: [FolderLink] = []
    /// "No, it isn't that one", so Lens doesn't ask again.
    var notThis: [FolderLink] = []
}

/// Folders she matched to a project in the Library, when the project already has a footage folder
/// (or the folder is in the Photos app, or is a whole Mac folder like Downloads). Saved in
/// `library-links.json`; a project's own footage folder stays on the project.
@MainActor
final class LibraryLinks: ObservableObject {
    static let shared = LibraryLinks()

    @Published private(set) var data = LibraryLinksData()
    private(set) var version = 0

    private static var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Lens", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("library-links.json")
    }

    private init() {
        if let raw = try? Data(contentsOf: Self.url), let saved = try? JSONDecoder().decode(LibraryLinksData.self, from: raw) {
            data = saved
        }
    }

    func link(_ folder: LibraryFolder, to projectID: UUID) {
        data.links.removeAll { $0.driveID == folder.driveID && $0.folder == folder.folder }
        data.links.append(FolderLink(driveID: folder.driveID, folder: folder.folder, projectID: projectID))
        save()
    }

    func notThis(_ folder: LibraryFolder, _ projectID: UUID) {
        data.notThis.append(FolderLink(driveID: folder.driveID, folder: folder.folder, projectID: projectID))
        save()
    }

    func unlink(_ folder: LibraryFolder) {
        data.links.removeAll { $0.driveID == folder.driveID && $0.folder == folder.folder }
        save()
    }

    /// The matches she made that put this folder on this project: on the folder itself, the shoot
    /// folder it's in, or a folder inside it.
    private func puts(_ link: FolderLink, _ folder: LibraryFolder, on projectID: UUID) -> Bool {
        link.driveID == folder.driveID && link.projectID == projectID
            && (link.folder == folder.folder || folder.folder.hasPrefix(link.folder + "/") || link.folder.hasPrefix(folder.folder + "/"))
    }
    func isLinked(_ folder: LibraryFolder, to projectID: UUID) -> Bool { data.links.contains { puts($0, folder, on: projectID) } }
    func unlink(_ folder: LibraryFolder, from projectID: UUID) {
        data.links.removeAll { puts($0, folder, on: projectID) }
        save()
    }

    func isRejected(_ folder: LibraryFolder, _ projectID: UUID) -> Bool {
        // A "no" to one of its subfolders counts too, so she isn't asked again about the same shoot.
        data.notThis.contains {
            $0.driveID == folder.driveID && $0.projectID == projectID
                && ($0.folder == folder.folder || $0.folder.hasPrefix(folder.folder + "/"))
        }
    }

    private func save() {
        version += 1
        if let raw = try? JSONEncoder().encode(data) { try? raw.write(to: Self.url, options: .atomic) }
    }
}

// MARK: - Guessing the project

@MainActor
enum ShootGuess {
    /// The project a loose folder most likely belongs to: a name in the folder's path, or a shoot
    /// date within a few days of when its photos and videos were taken.
    static func project(for folder: LibraryFolder, among projects: [Project], links: LibraryLinks) -> Project? {
        let text = folder.folder.lowercased()
        var best: (score: Int, days: Int, project: Project)?
        for p in projects where !links.isRejected(folder, p.id) {
            var score = 0
            let named = p.matches(text)
            if named { score += 10 }
            var days = Int.max
            // The closest of the project's shoot days to when the folder's photos and videos were taken.
            if !p.shootDays.isEmpty, folder.first != .distantFuture {
                let cal = Calendar.current
                let b = cal.startOfDay(for: folder.first)
                days = p.shootDays.map { abs(cal.dateComponents([.day], from: cal.startOfDay(for: $0.date), to: b).day ?? Int.max) }.min() ?? Int.max
                if days == 0 { score += 6 } else if days <= 1 { score += 5 } else if days <= 3 { score += 3 }
                else if days <= 7 && named { score += 1 }
            }
            guard score >= 3 else { continue }
            if best == nil || score > best!.score || (score == best!.score && days < best!.days) {
                best = (score, days, p)
            }
        }
        return best?.project
    }
}

// MARK: - Places

/// A place split into town and state: "Austin, TX", "Austin Texas" and "austin, texas" all become
/// Austin / Texas. Outside the US the last part is kept as the region ("Paris, France").
struct PlaceName: Hashable {
    var city: String?
    var state: String?

    static func parse(_ raw: String?) -> PlaceName? {
        guard let raw else { return nil }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        let parts = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if parts.count >= 2 {
            let last = parts[parts.count - 1]
            // "Austin, TX 78701": drop a zip code.
            let lastWords = last.split(separator: " ").map(String.init).filter { Int($0) == nil }
            let tail = lastWords.joined(separator: " ")
            if let s = state(named: tail) { return PlaceName(city: tidy(parts[parts.count - 2]), state: s) }
            if isCountry(tail) { return PlaceName(city: tidy(parts[parts.count - 2]), state: tidy(tail)) }
            // "Chautauqua Park, Boulder": a spot, then the town.
            return parse(last).map { PlaceName(city: $0.city, state: $0.state) } ?? PlaceName(city: tidy(last), state: nil)
        }

        // No comma: "Austin Texas", "New York NY", "Texas", or just "Austin".
        if let whole = state(named: text) { return PlaceName(city: nil, state: whole) }
        let words = text.split(separator: " ").map(String.init)
        for take in stride(from: min(3, words.count - 1), through: 1, by: -1) {
            let tail = words.suffix(take).joined(separator: " ")
            let isAbbreviation = take == 1 && tail.count == 2
            // Two letters only count when written as capitals ("TX", not "in").
            if isAbbreviation && tail != tail.uppercased() { continue }
            if let s = state(named: tail) {
                return PlaceName(city: tidy(words.dropLast(take).joined(separator: " ")), state: s)
            }
        }
        return PlaceName(city: tidy(text), state: nil)
    }

    /// Fills in the state from another reading of the same place (Apple's map service, or the
    /// photos' GPS) when the project only names the town.
    func filled(from other: PlaceName?) -> PlaceName {
        guard state == nil, let other, other.state != nil else { return self }
        if city == nil || other.city == nil || city?.lowercased() == other.city?.lowercased() {
            return PlaceName(city: city ?? other.city, state: other.state)
        }
        return self
    }

    private static let countries: Set<String> = {
        var names: Set<String> = ["usa", "us", "united states", "uk", "england", "scotland", "wales"]
        let english = Locale(identifier: "en_US")
        for region in Locale.Region.isoRegions {
            if let n = english.localizedString(forRegionCode: region.identifier) { names.insert(n.lowercased()) }
        }
        return names
    }()

    private static func isCountry(_ s: String) -> Bool { countries.contains(s.lowercased()) }

    /// The most common place among a shoot's photos and videos.
    static func common(_ places: [String: Int]) -> PlaceName? {
        places.max { $0.value < $1.value }.flatMap { parse($0.key) }
    }

    var label: String { [city, state].compactMap { $0 }.joined(separator: ", ") }

    private static func tidy(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        return t == t.lowercased() ? t.capitalized : t
    }

    private static func state(named s: String) -> String? {
        let key = s.lowercased().trimmingCharacters(in: .whitespaces)
        if let full = states[key.uppercased()] { return full }
        return states.values.first { $0.lowercased() == key }
    }

    static let states: [String: String] = [
        "AL": "Alabama", "AK": "Alaska", "AZ": "Arizona", "AR": "Arkansas", "CA": "California", "CO": "Colorado",
        "CT": "Connecticut", "DE": "Delaware", "FL": "Florida", "GA": "Georgia", "HI": "Hawaii", "ID": "Idaho",
        "IL": "Illinois", "IN": "Indiana", "IA": "Iowa", "KS": "Kansas", "KY": "Kentucky", "LA": "Louisiana",
        "ME": "Maine", "MD": "Maryland", "MA": "Massachusetts", "MI": "Michigan", "MN": "Minnesota",
        "MS": "Mississippi", "MO": "Missouri", "MT": "Montana", "NE": "Nebraska", "NV": "Nevada",
        "NH": "New Hampshire", "NJ": "New Jersey", "NM": "New Mexico", "NY": "New York", "NC": "North Carolina",
        "ND": "North Dakota", "OH": "Ohio", "OK": "Oklahoma", "OR": "Oregon", "PA": "Pennsylvania",
        "RI": "Rhode Island", "SC": "South Carolina", "SD": "South Dakota", "TN": "Tennessee", "TX": "Texas",
        "UT": "Utah", "VT": "Vermont", "VA": "Virginia", "WA": "Washington", "WV": "West Virginia",
        "WI": "Wisconsin", "WY": "Wyoming", "DC": "Washington DC"
    ]
}

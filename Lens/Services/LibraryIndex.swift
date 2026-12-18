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
    /// How many of its files are also on other drives. See `CopyStats`.
    var copies = CopyStats()

    var id: String { driveID + "|" + folder }
    /// The shoot folder it's part of, as `CopyBook` knows it.
    var rootKey: String { driveID + "|" + root }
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
        copies += other.copies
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
    /// Which shoots are on more than one drive, worked out from the saved file lists.
    @Published private(set) var copies = CopyBook()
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
            copies = built.copies
            version += 1
            loading = false
        }
    }

    nonisolated private static func build(_ drives: [CatalogDrive]) -> (items: [LibraryItem], folders: [LibraryFolder], copies: CopyBook) {
        var items: [LibraryItem] = []
        // Each file's name and size, for drives that can hold copies of a shoot (not the Photos app or websites).
        var keys: [Int] = []
        let copyDrives = drives.filter { !$0.isPhotos && !$0.isWebsite }.prefix(64).map(\.id)
        var byKey: [String: LibraryFolder] = [:]
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        for drive in drives {
            autoreleasepool {
                let facts = FileFacts.load(drive.id)
                let canCopy = copyDrives.contains(drive.id)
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
                    keys.append(canCopy ? CopyBook.key(item.name, row.size) : 0)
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
        let copies = CopyBook.make(items: items, keys: keys, folders: &folders, drives: Array(copyDrives))
        return (items, folders, copies)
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
                               bases: Dictionary(uniqueKeysWithValues: catalog.drives.map { ($0.id, catalog.base(of: $0)) }),
                               copies: copies)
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

    static func make(folders: [LibraryFolder], projects: [Project], links: [FolderLink], bases: [String: String?],
                     copies: CopyBook = CopyBook()) -> Shelf {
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
        var looseOrder: [Int] = []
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
                looseOrder.append(i)
            }
        }
        // A project with the same shoot filed from two drives (its footage folder and the server copy,
        // say) counts it once: the fullest copy stays, the others are only backups.
        var filedLeads: [String: Set<String>] = [:]
        for (id, spots) in shelf.byProject {
            var byLead: [String: [String: [Int]]] = [:]
            for i in spots { byLead[copies.lead(folders[i].rootKey), default: [:]][folders[i].driveID, default: []].append(i) }
            var keep: [Int] = []
            for drives in byLead.values {
                guard drives.count > 1 else { keep += drives.values.flatMap { $0 }; continue }
                let main = drives.max { a, b in
                    let na = a.value.reduce(0) { $0 + folders[$1].items.count }, nb = b.value.reduce(0) { $0 + folders[$1].items.count }
                    return na != nb ? na < nb : a.key > b.key
                }!
                keep += main.value
            }
            for i in spots { filedLeads[copies.lead(folders[i].rootKey), default: []].insert(folders[i].rootKey) }
            shelf.byProject[id] = keep.sorted()
        }
        for i in looseOrder {
            let f = folders[i]
            // A copy of a shoot that's already filed under a project is a backup, not a new shoot.
            let lead = copies.lead(f.rootKey)
            if let filed = filedLeads[lead], filed.contains(where: { $0 != f.rootKey }) { continue }
            var whole = loose[f.rootKey] ?? LibraryFolder(driveID: f.driveID, folder: f.root, root: f.root)
            whole.add(f)
            loose[f.rootKey] = whole
        }
        // The same shoot on two drives shows once: the fullest copy, with its backup status.
        var byLead: [String: LibraryFolder] = [:]
        for (key, var whole) in loose {
            if let exact = copies.roots[key], whole.items.count == copies.rootItems[key] { whole.copies = exact }
            let lead = copies.lead(key)
            if let other = byLead[lead] {
                let better = whole.copies.files != other.copies.files ? whole.copies.files > other.copies.files : whole.id < other.id
                if !better { continue }
            }
            byLead[lead] = whole
        }
        shelf.loose = byLead.values.sorted { $0.id < $1.id }
        return shelf
    }

    static func join(_ base: String, _ rel: String) -> String {
        if rel.isEmpty { return base }
        return base.hasSuffix("/") ? base + rel : base + "/" + rel
    }
}

// MARK: - The same shoot on more than one drive

/// How many of a set of photos and videos are also on other drives. A file counts as the same file
/// on another drive when its name and size match; folder names don't matter, since backups are often
/// renamed or put in a different folder.
struct CopyStats: Hashable {
    /// Different files (two with the same name and size count once) and their size.
    var files = 0
    var bytes: Int64 = 0
    /// Files no other drive has, and their size.
    var onlyHere = 0
    var onlyHereBytes: Int64 = 0
    /// Another drive → how many of these files it has too.
    var elsewhere: [String: Int] = [:]

    static func += (a: inout CopyStats, b: CopyStats) {
        a.files += b.files; a.bytes += b.bytes
        a.onlyHere += b.onlyHere; a.onlyHereBytes += b.onlyHereBytes
        for (d, n) in b.elsewhere { a.elsewhere[d, default: 0] += n }
    }
}

/// Which shoots are on more than one drive, worked out from Lens's saved list of each drive's files,
/// so it holds with every drive in the drawer. The Photos app and websites aren't part of it.
struct CopyBook {
    /// Shoot folder ("drive id|folder") → the copy it's shown as: the fullest copy of the same shoot.
    /// Only folders that are a copy of another are listed.
    var leads: [String: String] = [:]
    /// Each shoot folder's files, counted once, and how many are on other drives.
    var roots: [String: CopyStats] = [:]
    /// How many photos and videos each shoot folder holds in all.
    var rootItems: [String: Int] = [:]
    /// Each drive's files, counted once. `onlyHere` is what no other drive has.
    var drives: [String: CopyStats] = [:]
    /// Every photo and video on every drive, each counted once, and the extra copies on top.
    var files = 0
    var bytes: Int64 = 0
    var extraFiles = 0
    var extraBytes: Int64 = 0

    func lead(_ rootKey: String) -> String { leads[rootKey] ?? rootKey }

    /// What makes two files the same: the name and the size.
    static func key(_ name: String, _ size: Int64) -> Int {
        var h = Hasher()
        h.combine(name.lowercased())
        h.combine(size)
        let k = h.finalize()
        return k == 0 ? 1 : k
    }

    static func make(items: [LibraryItem], keys: [Int], folders: inout [LibraryFolder], drives: [String]) -> CopyBook {
        var book = CopyBook()
        guard !drives.isEmpty else { return book }
        var bit: [String: Int] = [:]
        for (i, id) in drives.enumerated() { bit[id] = i }

        // Which drives each file is on, one bit per drive.
        var spread: [Int: (mask: UInt64, size: Int64)] = [:]
        spread.reserveCapacity(items.count)
        for (i, item) in items.enumerated() where keys[i] != 0 {
            guard let b = bit[item.driveID] else { continue }
            spread[keys[i], default: (0, item.size)].mask |= UInt64(1) << UInt64(b)
        }
        var perDrive = [CopyStats](repeating: CopyStats(), count: drives.count)
        for v in spread.values {
            let n = v.mask.nonzeroBitCount
            book.files += 1; book.bytes += v.size
            book.extraFiles += n - 1; book.extraBytes += v.size * Int64(n - 1)
            var m = v.mask
            while m != 0 {
                let b = m.trailingZeroBitCount; m &= m - 1
                perDrive[b].files += 1; perDrive[b].bytes += v.size
                if n == 1 { perDrive[b].onlyHere += 1; perDrive[b].onlyHereBytes += v.size }
            }
        }
        for (b, s) in perDrive.enumerated() where s.files > 0 { book.drives[drives[b]] = s }

        func stats(_ set: Set<Int>, own: Int) -> CopyStats {
            var s = CopyStats()
            var counts = [Int](repeating: 0, count: drives.count)
            let mine = UInt64(1) << UInt64(own)
            for k in set {
                guard let v = spread[k] else { continue }
                s.files += 1; s.bytes += v.size
                var m = v.mask & ~mine
                if m == 0 { s.onlyHere += 1; s.onlyHereBytes += v.size }
                while m != 0 { let b = m.trailingZeroBitCount; m &= m - 1; counts[b] += 1 }
            }
            for (b, n) in counts.enumerated() where n > 0 { s.elsewhere[drives[b]] = n }
            return s
        }

        // Each folder, and each shoot folder as a whole.
        var rootSets: [String: Set<Int>] = [:]
        var rootDrive: [String: Int] = [:]
        for fi in folders.indices {
            guard let own = bit[folders[fi].driveID] else { continue }
            var set = Set<Int>(minimumCapacity: folders[fi].items.count)
            for ii in folders[fi].items where keys.indices.contains(ii) && keys[ii] != 0 { set.insert(keys[ii]) }
            folders[fi].copies = stats(set, own: own)
            let rk = folders[fi].rootKey
            rootSets[rk, default: []].formUnion(set)
            rootDrive[rk] = own
            book.rootItems[rk, default: 0] += folders[fi].items.count
        }
        for (rk, set) in rootSets { book.roots[rk] = stats(set, own: rootDrive[rk] ?? 0) }

        // Which shoot folders are copies of one another: most of one's files are in the other, and on
        // that drive they're mostly in that one folder (not spread over many shoots).
        let names = Array(rootSets.keys)
        let driveOf = names.map { rootDrive[$0] ?? 0 }
        let size = names.map { rootSets[$0]?.count ?? 0 }
        let plain = names.map { key in
            String((key as NSString).lastPathComponent.lowercased().filter { $0.isLetter || $0.isNumber })
        }
        var holders: [Int: [Int32]] = [:]
        for (i, rk) in names.enumerated() {
            for k in rootSets[rk] ?? [] where (spread[k]?.mask.nonzeroBitCount ?? 0) > 1 {
                holders[k, default: []].append(Int32(i))
            }
        }
        var shared: [Int64: Int] = [:]
        for list in holders.values where list.count > 1 && list.count <= 16 {
            for x in 0..<(list.count - 1) {
                for y in (x + 1)..<list.count where driveOf[Int(list[x])] != driveOf[Int(list[y])] {
                    let a = Int64(min(list[x], list[y])), b = Int64(max(list[x], list[y]))
                    shared[a << 32 | b, default: 0] += 1
                }
            }
        }
        var best: [Int: (other: Int, shared: Int)] = [:]
        var toward: [Int: Int] = [:]   // folder and drive → files the folder shares with that drive's folders
        for (pair, n) in shared {
            let a = Int(pair >> 32), b = Int(pair & 0xffff_ffff)
            for (me, them) in [(a, b), (b, a)] {
                toward[me << 7 | driveOf[them], default: 0] += n
                if let cur = best[me], cur.shared > n || (cur.shared == n && plain[cur.other] == plain[me]) { continue }
                best[me] = (them, n)
            }
        }
        func bigger(_ a: Int, than b: Int) -> Bool { size[a] != size[b] ? size[a] > size[b] : names[a] < names[b] }
        var parent: [Int: Int] = [:]
        for (me, pick) in best where bigger(pick.other, than: me) {
            // A folder with the same name needs fewer files in common: it's likely the same shoot.
            let need = plain[me] == plain[pick.other] && !plain[me].isEmpty ? 0.3 : 0.5
            let onThatDrive = toward[me << 7 | driveOf[pick.other]] ?? pick.shared
            guard Double(pick.shared) >= need * Double(size[me]), Double(pick.shared) >= 0.6 * Double(onThatDrive) else { continue }
            parent[me] = pick.other
        }
        for me in parent.keys {
            var top = me, steps = 0
            while let up = parent[top], steps < 64 { top = up; steps += 1 }
            book.leads[names[me]] = names[top]
        }
        return book
    }
}

/// Whether a shoot has a backup: "On 2 drives", "Only on Card A: no backup", or a backup that's
/// missing files. Worked out file by file from `CopyStats`, so a renamed backup still counts.
struct BackupStatus: Hashable {
    enum Level: Int { case safe, partial, alone }
    var level: Level
    /// Every drive it's on, its own drive first.
    var drives: [String]
    /// How many drives each of its files is on, at least ("On 2 drives").
    var count: Int
    /// What's wrong, when something is: "Only on Card A: no backup", "Backup on Card B is missing 140 files".
    var problem: String?
    /// For a backup that's missing files: which drive, and how many it's missing.
    var gapDrive: String?
    var gap = 0

    /// "On 2 drives", or what's wrong.
    var headline: String { problem.map { level == .partial ? "On \(count) drives · \($0)" : $0 } ?? "On \(count) drives" }

    /// `parts`: drive → the shoot's files on that drive. `name` gives a drive's name.
    static func of(_ parts: [String: CopyStats], name: (String) -> String) -> BackupStatus? {
        var level = Level.safe
        var drives: [String] = []
        var count = Int.max
        var alone: [(drive: String, unbacked: Int, all: Bool)] = []
        var partial: (drive: String, missing: Int)?
        for (home, s) in parts.sorted(by: { $0.value.files > $1.value.files }) where s.files > 0 {
            if !drives.contains(home) { drives.append(home) }
            // Another drive holds a copy when it has at least half of these files.
            let holders = s.elsewhere.filter { $0.value * 2 >= s.files }.sorted { $0.value > $1.value }
            for h in holders where !drives.contains(h.key) { drives.append(h.key) }
            if holders.isEmpty && s.onlyHere > 0 {
                alone.append((home, s.onlyHere, s.onlyHere == s.files))
                count = 1
            } else if holders.isEmpty {
                // Every file is somewhere else, just not all in one place.
                count = min(count, 2)
            } else {
                count = min(count, holders.count + 1)
                if let full = holders.first, full.value < s.files {
                    let missing = s.files - full.value
                    if partial == nil || missing > partial!.missing { partial = (full.key, missing) }
                }
            }
        }
        guard !drives.isEmpty else { return nil }
        var problem: String?
        if !alone.isEmpty {
            level = .alone
            let homes = alone.map { name($0.drive) }
            if alone.count == 1, !alone[0].all {
                problem = "\(files(alone[0].unbacked)) only on \(homes[0]): no backup"
            } else {
                problem = "Only on \(list(homes)): no backup"
            }
        } else if let partial {
            level = .partial
            problem = "Backup on \(name(partial.drive)) is missing \(files(partial.missing))"
        }
        return BackupStatus(level: level, drives: drives, count: max(1, count == .max ? 1 : count), problem: problem,
                            gapDrive: level == .partial ? partial?.drive : nil, gap: level == .partial ? partial?.missing ?? 0 : 0)
    }

    static func files(_ n: Int) -> String { "\(n.formatted()) file\(n == 1 ? "" : "s")" }

    /// "A", "A and B", "A, B and C".
    static func list(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names.last!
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

    /// A folder she picked by hand from Finder, by its drive and its place on that drive.
    func link(driveID: String, folder: String, to projectID: UUID) {
        data.links.removeAll { $0.driveID == driveID && $0.folder == folder }
        data.links.append(FolderLink(driveID: driveID, folder: folder, projectID: projectID))
        save()
    }

    /// Takes one match away.
    func remove(_ link: FolderLink) {
        data.links.removeAll { $0 == link }
        save()
    }

    /// The folders she matched to a project.
    func links(for projectID: UUID) -> [FolderLink] { data.links.filter { $0.projectID == projectID } }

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
        var best: (score: Int, days: Int, project: Project)?
        for p in projects where !links.isRejected(folder, p.id) {
            guard let (score, days) = score(folder, for: p) else { continue }
            if best == nil || score > best!.score || (score == best!.score && days < best!.days) {
                best = (score, days, p)
            }
        }
        return best?.project
    }

    /// How well a folder fits a project: a name in the folder's path, a shoot date in the folder's name
    /// ("12-8 Christmas Video"), or photos and videos taken within a few days of a shoot day.
    /// Nil when it doesn't fit well enough to suggest. `days` is how far its photos are from the closest shoot day.
    static func score(_ folder: LibraryFolder, for p: Project) -> (score: Int, days: Int)? {
        let text = folder.folder.lowercased()
        var score = 0
        let named = p.matches(text)
        if named { score += 10 }
        var days = Int.max
        let cal = Calendar.current
        // The closest of the project's shoot days to when the folder's photos and videos were taken.
        if !p.shootDays.isEmpty, folder.first != .distantFuture {
            let b = cal.startOfDay(for: folder.first)
            days = p.shootDays.map { abs(cal.dateComponents([.day], from: cal.startOfDay(for: $0.date), to: b).day ?? Int.max) }.min() ?? Int.max
            if days == 0 { score += 6 } else if days <= 1 { score += 5 } else if days <= 3 { score += 3 }
            else if days <= 7 && named { score += 1 }
        }
        // A shoot day written in the folder's own name, when its photos aren't from another year.
        let name = (ShootFolder.withoutCameraFolders(folder.folder) as NSString).lastPathComponent
        for day in p.shootDays.map(\.date) where folder.first == .distantFuture
            || cal.component(.year, from: folder.first) == cal.component(.year, from: day) {
            if namesDay(name, day) { score += 4; break }
        }
        return score >= 3 ? (score, days) : nil
    }

    /// True when a folder name starts with or contains the day written the usual ways: "12-8", "12.08",
    /// "2026-12-08", "20261208", "Dec 8".
    static func namesDay(_ name: String, _ day: Date) -> Bool {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: day)
        guard let y = c.year, let m = c.month, let d = c.day else { return false }
        let mm = String(format: "%02d", m), dd = String(format: "%02d", d)
        let month = DateFormatter().shortMonthSymbols[m - 1].lowercased()
        var forms = ["\(y)-\(mm)-\(dd)", "\(y)\(mm)\(dd)", "\(y).\(mm).\(dd)", "\(y)_\(mm)_\(dd)",
                     "\(month) \(d)", "\(month)\(d)", "\(month)-\(d)", "\(month)_\(d)"]
        for sep in ["-", ".", "_"] {
            for a in Set(["\(m)", mm]) { for b in Set(["\(d)", dd]) { forms.append(a + sep + b) } }
        }
        let t = name.lowercased()
        for form in forms {
            var from = t.startIndex
            while let r = t.range(of: form, range: from..<t.endIndex) {
                // Not part of a longer number ("112-80"), and a month name isn't part of a longer day ("dec 18").
                let before = r.lowerBound == t.startIndex ? nil : t[t.index(before: r.lowerBound)]
                let after = r.upperBound == t.endIndex ? nil : t[r.upperBound]
                let edgeBefore = before.map { !$0.isNumber && !(form.first!.isLetter && $0.isLetter) } ?? true
                let edgeAfter = after.map { !$0.isNumber } ?? true
                if edgeBefore && edgeAfter { return true }
                from = t.index(after: r.lowerBound)
            }
        }
        return false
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

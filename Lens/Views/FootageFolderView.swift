import SwiftUI
import AppKit

/// One place a project's footage lives: its own footage folder, a folder she linked (the backup drive,
/// say), or where it went on the server.
struct FootageSpot: Identifiable {
    enum Source { case main, link(FolderLink), server }

    let id: String
    let source: Source
    let driveName: String
    /// Where it is on the drive, from the top of the drive ("Client folder/12-8 Christmas Video").
    let folder: String
    /// The full path, when Lens knows it.
    let path: String?
    /// The photos and videos Lens counted in it, when it has looked.
    let bytes: Int64
    let plugged: Bool
    /// Where she keeps the drive when it's unplugged ("Blue box, top shelf").
    let whereItLives: String?
    let isPhotos: Bool

    /// "Client folder › 12-8 Christmas Video".
    var shownFolder: String {
        let parts = folder.split(separator: "/").map(String.init)
        return parts.isEmpty ? "The whole drive" : parts.joined(separator: " › ")
    }

    var canRemove: Bool { if case .server = source { return false } else { return true } }
}

@MainActor
enum FootageSpots {
    /// Every footage folder linked to a project, main one first.
    static func all(for project: Project, catalog: DriveCatalog, index: LibraryIndex, links: LibraryLinks) -> [FootageSpot] {
        var out: [FootageSpot] = []
        if let path = project.folderPath, !path.isEmpty {
            out.append(spot(path: path, id: "main", source: .main, catalog: catalog, index: index))
        }
        for link in links.links(for: project.id) {
            let drive = catalog.drives.first { $0.id == link.driveID }
            let full = drive.flatMap { d in catalog.base(of: d).map { Shelf.join($0, link.folder) } }
            if let full, out.contains(where: { $0.path.map(LibraryFiles.plain) == LibraryFiles.plain(full) }) { continue }
            let isPhotos = drive?.isPhotos ?? false
            let plugged = isPhotos || (drive.map { catalog.location(of: link.folder, on: $0) != nil } ?? false)
            out.append(FootageSpot(id: "link|" + link.driveID + "|" + link.folder, source: .link(link),
                                   driveName: isPhotos ? "Photos app" : drive?.name ?? "A drive Lens hasn't read yet",
                                   folder: link.folder, path: isPhotos ? nil : full,
                                   bytes: bytes(on: link.driveID, under: link.folder, index: index),
                                   plugged: plugged, whereItLives: drive?.whereItLives, isPhotos: isPhotos))
        }
        if let path = project.archivedPath, !path.isEmpty {
            out.append(spot(path: path, id: "server", source: .server, catalog: catalog, index: index))
        }
        return out
    }

    /// A spot from a full path, matched to the drive it's on (even when that drive is in the drawer).
    private static func spot(path: String, id: String, source: FootageSpot.Source, catalog: DriveCatalog, index: LibraryIndex) -> FootageSpot {
        var best: (drive: CatalogDrive, base: String)?
        for d in catalog.drives where !d.isPhotos && !d.isWebsite {
            guard var base = catalog.base(of: d) else { continue }
            while base.count > 1 && base.hasSuffix("/") { base.removeLast() }
            let inside = base == "/" ? path.hasPrefix("/") : (path == base || path.hasPrefix(base + "/"))
            if inside && base.count > (best?.base.count ?? -1) { best = (d, base) }
        }
        let plugged = FileManager.default.fileExists(atPath: path)
        if let best {
            let rel = String(path.dropFirst(best.base == "/" ? 1 : best.base.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return FootageSpot(id: id, source: source, driveName: best.drive.name, folder: rel, path: path,
                               bytes: bytes(on: best.drive.id, under: rel, index: index), plugged: plugged,
                               whereItLives: best.drive.whereItLives, isPhotos: false)
        }
        // A drive Lens hasn't read: name it from the path.
        let parts = path.split(separator: "/").map(String.init)
        let onVolume = parts.first == "Volumes" && parts.count > 1
        return FootageSpot(id: id, source: source, driveName: onVolume ? parts[1] : "This Mac",
                           folder: onVolume ? parts.dropFirst(2).joined(separator: "/") : parts.joined(separator: "/"),
                           path: path, bytes: 0, plugged: plugged, whereItLives: nil, isPhotos: false)
    }

    /// The photos and videos the Library counted in a folder and everything inside it.
    private static func bytes(on driveID: String, under folder: String, index: LibraryIndex) -> Int64 {
        index.folders.reduce(Int64(0)) { sum, f in
            guard f.driveID == driveID, folder.isEmpty || f.folder == folder || f.folder.hasPrefix(folder + "/") else { return sum }
            return sum + f.bytes
        }
    }

    /// Footage folders in the Library that look like this project's (its name or client in the folder's path,
    /// a shoot date in its name, or photos taken on a shoot day), best first.
    static func suggestions(for project: Project, shelf: Shelf, links: LibraryLinks, limit: Int = 4) -> [LibraryFolder] {
        var scored: [(folder: LibraryFolder, score: Int, days: Int)] = []
        for f in shelf.loose where !links.isRejected(f, project.id) {
            if let s = ShootGuess.score(f, for: project) { scored.append((f, s.score, s.days)) }
        }
        scored.sort { a, b in a.score != b.score ? a.score > b.score : a.days < b.days }
        return scored.prefix(limit).map { $0.folder }
    }
}

/// The "Footage folder" spot on a project: the drives and folders its footage is on, whether each drive is
/// plugged in now, an Open button, and folders Lens suggests from the Library to link with one click.
/// `compact` is the smaller version used on the client page, one per project.
struct FootageFolderBox: View {
    let project: Project
    var compact = false

    @EnvironmentObject private var projects: ProjectStore
    @ObservedObject private var index = LibraryIndex.shared
    @ObservedObject private var links = LibraryLinks.shared
    @ObservedObject private var catalog = DriveCatalog.shared
    @State private var picking = false
    /// Sizes Lens worked out itself for folders the Library hasn't counted, by path.
    @State private var measured: [String: Int64] = [:]

    private var spots: [FootageSpot] { FootageSpots.all(for: project, catalog: catalog, index: index, links: links) }

    var body: some View {
        let spots = self.spots
        // Suggestions show by themselves on a project with no folder yet; on the client page only after Link.
        let suggestions = picking || (spots.isEmpty && !compact)
            ? FootageSpots.suggestions(for: project, shelf: index.shelf(projects: projects.projects, links: links, catalog: catalog), links: links)
            : []
        VStack(alignment: .leading, spacing: compact ? 8 : 12) {
            if !compact {
                HStack {
                    SectionLabel(spots.count > 1 ? "Footage folders" : "Footage folder")
                    Spacer()
                }
            }
            if spots.isEmpty && !compact {
                Text("Link the drive and folder this project's photos and videos are on. Lens remembers it and shows whether the drive is plugged in.")
                    .font(Theme.font(size: 13)).foregroundStyle(Theme.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(spots) { spotRow($0) }
            if picking || !suggestions.isEmpty {
                pickArea(suggestions, open: picking)
            }
            HStack(spacing: 14) {
                if !picking {
                    Button(spots.isEmpty ? "Link footage folder" : "Link another folder") { picking = true }
                        .buttonStyle(.plain)
                        .font(Theme.font(size: compact ? 12 : 13, weight: .semibold)).foregroundStyle(Theme.teal)
                        .help("Pick the drive and folder this project's footage is on, or one of Lens's suggestions")
                }
            }
        }
        .onAppear { index.start() }
        .task(id: spots.map { $0.id + ($0.plugged ? "1" : "0") }) { await measure(spots) }
    }

    // MARK: A linked folder

    private func spotRow(_ spot: FootageSpot) -> some View {
        let size = spot.bytes > 0 ? spot.bytes : spot.path.flatMap { measured[$0] } ?? 0
        var parts = [spot.driveName, spot.shownFolder]
        if size > 0 { parts.append(ByteFormat.string(size)) }
        if case .server = spot.source { parts[0] = "Server · " + spot.driveName }
        return HStack(alignment: .center, spacing: 10) {
            Image(systemName: spot.isPhotos ? "photo.on.rectangle" : spot.plugged ? "externaldrive.fill" : "externaldrive")
                .font(Theme.font(size: compact ? 12 : 14))
                .foregroundStyle(spot.plugged ? Theme.teal : Theme.muted)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(parts.joined(separator: " · "))
                    .font(Theme.font(size: compact ? 12 : 13, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(2).truncationMode(.middle)
                    .help(spot.path ?? spot.folder)
                Text(status(spot))
                    .font(Theme.font(size: 11))
                    .foregroundStyle(spot.plugged ? Theme.teal : Theme.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if spot.plugged, !spot.isPhotos, let path = spot.path {
                Button("Open") { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
                    .buttonStyle(SecondaryButtonStyle())
                    .help("Open this folder in Finder")
            }
            if spot.canRemove {
                Menu {
                    Button("Change folder…") { change(spot) }
                    Button("Remove link") { remove(spot) }
                } label: {
                    Image(systemName: "ellipsis.circle").foregroundStyle(Theme.muted)
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(.plain)
                .fixedSize()
                .help("Change or remove this footage folder. The files stay where they are.")
            }
        }
        .padding(compact ? 8 : 10)
        .background(Theme.raised)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func status(_ spot: FootageSpot) -> String {
        if spot.isPhotos { return "In the Photos app" }
        if spot.plugged { return "Plugged in" }
        if let place = spot.whereItLives, !place.isEmpty { return "Not plugged in · kept in \(place)" }
        return "Not plugged in"
    }

    // MARK: Picking a folder

    private func pickArea(_ suggestions: [LibraryFolder], open: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !suggestions.isEmpty {
                Text(suggestions.count == 1 ? "This looks like it:" : "These look like it:")
                    .font(Theme.font(size: 12, weight: .semibold)).foregroundStyle(Theme.text3)
                ForEach(suggestions) { folder in
                    HStack(spacing: 10) {
                        Image(systemName: "folder").font(Theme.font(size: 12)).foregroundStyle(Palette.blue).frame(width: 20)
                        Text(describe(folder))
                            .font(Theme.font(size: 12)).foregroundStyle(Theme.text2)
                            .lineLimit(2).truncationMode(.middle)
                        Spacer(minLength: 6)
                        Button("Link") { link(folder) }
                            .buttonStyle(SecondaryButtonStyle())
                        Button { links.notThis(folder, project.id) } label: { Image(systemName: "xmark") }
                            .buttonStyle(.plain).foregroundStyle(Theme.muted)
                            .help("Not this one. Lens won't suggest it for this project again.")
                    }
                }
            } else if open {
                Text("No likely folders in the Library. Choose one from your drives.")
                    .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
            }
            if open {
                HStack(spacing: 12) {
                    Button("Choose a folder…") { choose() }
                        .buttonStyle(SecondaryButtonStyle())
                    Button("Cancel") { picking = false }
                        .buttonStyle(.plain)
                        .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                }
            }
        }
        .padding(compact ? 8 : 10)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
    }

    /// "Backup drive · Client folder › 12-8 Christmas Video · 77 GB".
    private func describe(_ folder: LibraryFolder) -> String {
        let drive = catalog.drives.first { $0.id == folder.driveID }
        let where_ = folder.isPhotosDay ? folder.name : folder.folder.split(separator: "/").joined(separator: " › ")
        return [drive?.isPhotos == true ? "Photos app" : drive?.name ?? "A drive", where_, ByteFormat.string(folder.bytes)]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func link(_ folder: LibraryFolder) {
        let hadFolder = !((projects.project(id: project.id) ?? project).folderPath ?? "").isEmpty
        // Becomes the project's footage folder when it has none yet (with its own history line), otherwise it's linked too.
        LibraryFiles.file(folder, under: project, projects: projects, catalog: catalog)
        if hadFolder { note("Footage folder linked: \(folder.name)") }
        picking = false
    }

    /// Picks a folder in Finder. The first becomes the project's footage folder; more are linked by their drive.
    private func choose(replacing: FootageSpot? = nil) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = "Choose the folder with \(project.name)'s photos and videos."
        panel.prompt = "Link this folder"
        guard panel.runModal() == .OK, let url = panel.urls.first else { return }
        if let replacing { remove(replacing, quietly: true) }
        let current = projects.project(id: project.id) ?? project
        if (current.folderPath ?? "").isEmpty {
            projects.edit(project.id) {
                $0.folderPath = url.path
                $0.events.append(ProjectEvent(text: "Footage folder set to \(url.lastPathComponent)"))
            }
        } else if let volume = DriveCatalog.volume(for: url) {
            var root = volume.root
            while root.count > 1 && root.hasSuffix("/") { root.removeLast() }
            let rel = String(url.path.dropFirst(root == "/" ? 1 : root.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            // On her Mac the folder is kept by its full place on the Mac's disk.
            let driveID = volume.drive.isMac ? (catalog.mac?.id ?? volume.drive.id) : volume.drive.id
            links.link(driveID: driveID, folder: rel, to: project.id)
            note("Footage folder linked: \(url.lastPathComponent)")
            // A drive Lens hasn't met yet: read its list of files so its name, size and suggestions show up.
            if !volume.drive.isMac, !catalog.drives.contains(where: { $0.id == volume.drive.id }) {
                catalog.read(URL(fileURLWithPath: volume.root))
            }
        }
        picking = false
    }

    private func change(_ spot: FootageSpot) { choose(replacing: spot) }

    private func remove(_ spot: FootageSpot, quietly: Bool = false) {
        switch spot.source {
        case .main:
            projects.edit(project.id) {
                $0.folderPath = nil
                if !quietly { $0.events.append(ProjectEvent(text: "Footage folder link removed")) }
            }
        case .link(let l):
            links.remove(l)
            if !quietly { note("Footage folder link removed") }
        case .server: break
        }
    }

    private func note(_ text: String) {
        projects.edit(project.id) { $0.events.append(ProjectEvent(text: text)) }
    }

    /// Adds up a plugged-in folder the Library hasn't counted (one picked in Finder on a drive it hasn't read).
    private func measure(_ spots: [FootageSpot]) async {
        for spot in spots where spot.bytes == 0 && spot.plugged && !spot.isPhotos {
            guard let path = spot.path, measured[path] == nil else { continue }
            let size = await Task.detached(priority: .utility) { Self.size(of: path) }.value
            measured[path] = size
        }
    }

    nonisolated private static func size(of path: String) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileSizeKey, .isRegularFileKey]
        guard let e = FileManager.default.enumerator(at: URL(fileURLWithPath: path), includingPropertiesForKeys: keys,
                                                     options: [.skipsHiddenFiles]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in e {
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            total += Int64(v.totalFileAllocatedSize ?? v.fileSize ?? 0)
        }
        return total
    }
}

import SwiftUI

/// Everything on one drive (or the Mac, or the Photos app), shoot by shoot, biggest first: how full
/// it is, when it was last plugged in, and which shoots have no copy on any other drive.
/// Works from Lens's memory of the drive, so it opens instantly even when the drive is unplugged.
struct LibraryDriveView: View {
    let driveID: String

    @ObservedObject private var catalog = DriveCatalog.shared
    @ObservedObject private var index = LibraryIndex.shared
    @State private var folders: [DriveFolder] = []
    @State private var loading = true
    @State private var show: Show = .all
    @State private var order: Order = .size
    /// Only the shoots no other drive has a copy of.
    @State private var onlyHere = false

    enum Show: String, CaseIterable { case all = "Everything", video = "Video", photo = "Photos" }
    enum Order: String, CaseIterable { case size = "Biggest", newest = "Newest", name = "A to Z" }

    private var drive: CatalogDrive? { catalog.drives.first { $0.id == driveID } }

    private var shown: [DriveFolder] {
        let filtered = folders.filter {
            if onlyHere && !isOnlyHere($0) { return false }
            switch show {
            case .all: return true
            case .video: return $0.videos > 0
            case .photo: return $0.photos > 0
            }
        }
        switch order {
        case .size: return filtered.sorted { bytes($0) > bytes($1) }
        case .newest: return filtered.sorted { $0.newest > $1.newest }
        case .name: return filtered.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        }
    }

    private func bytes(_ f: DriveFolder) -> Int64 {
        switch show {
        case .all: return f.videoBytes + f.photoBytes
        case .video: return f.videoBytes
        case .photo: return f.photoBytes
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().overlay(Theme.line)
            if loading {
                ProgressView().padding(40)
                Spacer()
            } else if shown.isEmpty {
                Text(folders.isEmpty ? "Lens hasn't read this drive yet." : "Nothing here matches.")
                    .font(Theme.font(size: 14)).foregroundStyle(Theme.muted).padding(40)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(shown) { folder in
                            NavigationLink(value: route(folder)) { row(folder) }
                                .buttonStyle(.plain)
                            Divider().overlay(Theme.line)
                        }
                    }
                    .padding(.horizontal, 24)
                }
            }
        }
        .background(Theme.ground)
        .onAppear { index.start() }
        .task(id: "\(driveID)|\(index.version)") {
            guard let drive else { loading = false; return }
            if drive.isPhotos || drive.isWebsite {
                folders = await Task.detached(priority: .userInitiated) { DriveCatalog.folders(on: drive) }.value
            } else {
                // The Library's own list, so a shoot is one line here too, with its subfolders counted in.
                if index.version == 0 { return }
                folders = shootFolders
            }
            loading = false
        }
    }

    private var shootFolders: [DriveFolder] {
        var byRoot: [String: DriveFolder] = [:]
        for f in index.folders where f.driveID == driveID {
            var d = byRoot[f.root] ?? DriveFolder(path: f.root, copies: index.copies.roots[f.rootKey])
            d.videos += f.videos; d.photos += f.photos
            for i in f.items where index.items.indices.contains(i) {
                if index.items[i].kind == .video { d.videoBytes += index.items[i].size } else { d.photoBytes += index.items[i].size }
            }
            d.newest = max(d.newest, f.last)
            byRoot[f.root] = d
        }
        return Array(byRoot.values)
    }

    private func route(_ folder: DriveFolder) -> FootageRoute {
        drive?.isPhotos == true || drive?.isWebsite == true ? .folder(driveID: driveID, path: folder.path)
                                                           : .unsorted(driveID: driveID, folder: folder.path)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    if let drive, !drive.isMac, !drive.isPhotos {
                        TextField("Name", text: Binding(get: { drive.name }, set: { catalog.rename(drive.id, to: $0) }))
                            .textFieldStyle(.plain).font(Theme.font(size: 24, weight: .bold)).foregroundStyle(Theme.text)
                    } else {
                        Text(drive?.name ?? "Drive").font(Theme.font(size: 24, weight: .bold)).foregroundStyle(Theme.text)
                    }
                    Text(summary).font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
                }
                Spacer()
                if let drive, !drive.isPhotos, !drive.isWebsite {
                    NavigationLink { LibraryNASView() } label: {
                        Label("Getting ready for the NAS", systemImage: "server.rack")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
            }
            if let drive, !drive.isPhotos, !drive.isWebsite { fullness(drive) }
            HStack(spacing: 12) {
                Picker("", selection: $show) { ForEach(Show.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 260)
                Picker("", selection: $order) { ForEach(Order.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 240)
                let alone = folders.filter(isOnlyHere)
                if !alone.isEmpty {
                    Toggle(isOn: $onlyHere) {
                        Text("Only on this drive (\(alone.count))").font(Theme.font(size: 13))
                    }
                    .toggleStyle(.checkbox)
                    .help("Shoots with no copy on any other drive Lens knows")
                }
                Spacer()
                Text("\(shown.count) shoot\(shown.count == 1 ? "" : "s")").font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 18)
    }

    private var summary: String {
        guard let drive else { return "" }
        var parts: [String] = []
        if drive.videoCount > 0 { parts.append("\(drive.videoCount.formatted()) videos, \(ByteFormat.string(drive.videoBytes))") }
        if drive.photoCount > 0 { parts.append("\(drive.photoCount.formatted()) photos, \(ByteFormat.string(drive.photoBytes))") }
        return parts.joined(separator: " · ")
    }

    /// How full the drive is, when it was last plugged in, and how much of it no other drive has.
    private func fullness(_ drive: CatalogDrive) -> some View {
        let used = max(0, drive.total - drive.free)
        let own = index.copies.drives[drive.id]
        return VStack(alignment: .leading, spacing: 6) {
            if drive.total > 0 {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.track)
                        Capsule().fill(drive.fractionUsed > 0.9 ? Theme.amber : Theme.tealDim)
                            .frame(width: max(4, geo.size.width * CGFloat(drive.fractionUsed)))
                    }
                }
                .frame(width: 420, height: 8)
            }
            HStack(spacing: 6) {
                if drive.total > 0 {
                    Text("\(ByteFormat.string(used)) used of \(ByteFormat.string(drive.total)), \(ByteFormat.string(drive.free)) free")
                }
                if !drive.isMac {
                    Text("·")
                    Text(catalog.isPlugged(drive) ? "Plugged in now"
                         : "Last plugged in \(drive.lastSeen.formatted(.dateTime.month(.abbreviated).day().year()))")
                }
                if let own, own.onlyHereBytes > 0 {
                    Text("·")
                    Text("\(ByteFormat.string(own.onlyHereBytes)) is only on this drive").foregroundStyle(Theme.amber)
                } else if let own, own.files > 0 {
                    Text("·")
                    Text("Everything on it is on another drive too")
                }
            }
            .font(Theme.font(size: 12)).foregroundStyle(Theme.text3)
        }
    }

    /// A shoot no other drive has a copy of.
    private func isOnlyHere(_ f: DriveFolder) -> Bool {
        guard let c = f.copies, c.onlyHere > 0 else { return false }
        return !c.elsewhere.values.contains { $0 * 2 >= c.files }
    }

    /// Where else a shoot is: "Also on Card B", or in amber that it's only here.
    private func copiesText(_ f: DriveFolder) -> Text? {
        guard let c = f.copies, c.files > 0 else { return nil }
        let name = { (id: String) in catalog.drives.first { $0.id == id }?.name ?? "A drive" }
        guard let status = BackupStatus.of([driveID: c], name: name) else { return nil }
        if status.level == .alone {
            let text = c.onlyHere == c.files ? "Only on this drive" : "\(BackupStatus.files(c.onlyHere)) only on this drive"
            return Text(text).foregroundColor(Theme.amber)
        }
        let others = status.drives.filter { $0 != driveID }
        var text = Text("Also on " + BackupStatus.list(others.map(name)))
        if let gapDrive = status.gapDrive {
            let missing = BackupStatus.files(status.gap)
            text = text + Text(others == [gapDrive] ? ", missing \(missing)" : " · \(name(gapDrive)) is missing \(missing)")
                .foregroundColor(Theme.amber)
        }
        return text
    }

    private func row(_ folder: DriveFolder) -> some View {
        let total = bytes(folder)
        let biggest = max(folders.map(bytes).max() ?? 1, 1)
        return HStack(spacing: 14) {
            Image(systemName: folder.videos > 0 ? "film" : "photo.on.rectangle")
                .font(Theme.font(size: 16)).foregroundStyle(Theme.text3).frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(folder.name).font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Text(folder.parent.isEmpty ? " " : folder.parent)
                    .font(Theme.font(size: 11)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
            }
            .frame(minWidth: 220, alignment: .leading)
            // How big this folder is next to the biggest one, at a glance.
            GeometryReader { geo in
                Capsule().fill(Theme.tealDim).frame(width: max(3, geo.size.width * CGFloat(Double(total) / Double(biggest))))
                    .frame(maxHeight: .infinity, alignment: .center)
            }
            .frame(height: 6)
            VStack(alignment: .trailing, spacing: 3) {
                Text(ByteFormat.string(total)).font(Theme.font(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.text2)
                Text(counts(folder)).font(Theme.font(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
                if let copies = copiesText(folder) {
                    copies.font(Theme.font(size: 11)).foregroundStyle(Theme.text3).lineLimit(2).multilineTextAlignment(.trailing)
                }
            }
            .frame(width: 300, alignment: .trailing)
            Image(systemName: "chevron.right").font(Theme.font(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private func counts(_ f: DriveFolder) -> String {
        var parts: [String] = []
        if f.videos > 0 { parts.append("\(f.videos) video\(f.videos == 1 ? "" : "s")") }
        if f.photos > 0 { parts.append("\(f.photos) photo\(f.photos == 1 ? "" : "s")") }
        return parts.joined(separator: " · ") + " · " + f.newest.formatted(.dateTime.month(.abbreviated).year())
    }
}

/// One folder's photo and video totals, from Lens's memory of a drive.
struct DriveFolder: Identifiable {
    let path: String
    /// Which of its files are on other drives too (real drives only).
    var copies: CopyStats? = nil
    var videos = 0, photos = 0
    var videoBytes: Int64 = 0, photoBytes: Int64 = 0
    var newest = Date.distantPast
    var id: String { path }
    var name: String { ShootFolder.name(path) }
    var parent: String { (path as NSString).deletingLastPathComponent }
}

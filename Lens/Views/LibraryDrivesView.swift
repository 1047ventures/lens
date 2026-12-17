import SwiftUI
import AppKit

/// The top of Library: every drive the user owns (plugged in or in a drawer) and one search box
/// across all of them.
struct LibraryDrivesView: View {
    /// The top of the Library shows the search; the Drives section further down shows the drives.
    enum Part { case search, drives }
    let part: Part
    @Binding var query: String

    @EnvironmentObject private var viewModel: ScanViewModel
    @ObservedObject private var catalog = DriveCatalog.shared
    @ObservedObject private var importer = SiteImporter.shared
    @State private var hits: [CatalogHit] = []
    @State private var searching = false
    @State private var searchTask: Task<Void, Never>?
    @State private var showAllHits = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            switch part {
            case .search:
                if let url = catalog.newDrive { newDriveBanner(url) }
                searchBox
                // Folder matches only; the shoots below answer the same search, so an empty
                // list here says nothing.
                if !query.trimmingCharacters(in: .whitespaces).isEmpty && (!hits.isEmpty || searching) { results }
            case .drives:
                drivesGrid
            }
        }
    }

    // MARK: New drive

    private func newDriveBanner(_ url: URL) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "externaldrive.badge.plus").font(Theme.font(size: 22)).foregroundStyle(Theme.teal)
            VStack(alignment: .leading, spacing: 3) {
                Text("\(url.lastPathComponent) is plugged in").font(Theme.font(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                Text("Add it and Lens will read what's on it, then tell you when it's safe to unplug. Nothing gets moved or deleted.")
                    .font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
            }
            Spacer()
            Button("Not now") { catalog.dismissNewDrive() }.buttonStyle(SecondaryButtonStyle())
            Button("Add it") {
                viewModel.addRoot(url)
                catalog.dismissNewDrive()
                catalog.read(url)
            }
            .buttonStyle(PrimaryButtonStyle())
        }
        .panel(padding: 16)
        .accentBar(Theme.teal)
    }

    // MARK: Search

    private var searchBox: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
            TextField("Find a shoot, client or file on any drive", text: $query)
                .textFieldStyle(.plain)
                .font(Theme.font(size: 15))
            if searching { ProgressView().controlSize(.small) }
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted) }
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
        .onChange(of: query) { _, text in runSearch(text) }
    }

    private func runSearch(_ text: String) {
        searchTask?.cancel()
        let drives = catalog.drives
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { hits = []; searching = false; return }
        searching = true
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            let found = await Task.detached(priority: .userInitiated) { DriveCatalog.search(text, drives: drives) }.value
            guard !Task.isCancelled else { return }
            hits = found
            searching = false
        }
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !hits.isEmpty { SectionLabel("Folders on your drives") }
            resultsList
            if hits.count > 6 {
                Button(showAllHits ? "Show fewer folders" : "Show all \(hits.count) folders") { showAllHits.toggle() }
                    .buttonStyle(.link).font(Theme.font(size: 13))
            }
        }
    }

    private var resultsList: some View {
        VStack(alignment: .leading, spacing: 0) {
            if hits.isEmpty && !searching {
                Text(catalog.drives.isEmpty ? "Add a drive first, then everything on it is searchable."
                                            : "Nothing on any drive matches that.")
                    .font(Theme.font(size: 13)).foregroundStyle(Theme.muted).padding(14)
            }
            let shown = showAllHits ? hits : Array(hits.prefix(6))
            ForEach(shown) { hit in
                resultRow(hit)
                if hit.id != shown.last?.id { Divider().overlay(Theme.line) }
            }
        }
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
    }

    private func resultRow(_ hit: CatalogHit) -> some View {
        let drive = catalog.drives.first { $0.id == hit.driveID }
        let folderName = hit.folder.isEmpty ? (drive?.name ?? "") : ShootFolder.name(hit.folder)
        return NavigationLink(value: FootageRoute.folder(driveID: hit.driveID, path: hit.folder)) {
            resultLabel(hit, drive: drive, folderName: folderName)
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let drive, let url = catalog.location(of: hit.folder, on: drive) {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        }
    }

    private func resultLabel(_ hit: CatalogHit, drive: CatalogDrive?, folderName: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "folder.fill").foregroundStyle(Theme.text3)
            VStack(alignment: .leading, spacing: 2) {
                Text(folderName).font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Text("\(hit.files) file\(hit.files == 1 ? "" : "s") · \(ByteFormat.string(hit.bytes)) · \(hit.folder.isEmpty ? hit.sample : hit.folder)")
                    .font(Theme.font(size: 12)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 12)
            if let drive {
                if drive.isPhotos || catalog.location(of: hit.folder, on: drive) != nil {
                    Text(drive.name).font(Theme.font(size: 12)).foregroundStyle(Theme.text3)
                } else {
                    Label("\(drive.name) · in the drawer", systemImage: "externaldrive")
                        .font(Theme.font(size: 12, weight: .semibold)).foregroundStyle(Theme.amber)
                }
            }
            Image(systemName: "chevron.right").font(Theme.font(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    // MARK: Drives

    private var drivesGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 12)], spacing: 12) {
                macTile
                photosTile
                ForEach(catalog.sites) { site in tile(site) }
                ForEach(runningImports, id: \.host) { job in importTile(job) }
                ForEach(catalog.outside) { drive in tile(drive) }
            }
            if !catalog.outside.isEmpty {
                NavigationLink { LibraryNASView() } label: {
                    Label("Getting ready for the NAS", systemImage: "server.rack")
                        .font(Theme.font(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.teal)
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
        }
    }

    @ViewBuilder
    private var macTile: some View {
        if let mac = catalog.mac {
            tile(mac)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Label("This Mac", systemImage: "laptopcomputer").font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                Text("See how many photos and videos are sitting on your Mac's own drive.")
                    .font(Theme.font(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                Button(catalog.macScanning ? "Looking…" : "Look") { catalog.scanMac() }
                    .buttonStyle(SecondaryButtonStyle()).disabled(catalog.macScanning)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Theme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        }
    }

    @ViewBuilder
    private var photosTile: some View {
        if let photos = catalog.photos {
            tile(photos)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Label("Photos app", systemImage: "photo.on.rectangle").font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                Text(catalog.photosRefused
                     ? "Lens isn't allowed into Photos. Turn it on in System Settings, Privacy and Security, Photos."
                     : "See and search every photo and video in your Photos app. Lens only looks; it never changes anything there.")
                    .font(Theme.font(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                if catalog.photosRefused {
                    Button("Open System Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos")!)
                    }
                    .buttonStyle(SecondaryButtonStyle())
                } else {
                    Button(catalog.photosReading ? "Looking…" : "Look in Photos") { catalog.readPhotos() }
                        .buttonStyle(SecondaryButtonStyle()).disabled(catalog.photosReading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Theme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        }
    }

    /// A drive's card. Clicking it opens everything on that drive. An outside drive also has a line
    /// for where it's kept, typed right on the card.
    private func tile(_ drive: CatalogDrive) -> some View {
        let plugged = catalog.isPlugged(drive)
        let outside = !drive.isMac && !drive.isPhotos && !drive.isWebsite
        return VStack(alignment: .leading, spacing: 8) {
            NavigationLink(value: FootageRoute.drive(id: drive.id)) { tileCard(drive, plugged: plugged) }
                .buttonStyle(.plain)
            if outside, let read = catalog.reading[drive.id], plugged || read.stage == .stopped {
                readLine(read)
            }
            if outside { whereItLives(drive) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
        .opacity(plugged ? 1 : 0.8)
        .contextMenu { tileMenu(drive, plugged: plugged) }
    }

    /// How far Lens is with reading the drive, then that it's safe to unplug.
    private func readLine(_ read: DriveRead) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if read.stage == .details, read.total > 0 {
                ProgressView(value: Double(read.done), total: Double(read.total)).controlSize(.small).tint(Theme.teal)
            } else if read.stage == .listing {
                ProgressView().progressViewStyle(.linear).controlSize(.small).tint(Theme.teal)
            }
            HStack(spacing: 5) {
                if read.stage == .done { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.teal) }
                Text(read.line)
            }
            .font(Theme.font(size: 12, weight: .semibold))
            .foregroundStyle(read.stage == .done ? Theme.teal : read.stage == .stopped ? Theme.amber : Theme.text2)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func whereItLives(_ drive: CatalogDrive) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "shippingbox").font(Theme.font(size: 11)).foregroundStyle(Theme.muted)
            TextField("Where it lives, like a shelf or box", text: Binding(
                get: { drive.whereItLives ?? "" },
                set: { catalog.setWhereItLives(drive.id, $0) }))
                .textFieldStyle(.plain)
                .font(Theme.font(size: 12))
                .foregroundStyle(Theme.text2)
        }
        .padding(.top, 2)
    }

    @ViewBuilder
    private func tileMenu(_ drive: CatalogDrive, plugged: Bool) -> some View {
        if drive.isMac {
            Button("Look again") { catalog.scanMac() }
        } else if drive.isPhotos {
            Button("Look again") { catalog.readPhotos() }
        } else if drive.isWebsite, let base = drive.basePath, let site = SiteImporter.siteURL(drive.name) {
            Button("Check the site for new photos") {
                importer.start(site: site, into: URL(fileURLWithPath: base).deletingLastPathComponent())
            }
        } else if plugged, let url = catalog.mounted[drive.id] {
            Button("Read it again") {
                if !viewModel.roots.contains(url) { viewModel.addRoot(url) }
                catalog.read(url)
            }
        }
        Button("Forget this drive", role: .destructive) { catalog.forget(drive.id) }
    }

    private func tileCard(_ drive: CatalogDrive, plugged: Bool) -> some View {
        let full = drive.fractionUsed
        let barColor = full > 0.85 ? Theme.coral : full > 0.7 ? Theme.amber : (plugged ? Theme.teal : Theme.muted)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: drive.isMac ? "laptopcomputer" : drive.isPhotos ? "photo.on.rectangle" : drive.isWebsite ? "globe" : plugged ? "externaldrive.fill" : "externaldrive")
                    .foregroundStyle(plugged ? Theme.text : Theme.muted)
                Text(drive.name)
                    .font(Theme.font(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(Theme.font(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.track)
                    Capsule().fill(barColor).frame(width: geo.size.width * full)
                }
            }
            .frame(height: 5)
            .opacity(drive.isPhotos || drive.isWebsite ? 0 : 1)
            Text(drive.isPhotos || drive.isWebsite ? "\(ByteFormat.string(drive.photoBytes + drive.videoBytes)) in all"
                                : "\(Int((full * 100).rounded()))% full · \(ByteFormat.string(drive.free)) free")
                .font(Theme.font(size: 12)).foregroundStyle(!drive.isPhotos && !drive.isWebsite && full > 0.85 ? Theme.coral : Theme.text3)
            Text(contents(drive)).font(Theme.font(size: 12)).foregroundStyle(Theme.text2)
            Text(status(drive, plugged: plugged)).font(Theme.font(size: 11)).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func contents(_ drive: CatalogDrive) -> String {
        guard drive.lastScanned != nil else { return "Not read yet" }
        var parts: [String] = []
        if drive.isPhotos {
            if drive.photoCount > 0 { parts.append("\(drive.photoCount.formatted()) photos") }
            if drive.videoCount > 0 { parts.append("\(drive.videoCount.formatted()) videos") }
            return parts.isEmpty ? "Empty" : parts.joined(separator: " · ")
        }
        if drive.videoCount > 0 { parts.append("\(ByteFormat.string(drive.videoBytes)) video") }
        if drive.photoCount > 0 { parts.append("\(drive.photoCount.formatted()) photos") }
        return parts.isEmpty ? "No photos or video" : parts.joined(separator: " · ")
    }

    private var runningImports: [SiteImporter.Job] {
        importer.jobs.values.filter { !$0.finished }.sorted { $0.host < $1.host }
    }

    private func importTile(_ job: SiteImporter.Job) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(job.host, systemImage: "globe").font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
            ProgressView(value: Double(job.pagesDone), total: Double(max(job.pagesTotal, 1)))
            Text("Bringing it in · \(job.saved) saved").font(Theme.font(size: 12)).foregroundStyle(Theme.text2)
            Text(job.pagesTotal > 0 ? "Page \(job.pagesDone) of \(job.pagesTotal)" : "Finding every page…")
                .font(Theme.font(size: 11)).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
    }

    private func status(_ drive: CatalogDrive, plugged: Bool) -> String {
        if drive.isWebsite {
            if importer.jobs[drive.name]?.finished == false { return "Checking for new photos…" }
            let where_ = drive.basePath.map { (($0 as NSString).deletingLastPathComponent as NSString).lastPathComponent } ?? ""
            return plugged ? "Website · saved in \(where_)" : "Website · its drive is unplugged"
        }
        if drive.isMac {
            return catalog.macScanning ? "Looking…" : "Desktop, Downloads, Documents, Movies, Pictures"
        }
        if drive.isPhotos { return catalog.photosReading ? "Looking…" : "Searchable by year and month" }
        if plugged { return "Plugged in" }
        return "In the drawer · last seen \(drive.lastSeen.formatted(.dateTime.month().day()))"
    }
}

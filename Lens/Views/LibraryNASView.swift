import SwiftUI

/// Getting ready for the NAS: how much footage there is with every copy counted once, how much is
/// doubled up across drives, which shoots have no backup (biggest first), and which drives hold
/// nothing of their own. Read only: nothing is moved or deleted from here.
struct LibraryNASView: View {
    @EnvironmentObject private var projects: ProjectStore
    @ObservedObject private var index = LibraryIndex.shared
    @ObservedObject private var links = LibraryLinks.shared
    @ObservedObject private var catalog = DriveCatalog.shared
    @State private var showAllAlone = false

    /// A shoot (a project's, or a folder not filed yet) that isn't safely on two drives.
    struct AtRisk: Identifiable {
        let id: String
        let name: String
        let detail: String
        /// What has no backup (or, for a partial backup, what the backup is missing).
        let bytes: Int64
        let status: BackupStatus
        let route: FootageRoute
    }

    var body: some View {
        let shelf = index.shelf(projects: projects.projects, links: links, catalog: catalog)
        let risks = atRisk(shelf)
        let alone = risks.filter { $0.status.level == .alone }.sorted { $0.bytes > $1.bytes }
        let partial = risks.filter { $0.status.level == .partial }.sorted { $0.bytes > $1.bytes }
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header
                if index.loading && index.items.isEmpty {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Reading your drives…") }
                        .font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
                } else if index.copies.drives.isEmpty {
                    Text("Add your drives in the Library and Lens will work out what's on each one.")
                        .font(Theme.font(size: 14)).foregroundStyle(Theme.muted).panel(padding: 20)
                } else {
                    numbers(aloneCount: alone.count)
                    aloneList(alone)
                    if !partial.isEmpty { partialList(partial) }
                    drivesList
                }
            }
            .padding(.horizontal, 32).padding(.vertical, 28)
            .frame(maxWidth: 980, alignment: .leading)
        }
        .background(Theme.ground)
        .onAppear { index.start() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Getting ready for the NAS").font(Theme.font(size: 24, weight: .bold)).foregroundStyle(Theme.text)
            Text("Before everything moves to one place: how much you have, what's already doubled up, and what has no backup yet. Lens only looks here. Nothing is moved or deleted.")
                .font(Theme.font(size: 14)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var driveIDs: [String] {
        catalog.drives.filter { !$0.isPhotos && !$0.isWebsite && index.copies.drives[$0.id] != nil }.map(\.id)
    }

    private func numbers(aloneCount: Int) -> some View {
        let book = index.copies
        let onlyOne = book.drives.values.reduce(Int64(0)) { $0 + $1.onlyHereBytes }
        let count = driveIDs.count
        let mac = catalog.drives.contains { $0.isMac && driveIDs.contains($0.id) }
        return HStack(alignment: .top, spacing: 14) {
            tile(ByteFormat.string(book.bytes), "All your footage, each file counted once",
                 "\(book.files.formatted()) photos and videos on \(count) drive\(count == 1 ? "" : "s")" + (mac ? ", counting your Mac" : ""))
            tile(ByteFormat.string(book.extraBytes), "Extra copies",
                 "The same files on more than one drive. The NAS only needs one of each.")
            tile(ByteFormat.string(onlyOne), "Only on one drive",
                 aloneCount == 0 ? "Every shoot has a backup." : "\(aloneCount) shoot\(aloneCount == 1 ? "" : "s") with no backup, listed below",
                 warn: onlyOne > 0)
        }
    }

    private func tile(_ number: String, _ title: String, _ detail: String, warn: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(warn ? Theme.amber : Theme.text3)
            HeadlineNumber(text: number, size: 28)
            Text(detail).font(Theme.font(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .panel(padding: 18)
    }

    // MARK: Shoots with no backup

    private func aloneList(_ alone: [AtRisk]) -> some View {
        let shown = showAllAlone ? alone : Array(alone.prefix(15))
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                SectionLabel("Only on one drive")
                Text("\(alone.count)").font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
            }
            if alone.isEmpty {
                Text("Every shoot is on at least two drives.").font(Theme.font(size: 14)).foregroundStyle(Theme.text2).panel(padding: 18)
            } else {
                Text("Copy these first: if that drive fails, they're gone. Biggest first.")
                    .font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
                rows(shown)
                if alone.count > 15 {
                    Button(showAllAlone ? "Show fewer" : "Show all \(alone.count)") { showAllAlone.toggle() }
                        .buttonStyle(.link).font(Theme.font(size: 13))
                }
            }
        }
    }

    private func partialList(_ partial: [AtRisk]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                SectionLabel("Backups missing files")
                Text("\(partial.count)").font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
            }
            Text("These are on two drives, but one copy doesn't have everything.")
                .font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
            rows(partial)
        }
    }

    private func rows(_ list: [AtRisk]) -> some View {
        VStack(spacing: 0) {
            ForEach(list) { r in
                NavigationLink(value: r.route) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(r.name).font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                            Text(r.detail).font(Theme.font(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
                            BackupLine(status: r.status, size: 11)
                        }
                        Spacer(minLength: 12)
                        Text(ByteFormat.string(r.bytes)).font(Theme.font(size: 13, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(Theme.text2)
                        Image(systemName: "chevron.right").font(Theme.font(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if r.id != list.last?.id { Divider().overlay(Theme.lineSoft) }
            }
        }
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line))
    }

    // MARK: Drives

    /// Every drive, the ones holding nothing of their own first: everything on them is on another drive too.
    private var drivesList: some View {
        let book = index.copies
        let ids = driveIDs.sorted { a, b in
            let oa = book.drives[a]?.onlyHereBytes ?? 0, ob = book.drives[b]?.onlyHereBytes ?? 0
            if (oa == 0) != (ob == 0) { return oa == 0 }
            return oa != ob ? oa > ob : name(a).localizedStandardCompare(name(b)) == .orderedAscending
        }
        let spare = ids.filter { (book.drives[$0]?.onlyHereBytes ?? 0) == 0 }
        return VStack(alignment: .leading, spacing: 10) {
            SectionLabel("Drives")
            Text(spare.isEmpty ? "Every drive holds something no other drive has."
                 : "\(BackupStatus.list(spare.map(name))) \(spare.count == 1 ? "holds" : "hold") nothing of \(spare.count == 1 ? "its" : "their") own: everything on \(spare.count == 1 ? "it" : "them") is on another drive too.")
                .font(Theme.font(size: 13)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                ForEach(ids, id: \.self) { id in
                    let s = book.drives[id] ?? CopyStats()
                    NavigationLink(value: FootageRoute.drive(id: id)) {
                        HStack(spacing: 12) {
                            Image(systemName: catalog.drives.first { $0.id == id }?.isMac == true ? "laptopcomputer" : "externaldrive")
                                .foregroundStyle(Theme.text3).frame(width: 20)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(name(id)).font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                                Text(seen(id)).font(Theme.font(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
                            }
                            Spacer(minLength: 12)
                            VStack(alignment: .trailing, spacing: 3) {
                                Text("\(ByteFormat.string(s.bytes)) of footage").font(Theme.font(size: 13)).monospacedDigit().foregroundStyle(Theme.text2)
                                Text(s.onlyHereBytes == 0 ? "Nothing of its own" : "\(ByteFormat.string(s.onlyHereBytes)) only here")
                                    .font(Theme.font(size: 12, weight: s.onlyHereBytes == 0 ? .regular : .medium))
                                    .foregroundStyle(s.onlyHereBytes == 0 ? Theme.text3 : Theme.amber)
                            }
                            Image(systemName: "chevron.right").font(Theme.font(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if id != ids.last { Divider().overlay(Theme.lineSoft) }
                }
            }
            .background(Theme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line))
        }
    }

    private func name(_ id: String) -> String { catalog.drives.first { $0.id == id }?.name ?? "A drive" }

    private func seen(_ id: String) -> String {
        guard let drive = catalog.drives.first(where: { $0.id == id }) else { return "" }
        if drive.isMac { return "This Mac" }
        return catalog.isPlugged(drive) ? "Plugged in now" : "Last plugged in \(drive.lastSeen.formatted(.dateTime.month(.abbreviated).day().year()))"
    }

    // MARK: Working it out

    private func atRisk(_ shelf: Shelf) -> [AtRisk] {
        var out: [AtRisk] = []
        for project in projects.projects {
            guard let spots = shelf.byProject[project.id], !spots.isEmpty else { continue }
            var parts: [String: CopyStats] = [:]
            var first = Date.distantFuture
            for i in spots where index.folders.indices.contains(i) {
                parts[index.folders[i].driveID, default: CopyStats()] += index.folders[i].copies
                first = min(first, index.folders[i].first)
            }
            guard let status = BackupStatus.of(parts, name: name), status.level != .safe else { continue }
            out.append(AtRisk(id: project.id.uuidString, name: project.name,
                              detail: detail(status, project.shootDate ?? (first == .distantFuture ? nil : first)),
                              bytes: bytes(parts, status), status: status, route: .shoot(project.id)))
        }
        for f in shelf.loose where !f.isPhotosDay {
            guard let status = BackupStatus.of([f.driveID: f.copies], name: name), status.level != .safe else { continue }
            out.append(AtRisk(id: f.id, name: f.name,
                              detail: detail(status, f.first == .distantFuture ? nil : f.first, in: f.parent),
                              bytes: bytes([f.driveID: f.copies], status), status: status,
                              route: .unsorted(driveID: f.driveID, folder: f.folder)))
        }
        return out
    }

    /// For a shoot with no backup, the size of what's only on one drive; for a partial backup, the whole shoot.
    private func bytes(_ parts: [String: CopyStats], _ status: BackupStatus) -> Int64 {
        status.level == .alone ? parts.values.reduce(0) { $0 + $1.onlyHereBytes } : parts.values.reduce(0) { $0 + $1.bytes }
    }

    /// When it was shot, which drives it's on (the status line names the drive when it's only on one),
    /// and the folder it sits in.
    private func detail(_ status: BackupStatus, _ date: Date?, in parent: String = "") -> String {
        var parts: [String] = []
        if let date { parts.append(date.formatted(.dateTime.month(.abbreviated).day().year())) }
        if status.level != .alone { parts.append("On " + BackupStatus.list(status.drives.map(name))) }
        if !parent.isEmpty { parts.append(parent) }
        return parts.isEmpty ? " " : parts.joined(separator: " · ")
    }
}

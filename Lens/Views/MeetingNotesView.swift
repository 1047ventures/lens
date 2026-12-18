import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The Zoom meeting summaries on a deal or project, newest first. Long summaries fold up.
struct MeetingNotesList: View {
    @EnvironmentObject private var zoom: ZoomNotes
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var deals: DealStore
    let notes: [MeetingNote]
    /// The project these notes are on, so it isn't offered in "Move to".
    var projectID: UUID? = nil
    @State private var open: Set<String> = []
    @State private var reading: MeetingNote?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(notes) { note in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Button { reading = note } label: {
                            Text(note.title).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                                .lineLimit(2).multilineTextAlignment(.leading)
                        }
                        .buttonStyle(.plain)
                        .help("Read the whole summary")
                        Spacer()
                        Text(note.date.formatted(date: .abbreviated, time: .omitted) + (note.minutes.map { " · \($0) min" } ?? ""))
                            .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                    }
                    if !note.summary.isEmpty {
                        Text(note.summary).font(Theme.font(size: 12)).foregroundStyle(Theme.text3)
                            .lineLimit(open.contains(note.id) ? nil : 6)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    HStack(spacing: 14) {
                        if note.hasDetails {
                            Button("Read the whole summary") { reading = note }
                                .buttonStyle(.plain).font(Theme.font(size: 12)).foregroundStyle(Palette.violet)
                        } else if note.summary.count > 300 {
                            Button(open.contains(note.id) ? "Show less" : "Show all") {
                                if open.contains(note.id) { open.remove(note.id) } else { open.insert(note.id) }
                            }
                            .buttonStyle(.plain).font(Theme.font(size: 12)).foregroundStyle(Palette.violet)
                        }
                        if let url = URL(string: note.link) {
                            Link(note.fromZoom ? "Open in Zoom ↗" : "Open in Gmail ↗", destination: url).font(Theme.font(size: 12))
                        }
                        Spacer()
                        let others = projects.active.filter { $0.id != projectID }
                        // Open inquiries that don't have a project page yet.
                        let inquiries = deals.deals.filter { $0.stage.isOpen && $0.projectID == nil }
                        if !others.isEmpty || !inquiries.isEmpty {
                            Menu("Move to…") {
                                if !others.isEmpty {
                                    Section("Projects") {
                                        ForEach(others) { p in
                                            Button(p.name) { zoom.move(note, toProject: p.id) }
                                        }
                                    }
                                }
                                if !inquiries.isEmpty {
                                    Section("Inquiries") {
                                        ForEach(inquiries) { d in
                                            Button(d.title.isEmpty ? d.client : "\(d.client) · \(d.title)") { zoom.move(note, toDeal: d.id) }
                                        }
                                    }
                                }
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                            .font(Theme.font(size: 12))
                            .help("Put this call on another project or inquiry. Lens remembers, so calls with the same people go there too.")
                        }
                        Button("Not sure where") { zoom.unassign(note) }
                            .buttonStyle(.plain).font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                            .help("Take this call off and put it under Not placed, so you can pick where it goes")
                        Button("Remove") { zoom.remove(note) }
                            .buttonStyle(.plain).font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                            .help("Take this call off. It isn't about any client. Ask Lens can still read it.")
                    }
                }
            }
        }
        .sheet(item: $reading) { note in
            MeetingNoteView(note: note)
        }
    }
}

/// One meeting summary on its own page: overview, every topic, next steps and who was there.
struct MeetingNoteView: View {
    let note: MeetingNote
    @Environment(\.dismiss) private var dismiss
    @State private var showTranscript = false

    /// Saves the transcript as a text file wherever she picks.
    private func saveTranscript(_ transcript: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        let day = note.date.formatted(.iso8601.year().month().day())
        panel.nameFieldStringValue = "\(note.title) \(day).txt".replacingOccurrences(of: "/", with: "-")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let text = "\(note.title)\n\(note.date.formatted(date: .complete, time: .shortened))\n\n\(transcript)\n"
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    ColorLabel(note.fromLens ? "Recorded call" : note.fromMyNotes ? "Zoom My Notes" : note.fromZoom ? "Zoom summary" : "Zoom summary email", Palette.violet)
                    Text(note.title).font(Theme.font(size: 22, weight: .bold)).foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(note.date.formatted(date: .complete, time: .shortened) + (note.minutes.map { " · \($0) min" } ?? ""))
                        .font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
                }
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.defaultAction)
            }
            .padding(24)
            Divider().overlay(Theme.line)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if let people = note.people, !people.isEmpty {
                        block("Who was there") {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(people, id: \.self) { p in
                                    HStack(spacing: 8) {
                                        Image(systemName: "person.fill").font(Theme.font(size: 11)).foregroundStyle(Palette.violet)
                                        Text(p.name).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                                        if !p.email.isEmpty && p.email != p.name {
                                            Text(p.email).font(Theme.font(size: 12)).foregroundStyle(Theme.muted).textSelection(.enabled)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    let overview = (note.overview ?? "").isEmpty ? note.summary : (note.overview ?? "")
                    if !overview.isEmpty {
                        block(note.fromZoom ? "Overview" : note.fromLens ? "In short" : "Summary") { FormattedText(text: overview) }
                    }
                    ForEach(Array((note.sections ?? []).enumerated()), id: \.offset) { _, section in
                        block(section.title.isEmpty ? "More" : section.title) { FormattedText(text: section.text) }
                    }
                    if let steps = note.nextSteps, !steps.isEmpty {
                        block(note.fromLens ? "Action items" : "Next steps") {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                                        Image(systemName: "arrow.right.circle").font(Theme.font(size: 12)).foregroundStyle(Palette.violet)
                                        Text(FormattedText.inline(step)).font(Theme.font(size: 14)).foregroundStyle(Theme.text2)
                                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                                    }
                                }
                            }
                        }
                    }
                    if let transcript = note.transcript, !transcript.isEmpty {
                        block("Transcript") {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(transcript).font(Theme.font(size: 13)).foregroundStyle(Theme.text2)
                                    .lineSpacing(3).lineLimit(showTranscript ? nil : 12)
                                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                                if transcript.split(separator: "\n").count > 12 || transcript.count > 1200 {
                                    Button(showTranscript ? "Show less" : "Show the whole transcript") { showTranscript.toggle() }
                                        .buttonStyle(.plain).font(Theme.font(size: 12)).foregroundStyle(Palette.violet)
                                }
                            }
                        }
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider().overlay(Theme.line)
            HStack(spacing: 14) {
                if let url = URL(string: note.link) {
                    Link(note.fromZoom ? "Open in Zoom ↗" : "Open in Gmail ↗", destination: url).font(Theme.font(size: 13))
                }
                if let transcript = note.transcript, !transcript.isEmpty {
                    Button("Download the transcript…") { saveTranscript(transcript) }
                        .buttonStyle(.plain).font(Theme.font(size: 13)).foregroundStyle(Palette.violet)
                }
                if let audio = note.audioPaths?.first(where: { FileManager.default.fileExists(atPath: $0) }) {
                    Button("Show the recording") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: audio)]) }
                        .buttonStyle(.plain).font(Theme.font(size: 13)).foregroundStyle(Palette.violet)
                }
                Spacer()
                Text(note.fromLens ? "Recorded by Lens on this Mac" : "Written by Zoom's AI Companion").font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
        .frame(minWidth: 560, idealWidth: 680, minHeight: 480, idealHeight: 680)
        .background(Theme.ground)
    }

    private func block<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(Theme.font(size: 11, weight: .bold)).tracking(0.8).foregroundStyle(Palette.violet)
            content()
        }
    }
}

/// A few lines of Zoom's text, with its bullet points and bold words shown properly.
private struct FormattedText: View {
    let text: String

    static func inline(_ line: String) -> AttributedString {
        (try? AttributedString(markdown: line, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(line)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                if let bullet = line.bullet {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Circle().fill(Theme.muted).frame(width: 4, height: 4)
                        Text(Self.inline(bullet)).font(Theme.font(size: 14)).foregroundStyle(Theme.text2)
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                    .padding(.leading, CGFloat(line.indent) * 14)
                } else {
                    Text(Self.inline(line.text)).font(Theme.font(size: 14)).foregroundStyle(Theme.text2)
                        .lineSpacing(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
        }
    }

    private struct Line {
        let text: String
        let bullet: String?
        let indent: Int
    }

    private var lines: [Line] {
        text.components(separatedBy: .newlines).compactMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return nil }
            let indent = min((raw.prefix(while: { $0 == " " || $0 == "\t" }).count) / 2, 3)
            for marker in ["- ", "* ", "• "] where trimmed.hasPrefix(marker) {
                return Line(text: trimmed, bullet: String(trimmed.dropFirst(marker.count)), indent: indent)
            }
            return Line(text: trimmed, bullet: nil, indent: 0)
        }
    }
}

/// Zoom summaries Lens wasn't sure about. For each one Lens asks "Which project is this for?", with its
/// best guess first, and offers Add project when the call looks like new work. Shows nothing when there are none.
struct UnmatchedNotesPanel: View {
    @EnvironmentObject private var zoom: ZoomNotes
    @State private var reading: MeetingNote?
    @State private var drafting: ProjectDraft?

    var body: some View {
        if !zoom.unmatched.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    ColorLabel("Not placed · \(zoom.unmatched.count)", Palette.violet)
                    Text("Calls with no clear match to an inquiry or project. Tell Lens where each one goes and it remembers.")
                        .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                }
                ForEach(zoom.unmatched) { note in
                    row(note)
                }
            }
            .panel(padding: 18)
            .accentBar(Palette.violet)
            .sheet(item: $reading) { note in
                MeetingNoteView(note: note)
            }
            .sheet(item: $drafting) { draft in
                ProjectDraftSheet(draft: draft)
            }
        }
    }

    private func row(_ note: MeetingNote) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(note.title).font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                Text("\(note.kindLabel) · \(note.date.formatted(date: .abbreviated, time: .omitted))\(note.minutes.map { " · \($0) min" } ?? "")")
                    .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                if !note.summary.isEmpty {
                    Text(note.summary).font(Theme.font(size: 13)).foregroundStyle(Theme.text3).lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 14) {
                    Button("Read the whole summary") { reading = note }
                        .buttonStyle(.plain).font(Theme.font(size: 12)).foregroundStyle(Palette.violet)
                    if let url = URL(string: note.link) {
                        Link(note.fromZoom ? "Open in Zoom ↗" : "Open the email ↗", destination: url).font(Theme.font(size: 12))
                    }
                }
            }
            Spacer(minLength: 8)
            NoteQuestion(note: note, drafting: $drafting)
        }
        .padding(12)
        .background(Theme.raised.opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

/// In Log-ins › Zoom, until Zoom is connected: whether any summaries have reached Gmail yet.
struct ZoomCheck: View {
    @EnvironmentObject private var zoom: ZoomNotes
    @EnvironmentObject private var logins: ConnectionStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: arrived ? "checkmark.circle.fill" : "clock")
                    .foregroundStyle(arrived ? Theme.teal : Theme.amber)
                Text(message).font(Theme.font(size: 13)).foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if logins.gmailReady {
                HStack(spacing: 10) {
                    Button("Check now") { Task { await zoom.check() } }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(zoom.checking)
                    if zoom.checking { ProgressView().controlSize(.small) }
                }
            }
            if let problem = zoom.problem {
                Text(problem).font(Theme.font(size: 12)).foregroundStyle(Theme.amber)
            }
        }
    }

    private var arrived: Bool { zoom.foundCount > 0 }

    private var message: String {
        if !logins.gmailReady { return "Sign in with Google above first. Lens finds your Zoom summaries in Gmail." }
        if zoom.checking { return "Looking for Zoom summaries…" }
        if arrived {
            let n = zoom.foundCount
            let when = zoom.newestSummary.map { " The newest is from \($0.formatted(date: .abbreviated, time: .omitted))." } ?? ""
            return "Working. Lens has found \(n) Zoom summar\(n == 1 ? "y" : "ies").\(when)"
        }
        if zoom.lastChecked != nil { return "No summaries yet. They arrive a few minutes after your next Zoom call ends." }
        return "Lens hasn't looked yet. Click Check now."
    }
}

/// "Which project is this for?" for one Zoom note, plus Add project when Lens has no guess
/// (it looks like new work).
struct NoteQuestion: View {
    @EnvironmentObject private var zoom: ZoomNotes
    let note: MeetingNote
    @Binding var drafting: ProjectDraft?

    var body: some View {
        let guess = zoom.bestGuess(for: note)
        HStack(alignment: .bottom, spacing: 8) {
            if guess == nil {
                Button("Add project") { drafting = ProjectDraft(project: zoom.draft(for: note), note: note) }
                    .buttonStyle(SecondaryButtonStyle())
                    .help("Looks like new work. Make a project for it, filled in from this call.")
            }
            WhichProjectMenu(guess: guess, includeDeals: true,
                             onPick: { zoom.assign(note, toProject: $0) },
                             onPickDeal: { zoom.assign(note, toDeal: $0) },
                             onNew: { drafting = ProjectDraft(project: zoom.draft(for: note), note: note) },
                             onNone: { zoom.dismiss(note) })
        }
    }
}

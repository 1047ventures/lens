import SwiftUI
import AppKit

// MARK: - Record call button

/// Record call, on a project's stage card or a person's page. She picks how the call happens, because that
/// decides what Lens listens to: a phone on speaker needs only the microphone, a call on this Mac needs the
/// computer's sound too.
struct RecordCallMenu<Label: View>: View {
    var projectID: UUID? = nil
    var personID: UUID? = nil
    @ViewBuilder let label: () -> Label
    @ObservedObject private var recorder = CallRecorder.shared

    var body: some View {
        if recorder.isActive {
            Button { RecorderPanel.show() } label: { label() }
                .help("A call is being recorded. Show the recording bar.")
        } else {
            Menu {
                Button("Phone call on speaker") {
                    Task { await recorder.start(kind: .phone, projectID: projectID, personID: personID) }
                }
                Button("Zoom, Meet or Teams on this Mac") {
                    Task { await recorder.start(kind: .onThisMac, projectID: projectID, personID: personID) }
                }
            } label: {
                label()
            }
            .menuIndicator(.hidden)
            .help("Record a call. Lens writes the transcript, a summary and the action items, and keeps them here.")
        }
    }
}

/// The Record call button on a project's dark stage card.
struct StageRecordButton: View {
    let projectID: UUID
    @ObservedObject private var recorder = CallRecorder.shared

    var body: some View {
        let c = Theme.current
        RecordCallMenu(projectID: projectID) {
            HStack(spacing: 6) {
                Image(systemName: recorder.isActive ? "record.circle.fill" : "record.circle")
                Text(recorder.isActive ? "Recording" : "Record call")
            }
            .font(Theme.font(size: 13, weight: .bold))
            .foregroundStyle(recorder.isActive ? Theme.coral : c.sideText)
            .padding(.horizontal, 14)
            .frame(minHeight: 38)
            .background(Capsule().fill(c.sideText.opacity(0.12)))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
    }
}

// MARK: - The floating bar

/// The small bar that floats over every window while a call is recorded, so she can see it from Zoom too.
@MainActor
enum RecorderPanel {
    private static var panel: NSPanel?

    static func show() {
        if panel == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 150),
                            styleMask: [.titled, .nonactivatingPanel, .fullSizeContentView, .utilityWindow],
                            backing: .buffered, defer: false)
            p.titleVisibility = .hidden
            p.titlebarAppearsTransparent = true
            p.isMovableByWindowBackground = true
            p.level = .floating
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.standardWindowButton(.closeButton)?.isHidden = true
            p.standardWindowButton(.miniaturizeButton)?.isHidden = true
            p.standardWindowButton(.zoomButton)?.isHidden = true
            let host = NSHostingView(rootView: RecorderBar())
            host.sizingOptions = [.preferredContentSize]
            p.contentView = host
            if let screen = NSScreen.main?.visibleFrame {
                p.setFrameTopLeftPoint(NSPoint(x: screen.maxX - 460, y: screen.maxY - 20))
            }
            panel = p
        }
        panel?.orderFrontRegardless()
    }

    static func hide() {
        panel?.orderOut(nil)
    }
}

/// Timer, Pause and Stop, the reminder to tell people, and the last words heard.
struct RecorderBar: View {
    @ObservedObject private var recorder = CallRecorder.shared
    @State private var confirmDiscard = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch recorder.phase {
            case .idle:
                idle
            case .writing:
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Writing up your call").font(Theme.font(size: 14, weight: .bold)).foregroundStyle(Theme.text)
                        Text(recorder.progress).font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                    }
                }
            case .recording, .paused:
                recording
            }
        }
        .padding(16)
        .frame(width: 440, alignment: .leading)
        .background(Theme.panel)
        .confirmationDialog("Throw away this recording?", isPresented: $confirmDiscard) {
            Button("Throw it away", role: .destructive) { recorder.discard() }
        } message: {
            Text("Nothing from this call is kept.")
        }
    }

    @ViewBuilder private var idle: some View {
        if let problem = recorder.problem {
            Text(problem).font(Theme.font(size: 13)).foregroundStyle(Theme.amber)
                .fixedSize(horizontal: false, vertical: true)
        }
        HStack {
            Spacer()
            Button("Close") { recorder.problem = nil; RecorderPanel.hide() }.buttonStyle(SecondaryButtonStyle())
        }
    }

    @ViewBuilder private var recording: some View {
        let paused = recorder.phase == .paused
        HStack(spacing: 10) {
            Circle().fill(paused ? Theme.muted : Theme.coral).frame(width: 10, height: 10)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(Self.clock(recorder.elapsed(at: context.date)))
                    .font(Theme.font(size: 18, weight: .bold)).monospacedDigit().foregroundStyle(Theme.text)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(paused ? "Paused" : recorder.with.isEmpty ? "Recording a call" : "Call with \(recorder.with)")
                    .font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Text(recorder.hearingComputer ? "Hearing your microphone and this Mac's sound" : "Hearing your microphone")
                    .font(Theme.font(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 6)
            Button(paused ? "Resume" : "Pause") { paused ? recorder.resume() : recorder.pause() }
                .buttonStyle(SecondaryButtonStyle())
            Button("Stop") { recorder.stop() }
                .buttonStyle(PrimaryButtonStyle())
            Menu {
                Button("Throw away this recording", role: .destructive) { confirmDiscard = true }
            } label: {
                Image(systemName: "ellipsis").foregroundStyle(Theme.muted)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        Text("Let everyone know you're recording.")
            .font(Theme.font(size: 12, weight: .semibold)).foregroundStyle(Theme.amber)
        if let problem = recorder.problem {
            Text(problem).font(Theme.font(size: 12)).foregroundStyle(Theme.amber)
                .fixedSize(horizontal: false, vertical: true)
        }
        Text(recorder.live.isEmpty ? "The words you say show here as Lens hears them." : "…" + recorder.live)
            .font(Theme.font(size: 13)).foregroundStyle(recorder.live.isEmpty ? Theme.muted : Theme.text2)
            .lineLimit(2, reservesSpace: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let t = Int(seconds)
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }
}

// MARK: - After the call

/// Shown once a recorded call is written up: where it went, the short summary, and the updates Lens suggests,
/// each with Add and Undo, plus a recap email she can copy or open in Mail. Nothing is sent.
struct FinishedCallSheet: View {
    let call: FinishedCall
    @ObservedObject private var recorder = CallRecorder.shared
    @EnvironmentObject private var navigator: Navigator
    @EnvironmentObject private var zoom: ZoomNotes
    @Environment(\.dismiss) private var dismiss
    /// Suggestions she added, with how to undo each.
    @State private var added: [UUID: () -> Void] = [:]
    @State private var reading = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                ColorLabel("Call recorded", Palette.violet)
                Text(call.note.title).font(Theme.font(size: 22, weight: .bold)).foregroundStyle(Theme.text)
                Text(placeLine).font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
            }
            .padding(24)
            Divider().overlay(Theme.line)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if !call.note.summary.isEmpty {
                        Text(call.note.summary).font(Theme.font(size: 14)).foregroundStyle(Theme.text2)
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                    if let pid = call.projectID, !call.suggestions.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionLabel("From the call")
                            ForEach(call.suggestions) { s in
                                HStack(alignment: .firstTextBaseline, spacing: 12) {
                                    Image(systemName: added[s.id] == nil ? "sparkles" : "checkmark.circle.fill")
                                        .foregroundStyle(added[s.id] == nil ? Palette.violet : Theme.teal)
                                    Text(s.text).font(Theme.font(size: 13)).foregroundStyle(Theme.text)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 8)
                                    if let undo = added[s.id] {
                                        Button("Undo") { undo(); added[s.id] = nil }.buttonStyle(SecondaryButtonStyle())
                                    } else {
                                        Button("Add") { if let undo = recorder.apply(s, to: pid) { added[s.id] = undo } }
                                            .buttonStyle(PrimaryButtonStyle())
                                    }
                                }
                            }
                        }
                    }
                    if let email = call.email {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionLabel("Recap email")
                            Text(email.subject).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                            Text(email.body).font(Theme.font(size: 13)).foregroundStyle(Theme.text2)
                                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                                .background(Theme.raised.opacity(0.5)).clipShape(RoundedRectangle(cornerRadius: 10))
                            HStack(spacing: 10) {
                                Button(copied ? "Copied" : "Copy") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(email.subject + "\n\n" + email.body, forType: .string)
                                    copied = true
                                }
                                .buttonStyle(SecondaryButtonStyle())
                                Button("Open in Mail") { openInMail(email) }.buttonStyle(SecondaryButtonStyle())
                                Text("Nothing is sent until you send it.").font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                            }
                        }
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider().overlay(Theme.line)
            HStack(spacing: 10) {
                Button("Read the call notes") { reading = true }.buttonStyle(SecondaryButtonStyle())
                if let pid = call.projectID {
                    Button("Open the project") {
                        navigator.projectTabs[pid] = .tab(.notes)
                        navigator.openProject(pid)
                        close()
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
                Spacer()
                Button("Done") { close() }.buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
        .frame(minWidth: 560, idealWidth: 640, minHeight: 420, idealHeight: 600)
        .background(Theme.ground)
        .sheet(isPresented: $reading) { MeetingNoteView(note: zoom.note(id: call.note.id) ?? call.note) }
    }

    private var placeLine: String {
        let when = call.note.date.formatted(.dateTime.month(.abbreviated).day())
        let length = call.note.minutes.map { " · \($0) min" } ?? ""
        if let name = call.projectName { return "\(when)\(length) · Saved on \(name), under Meeting notes" }
        return "\(when)\(length) · Saved under Not placed on the Projects page, so you can pick its project"
    }

    private func close() {
        recorder.finished = nil
        dismiss()
    }

    private func openInMail(_ email: RecapEmail) {
        var c = URLComponents()
        c.scheme = "mailto"
        c.path = call.to
        c.queryItems = [URLQueryItem(name: "subject", value: email.subject), URLQueryItem(name: "body", value: email.body)]
        if let url = c.url { NSWorkspace.shared.open(url) }
    }
}

import SwiftUI

// MARK: - Typing or talking

/// A text box with a microphone: she can type, or tap the mic and talk (the same listening as Ask Lens, which
/// keeps every word through long pauses). The owner holds the `voice` so it can stop listening when she saves.
struct DictationEditor: View {
    @Binding var text: String
    @ObservedObject var voice: VoiceInput
    var placeholder: String
    var minHeight: CGFloat = 90
    /// What was already typed when she tapped the mic; what she says goes after it.
    @State private var base = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .font(Theme.font(size: 14))
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: minHeight)
                    .padding(.leading, 6).padding(.vertical, 6).padding(.trailing, 40)
                if text.isEmpty {
                    Text(placeholder)
                        .font(Theme.font(size: 14)).foregroundStyle(Theme.muted)
                        .padding(.horizontal, 11).padding(.vertical, 6)
                        .allowsHitTesting(false)
                }
            }
            .background(Theme.raised.opacity(0.5))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(voice.listening ? Theme.coral.opacity(0.6) : Theme.line))
            .overlay(alignment: .topTrailing) {
                Button {
                    if !voice.listening { base = text.trimmingCharacters(in: .whitespacesAndNewlines) }
                    voice.toggle()
                } label: {
                    Image(systemName: voice.listening ? "stop.circle.fill" : "mic.circle.fill").font(Theme.font(size: 24))
                        .symbolEffect(.pulse, isActive: voice.listening)
                }
                .buttonStyle(.plain)
                .foregroundStyle(voice.listening ? Theme.coral : Theme.text3)
                .help(voice.listening ? "Stop listening" : "Talk instead of typing")
                .padding(8)
            }
            if voice.listening {
                HStack(spacing: 6) {
                    Image(systemName: "waveform").font(Theme.font(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.coral)
                        .symbolEffect(.variableColor.iterative, isActive: true)
                    Text("Listening. Pause as long as you like, then tap stop when you're done.")
                        .font(Theme.font(size: 11)).foregroundStyle(Theme.text2)
                }
            } else if let problem = voice.problem {
                Text(problem).font(Theme.font(size: 11)).foregroundStyle(Theme.amber).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: voice.text) { _, spoken in
            guard !spoken.isEmpty else { return }
            text = base.isEmpty ? spoken : base + " " + spoken
        }
        .onDisappear { voice.cancel() }
    }
}

// MARK: - The Notes tab

/// Her own notes on one project, newest first, typed or dictated, each one dated and easy to change or delete.
/// "How it went" sits here too, so the lessons are all in one place.
struct ProjectJournalTab: View {
    let project: Project
    let onHowItWent: () -> Void
    @EnvironmentObject private var projects: ProjectStore
    @StateObject private var voice = VoiceInput()
    @State private var draft = ""
    @State private var changing: ProjectNote?
    @State private var deleting: ProjectNote?

    private var notes: [ProjectNote] { (project.notes ?? []).sorted { $0.date > $1.date } }

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 16) {
                composer.panel(padding: 20)
                if notes.isEmpty {
                    Text("No notes yet. Anything worth remembering about this job goes here: what the client cared about, what took longer than planned, what you'd change.")
                        .font(Theme.font(size: 14)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(notes) { noteRow($0) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 20) {
                HowItWentBox(project: project, onChange: onHowItWent).panel(padding: 20)
                // While quoting and planning the card is already at the top of the page.
                if project.stage.order > ProjectStage.deposit.order { PastLessonsCard(project: project, always: true) }
            }
            .frame(width: 340)
        }
        .sheet(item: $changing) { NoteEditSheet(projectID: project.id, note: $0) }
        .confirmationDialog("Delete this note?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete", role: .destructive) {
                if let n = deleting { projects.deleteNote(n.id, on: project.id) }
                deleting = nil
            }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: {
            Text("It's gone for good once you delete it.")
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel("Add a note")
            DictationEditor(text: $draft, voice: voice,
                            placeholder: "Type here, or tap the mic and talk.", minHeight: 80)
            HStack {
                Text("Ask Lens reads your notes, and brings the lessons back when you quote similar work.")
                    .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                Button("Save note") { save() }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func noteRow(_ note: ProjectNote) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(note.date.formatted(date: .abbreviated, time: .shortened))
                    .font(Theme.font(size: 12, weight: .semibold)).foregroundStyle(Theme.muted)
                if note.edited != nil {
                    Text("changed").font(Theme.font(size: 11)).foregroundStyle(Theme.muted)
                }
                Spacer()
                Button("Change") { changing = note }
                    .buttonStyle(.plain)
                    .font(Theme.font(size: 12, weight: .semibold)).foregroundStyle(Theme.teal)
                Button("Delete") { deleting = note }
                    .buttonStyle(.plain)
                    .font(Theme.font(size: 12, weight: .semibold)).foregroundStyle(Theme.muted)
            }
            Text(note.text)
                .font(Theme.font(size: 14)).foregroundStyle(Theme.text2)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .panel(padding: 16)
    }

    private func save() {
        voice.cancel()
        projects.addNote(draft, to: project.id)
        draft = ""
    }
}

/// Change one note, by typing or talking.
private struct NoteEditSheet: View {
    let projectID: UUID
    let note: ProjectNote
    @EnvironmentObject private var projects: ProjectStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var voice = VoiceInput()
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Change this note").font(Theme.display(size: 22)).foregroundStyle(Theme.text)
            Text("From " + note.date.formatted(date: .abbreviated, time: .shortened))
                .font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
            DictationEditor(text: $text, voice: voice, placeholder: "Type here, or tap the mic and talk.", minHeight: 160)
            HStack {
                Spacer()
                Button("Cancel") { voice.cancel(); dismiss() }.buttonStyle(SecondaryButtonStyle())
                Button("Save") {
                    voice.cancel()
                    projects.changeNote(note.id, to: text, on: projectID)
                    dismiss()
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 520)
        .onAppear { text = note.text }
    }
}

// MARK: - How it went

/// Her notes on how the project went, kept for pricing the next one.
struct HowItWentBox: View {
    let project: Project
    let onChange: () -> Void

    var body: some View {
        let note = (project.reflection ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel("How it went")
            Text(note.isEmpty ? "What you quoted, what it really took, and what you'd do differently. Lens brings it back when you quote similar work."
                              : note)
                .font(Theme.font(size: 14))
                .foregroundStyle(note.isEmpty ? Theme.muted : Theme.text2)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Button(note.isEmpty ? "+ Add how it went" : "Change") { onChange() }
                .buttonStyle(.plain)
                .font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.teal)
        }
    }
}

// MARK: - From past projects

/// Up to three lessons from past projects with the same client or the same kind of work, in her own words.
/// Shows while a project is being quoted, and before the shoot as a reminder of what went well and what to watch for.
struct PastLessonsCard: View {
    let project: Project
    /// Show it at any step (the Notes tab); otherwise only while quoting and planning.
    var always = false
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var deals: DealStore
    @EnvironmentObject private var navigator: Navigator

    private var planning: Bool { [.booked, .deposit].contains(project.stage) }

    var body: some View {
        let early = project.stage == .lead || planning
        let quote = deals.quote(for: project)
        let lessons = PastLessons.lessons(for: project, extra: quote?.title ?? "", in: projects.projects)
        if (always || early) && !lessons.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                ColorLabel(planning ? "Before the shoot" : "From past projects", Palette.violet)
                Text(planning ? "From similar past jobs: what went well and what to watch for."
                              : "What you learned on similar jobs, in your own words.")
                    .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(lessons) { lesson in
                    Button { navigator.openProject(lesson.project.id) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(lesson.project.name) · \(lesson.why)")
                                .font(Theme.font(size: 12, weight: .semibold)).foregroundStyle(Theme.muted)
                                .lineLimit(1)
                            Text(lesson.text)
                                .font(Theme.font(size: 14)).foregroundStyle(Theme.text2)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(Theme.raised.opacity(0.5))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Open \(lesson.project.name)")
                }
            }
            .panel(padding: 18)
            .accentBar(Palette.violet)
        }
    }
}

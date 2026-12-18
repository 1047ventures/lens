import SwiftUI

extension ProjectStore {
    /// Puts a project's key date on her own calendar, or brings the event it already has up to date.
    /// No one is invited. Returns nil when it worked, or one plain sentence about what went wrong.
    func putOnCalendar(_ dateID: UUID, of projectID: UUID, logins: ConnectionStore) async -> String? {
        guard let p = project(id: projectID), let k = p.keyDates?.first(where: { $0.id == dateID }) else { return nil }
        let span = k.calendarSpan
        let title = k.calendarTitle(project: p.name)
        let location = (k.location ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let notes = (k.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let made: (id: String, calendar: String)
            if let id = k.calendarEventID, !id.isEmpty {
                made = try await logins.updateCalendarEvent(id, title: title, start: span.start, end: span.end, allDay: span.allDay,
                                                            location: location, notes: notes)
            } else {
                made = try await logins.addCalendarEvent(title: title, start: span.start, end: span.end, allDay: span.allDay,
                                                         location: location, notes: notes)
            }
            if made.id != k.calendarEventID {
                edit(projectID) { p in
                    var list = p.keyDates ?? []
                    guard let i = list.firstIndex(where: { $0.id == dateID }) else { return }
                    list[i].calendarEventID = made.id.isEmpty ? nil : made.id
                    p.setKeyDates(list)
                }
            }
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? "Your calendar didn't take it. Try again in a moment."
        }
    }

    /// Takes a key date off the project, and its event off her calendar if Lens put one there.
    func removeKeyDate(_ dateID: UUID, of projectID: UUID, logins: ConnectionStore) {
        guard let p = project(id: projectID), let k = p.keyDates?.first(where: { $0.id == dateID }) else { return }
        if let id = k.calendarEventID { logins.removeCalendarEvent(id) }
        edit(projectID) { $0.setKeyDates(($0.keyDates ?? []).filter { $0.id != dateID }) }
    }
}

/// The Dates tab: every date on the project in order, the next one picked out, each on her calendar.
struct ProjectDatesTab: View {
    let project: Project
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var logins: ConnectionStore
    @State private var editing: KeyDate?
    @State private var adding = false
    @State private var removing: KeyDate?
    @State private var problem: String?
    @State private var working: Set<UUID> = []

    var body: some View {
        let dates = project.dates
        let next = project.nextKeyDate
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    SectionLabel("Dates")
                    Text("Each date you add goes on your Google Calendar too. No one is invited.")
                        .font(Theme.font(size: 13)).foregroundStyle(Theme.text3)
                }
                Spacer()
                Button { adding = true } label: { Label("Add date", systemImage: "plus") }
                    .buttonStyle(PrimaryButtonStyle())
            }
            if let problem {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.amber)
                    Text(problem).font(Theme.font(size: 13)).foregroundStyle(Theme.text2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("OK") { self.problem = nil }.buttonStyle(.link).font(Theme.font(size: 12))
                }
                .panel(padding: 14)
                .accentBar(Theme.amber)
            }
            if dates.isEmpty {
                Text("No dates yet. Click Add date to set the shoot day, a call, a delivery or anything else for this project.")
                    .font(Theme.font(size: 14)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .panel(padding: 22)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(dates) { k in row(k, isNext: k.id == next?.id) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(isPresented: $adding) {
            KeyDateSheet(start: nil) { save($0) }
        }
        .sheet(item: $editing) { k in
            KeyDateSheet(start: k) { save($0) }
        }
        .confirmationDialog("Take this date off?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Take it off", role: .destructive) {
                if let k = removing { projects.removeKeyDate(k.id, of: project.id, logins: logins) }
                removing = nil
            }
            Button("Keep it", role: .cancel) { removing = nil }
        } message: {
            Text(removing?.calendarEventID == nil ? "It comes off this project." : "It comes off this project and off your calendar.")
        }
    }

    // MARK: A date

    private func row(_ k: KeyDate, isNext: Bool) -> some View {
        let tint = KeyDatesCard.color(k.kind)
        return HStack(alignment: .center, spacing: 14) {
            Image(systemName: k.kind.icon)
                .font(Theme.font(size: 15)).foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.15))
                .clipShape(RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(k.title).font(Theme.font(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                    if isNext {
                        Text("Next")
                            .font(Theme.font(size: 11, weight: .bold))
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Theme.teal.opacity(0.18))
                            .foregroundStyle(Theme.teal)
                            .clipShape(Capsule())
                    }
                }
                Text(whenText(k)).font(Theme.font(size: 13)).foregroundStyle(Theme.text2)
                let place = (k.location ?? "").trimmingCharacters(in: .whitespaces)
                if !place.isEmpty {
                    Label(place, systemImage: "mappin.and.ellipse")
                        .font(Theme.font(size: 12)).foregroundStyle(Theme.text3)
                }
                let note = (k.note ?? "").trimmingCharacters(in: .whitespaces)
                if !note.isEmpty {
                    Text(note).font(Theme.font(size: 12)).foregroundStyle(Theme.text3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            calendarState(k)
            Button("Edit") { editing = k }
                .buttonStyle(SecondaryButtonStyle())
            Button { removing = k } label: {
                Image(systemName: "trash").font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
            }
            .buttonStyle(.plain).help("Take this date off")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(padding: 16)
        .overlay {
            if isNext { RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.teal, lineWidth: 2) }
        }
        .opacity(k.isAhead ? 1 : 0.6)
    }

    /// "Tue, Mar 3, 9:00 AM" with the year when it isn't this year, and "Today" or "Tomorrow" when close.
    private func whenText(_ k: KeyDate) -> String {
        let cal = Calendar.current
        var day = k.date.formatted(.dateTime.weekday(.wide).month(.wide).day())
        if !cal.isDate(k.date, equalTo: Date(), toGranularity: .year) { day += ", \(cal.component(.year, from: k.date))" }
        if cal.isDateInToday(k.date) { day = "Today" } else if cal.isDateInTomorrow(k.date) { day = "Tomorrow" }
        return k.hasTime == true ? day + ", " + k.date.formatted(date: .omitted, time: .shortened) : day + ", all day"
    }

    @ViewBuilder private func calendarState(_ k: KeyDate) -> some View {
        if working.contains(k.id) {
            ProgressView().controlSize(.small)
        } else if k.calendarEventID != nil {
            Label("On your calendar", systemImage: "checkmark.circle.fill")
                .font(Theme.font(size: 12)).foregroundStyle(Theme.teal)
        } else if k.isAhead {
            Button("Put on calendar") { Task { await sync(k.id) } }
                .buttonStyle(.link).font(Theme.font(size: 12))
                .help("Add this date to your Google Calendar")
        }
    }

    // MARK: Saving

    private func save(_ k: KeyDate) {
        let hadIt = project.keyDates?.contains { $0.id == k.id } == true
        projects.edit(project.id) { p in
            var list = p.keyDates ?? []
            if let i = list.firstIndex(where: { $0.id == k.id }) { list[i] = k } else { list.append(k) }
            p.setKeyDates(list)
            if !hadIt { p.events.append(ProjectEvent(text: "Added a date: \(k.title), \(k.when)")) }
        }
        // A new date always goes on the calendar; a changed one updates the event it has.
        if !hadIt || k.calendarEventID != nil {
            Task { await sync(k.id) }
        }
    }

    private func sync(_ id: UUID) async {
        working.insert(id)
        problem = await projects.putOnCalendar(id, of: project.id, logins: logins)
            .map { "The date is saved on the project, but it didn't go on your calendar. \($0)" }
        working.remove(id)
    }
}

/// Add or change one date: what it is, the day, an optional time, where and a note.
struct KeyDateSheet: View {
    @Environment(\.dismiss) private var dismiss
    let start: KeyDate?
    let done: (KeyDate) -> Void

    @State private var kind: KeyDateKind = .shoot
    @State private var label = ""
    @State private var date = Date()
    @State private var withTime = false
    @State private var length: ShootLength = .full
    @State private var hours = 4.0
    @State private var location = ""
    @State private var note = ""

    init(start: KeyDate?, done: @escaping (KeyDate) -> Void) {
        self.start = start
        self.done = done
        let cal = Calendar.current
        let base = start?.date ?? cal.date(bySettingHour: 9, minute: 0, second: 0, of: Date().addingTimeInterval(7 * 86400)) ?? Date()
        _kind = State(initialValue: start?.kind ?? .shoot)
        _label = State(initialValue: start?.label ?? "")
        _date = State(initialValue: base)
        _withTime = State(initialValue: start?.hasTime == true)
        _length = State(initialValue: start?.length ?? .full)
        _hours = State(initialValue: start?.hours ?? 4)
        _location = State(initialValue: start?.location ?? "")
        _note = State(initialValue: start?.note ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(start == nil ? "Add a date" : "Change this date").font(Theme.font(size: 18, weight: .bold))
            Picker("What it is", selection: $kind) {
                ForEach(KeyDateKind.allCases) { k in Label(k.label, systemImage: k.icon).tag(k) }
            }
            if kind == .other {
                TextField("Name it", text: $label).textFieldStyle(.roundedBorder)
            }
            if kind == .shoot {
                Picker("How long", selection: $length) {
                    ForEach(ShootLength.allCases) { Text($0.label).tag($0) }
                }
                if length == .hours {
                    Stepper("\(hours.formatted(.number.precision(.fractionLength(0...1)))) hours", value: $hours, in: 0.5...12, step: 0.5)
                }
            }
            DatePicker("Day", selection: $date, displayedComponents: [.date])
            Toggle("Set a time", isOn: $withTime)
            if withTime {
                DatePicker("Time", selection: $date, displayedComponents: [.hourAndMinute])
            }
            TextField("Where (optional)", text: $location).textFieldStyle(.roundedBorder)
            TextField("Note (optional)", text: $note, axis: .vertical).lineLimit(1...4).textFieldStyle(.roundedBorder)
            Text(start?.calendarEventID != nil || start == nil
                 ? "It goes on your Google Calendar as \"\(preview.calendarTitle(project: "this project"))\". No one is invited."
                 : "This date isn't on your calendar. Use Put on calendar on the Dates tab to add it.")
                .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle())
                Button(start == nil ? "Add date" : "Save") {
                    done(preview)
                    dismiss()
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 440)
    }

    /// The date as it will be saved.
    private var preview: KeyDate {
        var k = start ?? KeyDate(kind: kind, date: date)
        k.kind = kind
        k.date = withTime ? date : Calendar.current.startOfDay(for: date)
        k.hasTime = withTime ? true : nil
        let own = label.trimmingCharacters(in: .whitespaces)
        k.label = kind == .other && !own.isEmpty ? own : nil
        k.length = kind == .shoot ? length : nil
        k.hours = kind == .shoot && length == .hours ? hours : nil
        let place = location.trimmingCharacters(in: .whitespacesAndNewlines)
        k.location = place.isEmpty ? nil : place
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        k.note = text.isEmpty ? nil : text
        return k
    }
}

import SwiftUI
import AppKit

// The full calendar: a month at a time, her Google (or Mac) calendar events and her project key dates
// together. Click a day to see everything on it; click an event to see its details.

struct CalendarView: View {
    @EnvironmentObject private var logins: ConnectionStore
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var navigator: Navigator
    @State private var month = Calendar.current.dateInterval(of: .month, for: Date())?.start ?? Date()
    @State private var selected = Calendar.current.startOfDay(for: Date())
    @State private var events: [LensCalendarEvent] = []
    @State private var loading = false
    /// Which months are loaded, so going back and forth doesn't fetch again.
    @State private var loadedRange: (start: Date, end: Date)?

    private var cal: Calendar { Calendar.current }

    /// The days shown: whole weeks from the one holding the 1st to the one holding the last day.
    private var days: [Date] {
        guard let first = cal.dateInterval(of: .weekOfMonth, for: month)?.start,
              let monthEnd = cal.date(byAdding: .month, value: 1, to: month),
              let lastWeek = cal.dateInterval(of: .weekOfMonth, for: monthEnd.addingTimeInterval(-1))?.end else { return [] }
        var out: [Date] = []
        var day = first
        while day < lastWeek {
            out.append(day)
            day = cal.date(byAdding: .day, value: 1, to: day) ?? lastWeek
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            if !logins.googleCalendarReady && logins.calendarAccess != .fullAccess {
                connectNote
            }
            HStack(alignment: .top, spacing: 18) {
                grid.frame(minWidth: 520)
                dayPanel.frame(width: 320)
            }
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 26)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: month) { await load() }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            Text(month.formatted(.dateTime.month(.wide).year()))
                .font(Theme.display(size: 28)).foregroundStyle(Theme.text)
            if loading { ProgressView().controlSize(.small) }
            Spacer()
            Button("Today") {
                month = cal.dateInterval(of: .month, for: Date())?.start ?? Date()
                selected = cal.startOfDay(for: Date())
            }
            .buttonStyle(SecondaryButtonStyle())
            HStack(spacing: 4) {
                arrow("chevron.left", by: -1, help: "Last month")
                arrow("chevron.right", by: 1, help: "Next month")
            }
            if let url = URL(string: "https://calendar.google.com"), logins.googleCalendarReady {
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Label("Google Calendar", systemImage: "arrow.up.right.square")
                }
                .buttonStyle(SecondaryButtonStyle())
                .help("Open Google Calendar in your browser")
            }
        }
    }

    private func arrow(_ icon: String, by step: Int, help: String) -> some View {
        Button {
            month = cal.date(byAdding: .month, value: step, to: month) ?? month
        } label: {
            Image(systemName: icon).font(Theme.font(size: 13, weight: .semibold))
                .frame(width: 30, height: 28)
                .background(Theme.raised).clipShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.text2)
        .help(help)
    }

    private var connectNote: some View {
        Button {
            navigator.open(.logins)
        } label: {
            Label("Connect your calendar in Log-ins to see your events here. Project dates show either way.", systemImage: "calendar.badge.plus")
                .font(Theme.font(size: 12.5, weight: .semibold))
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.amber)
    }

    // MARK: Month grid

    private var grid: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)
        return VStack(spacing: 6) {
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(Array(days.prefix(7)), id: \.self) { day in
                    Text(day.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                        .font(Theme.font(size: 10, weight: .bold)).tracking(0.6)
                        .foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(days, id: \.self) { day in
                    DayCell(day: day, inMonth: cal.isDate(day, equalTo: month, toGranularity: .month),
                            isSelected: cal.isDate(day, inSameDayAs: selected),
                            keyDates: projects.active.keyDates(on: day), events: events(on: day),
                            onSelect: { selected = day },
                            onOpenProject: { navigator.openProject($0) })
                }
            }
        }
    }

    // MARK: The selected day

    private var dayPanel: some View {
        let keyDates = projects.active.keyDates(on: selected)
        let dayEvents = events(on: selected)
        return VStack(alignment: .leading, spacing: 12) {
            Text(selected.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                .font(Theme.font(size: 16, weight: .bold)).foregroundStyle(Theme.text)
            if keyDates.isEmpty && dayEvents.isEmpty {
                Text(loading ? "Checking your calendar…" : "Nothing on this day.")
                    .font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
            }
            ForEach(keyDates) { item in
                Button { navigator.openProject(item.project.id) } label: {
                    HStack(alignment: .top, spacing: 10) {
                        RoundedRectangle(cornerRadius: 2).fill(KeyDatesCard.color(item.date.kind)).frame(width: 4)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.project.name).font(Theme.font(size: 13.5, weight: .semibold)).foregroundStyle(Theme.text)
                            Text(item.date.hasTime == true ? "\(item.date.title), \(item.date.date.formatted(date: .omitted, time: .shortened))" : item.date.title)
                                .font(Theme.font(size: 12)).foregroundStyle(Theme.text2)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right").font(Theme.font(size: 10, weight: .semibold)).foregroundStyle(Theme.muted)
                    }
                    .padding(10)
                    .background(Theme.raised.opacity(0.6)).clipShape(RoundedRectangle(cornerRadius: 9))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open \(item.project.name)")
            }
            ForEach(dayEvents) { e in
                HStack(alignment: .top, spacing: 10) {
                    RoundedRectangle(cornerRadius: 2).fill(Palette.blue).frame(width: 4)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(e.title).font(Theme.font(size: 13.5, weight: .semibold)).foregroundStyle(Theme.text)
                        Text(EventDetails.when(e)).font(Theme.font(size: 12)).foregroundStyle(Theme.text2)
                        if let place = e.location, !place.isEmpty {
                            Text(place).font(Theme.font(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(10)
                .background(Theme.raised.opacity(0.6)).clipShape(RoundedRectangle(cornerRadius: 9))
                .eventDetails(e)
            }
            Spacer(minLength: 0)
        }
        .panel(padding: 16)
    }

    // MARK: Data

    private func events(on day: Date) -> [LensCalendarEvent] {
        let start = cal.startOfDay(for: day)
        let end = cal.date(byAdding: .day, value: 1, to: start) ?? start
        // An event shows on every day it covers (a two-day shoot shows on both). All-day events end at
        // midnight after their last day, so they stop there.
        return events.filter { $0.start < end && ($0.end > start || ($0.start >= start && $0.start < end)) }
            .sorted { ($0.allDay ? 0 : 1, $0.start) < ($1.allDay ? 0 : 1, $1.start) }
    }

    private func load() async {
        guard let first = days.first, let last = days.last,
              let end = cal.date(byAdding: .day, value: 1, to: last) else { return }
        if let r = loadedRange, r.start <= first, r.end >= end { return }
        loading = true
        let found = await logins.calendarEvents(from: first, to: end)
        var seen = Set<String>()
        let fresh = found.filter { seen.insert("\($0.title)|\($0.start)").inserted }
        // Keep what's already loaded for other months, swap in this range.
        events = events.filter { $0.end <= first || $0.start >= end } + fresh
        loadedRange = loadedRange.map { (min($0.start, first), max($0.end, end)) } ?? (first, end)
        loading = false
    }
}

/// One day in the month: its number, then key dates and events, as many as fit.
private struct DayCell: View {
    let day: Date
    let inMonth: Bool
    let isSelected: Bool
    let keyDates: [ProjectKeyDate]
    let events: [LensCalendarEvent]
    let onSelect: () -> Void
    let onOpenProject: (UUID) -> Void
    @State private var hover = false

    private static let most = 3
    private var isToday: Bool { Calendar.current.isDateInToday(day) }

    var body: some View {
        let total = keyDates.count + events.count
        let shownKeys = Array(keyDates.prefix(Self.most))
        let shownEvents = Array(events.prefix(max(0, Self.most - shownKeys.count)))
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(day.formatted(.dateTime.day()))
                    .font(Theme.font(size: 12.5, weight: isToday ? .bold : .medium)).monospacedDigit()
                    .foregroundStyle(isToday ? Theme.onTeal : (inMonth ? Theme.text : Theme.muted.opacity(0.6)))
                    .frame(minWidth: 22, minHeight: 22)
                    .background(isToday ? Theme.teal : .clear)
                    .clipShape(Circle())
                Spacer()
            }
            ForEach(shownKeys) { item in
                Button { onOpenProject(item.project.id) } label: {
                    chip(item.date.kind == .shoot ? item.project.name : "\(item.date.title): \(item.project.name)",
                         color: KeyDatesCard.color(item.date.kind), solid: true)
                }
                .buttonStyle(.plain)
                .help("\(item.date.title), \(item.project.name). Click to open the project.")
            }
            ForEach(shownEvents) { e in
                chip(e.allDay ? e.title : "\(e.start.formatted(date: .omitted, time: .shortened)) \(e.title)",
                     color: Palette.blue, solid: e.allDay)
                    .eventDetails(e)
            }
            if total > Self.most {
                Text("+\(total - Self.most) more").font(Theme.font(size: 10, weight: .semibold)).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(5)
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
        .background(isSelected ? Theme.teal.opacity(0.12) : (hover ? Theme.raised : Theme.raised.opacity(inMonth ? 0.5 : 0.2)))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(isSelected ? Theme.teal.opacity(0.6) : .clear))
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover { hover = $0 }
    }

    private func chip(_ text: String, color: Color, solid: Bool) -> some View {
        Text(text)
            .font(Theme.font(size: 10.5, weight: .semibold)).lineLimit(1)
            .foregroundStyle(solid ? Theme.ground : Theme.text)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(solid ? color : color.opacity(0.2))
            .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

// MARK: - Event details

extension View {
    /// Makes this view open the event's details when clicked.
    func eventDetails(_ event: LensCalendarEvent) -> some View { modifier(EventDetailsOnClick(event: event)) }
}

private struct EventDetailsOnClick: ViewModifier {
    let event: LensCalendarEvent
    @State private var open = false

    func body(content: Content) -> some View {
        Button { open = true } label: { content.contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .help("\(event.title). Click for details.")
            .popover(isPresented: $open, arrowEdge: .trailing) { EventDetails(event: event) }
    }
}

/// What's in a calendar event: when, where, who, the call link and the notes.
struct EventDetails: View {
    let event: LensCalendarEvent

    /// "Fri, Dec 5 · 2:00 to 3:00 PM", "All day, Fri, Dec 5", or a range across days.
    static func when(_ e: LensCalendarEvent) -> String {
        let cal = Calendar.current
        let dayStyle = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
        if e.allDay {
            let last = cal.date(byAdding: .day, value: -1, to: e.end) ?? e.end
            return cal.isDate(e.start, inSameDayAs: last) || last < e.start
                ? "All day, \(e.start.formatted(dayStyle))"
                : "All day, \(e.start.formatted(dayStyle)) to \(last.formatted(dayStyle))"
        }
        let time = { (d: Date) in d.formatted(date: .omitted, time: .shortened) }
        return cal.isDate(e.start, inSameDayAs: e.end)
            ? "\(e.start.formatted(dayStyle)) · \(time(e.start)) to \(time(e.end))"
            : "\(e.start.formatted(dayStyle)), \(time(e.start)) to \(e.end.formatted(dayStyle)), \(time(e.end))"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(event.title).font(Theme.font(size: 17, weight: .bold)).foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(Self.when(event)).font(Theme.font(size: 13)).foregroundStyle(Theme.text2)
                }
                if let place = event.location, !place.isEmpty {
                    row("mappin.and.ellipse", place) {
                        var parts = URLComponents(string: "https://maps.apple.com/")
                        parts?.queryItems = [URLQueryItem(name: "q", value: place)]
                        return parts?.url
                    }
                }
                if let call = event.meetingLink {
                    Button {
                        NSWorkspace.shared.open(call)
                    } label: {
                        Label("Join the call", systemImage: "video.fill")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }
                if !event.guests.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(event.guests.count == 1 ? "1 guest" : "\(event.guests.count) guests", systemImage: "person.2")
                            .font(Theme.font(size: 12, weight: .semibold)).foregroundStyle(Theme.muted)
                        ForEach(event.guests.prefix(12), id: \.self) { name in
                            Text(name).font(Theme.font(size: 13)).foregroundStyle(Theme.text).textSelection(.enabled)
                        }
                        if event.guests.count > 12 {
                            Text("and \(event.guests.count - 12) more").font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                        }
                    }
                }
                if let notes = event.notes, !notes.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Notes", systemImage: "text.alignleft")
                            .font(Theme.font(size: 12, weight: .semibold)).foregroundStyle(Theme.muted)
                        Text(notes).font(Theme.font(size: 13)).foregroundStyle(Theme.text)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack(spacing: 6) {
                    Image(systemName: "calendar").font(Theme.font(size: 11))
                    Text(event.calendar).font(Theme.font(size: 12)).lineLimit(1)
                    Spacer()
                    if let link = event.link {
                        Button("Open in Google Calendar") { NSWorkspace.shared.open(link) }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                }
                .foregroundStyle(Theme.muted)
            }
            .padding(18)
        }
        .frame(width: 340)
        .frame(maxHeight: 460)
        .background(Theme.panel)
    }

    private func row(_ icon: String, _ text: String, link: () -> URL?) -> some View {
        let url = link()
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).font(Theme.font(size: 12)).foregroundStyle(Theme.muted).frame(width: 16)
            Text(text).font(Theme.font(size: 13)).foregroundStyle(Theme.text).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let url {
                Button("Map") { NSWorkspace.shared.open(url) }.buttonStyle(.link).font(Theme.font(size: 12))
            }
        }
    }
}

import SwiftUI
import AppKit

/// Everyone the user works with: clients, directors, interviewees, crew, vendors and leads.
struct PeopleView: View {
    @EnvironmentObject private var people: PeopleStore
    @EnvironmentObject private var deals: DealStore
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var navigator: Navigator
    @EnvironmentObject private var appearance: Appearance
    @State private var query = ""
    @State private var tag: String?
    @State private var onID: UUID?
    @State private var creating = false
    @State private var scanning = false
    @State private var bringing: PeopleImport.Kind?

    var body: some View {
        Group {
            if let person = people.person(id: navigator.personID) {
                PersonDetailView(person: person)
            } else if appearance.simple {
                simpleList
            } else {
                list
            }
        }
        .sheet(isPresented: $creating) {
            PersonEditor(initial: nil) { people.add($0); navigator.personID = $0.id }
        }
        .sheet(isPresented: $scanning) { CardScanView() }
        .sheet(item: $bringing) { BringInSheet(kind: $0) }
    }

    // MARK: Simple

    /// Real people only: someone Lens made from an automatic email address stays out of sight.
    private func isRobot(_ p: Person) -> Bool {
        p.automatic && p.dealIDs.isEmpty && p.projectIDs.isEmpty && !p.emails.isEmpty && p.emails.allSatisfy(Senders.isAutomated)
    }

    private struct Standing {
        var working: Bool
        var latest: String?
    }

    private func standing(_ p: Person) -> Standing {
        let theirProjects = people.projects(for: p)
        let theirDeals = people.deals(for: p)
        if let proj = theirProjects.first(where: { $0.stage != .archived }) {
            return Standing(working: true, latest: "On \(proj.name)")
        }
        if let deal = theirDeals.first(where: { $0.stage.isOpen }) {
            return Standing(working: true, latest: "Asked about \(deal.title.isEmpty ? "a project" : deal.title)")
        }
        if let proj = theirProjects.first { return Standing(working: false, latest: "Worked on \(proj.name)") }
        if let deal = theirDeals.first { return Standing(working: false, latest: deal.title.isEmpty ? nil : "Asked about \(deal.title)") }
        return Standing(working: false, latest: nil)
    }

    private func heardText(_ p: Person) -> String? {
        guard let last = people.lastInTouch(p) else { return nil }
        let days = max(0, Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: last), to: Calendar.current.startOfDay(for: Date())).day ?? 0)
        switch days {
        case 0: return "In touch today"
        case 1: return "In touch yesterday"
        case 2..<14: return "In touch \(days) days ago"
        case 14..<60: return "In touch \(days / 7) weeks ago"
        default: return days < 730 ? "In touch \(days / 30) months ago" : "In touch over a year ago"
        }
    }

    /// The groups that have someone in them, in their usual order; she can rearrange or hide them.
    private func simpleBoxes(now: [Person], rest: [Person], stands: [UUID: Standing]) -> [PageBox] {
        var boxes: [PageBox] = []
        if !now.isEmpty {
            boxes.append(PageBox("now", "Working with now", color: Theme.teal, half: !rest.isEmpty) { simpleGroup("Working with now", now, stands) })
        }
        if !rest.isEmpty {
            boxes.append(PageBox("rest", "Everyone else", color: Palette.slate, half: !now.isEmpty) { simpleGroup(now.isEmpty ? "Everyone" : "Everyone else", rest, stands) })
        }
        return boxes
    }

    private var simpleList: some View {
        let visible = people.search(query).filter { !isRobot($0) }
        let stands = Dictionary(uniqueKeysWithValues: visible.map { ($0.id, standing($0)) })
        let now = visible.filter { stands[$0.id]?.working == true }
        let rest = visible.filter { stands[$0.id]?.working != true }
        return ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("People").font(Theme.display(size: 34)).foregroundStyle(Theme.text)
                        Text("Find someone and see who they are to you.")
                            .font(Theme.font(size: 15)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Button("Add a person") { creating = true }.buttonStyle(PrimaryButtonStyle())
                }
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                    TextField("Search by name, company or email", text: $query).textFieldStyle(.plain)
                        .font(Theme.font(size: 14))
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Theme.panel)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))

                if people.people.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("No one here yet").font(Theme.display(size: 20)).foregroundStyle(Theme.text)
                        Text("People show up here by themselves when they ask about work, join a project or come to a call. You can also add someone with Add a person.")
                            .font(Theme.font(size: 14)).foregroundStyle(Theme.muted)
                    }
                    .panel(padding: 22)
                } else if visible.isEmpty {
                    Text("No one matches that.").font(Theme.font(size: 14)).foregroundStyle(Theme.muted).panel()
                }
                ArrangeablePage("people", columns: true, spacing: 28, boxes: simpleBoxes(now: now, rest: rest, stands: stands))
            }
            .padding(.horizontal, 48)
            .padding(.vertical, 40)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func simpleGroup(_ title: String, _ list: [Person], _ stands: [UUID: Standing]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(Theme.display(size: 20)).foregroundStyle(Theme.text)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 16, alignment: .top)], alignment: .leading, spacing: 16) {
                ForEach(list) { simpleCard($0, stands[$0.id]) }
            }
        }
    }

    private func simpleCard(_ p: Person, _ stand: Standing?) -> some View {
        let sub = p.subtitle
        let line = [stand?.latest, heardText(p)].compactMap { $0 }.joined(separator: ". ")
        return Button { navigator.personID = p.id } label: {
            HStack(alignment: .top, spacing: 12) {
                PersonBadge(person: p, size: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text(p.name).font(Theme.display(size: 17)).foregroundStyle(Theme.text).lineLimit(1)
                    if !sub.isEmpty {
                        Text(sub).font(Theme.font(size: 13)).foregroundStyle(Theme.text2).lineLimit(1)
                    }
                    if !line.isEmpty {
                        Text(line)
                            .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .panel()
    }

    private var filtered: [Person] {
        var list = people.search(query)
        if let tag { list = list.filter { $0.tags.contains(tag) } }
        if let onID {
            if let project = projects.project(id: onID) { list = list.filter { PeopleStore.isOn($0, project) } }
            else { list = list.filter { $0.dealIDs.contains(onID) } }
        }
        return list
    }

    private var onName: String? {
        guard let onID else { return nil }
        return projects.project(id: onID)?.name ?? deals.deal(id: onID)?.title
    }

    /// Everything's boxes in their usual order; the search and filters stay at the top.
    private var everythingBoxes: [PageBox] {
        var boxes: [PageBox] = []
        if !people.recentlyAdded.isEmpty {
            boxes.append(PageBox("recent", "Added recently", color: Palette.blue) { RecentlyAddedPanel() })
        }
        if !people.followUpsDue.isEmpty || !people.goneQuiet.isEmpty {
            boxes.append(PageBox("checkIns", "Worth a check-in", color: Theme.amber) { followUps })
        }
        boxes.append(PageBox("everyone", "The list of people", color: Theme.teal) {
            VStack(alignment: .leading, spacing: 26) {
            if people.people.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("No one here yet")
                        .font(Theme.font(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Text("Everyone on your deals, projects and Zoom calls shows up here by itself, and so does anyone who emails you about work once Google is connected in Log-ins. You can also scan business cards or bring in LinkedIn, Facebook and Instagram.")
                        .font(Theme.font(size: 14))
                        .foregroundStyle(Theme.muted)
                }
                .panel(padding: 22)
            } else if filtered.isEmpty {
                Text("No one matches that.")
                    .font(Theme.font(size: 14))
                    .foregroundStyle(Theme.text3)
                    .panel()
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    SectionLabel("\(title) · \(filtered.count)")
                    VStack(spacing: 0) {
                        ForEach(Array(filtered.enumerated()), id: \.element.id) { index, person in
                            if index > 0 { Divider().overlay(Theme.lineSoft) }
                            PersonRow(person: person) { navigator.personID = person.id }
                        }
                    }
                    .background(Theme.panel)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line))
                }
            }
    
            }
        })
        return boxes
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("People")
                            .font(Theme.font(size: 30, weight: .bold))
                            .foregroundStyle(Theme.text)
                        Text("Everyone you work with, and everything you've done together.")
                            .font(Theme.font(size: 15))
                            .foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    HStack(spacing: 10) {
                        Menu("Bring in people") {
                            Button("From LinkedIn") { bringing = .linkedIn }
                            Button("From Facebook or Instagram") { bringing = .meta }
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        Button("Clear out junk") { people.tidy() }
                            .buttonStyle(SecondaryButtonStyle())
                            .help("Removes auto-replies, companies and one-way emails Lens added, unless they're on a deal or project or you've added anything to them")
                        Button("Scan a card") { scanning = true }
                            .buttonStyle(SecondaryButtonStyle())
                        Button("Add a person") { creating = true }
                            .buttonStyle(PrimaryButtonStyle())
                    }
                }

                filters

                ArrangeablePage("people", spacing: 26, boxes: everythingBoxes)
            }
            .padding(.horizontal, 48)
            .padding(.vertical, 40)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var title: String {
        var parts: [String] = [tag.map { $0 + "s" } ?? "Everyone"]
        if let onName { parts.append("on \(onName)") }
        return parts.joined(separator: " ")
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                TextField("Search by name, email, company or notes", text: $query)
                    .textFieldStyle(.plain)
                    .font(Theme.font(size: 14))
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Theme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
            .frame(maxWidth: 520)

            HStack(spacing: 8) {
                TagChip(text: "Everyone", color: Theme.teal, selected: tag == nil) { tag = nil }
                ForEach(PersonTag.allCases) { t in
                    TagChip(text: t.rawValue, color: t.color, selected: tag == t.rawValue) {
                        tag = tag == t.rawValue ? nil : t.rawValue
                    }
                }
            }

            let active = projects.projects.filter { $0.stage != .archived }
            if !active.isEmpty || !deals.open.isEmpty {
                FlowLayout(spacing: 8) {
                    ForEach(active) { p in
                        TagChip(text: p.name, color: p.stage.color, selected: onID == p.id) {
                            onID = onID == p.id ? nil : p.id
                        }
                        .help("\(p.stage.label) · show everyone on this project")
                    }
                    ForEach(deals.open) { d in
                        TagChip(text: d.title, color: ProjectStage.lead.color, selected: onID == d.id) {
                            onID = onID == d.id ? nil : d.id
                        }
                        .help("Open the project · show everyone on it")
                    }
                }
            }
        }
    }

    @ViewBuilder private var followUps: some View {
        let due = people.followUpsDue
        let quiet = people.goneQuiet
        if !due.isEmpty || !quiet.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                ColorLabel("Worth a check-in · \(due.count + quiet.count)", Theme.amber)
                ForEach(due) { p in
                    checkInRow(p, detail: followUpText(p))
                }
                ForEach(quiet, id: \.person.id) { item in
                    checkInRow(item.person, detail: "On \(item.deal.title) · not in touch for \(item.days) days", deal: item.deal.id)
                }
            }
            .panel()
            .accentBar(Theme.amber)
        }
    }

    private func checkInRow(_ p: Person, detail: String, deal: UUID? = nil) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(p.name).font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                Text(detail).font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
            }
            Spacer()
            // Helper already wrote them a message: that's where to send it from.
            if BackOffice.shared.readyOutreach(deal: deal, person: p.id) != nil {
                Button("Message ready in Outreach") { navigator.open(.helper) }
                    .buttonStyle(SecondaryButtonStyle())
            }
            Button("Open") { navigator.personID = p.id }
                .buttonStyle(SecondaryButtonStyle())
        }
    }

    private func followUpText(_ p: Person) -> String {
        guard let date = p.followUp else { return "" }
        let when = Calendar.current.isDateInToday(date) ? "Follow up today" : "Follow up was due \(date.formatted(.dateTime.month(.abbreviated).day()))"
        return p.followUpNote.isEmpty ? when : "\(when) · \(p.followUpNote)"
    }
}

/// A small round tag button used for filters and on a person's page.
struct TagChip: View {
    let text: String
    let color: Color
    var selected = false
    var action: (() -> Void)?

    var body: some View {
        let label = Text(text)
            .font(Theme.font(size: 12, weight: .semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(color.opacity(selected ? 0.32 : 0.12))
            .foregroundStyle(selected ? Theme.text : color)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(color.opacity(selected ? 0.7 : 0.3)))
        if let action {
            Button(action: action) { label }.buttonStyle(.plain)
        } else {
            label
        }
    }
}

/// A round badge with someone's initials.
struct PersonBadge: View {
    let person: Person
    var size: CGFloat = 34

    var body: some View {
        let color = person.tags.first.map(PersonTag.color(for:)) ?? Palette.slate
        Text(person.initials)
            .font(Theme.font(size: size * 0.38, weight: .bold))
            .frame(width: size, height: size)
            .background(color.opacity(0.22))
            .foregroundStyle(color)
            .clipShape(Circle())
    }
}

struct PersonRow: View {
    @EnvironmentObject private var people: PeopleStore
    let person: Person
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                PersonBadge(person: person)
                VStack(alignment: .leading, spacing: 3) {
                    Text(person.name)
                        .font(Theme.font(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Text(person.subtitle.isEmpty ? "No details yet" : person.subtitle)
                        .font(Theme.font(size: 13))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 16)
                HStack(spacing: 6) {
                    ForEach(person.tags.prefix(3), id: \.self) { TagChip(text: $0, color: PersonTag.color(for: $0)) }
                }
                Text(lastText)
                    .font(Theme.font(size: 12))
                    .foregroundStyle(person.isFollowUpDue() ? Theme.amber : Theme.text3)
                    .frame(width: 120, alignment: .trailing)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var lastText: String {
        if person.isFollowUpDue() { return "Follow up due" }
        guard let last = people.lastInTouch(person) else { return "" }
        return "In touch \(last.formatted(.dateTime.month(.abbreviated).day()))"
    }
}

// MARK: - One person's page

// MARK: - Sheets

struct PersonEditor: View {
    let initial: Person?
    let onSave: (Person) -> Void
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var peopleStore: PeopleStore

    @State private var name = ""
    @State private var emails = ""
    @State private var phone = ""
    @State private var company = ""
    @State private var role = ""
    @State private var link = ""
    @State private var met = ""
    @State private var tags: [String] = []
    @State private var notes = ""
    @State private var introducedBy: UUID?

    static let metOptions = ["Referral", "Website", "Instagram", "Facebook", "LinkedIn", "Email", "Event", "Networking event", "Festival", "Repeat client"]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(initial == nil ? "Add a person" : "Edit \(initial!.name)")
                .font(Theme.font(size: 20, weight: .bold))
            Form {
                TextField("Name", text: $name, prompt: Text("Jordan Reyes"))
                TextField("Email", text: $emails, prompt: Text("Separate more than one with commas"))
                TextField("Phone", text: $phone)
                TextField("Company", text: $company)
                TextField("Role", text: $role, prompt: Text("Director, producer, bride…"))
                TextField("Instagram or website", text: $link, prompt: Text("@handle or website"))
                HStack {
                    TextField("How you met", text: $met)
                    Menu("Pick") {
                        ForEach(Self.metOptions, id: \.self) { option in Button(option) { met = option } }
                    }
                    .fixedSize()
                }
                Picker("Introduced by", selection: $introducedBy) {
                    Text("No one").tag(UUID?.none)
                    ForEach(peopleStore.sorted.filter { $0.id != initial?.id && !$0.name.isEmpty }) { p in
                        Text(p.company.isEmpty ? p.name : "\(p.name), \(p.company)").tag(UUID?.some(p.id))
                    }
                }
                LabeledContent("Tags") {
                    HStack(spacing: 6) {
                        ForEach(PersonTag.allCases) { t in
                            TagChip(text: t.rawValue, color: t.color, selected: tags.contains(t.rawValue)) {
                                if tags.contains(t.rawValue) { tags.removeAll { $0 == t.rawValue } } else { tags.append(t.rawValue) }
                            }
                        }
                    }
                }
                TextField("Notes", text: $notes, axis: .vertical)
                    .lineLimit(3...8)
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(initial == nil ? "Add person" : "Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 560)
        .onAppear(perform: loadInitial)
    }

    private func loadInitial() {
        guard let p = initial else { return }
        name = p.name
        emails = p.emails.joined(separator: ", ")
        phone = p.phone
        company = p.company
        role = p.role
        link = p.link
        met = p.met
        tags = p.tags
        notes = p.notes
        introducedBy = p.introducedBy
    }

    private func save() {
        var p = initial ?? Person(name: name)
        p.name = name.trimmingCharacters(in: .whitespaces)
        p.emails = emails.split(whereSeparator: { $0 == "," || $0 == " " || $0 == ";" })
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { $0.contains("@") }
        p.phone = phone
        p.company = company
        p.role = role
        p.link = link
        p.met = met
        // Keep any tags that aren't one of the standard six.
        p.tags = tags
        p.notes = notes
        p.introducedBy = introducedBy == p.id ? nil : introducedBy
        onSave(p)
        dismiss()
    }
}

struct PersonFollowUpSheet: View {
    let person: Person
    @EnvironmentObject private var people: PeopleStore
    @Environment(\.dismiss) private var dismiss
    @State private var date = Calendar.current.date(byAdding: .day, value: 7, to: Date()) ?? Date()
    @State private var note = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Follow up with \(person.name)").font(Theme.font(size: 20, weight: .bold))
            Text("Lens puts them on Today when the day comes.").font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
            HStack(spacing: 8) {
                ForEach([("Tomorrow", 1), ("In a week", 7), ("In two weeks", 14), ("In a month", 30)], id: \.1) { label, days in
                    Button(label) { date = Calendar.current.date(byAdding: .day, value: days, to: Date()) ?? date }
                        .buttonStyle(SecondaryButtonStyle())
                }
            }
            Form {
                DatePicker("On", selection: $date, displayedComponents: .date)
                TextField("About", text: $note, prompt: Text("Send the edit, ask about the next shoot…"))
            }
            .formStyle(.grouped)
            HStack {
                if person.followUp != nil {
                    Button("Clear follow-up") { people.setFollowUp(nil, for: person); dismiss() }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { people.setFollowUp(date, note: note, for: person); dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 520)
        .onAppear {
            if let f = person.followUp { date = f }
            note = person.followUpNote
        }
    }
}

struct LogTouchSheet: View {
    let person: Person
    @EnvironmentObject private var people: PeopleStore
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Log a chat with \(person.name)").font(Theme.font(size: 20, weight: .bold))
            Text("A call, a coffee, a hello at an event. It counts as being in touch.")
                .font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
            TextField("What you talked about", text: $text, axis: .vertical)
                .lineLimit(2...6)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { people.logTouch(text.trimmingCharacters(in: .whitespacesAndNewlines), for: person); dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 480)
    }
}

/// Pick someone from People (for merging, or adding to a project).
struct PersonPicker: View {
    let title: String
    var note = ""
    var excluding: Set<UUID> = []
    var allowNew = false
    let onPick: (Person) -> Void
    @EnvironmentObject private var people: PeopleStore
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(Theme.font(size: 20, weight: .bold))
            if !note.isEmpty { Text(note).font(Theme.font(size: 13)).foregroundStyle(Theme.muted) }
            TextField("Search", text: $query).textFieldStyle(.roundedBorder)
            let matches = people.search(query).filter { !excluding.contains($0.id) }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(matches.prefix(60)) { p in
                        Button {
                            onPick(p)
                            dismiss()
                        } label: {
                            HStack(spacing: 10) {
                                PersonBadge(person: p, size: 26)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(p.name).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                                    if !p.subtitle.isEmpty { Text(p.subtitle).font(Theme.font(size: 11)).foregroundStyle(Theme.muted) }
                                }
                                Spacer()
                            }
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    if matches.isEmpty {
                        Text("No one matches.").font(Theme.font(size: 13)).foregroundStyle(Theme.muted).padding(.vertical, 8)
                    }
                }
            }
            .frame(height: 300)
            HStack {
                if allowNew, !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button("Add \(query.trimmingCharacters(in: .whitespaces)) as someone new") {
                        let p = Person(name: query.trimmingCharacters(in: .whitespaces))
                        people.add(p)
                        onPick(p)
                        dismiss()
                    }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 460)
    }
}

/// Puts a person on one of the user's projects.
struct ProjectPickerSheet: View {
    let person: Person
    @EnvironmentObject private var people: PeopleStore
    @EnvironmentObject private var projects: ProjectStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add \(person.name) to a project").font(Theme.font(size: 20, weight: .bold))
            let mine = Set(people.projects(for: person).map(\.id))
            let choices = projects.projects.filter { !mine.contains($0.id) }
                .sorted { ($0.stage == .archived ? 1 : 0, $0.name) < ($1.stage == .archived ? 1 : 0, $1.name) }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(choices) { p in
                        Button {
                            people.link(person, project: p.id)
                            dismiss()
                        } label: {
                            HStack {
                                Text(p.name).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                                Spacer()
                                Text(p.stage.label).font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                            }
                            .padding(.vertical, 7)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    if choices.isEmpty {
                        Text("No other projects yet.").font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
                    }
                }
            }
            .frame(height: 300)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 440)
    }
}

/// The people on a project or deal, shown on its page.
struct PeoplePanel: View {
    enum Target { case project(UUID), deal(UUID) }
    let target: Target
    var accent: Color = Palette.orchid
    @EnvironmentObject private var people: PeopleStore
    @EnvironmentObject private var navigator: Navigator
    @State private var adding = false

    private var list: [Person] {
        switch target {
        case .project(let id): return people.people(onProject: id)
        case .deal(let id): return people.people(onDeal: id)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ColorLabel("People · \(list.count)", accent)
            ForEach(list) { p in
                Button { navigator.openPerson(p.id) } label: {
                    HStack(spacing: 10) {
                        PersonBadge(person: p, size: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(p.name).font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                            Text(([p.role] + p.tags).filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(Theme.font(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if case .project = target {
                Button("Add someone") { adding = true }
                    .buttonStyle(.plain)
                    .font(Theme.font(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.teal)
            }
        }
        .panel()
        .accentBar(accent)
        .sheet(isPresented: $adding) {
            PersonPicker(title: "Add someone to this project", note: "Pick someone from People, or type a new name.",
                         excluding: Set(list.map(\.id)), allowNew: true) { p in
                if case .project(let id) = target { people.link(p, project: id) }
            }
        }
    }
}

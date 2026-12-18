import SwiftUI

// The cards along the top of a project page (money and deliverables, beside the stage card) and the
// timeline underneath: everything that happened on the project, newest first.

/// A card on the project page: white (or the look's panel), rounded, filling the height of its row.
private struct TopCard: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Theme.look == .daylight ? .clear : Theme.line))
            .shadow(color: Color(hex: 0x003631).opacity(Theme.look == .daylight ? 0.07 : 0), radius: 10, y: 3)
    }
}

// MARK: - Money

/// What it's worth, what's been invoiced, what's come in and what's still owed, as one bar.
struct ProjectMoneyCard: View {
    let project: Project
    let books: ProjectBooks
    /// Opens the full money tab, where there is one.
    var openMore: (() -> Void)? = nil
    @EnvironmentObject private var money: MoneyStore
    @EnvironmentObject private var deals: DealStore
    @State private var fixing = false

    var body: some View {
        // Only the invoices and payments on this project count, never others for the same client.
        let invoices = money.receivables.filter { $0.projectID == project.id }
        let invoiced = invoices.reduce(0) { $0 + $1.amount }
        let paid = books.received
        let quoted: Double? = project.stage == .lead ? deals.quote(for: project).flatMap { deals.value(of: $0) } ?? books.price : books.price
        let total = max(quoted ?? 0, invoiced, paid)
        let owed = project.stage == .lead ? 0 : max(0, (quoted ?? invoiced) - paid)
        let open = invoices.filter { money.openBalance($0) > 0.005 }.sorted { $0.due < $1.due }
        let late = open.first.map { $0.due < Calendar.current.startOfDay(for: Date()) } ?? false
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Money").font(Theme.font(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                Spacer(minLength: 8)
                if let due = open.first?.due {
                    Text(late ? "Payment was due \(due.formatted(.dateTime.month(.abbreviated).day()))"
                              : "Next payment due \(due.formatted(.dateTime.month(.abbreviated).day()))")
                        .font(Theme.font(size: 12.5, weight: late ? .bold : .regular))
                        .foregroundStyle(late ? Theme.coral : Theme.muted)
                        .lineLimit(1)
                }
            }
            Text(headline(quoted: quoted, paid: paid, owed: owed))
                .font(Theme.isStudio ? .system(size: 30, weight: .light) : Theme.display(size: 32))
                .monospacedDigit()
                .foregroundStyle(late ? Theme.coral : Theme.text)
                .lineLimit(1).minimumScaleFactor(0.6)
            // Paid in full colour, invoiced but not paid lighter, the rest of the price as the track.
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.track)
                    if total > 0 {
                        Capsule().fill(Palette.lime.opacity(0.35)).frame(width: w * min(1, max(invoiced, paid) / total))
                        Capsule().fill(Palette.lime).frame(width: w * min(1, paid / total))
                    }
                }
            }
            .frame(height: 10)
            .accessibilityLabel("\(Money.short(paid)) paid of \(Money.short(total))")
            HStack(alignment: .top, spacing: 8) {
                figure(project.stage == .lead ? "Quoting" : "Price", quoted.map { Money.short($0) } ?? "Not set")
                figure("Invoiced", Money.short(invoiced))
                figure("Paid", Money.short(paid))
            }
            if let price = quoted, price > 0, invoiced > price + 0.5 {
                Text("The invoices here add up to more than the price. If some are for another project, move them.")
                    .font(Theme.font(size: 12)).foregroundStyle(Theme.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                if let openMore {
                    Button("Invoices and payments", action: openMore)
                        .buttonStyle(.plain)
                        .font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.teal)
                }
                Spacer(minLength: 0)
                Button("Fix") { fixing = true }
                    .buttonStyle(.plain)
                    .font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.teal)
                    .help("Link or unlink an invoice, mark it paid or not paid, add a payment, or move or remove one")
            }
        }
        .modifier(TopCard())
        .sheet(isPresented: $fixing) { ProjectMoneyFixesSheet(project: project) }
    }

    private func headline(quoted: Double?, paid: Double, owed: Double) -> String {
        if project.stage == .lead { return quoted.map { Money.short($0) + " quoted" } ?? "No price yet" }
        if owed > 0.5 { return Money.short(owed) + " owed" }
        if let quoted, quoted > 0, paid >= quoted - 0.5 { return "All paid" }
        if quoted == nil && paid > 0 { return Money.short(paid) + " in" }
        return quoted == nil ? "No price yet" : Money.short(quoted!)
    }

    private func figure(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
            Text(value).font(Theme.font(size: 15, weight: .bold)).foregroundStyle(Theme.text).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Deliverables

/// What she's handing over, ticked off as each one goes, and below it the work she did that the client
/// doesn't receive (calls, a mood board, travel), so she can see everything a project took.
struct ProjectDeliverablesCard: View {
    let project: Project
    @EnvironmentObject private var projects: ProjectStore
    @State private var editing: Deliverable?

    var body: some View {
        let all = project.deliverableList
        let list = all.filter { !$0.isWork }
        let work = all.filter(\.isWork)
        let done = list.filter(\.isDone).count
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Deliverables").font(Theme.font(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                Spacer(minLength: 8)
                if !list.isEmpty {
                    Text("\(done) of \(list.count) delivered").font(Theme.font(size: 12.5)).foregroundStyle(Theme.muted)
                }
            }
            if list.isEmpty {
                Text("What you're handing over: the film, a short cut for social, the photos. Add each one and tick it off as it goes.")
                    .font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(list) { row($0) }
            addButton("+ Add a deliverable") { editing = Deliverable(name: "") }

            HStack(alignment: .firstTextBaseline) {
                Text("Work I did").font(Theme.font(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                Spacer(minLength: 8)
                Text("Behind the scenes").font(Theme.font(size: 12.5)).foregroundStyle(Theme.muted)
            }
            .padding(.top, 6)
            if work.isEmpty {
                Text("Calls, a mood board, a location scout, travel time. Things the client doesn't receive, so you can see everything this project took.")
                    .font(Theme.font(size: 13)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(work) { workRow($0) }
            Spacer(minLength: 0)
            addButton("+ Add work I did") { editing = Deliverable(name: "", work: true) }
        }
        .modifier(TopCard())
        .sheet(item: $editing) { d in
            DeliverableSheet(initial: d, isNew: !all.contains { $0.id == d.id }) { saved in
                save { list in
                    if let i = list.firstIndex(where: { $0.id == saved.id }) { list[i] = saved } else { list.append(saved) }
                }
            } onRemove: {
                remove(d)
            }
        }
    }

    private func addButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Theme.font(size: 13, weight: .bold)).foregroundStyle(Theme.teal)
                .frame(maxWidth: .infinity, minHeight: 34)
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func row(_ d: Deliverable) -> some View {
        let tint = d.isDone ? Palette.lime : d.started == true ? Palette.violet : Theme.muted
        return HStack(spacing: 12) {
            Button {
                save { list in
                    guard let i = list.firstIndex(where: { $0.id == d.id }) else { return }
                    list[i].delivered = d.isDone ? nil : Date()
                }
                if !d.isDone { projects.addEvent("Sent to the client: \(d.name)", to: current) }
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 7).fill(d.isDone ? Palette.lime : Color.clear)
                    RoundedRectangle(cornerRadius: 7).strokeBorder(d.isDone ? Palette.lime : Theme.current.buttonBorder, lineWidth: 2)
                    if d.isDone { Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(Theme.panel) }
                }
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(d.isDone ? "Not delivered after all" : "Mark \(d.name) delivered")
            .accessibilityLabel(d.isDone ? "\(d.name), delivered. Untick" : "Mark \(d.name) delivered")

            nameButton(d)

            Menu {
                if !d.isDone {
                    Button("Not started") { setStarted(d, false) }
                    Button("In progress") { setStarted(d, true) }
                    Divider()
                }
                editItems(d)
            } label: {
                Text(d.status)
                    .font(Theme.font(size: 11.5, weight: .bold)).foregroundStyle(tint)
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background(Capsule().fill(tint.opacity(0.14)))
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        }
        .padding(.vertical, 2)
        .contextMenu { editItems(d) }
    }

    private func workRow(_ d: Deliverable) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "wrench.and.screwdriver.fill")
                .font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.blue)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 7).fill(Palette.blue.opacity(0.14)))
                .accessibilityHidden(true)
            nameButton(d)
            Menu {
                editItems(d)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.muted)
                    .frame(width: 26, height: 22).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("Rename, move or remove")
            .accessibilityLabel("More for \(d.name)")
        }
        .padding(.vertical, 2)
        .contextMenu { editItems(d) }
    }

    private func nameButton(_ d: Deliverable) -> some View {
        Button { editing = d } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(d.name).font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                if let when = d.when {
                    Text(when).font(Theme.font(size: 12, weight: d.isLate ? .bold : .regular))
                        .foregroundStyle(d.isLate ? Theme.coral : Theme.muted).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(d.isWork ? "Rename it or change the day" : "Rename it or change the due day")
    }

    /// Rename, move between the two groups, and remove: in each row's menu and on right-click.
    @ViewBuilder private func editItems(_ d: Deliverable) -> some View {
        Button("Rename…") { editing = d }
        Button(d.isWork ? "Move to Deliverables" : "Move to Work I did") {
            save { list in
                guard let i = list.firstIndex(where: { $0.id == d.id }) else { return }
                list[i].work = d.isWork ? nil : true
                if !d.isWork { list[i].started = nil; list[i].delivered = nil }
            }
        }
        Divider()
        Button("Remove", role: .destructive) { remove(d) }
    }

    private var current: Project { projects.project(id: project.id) ?? project }

    private func remove(_ d: Deliverable) {
        save { $0.removeAll { $0.id == d.id } }
    }

    private func setStarted(_ d: Deliverable, _ on: Bool) {
        save { list in
            guard let i = list.firstIndex(where: { $0.id == d.id }) else { return }
            list[i].started = on ? true : nil
        }
    }

    private func save(_ change: (inout [Deliverable]) -> Void) {
        var p = current
        var list = p.deliverableList
        change(&list)
        p.deliverables = list
        projects.update(p)
    }
}

/// Adding or changing one item: its name, whether the client gets it or it's work she did, and a day.
private struct DeliverableSheet: View {
    let initial: Deliverable
    let isNew: Bool
    let onSave: (Deliverable) -> Void
    let onRemove: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var isWork = false
    @State private var hasDue = false
    @State private var due = Date()

    private var title: String {
        if isNew { return isWork ? "Add work I did" : "Add a deliverable" }
        return isWork ? "Change work I did" : "Change deliverable"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(Theme.font(size: 18, weight: .bold))
            Form {
                TextField("What it is", text: $name,
                          prompt: Text(isWork ? "Consult call (1 h)" : "60 second social cut"))
                Picker("Kind", selection: $isWork) {
                    Text("Deliverable").tag(false)
                    Text("Work I did").tag(true)
                }
                .pickerStyle(.segmented)
                Text(isWork ? "Behind the scenes. The client doesn't receive it." : "Something the client receives.")
                    .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                Toggle(isWork ? "Has a day" : "Has a due day", isOn: $hasDue)
                if hasDue { DatePicker(isWork ? "Day" : "Due", selection: $due, displayedComponents: .date) }
            }
            .formStyle(.grouped)
            HStack {
                if !isNew {
                    Button("Remove", role: .destructive) { onRemove(); dismiss() }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isNew ? "Add" : "Save") {
                    var d = initial
                    d.name = name.trimmingCharacters(in: .whitespaces)
                    d.due = hasDue ? due : nil
                    d.work = isWork ? true : nil
                    if isWork { d.started = nil; d.delivered = nil }
                    onSave(d)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 400)
        .onAppear {
            name = initial.name
            isWork = initial.isWork
            hasDue = initial.due != nil
            due = initial.due ?? Date()
        }
    }
}

// MARK: - Timeline

/// Everything that happened on the project in one list, newest first: steps, emails, calls, payments and
/// key dates, with what's coming up on top.
struct ProjectTimeline: View {
    let project: Project
    /// Opens the tab an entry belongs to (an email opens Emails), where the page has tabs.
    var open: ((ProjectTab) -> Void)? = nil
    @EnvironmentObject private var money: MoneyStore
    @State private var showAll = false

    struct Entry: Identifiable {
        let id: String
        let date: Date
        let icon: String
        let kind: String
        let title: String
        var detail: String = ""
        let tint: Color
        var tab: ProjectTab? = nil
    }

    private var ahead: [Entry] {
        project.dates.filter(\.isAhead).prefix(3).map { k in
            Entry(id: "next-\(k.id)", date: k.date, icon: k.kind.icon, kind: "Coming up · \(k.when)",
                  title: k.title, detail: k.note ?? "", tint: KeyDatesCard.color(k.kind))
        }
    }

    private var past: [Entry] {
        var list: [Entry] = []
        for e in project.events {
            let step = ProjectStage.mentioned(in: e.text)
            let isStep = e.text.hasPrefix("Moved") || e.text.hasPrefix("Booked")
            list.append(Entry(id: "e-\(e.id)", date: e.date, icon: isStep ? "flag.fill" : "circle.fill",
                              kind: isStep ? "Step" : "Note", title: e.text,
                              tint: isStep ? (step?.color ?? Theme.teal) : Theme.muted))
        }
        for m in project.emails ?? [] {
            list.append(Entry(id: "m-\(m.id)", date: m.lastDate, icon: "envelope.fill",
                              kind: m.from.isEmpty ? "Email" : "Email from \(m.from)",
                              title: m.subject.isEmpty ? "No subject" : m.subject, detail: m.snippet,
                              tint: Palette.blue, tab: .emails))
        }
        for n in project.meetingNotes ?? [] {
            let text = (n.overview?.isEmpty == false ? n.overview! : n.summary)
            list.append(Entry(id: "n-\(n.id)", date: n.date, icon: "phone.fill",
                              kind: n.source == "zoom" ? "Zoom call" : "Call notes",
                              title: n.title, detail: String(text.prefix(220)),
                              tint: Palette.violet, tab: .notes))
        }
        for t in money.txns where t.projectID == project.id && t.amount > 0 && t.category.group == .income {
            list.append(Entry(id: "t-\(t.id)", date: t.date, icon: "dollarsign",
                              kind: "Payment came in",
                              title: Money.string(t.amount) + (t.method.map { " by \($0)" } ?? ""),
                              detail: t.description, tint: Palette.lime, tab: .money))
        }
        let today = Calendar.current.startOfDay(for: Date())
        for k in project.dates where k.date < today {
            list.append(Entry(id: "k-\(k.id)", date: k.date, icon: k.kind.icon, kind: k.kind.label,
                              title: k.title, detail: [k.note, k.kind == .shoot ? project.location : nil].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                              tint: KeyDatesCard.color(k.kind)))
        }
        return list.sorted { $0.date > $1.date }
    }

    var body: some View {
        let history = past
        let shown = showAll ? history : Array(history.prefix(12))
        VStack(alignment: .leading, spacing: 0) {
            ForEach(ahead) { row($0, upcoming: true) }
            if !ahead.isEmpty && !shown.isEmpty { Divider().padding(.vertical, 8) }
            ForEach(shown) { row($0, upcoming: false) }
            if history.count > shown.count {
                Button("Show all \(history.count)") { showAll = true }
                    .buttonStyle(.plain)
                    .font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.teal)
                    .padding(.top, 8).padding(.leading, 76)
            }
            if history.isEmpty && ahead.isEmpty {
                Text("Nothing yet. Emails, calls, payments and each step land here as they happen.")
                    .font(Theme.font(size: 14)).foregroundStyle(Theme.muted)
            }
        }
        .modifier(TopCard())
    }

    @ViewBuilder private func row(_ e: Entry, upcoming: Bool) -> some View {
        if let t = e.tab, let open {
            Button { open(t) } label: { rowBody(e, upcoming: upcoming) }
                .buttonStyle(.plain)
                .help("Open")
        } else {
            rowBody(e, upcoming: upcoming)
        }
    }

    private func rowBody(_ e: Entry, upcoming: Bool) -> some View {
            HStack(alignment: .top, spacing: 14) {
                Text(upcoming ? "Next" : day(e.date))
                    .font(Theme.font(size: 12.5, weight: .bold))
                    .foregroundStyle(upcoming ? e.tint : Theme.muted)
                    .frame(width: 62, alignment: .leading)
                    .padding(.top, 9)
                Image(systemName: e.icon)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(e.tint)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(e.tint.opacity(0.15)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.kind).font(Theme.font(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
                    Text(e.title).font(Theme.font(size: 14.5, weight: .bold)).foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if !e.detail.isEmpty {
                        Text(e.detail).font(Theme.font(size: 13)).foregroundStyle(Theme.text3)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 7)
            .contentShape(Rectangle())
    }

    private func day(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "Today" }
        if cal.isDateInYesterday(d) { return "Yesterday" }
        if cal.isDate(d, equalTo: Date(), toGranularity: .year) { return d.formatted(.dateTime.month(.abbreviated).day()) }
        return d.formatted(.dateTime.month(.abbreviated).day().year(.twoDigits))
    }
}

// MARK: - People

/// Who's on the project, each one a click from everything you've done together.
struct ProjectPeopleCard: View {
    let project: Project
    let onAdd: () -> Void
    @EnvironmentObject private var peopleStore: PeopleStore
    @EnvironmentObject private var navigator: Navigator

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("People on this").font(Theme.display(size: 19)).foregroundStyle(Theme.text)
            let people = project.people ?? []
            if people.isEmpty {
                Text("No one added yet.").font(Theme.font(size: 14)).foregroundStyle(Theme.muted)
            }
            ForEach(people) { person in
                let entry = peopleStore.person(for: person)
                Button { if let entry { navigator.openPerson(entry.id) } } label: {
                    HStack(spacing: 12) {
                        InitialsBadge(name: person.name, size: 38, tint: person.role == "Client" ? Palette.blue : Theme.teal)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(person.name).font(Theme.font(size: 14, weight: .bold)).foregroundStyle(Theme.text).lineLimit(1)
                            if !person.role.isEmpty {
                                Text(person.role).font(Theme.font(size: 12.5)).foregroundStyle(Theme.muted).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                        if entry != nil {
                            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(entry == nil)
                .help(entry == nil ? "" : "Everything with \(person.name)")
            }
            Button("+ Add someone", action: onAdd)
                .buttonStyle(.plain)
                .font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.teal)
        }
        .modifier(TopCard())
    }
}

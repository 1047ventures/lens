import Foundation

/// One of the owner's own offers: a package with its own price, time on site and what's included
/// ("Brand photo session, $X, 2 hours, 60 edited photos"). Proposals start from these instead of a day rate.
struct Offer: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    /// What kind of work it is, from `Offer.kinds`.
    var kind: String = ""
    /// The price, or nil for "custom, priced per job".
    var price: Double?
    /// True when the price is a starting point ("from $X").
    var startingAt: Bool = false
    /// "per month", "per hour", "per person"… Empty for a one-time price.
    var per: String = ""
    /// Time on site or of work, in hours. Nil when it doesn't apply.
    var hours: Double?
    /// What the client gets, one item per line.
    var includes: [String] = []
    var note: String = ""
    /// Came from the rate sheet in her business notes, so bringing the sheet in again can update it.
    var fromRateSheet: Bool = false

    static let kinds = ["Photo", "Video", "Film", "Event", "Headshots", "Content library", "Retainer",
                        "Capture only", "Editing only", "Add-on", "Other"]

    init(name: String, kind: String = "", price: Double? = nil, startingAt: Bool = false, per: String = "",
         hours: Double? = nil, includes: [String] = [], note: String = "") {
        self.name = name
        self.kind = kind
        self.price = price
        self.startingAt = startingAt
        self.per = per
        self.hours = hours
        self.includes = includes
        self.note = note
    }

    // Tolerant: anything but the name may be missing in an older saved file.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        kind = (try? c.decode(String.self, forKey: .kind)) ?? ""
        price = try? c.decode(Double.self, forKey: .price)
        startingAt = (try? c.decode(Bool.self, forKey: .startingAt)) ?? false
        per = (try? c.decode(String.self, forKey: .per)) ?? ""
        hours = try? c.decode(Double.self, forKey: .hours)
        includes = (try? c.decode([String].self, forKey: .includes)) ?? []
        note = (try? c.decode(String.self, forKey: .note)) ?? ""
        fromRateSheet = (try? c.decode(Bool.self, forKey: .fromRateSheet)) ?? false
    }

    /// "$1,500", "from $2,500", "from $1,000 per month", or "Custom".
    var priceText: String {
        guard let price else { return "Custom" }
        return (startingAt ? "from " : "") + Money.string(price) + (per.isEmpty ? "" : " " + per)
    }

    /// "2 hours", "half day (4 hours)", "full day (8 hours)", or "".
    var hoursText: String {
        guard let hours, hours > 0 else { return "" }
        let n = hours == hours.rounded() ? String(Int(hours)) : String(hours)
        if hours == 4 { return "Half day (4 hours)" }
        if hours == 8 { return "Full day (8 hours)" }
        return hours == 1 ? "1 hour" : "\(n) hours"
    }

    /// A one-line summary for menus and for Claude.
    var summary: String {
        ([name, priceText, hoursText] + [includes.prefix(3).joined(separator: ", ")]).filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// The owner's own offers, saved on this Mac in offers.json. Nothing here is in Lens's code: each person
/// fills in their own, or brings in the rate sheet from their business notes.
@MainActor
final class OfferStore: ObservableObject {
    static let shared = OfferStore()

    @Published private(set) var offers: [Offer] = []

    private init() {
        load()
        // First time: start from the rate sheet in her business notes, when there is one.
        if offers.isEmpty { bringInRateSheet() }
    }

    func add(_ offer: Offer) {
        offers.append(offer)
        save()
    }

    func update(_ offer: Offer) {
        guard let i = offers.firstIndex(where: { $0.id == offer.id }) else { return add(offer) }
        offers[i] = offer
        save()
    }

    func remove(_ offer: Offer) {
        offers.removeAll { $0.id == offer.id }
        save()
    }

    func offer(id: UUID?) -> Offer? {
        guard let id else { return nil }
        return offers.first { $0.id == id }
    }

    /// Offers grouped by kind, in the order of `Offer.kinds`, for menus.
    var byKind: [(kind: String, offers: [Offer])] {
        let order = Offer.kinds
        let groups = Dictionary(grouping: offers) { $0.kind.isEmpty ? "Other" : $0.kind }
        return groups.keys.sorted { (order.firstIndex(of: $0) ?? 99, $0) < (order.firstIndex(of: $1) ?? 99, $1) }
            .map { ($0, groups[$0] ?? []) }
    }

    // MARK: The rate sheet in her business notes

    /// Whether her business notes hold a rate sheet Lens can read.
    var notesHaveRateSheet: Bool { !Self.parseRateSheet(BusinessMemory.shared.text).isEmpty }

    /// Brings in the offers from the rate sheet in her business notes: new ones are added, ones that came from
    /// the sheet before are updated, and offers she made herself in Lens are left alone. Returns how many changed.
    @discardableResult
    func bringInRateSheet() -> Int {
        let sheet = Self.parseRateSheet(BusinessMemory.shared.text)
        var changed = 0
        for incoming in sheet {
            let key = Self.key(incoming.name)
            if let i = offers.firstIndex(where: { Self.key($0.name) == key }) {
                guard offers[i].fromRateSheet else { continue }
                var o = incoming
                o.id = offers[i].id
                if o != offers[i] { offers[i] = o; changed += 1 }
            } else {
                offers.append(incoming)
                changed += 1
            }
        }
        if changed > 0 { save() }
        return changed
    }

    private static func key(_ name: String) -> String {
        name.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Reads a Markdown table under a heading that says "Rate sheet", for example:
    ///
    ///     ## Rate sheet
    ///     | Offer | Kind | Price | Hours | Includes |
    ///     |---|---|---|---|---|
    ///     | Brand photo session | Photo | $X | 2 | Strategy call; 60 edited photos |
    ///
    /// Price can say "from $X", "$X/month" or "custom". Includes are separated by semicolons.
    static func parseRateSheet(_ text: String) -> [Offer] {
        let lines = text.components(separatedBy: .newlines)
        guard let start = lines.firstIndex(where: { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            return t.hasPrefix("#") && t.lowercased().contains("rate sheet")
        }) else { return [] }
        var header: [String] = []
        var result: [Offer] = []
        for line in lines[(start + 1)...] {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("#") || t.hasPrefix("</file") { break }
            guard t.hasPrefix("|") else { continue }
            let cells = t.split(separator: "|", omittingEmptySubsequences: false).dropFirst().dropLast()
                .map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "**", with: "") }
            if cells.allSatisfy({ $0.allSatisfy { $0 == "-" || $0 == ":" || $0 == " " } }) { continue }
            if header.isEmpty { header = cells.map { $0.lowercased() }; continue }
            func cell(_ names: [String]) -> String {
                guard let i = header.firstIndex(where: { h in names.contains { h.contains($0) } }), i < cells.count else { return "" }
                return cells[i]
            }
            let name = cell(["offer", "name", "service", "package"])
            guard !name.isEmpty else { continue }
            var offer = Offer(name: name, kind: Self.kind(cell(["kind", "type"]), name: name))
            let price = cell(["price", "rate", "fee"])
            let lower = price.lowercased()
            offer.price = Self.firstNumber(price)
            offer.startingAt = lower.contains("from") || lower.contains("+") || lower.contains("starting")
            if lower.contains("/mo") || lower.contains("month") { offer.per = "per month" }
            else if lower.contains("/q") || lower.contains("quarter") { offer.per = "per quarter" }
            else if lower.contains("/h") || lower.contains("hour") { offer.per = "per hour" }
            else if lower.contains("person") { offer.per = "per person" }
            else if lower.contains("/day") || lower.contains("per day") { offer.per = "per day" }
            offer.hours = Self.firstNumber(cell(["hours", "time", "length"]))
            offer.includes = cell(["includes", "included", "deliverables", "what"])
                .split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            offer.note = cell(["note"])
            offer.fromRateSheet = true
            result.append(offer)
        }
        return result
    }

    private static func firstNumber(_ s: String) -> Double? {
        var digits = ""
        var started = false
        for ch in s {
            if ch.isNumber || (started && ch == ".") { digits.append(ch); started = true }
            else if ch == "," && started { continue }
            else if started { break }
        }
        return Double(digits)
    }

    /// The closest kind from `Offer.kinds`, from what the sheet says or the offer's name.
    private static func kind(_ said: String, name: String) -> String {
        if let exact = Offer.kinds.first(where: { $0.lowercased() == said.lowercased() }) { return exact }
        let t = (said + " " + name).lowercased()
        if t.contains("retainer") || t.contains("monthly") { return "Retainer" }
        if t.contains("headshot") { return "Headshots" }
        if t.contains("library") || t.contains("b-roll") { return "Content library" }
        if t.contains("event") { return "Event" }
        if t.contains("edit") && !t.contains("film") { return "Editing only" }
        if t.contains("capture") || t.contains("raw") { return "Capture only" }
        if t.contains("film") || t.contains("documentary") { return "Film" }
        if t.contains("video") { return "Video" }
        if t.contains("photo") || t.contains("brand") { return "Photo" }
        if t.contains("add-on") || t.contains("extra") || t.contains("travel") { return "Add-on" }
        return "Other"
    }

    // MARK: Saving

    private func load() {
        guard let data = try? Data(contentsOf: DealStore.url("offers.json")) else { return }
        do { offers = try JSONDecoder().decode([Offer].self, from: data) }
        catch { NSLog("Lens: couldn't read offers.json: \(error)") }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .prettyPrinted
        guard let data = try? encoder.encode(offers) else { return }
        try? data.write(to: DealStore.url("offers.json"), options: .atomic)
    }
}

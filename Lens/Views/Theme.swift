import SwiftUI
import CoreText

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

// MARK: - Look and detail

/// How Lens looks. Daylight and Evening use the owner's own brand colours; Studio is the original dark look.
enum Look: String, CaseIterable, Identifiable {
    case daylight, lagoon, midnight, evening, studio
    var id: String { rawValue }
    var name: String {
        switch self {
        case .daylight: return "Daylight"
        case .lagoon: return "Lagoon"
        case .midnight: return "Midnight"
        case .evening: return "Evening"
        case .studio: return "Studio"
        }
    }
    var blurb: String {
        switch self {
        case .daylight: return "Cream and deep teal, soft and bright."
        case .lagoon: return "Bright white with ocean blue and turquoise."
        case .midnight: return "Near black with glowing blue and turquoise, like the Lens icon."
        case .evening: return "Deep teal and seafoam, easy on the eyes at night."
        case .studio: return "Dark and detailed, the way Lens first looked."
        }
    }
    var isDark: Bool { self != .daylight && self != .lagoon }
}

/// How much each screen shows. Simple keeps only what's needed today; Everything shows every number and option.
enum Detail: String, CaseIterable, Identifiable {
    case simple, everything
    var id: String { rawValue }
    var name: String { self == .simple ? "Simple" : "Everything" }
    var blurb: String {
        self == .simple ? "Just what you need today. Every screen, clean and calm."
                        : "Every number, chart and option, for when you want to dig in."
    }
}

/// The look and detail level, saved on this Mac. Changing the look redraws the whole window.
@MainActor
final class Appearance: ObservableObject {
    static let shared = Appearance()

    @Published var look: Look {
        didSet {
            UserDefaults.standard.set(look.rawValue, forKey: Self.lookKey)
            Theme.current = Theme.colors(for: look)
            Theme.look = look
        }
    }
    @Published var detail: Detail {
        didSet { UserDefaults.standard.set(detail.rawValue, forKey: Self.detailKey) }
    }
    var simple: Bool { detail == .simple }

    /// The light and dark looks she likes best, for the one-click switch between them.
    var lightLook: Look { UserDefaults.standard.string(forKey: "lens.lightLook").flatMap(Look.init) ?? .lagoon }
    var darkLook: Look { UserDefaults.standard.string(forKey: "lens.darkLook").flatMap(Look.init) ?? .midnight }

    /// Light to dark or back, remembering which light and which dark look she chose last.
    func toggleDark() {
        if look.isDark {
            UserDefaults.standard.set(look.rawValue, forKey: "lens.darkLook")
            look = lightLook
        } else {
            UserDefaults.standard.set(look.rawValue, forKey: "lens.lightLook")
            look = darkLook
        }
    }

    private static let lookKey = "lens.look"
    private static let detailKey = "lens.detail"

    private init() {
        let look = UserDefaults.standard.string(forKey: Self.lookKey).flatMap(Look.init) ?? .daylight
        self.look = look
        self.detail = UserDefaults.standard.string(forKey: Self.detailKey).flatMap(Detail.init) ?? .simple
        Theme.current = Theme.colors(for: look)
        Theme.look = look
    }
}

// MARK: - Colours

/// Every colour a look defines. Each accent has one job: teal = something you can act on,
/// amber = needs attention, coral = overdue or at risk.
struct ThemeColors {
    var ground, sidebar, panel, raised, line, lineSoft, track: Color
    var text, text2, text3, muted: Color
    var teal, tealDim, onTeal, amber, coral: Color
    var chartActive, chartReady, chartDuplicates, chartCache, chartOther: Color
    // The sidebar can be dark on a light look, so it has its own text colours.
    var sideText, sideMuted, sideTrack, sideAccent: Color
    // Section colours (see Palette).
    var blue, violet, orchid, lime, gold, mint, sand, rose, slate: Color
    var buttonBorder: Color
}

enum Theme {
    /// The colours of the current look. Set by `Appearance`.
    static var current = colors(for: .daylight)
    static var look: Look = .daylight
    static var isStudio: Bool { look == .studio }

    static var ground: Color { current.ground }
    static var sidebar: Color { current.sidebar }
    static var panel: Color { current.panel }
    static var raised: Color { current.raised }
    static var line: Color { current.line }
    static var lineSoft: Color { current.lineSoft }
    static var track: Color { current.track }

    static var text: Color { current.text }
    static var text2: Color { current.text2 }
    static var text3: Color { current.text3 }
    static var muted: Color { current.muted }

    static var teal: Color { current.teal }
    static var tealDim: Color { current.tealDim }
    static var onTeal: Color { current.onTeal }
    static var amber: Color { current.amber }
    static var coral: Color { current.coral }

    // Storage chart categories (validated for colour-blind separation on the panel colour).
    static var chartActive: Color { current.chartActive }
    static var chartReady: Color { current.chartReady }
    static var chartDuplicates: Color { current.chartDuplicates }
    static var chartCache: Color { current.chartCache }
    static var chartOther: Color { current.chartOther }

    static var sideText: Color { current.sideText }
    static var sideMuted: Color { current.sideMuted }

    static func colors(for look: Look) -> ThemeColors {
        switch look {
        case .studio:
            return ThemeColors(
                ground: Color(hex: 0x131211), sidebar: Color(hex: 0x171615), panel: Color(hex: 0x1B1A19),
                raised: Color(hex: 0x232120), line: Color(hex: 0x2A2725), lineSoft: Color(hex: 0x26231F),
                track: Color(hex: 0x36322F),
                text: Color(hex: 0xF1EDE7), text2: Color(hex: 0xE6E1DA), text3: Color(hex: 0xC3BCB3), muted: Color(hex: 0xA8A29A),
                teal: Color(hex: 0x3FD1C2), tealDim: Color(hex: 0x2F9F95), onTeal: Color(hex: 0x0D1F1D),
                amber: Color(hex: 0xF5A35B), coral: Color(hex: 0xFF7E6B),
                chartActive: Color(hex: 0x21A99C), chartReady: Color(hex: 0x3987E5), chartDuplicates: Color(hex: 0xD55181),
                chartCache: Color(hex: 0xC98500), chartOther: Color(hex: 0x5B5550),
                sideText: Color(hex: 0xF1EDE7), sideMuted: Color(hex: 0xC3BCB3), sideTrack: Color(hex: 0x36322F),
                sideAccent: Color(hex: 0x2F9F95),
                blue: Color(hex: 0x5EAEFF), violet: Color(hex: 0xA48BFF), orchid: Color(hex: 0xE27FD3), lime: Color(hex: 0xB4D865),
                gold: Color(hex: 0xF2CF5B), mint: Color(hex: 0x7FD6A0), sand: Color(hex: 0xCDB592), rose: Color(hex: 0xF28CA8),
                slate: Color(hex: 0x9AA7B8),
                buttonBorder: Color(hex: 0x3A3532))
        case .daylight:
            return ThemeColors(
                ground: Color(hex: 0xF7F4EC), sidebar: Color(hex: 0x003631), panel: Color(hex: 0xFFFFFF),
                raised: Color(hex: 0xEFEBE1), line: Color(hex: 0xDCD8CC), lineSoft: Color(hex: 0xE6E2D7),
                track: Color(hex: 0xDCD8CC),
                text: Color(hex: 0x0F3B39), text2: Color(hex: 0x1F4644), text3: Color(hex: 0x2F4E4C), muted: Color(hex: 0x4F6866),
                teal: Color(hex: 0x0B4A44), tealDim: Color(hex: 0x3E8A7C), onTeal: Color(hex: 0xF7F4EC),
                amber: Color(hex: 0x9A5A0E), coral: Color(hex: 0xA8391F),
                chartActive: Color(hex: 0x2E8C7B), chartReady: Color(hex: 0x3A73B8), chartDuplicates: Color(hex: 0xB0467A),
                chartCache: Color(hex: 0xB07A12), chartOther: Color(hex: 0xA9A598),
                sideText: Color(hex: 0xF3F0E7), sideMuted: Color(hex: 0xBFD3CF), sideTrack: Color(hex: 0x1E5A52),
                sideAccent: Color(hex: 0x73C3AE),
                blue: Color(hex: 0x2A64A3), violet: Color(hex: 0x5A4472), orchid: Color(hex: 0x8A3C7C), lime: Color(hex: 0x3B6644),
                gold: Color(hex: 0x86650A), mint: Color(hex: 0x1E6B57), sand: Color(hex: 0x7A5F3E), rose: Color(hex: 0x9E3A5A),
                slate: Color(hex: 0x4D6172),
                buttonBorder: Color(hex: 0xB9C9C4))
        case .midnight:
            return ThemeColors(
                ground: Color(hex: 0x070B12), sidebar: Color(hex: 0x050810), panel: Color(hex: 0x0D1420),
                raised: Color(hex: 0x131C2B), line: Color(hex: 0x1C2838), lineSoft: Color(hex: 0x162130),
                track: Color(hex: 0x24344A),
                text: Color(hex: 0xE8F1F7), text2: Color(hex: 0xD6E4EE), text3: Color(hex: 0xAFC3D1), muted: Color(hex: 0x8FA6B6),
                teal: Color(hex: 0x2FE0C8), tealDim: Color(hex: 0x1FA99A), onTeal: Color(hex: 0x04201C),
                amber: Color(hex: 0xF5B25B), coral: Color(hex: 0xFF7E6B),
                chartActive: Color(hex: 0x2FE0C8), chartReady: Color(hex: 0x4C9BFF), chartDuplicates: Color(hex: 0xE064A0),
                chartCache: Color(hex: 0xE0A12E), chartOther: Color(hex: 0x3B4B5E),
                sideText: Color(hex: 0xE8F1F7), sideMuted: Color(hex: 0x9FB3C3), sideTrack: Color(hex: 0x1C2838),
                sideAccent: Color(hex: 0x2FE0C8),
                blue: Color(hex: 0x4C9BFF), violet: Color(hex: 0x8F8CFF), orchid: Color(hex: 0xD98BE8), lime: Color(hex: 0x9FE08A),
                gold: Color(hex: 0xF2CF5B), mint: Color(hex: 0x5FE0B8), sand: Color(hex: 0xCDB592), rose: Color(hex: 0xF28CA8),
                slate: Color(hex: 0x93A8BF),
                buttonBorder: Color(hex: 0x26364A))
        case .lagoon:
            return ThemeColors(
                ground: Color(hex: 0xF3F8FB), sidebar: Color(hex: 0x0A1F33), panel: Color(hex: 0xFFFFFF),
                raised: Color(hex: 0xE7F0F5), line: Color(hex: 0xD3E0E8), lineSoft: Color(hex: 0xDDE8EE),
                track: Color(hex: 0xD3E0E8),
                text: Color(hex: 0x0B2236), text2: Color(hex: 0x173048), text3: Color(hex: 0x274059), muted: Color(hex: 0x4D6478),
                teal: Color(hex: 0x0B6E7A), tealDim: Color(hex: 0x2C9AA6), onTeal: Color(hex: 0xF3F8FB),
                amber: Color(hex: 0x9A5A0E), coral: Color(hex: 0xA8391F),
                chartActive: Color(hex: 0x14958A), chartReady: Color(hex: 0x2F6FC0), chartDuplicates: Color(hex: 0xB0467A),
                chartCache: Color(hex: 0xB07A12), chartOther: Color(hex: 0xA3B1BC),
                sideText: Color(hex: 0xEAF3F8), sideMuted: Color(hex: 0xA9C2D3), sideTrack: Color(hex: 0x1C3A56),
                sideAccent: Color(hex: 0x3FD6C6),
                blue: Color(hex: 0x1F5FA8), violet: Color(hex: 0x51479A), orchid: Color(hex: 0x8A3C7C), lime: Color(hex: 0x3B6644),
                gold: Color(hex: 0x86650A), mint: Color(hex: 0x16706A), sand: Color(hex: 0x7A5F3E), rose: Color(hex: 0x9E3A5A),
                slate: Color(hex: 0x4A6278),
                buttonBorder: Color(hex: 0xB3CBD8))
        case .evening:
            return ThemeColors(
                ground: Color(hex: 0x003631), sidebar: Color(hex: 0x002A26), panel: Color(hex: 0x08433D),
                raised: Color(hex: 0x0E4F48), line: Color(hex: 0x1E5A52), lineSoft: Color(hex: 0x164F48),
                track: Color(hex: 0x2A6A61),
                text: Color(hex: 0xF3F0E7), text2: Color(hex: 0xE6E9E3), text3: Color(hex: 0xC9D8D4), muted: Color(hex: 0xA9C3BF),
                teal: Color(hex: 0x73C3AE), tealDim: Color(hex: 0x5BA896), onTeal: Color(hex: 0x00302B),
                amber: Color(hex: 0xF2C078), coral: Color(hex: 0xF28F78),
                chartActive: Color(hex: 0x73C3AE), chartReady: Color(hex: 0x9FC9E8), chartDuplicates: Color(hex: 0xE0A6D6),
                chartCache: Color(hex: 0xF2D58A), chartOther: Color(hex: 0x5E8A84),
                sideText: Color(hex: 0xF3F0E7), sideMuted: Color(hex: 0xBFD3CF), sideTrack: Color(hex: 0x1E5A52),
                sideAccent: Color(hex: 0x73C3AE),
                blue: Color(hex: 0x9FC9E8), violet: Color(hex: 0xB69FD1), orchid: Color(hex: 0xE0A6D6), lime: Color(hex: 0xAED9A4),
                gold: Color(hex: 0xF2D58A), mint: Color(hex: 0x9FDCCB), sand: Color(hex: 0xE0CBA8), rose: Color(hex: 0xF2A9BC),
                slate: Color(hex: 0xB9C7D3),
                buttonBorder: Color(hex: 0x3E7C72))
        }
    }

    // MARK: Type

    /// The body font: Karla on Daylight and Evening, the system font on Studio. Large sizes use the
    /// display serif. Monospaced text always uses the system font.
    static func font(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        if isStudio || design != .default { return .system(size: size, weight: weight, design: design) }
        if size >= 20 && weight != .light && weight != .ultraLight && weight != .thin { return display(size: size) }
        return .custom("Karla", size: size + 1).weight(weight == .regular ? .regular : weight)
    }

    /// The display serif for titles (Young Serif), or the system font on Studio.
    static func display(size: CGFloat) -> Font {
        isStudio ? .system(size: size, weight: .semibold) : .custom("YoungSerif-Regular", size: size)
    }

    /// The handwritten font, for a small personal touch.
    static func script(size: CGFloat) -> Font {
        isStudio ? .system(size: size, weight: .medium) : .custom("Caveat", size: size).weight(.semibold)
    }

    /// Loads the bundled fonts. Call once when Lens starts.
    static func registerFonts() {
        for name in ["FontYoungSerif", "FontKarla", "FontCaveat"] {
            guard let data = NSDataAsset(name: name)?.data as CFData?,
                  let provider = CGDataProvider(data: data),
                  let font = CGFont(provider) else { continue }
            CTFontManagerRegisterGraphicsFont(font, nil)
        }
    }

    /// Corner radius for panels and cards.
    static var radius: CGFloat { isStudio ? 14 : 18 }
}

/// The seven-step progress bar that follows a project everywhere it appears.
struct StageBar: View {
    let stage: ProjectStage
    var height: CGFloat = 3
    /// On the sidebar, which can be dark on a light look.
    var onSidebar = false

    var body: some View {
        HStack(spacing: 2) {
            ForEach(ProjectStage.allCases) { step in
                RoundedRectangle(cornerRadius: height / 2)
                    .fill(color(for: step))
                    .frame(height: height)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Step \(stage.order + 1) of \(ProjectStage.allCases.count), \(stage.label)")
    }

    private func color(for step: ProjectStage) -> Color {
        let c = Theme.current
        if step.order < stage.order { return onSidebar ? c.sideAccent.opacity(0.7) : Theme.tealDim }
        if step == stage { return onSidebar ? c.sideText : (Theme.isStudio ? Theme.text : Theme.teal) }
        return onSidebar ? c.sideTrack : Theme.track
    }
}

extension ProjectStage {
    /// One colour per step, so a project's history reads at a glance.
    var color: Color {
        switch self {
        case .lead: return Palette.slate
        case .booked: return Palette.blue
        case .deposit: return Palette.mint
        case .shoot: return Palette.violet
        case .edit: return Palette.orchid
        case .delivered: return Palette.gold
        case .revisions: return Palette.orchid
        case .paid: return Palette.lime
        case .archived: return Theme.muted
        }
    }
}

/// Small section heading: uppercase on Studio, a gentle serif heading on the other looks.
struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        if Theme.isStudio {
            Text(text.uppercased())
                .font(.system(size: 11, weight: .bold))
                .tracking(0.9)
                .foregroundStyle(Theme.muted)
        } else {
            Text(text)
                .font(Theme.display(size: 17))
                .foregroundStyle(Theme.text)
        }
    }
}

struct PanelModifier: ViewModifier {
    var padding: CGFloat
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radius)
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.panel)
            .clipShape(shape)
            .overlay(shape.stroke(Theme.look == .daylight ? Color.clear : Theme.line))
            .shadow(color: Theme.look == .daylight ? Color(hex: 0x003631).opacity(0.07) : .clear, radius: 10, y: 3)
    }
}

extension View {
    func panel(padding: CGFloat = 20) -> some View { modifier(PanelModifier(padding: padding)) }
}

struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        let studio = Theme.isStudio
        configuration.label
            .font(Theme.font(size: 13, weight: studio ? .semibold : .bold))
            .padding(.horizontal, studio ? 16 : 18)
            .frame(minHeight: studio ? 34 : 36)
            .background(Theme.teal.opacity(configuration.isPressed ? 0.8 : 1))
            .foregroundStyle(Theme.onTeal)
            .clipShape(RoundedRectangle(cornerRadius: studio ? 8 : 18))
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        let studio = Theme.isStudio
        let shape = RoundedRectangle(cornerRadius: studio ? 8 : 18)
        configuration.label
            .font(Theme.font(size: 13, weight: studio ? .semibold : .bold))
            .padding(.horizontal, studio ? 14 : 16)
            .frame(minHeight: studio ? 34 : 36)
            .background((studio ? Theme.raised : Theme.panel).opacity(configuration.isPressed ? 0.7 : 1))
            .foregroundStyle(Theme.text)
            .clipShape(shape)
            .overlay(shape.stroke(Theme.current.buttonBorder, lineWidth: studio ? 1 : 1.5))
    }
}

/// Big light-weight number used for money and storage headlines.
struct HeadlineNumber: View {
    let text: String
    var size: CGFloat = 32
    var body: some View {
        Text(text)
            .font(Theme.isStudio ? .system(size: size, weight: .light) : Theme.display(size: size))
            .monospacedDigit()
            .foregroundStyle(Theme.text)
    }
}

enum DriveInfo {
    struct Capacity {
        let name: String
        let total: Int64
        let free: Int64
        var used: Int64 { max(0, total - free) }
        var fractionUsed: Double { total > 0 ? Double(used) / Double(total) : 0 }
    }

    static func capacity(for url: URL) -> Capacity? {
        let keys: Set<URLResourceKey> = [.volumeNameKey, .volumeTotalCapacityKey,
                                         .volumeAvailableCapacityForImportantUsageKey]
        guard let values = try? url.resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity else { return nil }
        let free = values.volumeAvailableCapacityForImportantUsage ?? 0
        return Capacity(name: values.volumeName ?? url.lastPathComponent, total: Int64(total), free: free)
    }
}

/// One colour per section, so each part of a page is recognisable at a glance.
/// Kept clear of the meaning colours above (teal = act, amber = attention, coral = overdue).
enum Palette {
    static var blue: Color { Theme.current.blue }
    static var violet: Color { Theme.current.violet }
    static var orchid: Color { Theme.current.orchid }
    static var lime: Color { Theme.current.lime }
    static var gold: Color { Theme.current.gold }
    static var mint: Color { Theme.current.mint }
    static var sand: Color { Theme.current.sand }
    static var rose: Color { Theme.current.rose }
    static var slate: Color { Theme.current.slate }
}

/// A coloured section heading: a small dot plus the label in the section's colour.
/// On Daylight and Evening it's a serif heading in the page's text colour, with the dot keeping the colour.
struct ColorLabel: View {
    let text: String
    let color: Color
    init(_ text: String, _ color: Color) {
        self.text = text
        self.color = color
    }

    var body: some View {
        HStack(spacing: Theme.isStudio ? 7 : 9) {
            Circle().fill(color).frame(width: Theme.isStudio ? 7 : 9, height: Theme.isStudio ? 7 : 9)
            if Theme.isStudio {
                Text(text.uppercased())
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.9)
                    .foregroundStyle(color)
            } else {
                Text(text)
                    .font(Theme.display(size: 18))
                    .foregroundStyle(Theme.text)
            }
        }
    }
}

extension View {
    /// A whole section in its own colour: a soft wash from the top and a thin stripe along it, so the
    /// parts of a page (like Today's) are easy to tell apart at a glance. Works in every look.
    func sectionTint(_ color: Color, padding: CGFloat = 22) -> some View {
        self.padding(padding)
            .background(LinearGradient(colors: [color.opacity(Theme.look.isDark ? 0.14 : 0.09), color.opacity(0.02)],
                                       startPoint: .top, endPoint: .bottom))
            .overlay(alignment: .top) { Rectangle().fill(color.opacity(0.85)).frame(height: 3) }
            .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    /// A coloured bar down the left edge of a panel or card (Studio only; the other looks keep cards clean).
    func accentBar(_ color: Color, cornerRadius: CGFloat = 14) -> some View {
        overlay(alignment: .leading) {
            if Theme.isStudio { Rectangle().fill(color).frame(width: 3) }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.isStudio ? cornerRadius : Theme.radius))
    }
}

/// Cards in even columns that always fill the row: as many columns as fit (at least `minimum` wide,
/// at most `most`), but never more than there are cards, so two cards share the width instead of
/// sitting small on the left. Cards in a row get the same height.
struct EvenGrid: Layout {
    var minimum: CGFloat = 280
    var most: Int = 4
    var spacing: CGFloat = 16

    private func columns(_ width: CGFloat, _ count: Int) -> Int {
        guard width.isFinite, width > 0 else { return max(1, min(count, most)) }
        return max(1, min(count, most, Int((width + spacing) / (minimum + spacing))))
    }

    /// The width to lay out in: what's offered, or the natural width when it's open-ended.
    /// Asked how narrow it can go (a zero width), it answers one column, so it never forces
    /// the page wider than the window.
    private func usable(_ offered: CGFloat?, _ count: Int) -> CGFloat {
        if let offered, offered.isFinite, offered > 0 { return offered }
        if let offered, offered == 0 { return minimum }
        let cols = CGFloat(max(1, min(count, most)))
        return minimum * cols + spacing * (cols - 1)
    }

    private func rows(_ width: CGFloat, _ subviews: Subviews) -> (width: CGFloat, rows: [(range: Range<Int>, height: CGFloat)]) {
        let cols = columns(width, subviews.count)
        let colWidth = (width - spacing * CGFloat(cols - 1)) / CGFloat(cols)
        let rows = stride(from: 0, to: subviews.count, by: cols).map { start -> (range: Range<Int>, height: CGFloat) in
            let range = start..<min(start + cols, subviews.count)
            let height = range.map { subviews[$0].sizeThatFits(ProposedViewSize(width: colWidth, height: nil)).height }.max() ?? 0
            return (range, height)
        }
        return (colWidth, rows)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let width = usable(proposal.width, subviews.count)
        let laid = rows(width, subviews)
        let height = laid.rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(laid.rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let laid = rows(usable(bounds.width, subviews.count), subviews)
        var y = bounds.minY
        for row in laid.rows {
            for (i, index) in row.range.enumerated() {
                subviews[index].place(at: CGPoint(x: bounds.minX + CGFloat(i) * (laid.width + spacing), y: y),
                                      proposal: ProposedViewSize(width: laid.width, height: row.height))
            }
            y += row.height + spacing
        }
    }
}

// MARK: - Projects at a glance: shared pieces

extension Theme {
    /// Text on a coral card: white on the light looks, the page's dark ground on the dark ones (their coral is light).
    static var onCoral: Color { look.isDark ? ground : .white }
}

extension View {
    /// Keeps `width` set to the width this view is given, for layouts that change with the space they have.
    func readWidth(_ width: Binding<CGFloat>) -> some View {
        background(GeometryReader { g in
            Color.clear
                .onAppear { width.wrappedValue = g.size.width }
                .onChange(of: g.size.width) { _, w in width.wrappedValue = w }
        })
    }
}

/// A big tinted number with a short note and a door to where the detail lives ("Owed to you · $5,850 · Check").
/// The whole tile is the button.
struct GlanceTile: View {
    let label: String
    var tag: String? = nil
    let value: String
    let note: String
    let door: String
    let tint: Color
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(label).font(Theme.font(size: 14, weight: .bold)).foregroundStyle(Theme.text)
                    Spacer(minLength: 6)
                    if let tag {
                        Text(tag).font(Theme.font(size: 12, weight: .bold)).foregroundStyle(tint).lineLimit(1)
                    }
                }
                Text(value)
                    .font(Theme.isStudio ? .system(size: 34, weight: .light) : Theme.display(size: 38))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .lineLimit(1).minimumScaleFactor(0.5)
                Spacer(minLength: 4)
                HStack(alignment: .center, spacing: 8) {
                    Text(note).font(Theme.font(size: 13)).foregroundStyle(Theme.text3)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Text(door)
                        .font(Theme.font(size: 12, weight: .bold)).foregroundStyle(Theme.text)
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, 12).frame(height: 28)
                        .background(Capsule().fill(Theme.panel))
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 18)
            .frame(maxWidth: .infinity, minHeight: 148, alignment: .topLeading)
            .background(tint.opacity(Theme.look.isDark ? (hover ? 0.26 : 0.2) : (hover ? 0.2 : 0.14)))
            .background(Theme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.15), value: hover)
        .accessibilityLabel("\(label): \(value). \(note)")
    }
}

/// The eight steps as segments, filled up to where the project is. Click a segment to open that step.
struct StepBar: View {
    let stage: ProjectStage
    var fill: Color = Theme.teal
    var rest: Color = Theme.track
    var height: CGFloat = 6
    /// The step she's looking at, drawn a little taller.
    var selected: ProjectStage? = nil
    var onStep: ((ProjectStage) -> Void)? = nil

    var body: some View {
        HStack(spacing: height > 6 ? 5 : 3) {
            ForEach(ProjectStage.steps) { step in
                let filled = stage == .archived || step.order <= stage.order
                let seg = Capsule().fill(filled ? fill : rest)
                    .frame(height: selected == step ? height + 4 : height)
                    .opacity(filled && step != stage && stage != .archived ? 0.75 : 1)
                if let onStep {
                    Button { onStep(step) } label: {
                        seg.frame(maxHeight: height + 10).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(step.label)
                    .accessibilityLabel("Open \(step.label)")
                } else {
                    seg
                }
            }
        }
        .accessibilityElement(children: onStep == nil ? .ignore : .contain)
        .accessibilityLabel(stage == .archived ? "All eight steps done" : "Step \(stage.order + 1) of 8, \(stage.label)")
    }
}

/// A round badge with someone's initials.
struct InitialsBadge: View {
    let name: String
    var size: CGFloat = 32
    var tint: Color = Theme.teal
    /// Drawn on a coloured card: a ring in the card's colour keeps overlapping badges apart.
    var ring: Color? = nil

    static func letters(_ name: String) -> String {
        let words = name.split { $0 == " " || $0 == "-" }.filter { $0.first?.isLetter == true }
        return String(words.prefix(2).compactMap(\.first)).uppercased()
    }

    var body: some View {
        Text(Self.letters(name))
            .font(Theme.font(size: size * 0.36, weight: .bold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(Circle().fill(tint.opacity(0.16)))
            .background(Circle().fill(Theme.panel))
            .overlay(Circle().stroke(ring ?? .clear, lineWidth: 2))
            .help(name)
    }
}

/// The button on a dark card: light fill, dark text.
struct OnDarkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        let c = Theme.current
        configuration.label
            .font(Theme.font(size: 13, weight: .bold))
            .padding(.horizontal, 18)
            .frame(minHeight: 38)
            .background(c.sideText.opacity(configuration.isPressed ? 0.8 : 1))
            .foregroundStyle(c.sidebar)
            .clipShape(RoundedRectangle(cornerRadius: Theme.isStudio ? 8 : 19))
    }
}

/// Where a project is, on a dark card: "Step 5 of 8 · since Dec 7", the step's name, the eight segments,
/// what's next and the one button that does it, with back and next arrows to move a step either way.
struct StageCard<Actions: View>: View {
    let stage: ProjectStage
    /// The step's name, or a different word for it ("Didn't go through").
    var title: String? = nil
    var since: String? = nil
    let next: String
    var selected: ProjectStage? = nil
    var onBack: (() -> Void)? = nil
    var onForward: (() -> Void)? = nil
    var onStep: ((ProjectStage) -> Void)? = nil
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        let c = Theme.current
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                Text(([stage == .archived ? "All steps done" : "Step \(stage.order + 1) of 8"] + [since].compactMap { $0 })
                        .joined(separator: " · "))
                    .font(Theme.font(size: 13, weight: .bold)).foregroundStyle(c.sideMuted)
                Spacer()
                HStack(spacing: 6) {
                    arrow("chevron.left", "Back a step", onBack)
                    arrow("chevron.right", "Next step", onForward)
                }
            }
            Text(title ?? stage.label)
                .font(Theme.display(size: 34)).foregroundStyle(c.sideText)
                .lineLimit(1).minimumScaleFactor(0.6)
            StepBar(stage: stage, fill: c.sideAccent, rest: c.sideTrack, height: 8, selected: selected, onStep: onStep)
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 14) {
                    nextLine
                    Spacer(minLength: 0)
                    HStack(spacing: 8) { actions() }
                }
                VStack(alignment: .leading, spacing: 12) {
                    nextLine
                    HStack(spacing: 8) { actions() }
                }
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(c.sidebar)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Theme.look.isDark ? Theme.line : .clear))
    }

    private var nextLine: some View {
        Text(next)
            .font(Theme.font(size: 15, weight: .medium)).foregroundStyle(Theme.current.sideText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func arrow(_ icon: String, _ help: String, _ action: (() -> Void)?) -> some View {
        let c = Theme.current
        return Button { action?() } label: {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(c.sideText.opacity(action == nil ? 0.3 : 1))
                .frame(width: 32, height: 32)
                .background(Circle().fill(c.sideText.opacity(0.12)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(action == nil)
        .help(help)
        .accessibilityLabel(help)
    }
}

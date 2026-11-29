import SwiftUI

// The same palette as the Mac. Two apps that share a look should share the
// numbers that make it, not approximate each other. Each one is a white level
// for light and for dark, as on the Mac (Design.swift there).
enum Palette {
    static let ground = tone(1, 0.11)
    static let ink = tone(0.09, 0.93)
    static let muted = tone(0.353, 0.64)
    static let faint = tone(0.83, 0.32)
    /// A choice that can't be made now, on glass: still read, plainly off.
    static let off = tone(0.58, 0.44)
    static let hairline = tone(0.91, 0.20)
    static let wash = tone(0.937, 0.175)
    static let pinLive = tone(0.90, 0.21)
    static let hover = tone(0.965, 0.15)
    /// What shows between and behind pages.
    static let backdrop = tone(0.86, 0.04)

    static func tone(_ light: CGFloat, _ dark: CGFloat) -> Color {
        Color(uiColor: UIColor { traits in
            UIColor(white: traits.userInterfaceStyle == .dark ? dark : light, alpha: 1)
        })
    }
}

typealias RGB = (Double, Double, Double)

/// The colour the aura is drawn in: Lun's own, warm, or one of the Mac's
/// space gradients (SpaceGradient.presets there), or none, the plain ground.
/// Chosen in Settings › Appearance; the iPhone's alone, not synced.
enum AuraColour: String, CaseIterable, Identifiable {
    case lun, sunrise, lagoon, orchard, dusk, glacier, ember, none

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lun: return "Lun"
        case .sunrise: return String(localized: "Sunrise")
        case .lagoon: return String(localized: "Lagoon")
        case .orchard: return String(localized: "Orchard")
        case .dusk: return String(localized: "Dusk")
        case .glacier: return String(localized: "Glacier")
        case .ember: return String(localized: "Ember")
        case .none: return String(localized: "None")
        }
    }

    // The Mac's swatches (SpaceGradient.swatches): twelve hues at one
    // lightness and chroma, OKLab 0.70 and 0.14, so none shouts over the next.
    static let red: RGB = (0.912, 0.472, 0.444)
    static let orange: RGB = (0.877, 0.518, 0.245)
    static let amber: RGB = (0.777, 0.589, 0.069)
    static let lime: RGB = (0.543, 0.678, 0.259)
    static let teal: RGB = (0.000, 0.728, 0.666)
    static let cyan: RGB = (0.000, 0.702, 0.832)
    static let blue: RGB = (0.325, 0.640, 0.947)
    static let indigo: RGB = (0.524, 0.587, 0.959)
    static let violet: RGB = (0.675, 0.536, 0.910)
    static let magenta: RGB = (0.810, 0.487, 0.782)
    static let pink: RGB = (0.881, 0.465, 0.638)

    /// What it runs through, top left to bottom right: also its dot.
    var swatches: [RGB] {
        switch self {
        case .lun: return [Self.amber, Self.pink, Self.violet]
        case .sunrise: return [Self.amber, Self.pink]
        case .lagoon: return [Self.teal, Self.blue]
        case .orchard: return [Self.lime, Self.teal]
        case .dusk: return [Self.indigo, Self.magenta, Self.orange]
        case .glacier: return [Self.cyan, Self.indigo]
        case .ember: return [Self.red, Self.amber]
        case .none: return []
        }
    }

    /// How much colour each of the nine points of the mesh lets in, row by
    /// row: most at the corners, least where the light falls.
    private static let shares: [Double] = [
        0.30, 0.16, 0.04,
        0.10, 0.12, 0.14,
        0.22, 0.26, 0.30,
    ]

    /// Each point's colour and the share of it, row by row.
    var mix: [(RGB, Double)] {
        switch self {
        case .none:
            return Self.shares.map { _ in ((0, 0, 0), 0) }
        case .lun:
            // Drawn by hand: warm at the top, rosy at the foot.
            return [
                (Self.amber, 0.30), (Self.orange, 0.16), (Self.orange, 0.04),
                (Self.orange, 0.10), (Self.pink, 0.12), (Self.violet, 0.14),
                (Self.pink, 0.22), (Self.magenta, 0.26), (Self.violet, 0.30),
            ]
        default:
            // Along the diagonal, as the Mac's run at 135°.
            return Self.shares.enumerated().map { index, share in
                let x = Double(index % 3) / 2, y = Double(index / 3) / 2
                return (Self.along(swatches, at: (x + y) / 2), share)
            }
        }
    }

    private static func along(_ colours: [RGB], at t: Double) -> RGB {
        guard colours.count > 1 else { return colours.first ?? (0, 0, 0) }
        let place = t * Double(colours.count - 1)
        let i = min(colours.count - 2, Int(place))
        let f = place - Double(i)
        let a = colours[i], b = colours[i + 1]
        return (a.0 + (b.0 - a.0) * f, a.1 + (b.1 - a.1) * f, a.2 + (b.2 - a.2) * f)
    }
}

/// Lun's ground with colour in it, for the places that are Lun's own rather
/// than a page's: the tabs, a new tab, the veil under the field, the
/// welcome. The Mac's space gradients and Arc's themes in one quiet look.
///
/// Each colour is let into the ground by a share small enough that ink and
/// muted still read as they do on the plain ground. Dark lets in a little
/// less: the same share on near black reads as more colour.
struct Aura: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var prefs = Prefs.shared

    /// Where each of the nine colours sits: a grid, its middle pulled up and
    /// to the right so the light falls unevenly, as it would.
    private static let points: [SIMD2<Float>] = [
        [0, 0], [0.5, 0], [1, 0],
        [0, 0.5], [0.62, 0.42], [1, 0.5],
        [0, 1], [0.5, 1], [1, 1],
    ]

    static func colours(_ colour: AuraColour, dark: Bool) -> [Color] {
        // The site's paper in light, Palette.ground in dark; plain white
        // for none, as every page's ground is.
        let ground: RGB = dark ? (0.11, 0.11, 0.11) : colour == .none ? (1, 1, 1) : (0.992, 0.988, 0.980)
        let scale = dark ? 0.75 : 1
        return colour.mix.map { swatch, share in
            // Amber on near black reads as olive: orange there instead.
            let swatch = dark && swatch == AuraColour.amber ? AuraColour.orange : swatch
            let s = share * scale
            return Color(.sRGB,
                         red: ground.0 + (swatch.0 - ground.0) * s,
                         green: ground.1 + (swatch.1 - ground.1) * s,
                         blue: ground.2 + (swatch.2 - ground.2) * s)
        }
    }

    var body: some View {
        MeshGradient(width: 3, height: 3, points: Self.points,
                     colors: Self.colours(prefs.aura, dark: scheme == .dark))
    }
}

/// A colour's dot in Settings: its swatches at full strength, so the eight
/// tell apart at a glance; none is the ground, struck through.
struct AuraDot: View {
    let colour: AuraColour
    let on: Bool

    var body: some View {
        Group {
            if colour == .none {
                Circle().fill(Palette.ground)
                    .overlay(Circle().strokeBorder(Palette.faint, lineWidth: 1))
                    .overlay(Rectangle().fill(Palette.faint).frame(width: 1.5).rotationEffect(.degrees(45)))
                    .clipShape(Circle())
            } else {
                Circle().fill(LinearGradient(
                    colors: colour.swatches.map { Color(.sRGB, red: $0.0, green: $0.1, blue: $0.2) },
                    startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        }
        .frame(width: 30, height: 30)
        .padding(3)
        .overlay(Circle().strokeBorder(on ? Palette.ink : .clear, lineWidth: 2))
        .contentShape(Circle())
    }
}

extension View {
    /// The aura behind this view, as its part of the one across the whole
    /// screen: a band laid over the aura (the pins at the foot of the tabs)
    /// then carries its colours on instead of standing out as a stripe.
    func onAura() -> some View {
        background {
            GeometryReader { geo in
                let at = geo.frame(in: .global)
                let screen = UIApplication.shared.connectedScenes
                    .compactMap { ($0 as? UIWindowScene)?.screen.bounds.size }.first ?? geo.size
                Aura()
                    .frame(width: screen.width, height: screen.height)
                    .offset(x: -at.minX, y: -at.minY)
            }
            .clipped()
            .ignoresSafeArea()
        }
    }
}

/// The Mac's three curves, and the one way a gesture hands its speed to them.
enum Motion {
    /// Things that move between two places.
    static let glide = Animation.spring(response: 0.34, dampingFraction: 0.82)
    /// Things that arrive or leave.
    static let settle = Animation.spring(response: 0.30, dampingFraction: 0.86)
    /// Things that make room for each other, with a little give: cards
    /// closing up the gap one left.
    static let bouncy = Animation.spring(response: 0.38, dampingFraction: 0.74)
    /// Fades.
    static let quick = Animation.easeOut(duration: 0.14)

    /// A glide that starts at the finger's speed. `velocity` in points per
    /// second, `distance` what is left to travel: SwiftUI wants the speed as
    /// a share of the distance.
    static func thrown(velocity: CGFloat, distance: CGFloat) -> Animation {
        guard abs(distance) > 0.5 else { return glide }
        let share = max(-12, min(12, velocity / distance))
        return .interpolatingSpring(
            Spring(response: 0.34, dampingRatio: 0.86), initialVelocity: share
        )
    }

    /// Where a flick would come to rest: the iOS rule, decelerating at the
    /// scroll view's normal rate.
    static func project(_ velocity: CGFloat) -> CGFloat {
        let rate: CGFloat = 0.998
        return velocity / 1000 * rate / (1 - rate)
    }
}

/// The column beside the camera on a screen that has one at its side (the
/// iPhone Duo's outer screen, and its inner one held sideways): the buttons
/// live there, by the hand, and the page runs the whole width under it.
struct Rail: Equatable {
    var width: CGFloat = 0
    /// The column is on the left (the screen turned the other way).
    var leading = false

    var on: Bool { width > 40 }

    static func of(_ insets: EdgeInsets) -> Rail {
        if insets.trailing > 40 { return Rail(width: insets.trailing) }
        if insets.leading > 40 { return Rail(width: insets.leading, leading: true) }
        return Rail()
    }

    /// Where a round button sits across the column.
    var inset: CGFloat { (width - Metrics.pill) / 2 }
    var edge: Edge.Set { leading ? .leading : .trailing }
    var alignment: Alignment { leading ? .bottomLeading : .bottomTrailing }
    /// Outward, toward the column's edge.
    var out: CGFloat { leading ? -1 : 1 }
}

enum Metrics {
    /// The pill at rest, and folded while a page scrolls.
    static let pill: CGFloat = 48
    static let pillFolded: CGFloat = 30
    /// Room left at the foot of a page so its end can scroll clear of the pill.
    static let pillRoom: CGFloat = 64
    /// How much of the screen's foot the pill holds, the home bar included:
    /// what pages are told is covered, and how tall the blur under the pill
    /// is. One number for both, and it doesn't change when the pill folds, so
    /// a page's fixed button never moves while the page scrolls and never
    /// sits under the pill or the blur.
    static func foot(_ safeBottom: CGFloat) -> CGFloat { safeBottom + 8 + pill + 14 }
    /// The same, with the bar folded to Safari's small capsule.
    static func footFolded(_ safeBottom: CGFloat) -> CGFloat { safeBottom + pillFolded + 6 }

    /// Between two pages while they're being walked.
    static let gap: CGFloat = 12
}

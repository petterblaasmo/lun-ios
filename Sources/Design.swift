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

/// Lun's ground with colour in it, for the places that are Lun's own rather
/// than a page's: the tabs, a new tab, the veil under the field, the
/// welcome. The Mac's space looks and Arc's themes in one quiet look, in
/// whatever Settings › Appearance › Colour has (AuraLook).
///
/// Each colour is let into the ground by a share small enough that ink and
/// muted still read as they do on the plain ground. Dark lets in a little
/// less: the same share on near black reads as more colour.
struct Aura: View {
    /// A look to draw instead of the one chosen: Custom Gradient's preview.
    var look: AuraLook?

    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var prefs = Prefs.shared

    /// Where each of the nine colours sits: a grid, its middle pulled up and
    /// to the right so the light falls unevenly, as it would.
    private static let points: [SIMD2<Float>] = [
        [0, 0], [0.5, 0], [1, 0],
        [0, 0.5], [0.62, 0.42], [1, 0.5],
        [0, 1], [0.5, 1], [1, 1],
    ]

    /// The site's paper in light, Palette.ground in dark; plain white for
    /// none, as every page's ground is.
    static func ground(_ look: AuraLook, dark: Bool) -> RGB {
        dark ? (0.11, 0.11, 0.11) : look.kind == .none ? (1, 1, 1) : (0.992, 0.988, 0.980)
    }

    /// The nine points as drawn, row by row, in sRGB.
    static func rgb(_ look: AuraLook, dark: Bool) -> [RGB] {
        let ground = ground(look, dark: dark)
        let scale = (dark ? 0.75 : 1) * look.strength.scale(dark: dark)
        return look.mix(dark: dark).map { colour, share in
            let swatch = look.strength.tone(colour, dark: dark).srgb
            let s = min(1, share * scale)
            return (ground.0 + (swatch.0 - ground.0) * s,
                    ground.1 + (swatch.1 - ground.1) * s,
                    ground.2 + (swatch.2 - ground.2) * s)
        }
    }

    var body: some View {
        let look = look ?? prefs.aura
        let dark = scheme == .dark
        MeshGradient(width: 3, height: 3, points: Self.points,
                     colors: Self.rgb(look, dark: dark).map { Color(.sRGB, red: $0.0, green: $0.1, blue: $0.2) })
            .overlay {
                if look.grain {
                    Image(uiImage: Grain.tile)
                        .resizable(resizingMode: .tile)
                        .opacity(look.strength.grain(dark: dark))
                        .allowsHitTesting(false)
                }
            }
    }
}

/// A choice's dot in Settings: the colour at full strength, so they tell
/// apart at a glance, a ring round the one chosen.
struct AuraDot<Fill: View>: View {
    let on: Bool
    @ViewBuilder let fill: () -> Fill

    static var size: CGFloat { 30 }

    var body: some View {
        fill()
            .frame(width: Self.size, height: Self.size)
            .padding(3)
            .overlay(Circle().strokeBorder(on ? Palette.ink : .clear, lineWidth: 2))
            .contentShape(Circle())
    }
}

extension AuraDot where Fill == AnyView {
    /// None: the ground, struck through.
    static func none(on: Bool) -> AuraDot {
        AuraDot(on: on) {
            AnyView(Circle().fill(Palette.ground)
                .overlay(Circle().strokeBorder(Palette.faint, lineWidth: 1))
                .overlay(Rectangle().fill(Palette.faint).frame(width: 1.5).rotationEffect(.degrees(45)))
                .clipShape(Circle()))
        }
    }

    /// Colours running top left to bottom right, as the Mac's dots do.
    static func run(_ colours: [Color], on: Bool) -> AuraDot {
        AuraDot(on: on) {
            AnyView(Circle().fill(LinearGradient(colors: colours, startPoint: .topLeading, endPoint: .bottomTrailing)))
        }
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

/// What Lun runs on, where the words or the layout name it.
enum Device {
    static let pad = UIDevice.current.userInterfaceIdiom == .pad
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

    /// The widest the pill, the field and the bars that take its place
    /// grow. On an iPad's screen, a bar to aim at rather than a line across
    /// it; a phone keeps its whole width, as it always has.
    static let bar: CGFloat = bar(pad: Device.pad)
    static func bar(pad: Bool) -> CGFloat { pad ? 640 : .infinity }
}

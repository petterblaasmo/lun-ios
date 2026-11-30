import SwiftUI
import UIKit

// What Lun's own rooms wear (the Aura, in Design.swift): what the Mac's
// Colour… picker offers a space, on the iPhone. Nothing, one of the Mac's
// colours, one of its gradients or a gradient of one's own, and how
// strongly; with Lun's own warm one first, and the default. The numbers are
// the Mac's (Spaces.colours, SpaceGradient.swatches and presets there), not
// approximations of them. Kept on this iPhone, not synced: on the Mac the
// look is a space's, and the iPhone has no spaces.

typealias RGB = (Double, Double, Double)

/// A colour in Björn Ottosson's OKLab, as the Mac has it (SpaceGradient.swift
/// there): L from black (0) to white (1), a and b its two opponent axes.
/// Even steps in it look even, which sRGB's don't, so a gradient's middle is
/// as coloured as its ends rather than a grey.
struct OKLab: Equatable {
    var L: Double
    var a: Double
    var b: Double

    init(L: Double, a: Double, b: Double) { self.L = L; self.a = a; self.b = b }

    init(lightness: Double, chroma: Double, hue degrees: Double) {
        let h = degrees * .pi / 180
        self.init(L: lightness, a: chroma * cos(h), b: chroma * sin(h))
    }

    init(_ rgb: RGB) {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let (lr, lg, lb) = (linear(rgb.0), linear(rgb.1), linear(rgb.2))
        let l = cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb)
        let m = cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb)
        let s = cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb)
        L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        b = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
    }

    /// "#RRGGBB" or "RRGGBB"; nil for anything else.
    init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, text.allSatisfy(\.isHexDigit), let value = UInt32(text, radix: 16) else { return nil }
        self.init((Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255, Double(value & 0xFF) / 255))
    }

    var chroma: Double { (a * a + b * b).squareRoot() }

    /// Linear sRGB, unclamped: outside 0…1 is outside what sRGB can show.
    var linear: RGB {
        let l = pow(L + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m = pow(L - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s = pow(L - 0.0894841775 * a - 1.2914855480 * b, 3)
        return (4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
                -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
                -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)
    }

    private var inGamut: Bool {
        let (r, g, b) = linear
        let e = 1e-6
        return r >= -e && r <= 1 + e && g >= -e && g <= 1 + e && b >= -e && b <= 1 + e
    }

    /// Gamma-encoded sRGB, 0…1. A colour sRGB can't show keeps its
    /// lightness and hue and loses only as much chroma as it must.
    var srgb: RGB {
        var colour = self
        if !inGamut {
            var low = 0.0, high = 1.0
            for _ in 0..<16 {
                let mid = (low + high) / 2
                if OKLab(L: L, a: a * mid, b: b * mid).inGamut { low = mid } else { high = mid }
            }
            colour = OKLab(L: L, a: a * low, b: b * low)
        }
        func encode(_ c: Double) -> Double {
            let c = min(max(c, 0), 1)
            return c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055
        }
        let (r, g, b) = colour.linear
        return (encode(r), encode(g), encode(b))
    }

    var hex: String {
        let (r, g, b) = srgb
        return String(format: "#%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }

    var color: Color {
        let (r, g, b) = srgb
        return Color(.sRGB, red: r, green: g, blue: b)
    }

    /// The band a gradient's colours are held to, as on the Mac: a
    /// near-black or near-white let in at the aura's share would move the
    /// ground further than ink and muted can stand.
    static let lightnessBand = 0.56...0.80
    static let mostChroma = 0.20

    var held: OKLab {
        let lightness = min(max(L, Self.lightnessBand.lowerBound), Self.lightnessBand.upperBound)
        let scale = chroma > Self.mostChroma ? Self.mostChroma / chroma : 1
        return OKLab(L: lightness, a: a * scale, b: b * scale)
    }

    /// Between `self` and `other` at t: straight across OKLab for the hue,
    /// with the chroma going evenly from one end's to the other's, so the
    /// middle is no greyer than the ends.
    func mix(_ other: OKLab, _ t: Double) -> OKLab {
        var out = OKLab(L: L + (other.L - L) * t, a: a + (other.a - a) * t, b: b + (other.b - b) * t)
        let wanted = chroma + (other.chroma - chroma) * t
        let has = out.chroma
        if has > 1e-4 { out.a *= wanted / has; out.b *= wanted / has }
        return out
    }

    /// Along a run of colours, evenly spaced, at t in 0…1.
    static func along(_ colours: [OKLab], at t: Double) -> OKLab {
        guard colours.count > 1 else { return colours.first ?? OKLab(L: 0.7, a: 0, b: 0) }
        let spot = min(max(t, 0), 1) * Double(colours.count - 1)
        let at = min(Int(spot), colours.count - 2)
        return colours[at].mix(colours[at + 1], spot - Double(at))
    }
}

/// A gradient of two or three colours, as a space has on the Mac.
struct AuraGradient: Codable, Equatable {
    /// The colours in the order they run, "#RRGGBB" in sRGB.
    var colours: [String]
    /// The way it runs, in degrees as CSS has them: 0 up, 90 right, 180 down.
    var angle: Double
    /// A faint, still grain over it.
    var grain: Bool

    static let defaultAngle: Double = 135
    static let most = 3

    init(colours: [String], angle: Double = Self.defaultAngle, grain: Bool = false) {
        self.colours = colours
        self.angle = angle
        self.grain = grain
    }

    private enum CodingKeys: String, CodingKey { case colours, angle, grain }

    /// Never fails: a gradient that doesn't read is no gradient (`usable`).
    init(from decoder: Decoder) throws {
        let fields = try? decoder.container(keyedBy: CodingKeys.self)
        colours = (try? fields?.decode([String].self, forKey: .colours)) ?? []
        angle = (try? fields?.decode(Double.self, forKey: .angle)) ?? Self.defaultAngle
        grain = (try? fields?.decode(Bool.self, forKey: .grain)) ?? false
    }

    /// The colours as drawn: the first three that read, each held.
    var drawn: [OKLab] { colours.compactMap(OKLab.init(hex:)).prefix(Self.most).map(\.held) }

    /// Two colours or more that read.
    var usable: Bool { drawn.count >= 2 }

    /// Where a point of the unit square falls along it, 0 at its first
    /// colour and 1 at its last: the line through the middle at `angle`,
    /// long enough that the corners lie on its ends, as in CSS. At 135°
    /// that is (x + y) / 2, the diagonal the aura first ran along.
    func place(x: Double, y: Double) -> Double {
        let radians = angle * .pi / 180
        let dx = sin(radians), dy = -cos(radians)
        let reach = abs(dx) + abs(dy)
        return 0.5 + ((x - 0.5) * dx + (y - 0.5) * dy) / reach
    }

    // MARK: choices

    /// The colours the editor offers, the Mac's: twelve hues at one
    /// lightness and chroma, so none shouts over the next, and two quiet ones.
    static let swatches: [(name: String, hex: String)] = {
        let hues: [(String, Double)] = [
            (String(localized: "Red"), 25), (String(localized: "Orange"), 55), (String(localized: "Amber"), 85),
            (String(localized: "Lime"), 125), (String(localized: "Green"), 150), (String(localized: "Teal"), 185),
            (String(localized: "Cyan"), 215), (String(localized: "Blue"), 250), (String(localized: "Indigo"), 275),
            (String(localized: "Violet"), 300), (String(localized: "Magenta"), 330), (String(localized: "Pink"), 355),
        ]
        return hues.map { ($0.0, OKLab(lightness: 0.70, chroma: 0.14, hue: $0.1).hex) }
            + [(String(localized: "Graphite"), OKLab(lightness: 0.62, chroma: 0.015, hue: 260).hex),
               (String(localized: "Sand"), OKLab(lightness: 0.78, chroma: 0.045, hue: 75).hex)]
    }()

    /// A swatch by its place in the twelve hues and two quiet ones.
    enum Hue: Int { case red, orange, amber, lime, green, teal, cyan, blue, indigo, violet, magenta, pink, graphite, sand }

    static func swatch(_ hue: Hue) -> String { swatches[hue.rawValue].hex }

    static let presets: [(name: String, gradient: AuraGradient)] = [
        (String(localized: "Sunrise"), AuraGradient(colours: [swatch(.amber), swatch(.pink)])),
        (String(localized: "Lagoon"), AuraGradient(colours: [swatch(.teal), swatch(.blue)])),
        (String(localized: "Orchard"), AuraGradient(colours: [swatch(.lime), swatch(.teal)])),
        (String(localized: "Dusk"), AuraGradient(colours: [swatch(.indigo), swatch(.magenta), swatch(.orange)])),
        (String(localized: "Glacier"), AuraGradient(colours: [swatch(.cyan), swatch(.indigo)])),
        (String(localized: "Ember"), AuraGradient(colours: [swatch(.red), swatch(.amber)])),
    ]

    /// A first gradient of one's own: the colour chosen, if one is, into
    /// the hue beside it; Lagoon otherwise. The Mac's rule.
    static func starting(from colour: Int) -> AuraGradient {
        let from: [Hue?] = [nil, .blue, .green, .orange, .red, .violet]
        let to: [Hue?] = [nil, .violet, .teal, .pink, .amber, .pink]
        guard from.indices.contains(colour), let a = from[colour], let b = to[colour] else { return presets[1].gradient }
        return AuraGradient(colours: [swatch(a), swatch(b)])
    }
}

/// How strongly the aura shows its colour, as the Mac's Strength. Rich is
/// the aura as it first was, and the default: the iPhone's rooms were
/// always more coloured than the Mac's faint wash. Subtle is half of it.
/// Vivid lets in as much as the greys can stand: Palette's ink and muted
/// are solid here, not alpha as on the Mac, so the ground under them can
/// only move so far. Muted keeps 4:1 on it everywhere (AuraTests).
enum AuraStrength: String, CaseIterable, Codable, Identifiable {
    case subtle, rich, vivid

    var id: String { rawValue }

    var name: String {
        switch self {
        case .subtle: return String(localized: "Subtle")
        case .rich: return String(localized: "Rich")
        case .vivid: return String(localized: "Vivid")
        }
    }

    /// How much of each point's share it lets in.
    func scale(dark: Bool) -> Double {
        switch self {
        case .subtle: return 0.5
        case .rich: return 1
        case .vivid: return dark ? 1.7 : 1.3
        }
    }

    /// The colour as this strength lets it in. Vivid as on the Mac: more
    /// chroma, its lightness held so a light ground stays light (no darker
    /// than 0.62) and a dark one deep (0.48 to 0.58), which is what lets
    /// dark take so much more of it. The others the colour as it is.
    func tone(_ colour: OKLab, dark: Bool) -> OKLab {
        guard self == .vivid else { return colour }
        let band: ClosedRange<Double> = dark ? 0.48...0.58 : 0.62...1
        let chroma = colour.chroma, wanted = min(chroma * 1.3, max(chroma, OKLab.mostChroma))
        let scale = chroma > 1e-9 ? wanted / chroma : 1
        return OKLab(L: min(max(colour.L, band.lowerBound), band.upperBound), a: colour.a * scale, b: colour.b * scale)
    }

    /// The grain, a touch stronger on a stronger colour, or it is lost in it.
    func grain(dark: Bool) -> Double {
        let base = dark ? Grain.dark : Grain.light
        switch self {
        case .subtle: return base
        case .rich: return base * 1.25
        case .vivid: return base * 1.5
        }
    }
}

/// What the aura wears, as Settings names it: Lun's own, nothing, one of the
/// colours, one of the ready-made gradients, or a gradient of one's own.
enum AuraChoice: Equatable {
    case lun
    case none
    case colour(Int)
    case preset(Int)
    case custom
}

/// The aura's look, kept in Prefs.
struct AuraLook: Codable, Equatable {
    enum Kind: String, Codable { case lun, none, colour, gradient }

    var kind: Kind = .lun
    /// One of `colours`, 1 on: what `.colour` wears.
    var colour = 1
    /// What `.gradient` wears, and what Custom Gradient edits.
    var gradient = AuraGradient.presets[1].gradient
    var strength: AuraStrength = .rich

    init() {}

    private enum CodingKeys: String, CodingKey { case kind, colour, gradient, strength }

    /// Never fails: anything that doesn't read is Lun's own, at Rich.
    init(from decoder: Decoder) throws {
        let fields = try? decoder.container(keyedBy: CodingKeys.self)
        kind = (try? fields?.decode(Kind.self, forKey: .kind)) ?? .lun
        colour = (try? fields?.decode(Int.self, forKey: .colour)) ?? 1
        gradient = (try? fields?.decode(AuraGradient.self, forKey: .gradient)) ?? AuraGradient.presets[1].gradient
        strength = (try? fields?.decode(AuraStrength.self, forKey: .strength)) ?? .rich
        // A colour or a gradient from a newer Lun that this one can't draw.
        if colour < 1 || !Self.colours.indices.contains(colour) {
            colour = 1
            if kind == .colour { kind = .lun }
        }
        if kind == .gradient && !gradient.usable { kind = .lun }
    }

    /// The Mac's colours for a space (Spaces.colours there), picked to read
    /// on the light ground and the dark one alike. The first stands for none.
    static let colours: [(name: String, rgb: RGB)] = [
        (String(localized: "None"), (0.45, 0.47, 0.52)),
        (String(localized: "Blue"), (0.26, 0.52, 0.96)),
        (String(localized: "Green"), (0.20, 0.66, 0.45)),
        (String(localized: "Orange"), (0.96, 0.62, 0.20)),
        (String(localized: "Red"), (0.90, 0.33, 0.40)),
        (String(localized: "Violet"), (0.62, 0.40, 0.90)),
    ]

    var choice: AuraChoice {
        switch kind {
        case .lun: return .lun
        case .none: return .none
        case .colour: return .colour(colour)
        case .gradient:
            let at = AuraGradient.presets.firstIndex { $0.gradient.colours == gradient.colours }
            return at.map(AuraChoice.preset) ?? .custom
        }
    }

    /// What Settings says it is.
    var name: String {
        switch choice {
        case .lun: return "Lun"
        case .none: return String(localized: "None")
        case .colour(let colour): return Self.colours[colour].name
        case .preset(let at): return AuraGradient.presets[at].name
        case .custom: return String(localized: "Custom Gradient")
        }
    }

    /// A choice made at once. A ready-made gradient keeps the direction and
    /// grain the gradient had, as on the Mac.
    mutating func choose(_ choice: AuraChoice) {
        switch choice {
        case .lun: kind = .lun
        case .none: kind = .none
        case .colour(let index):
            guard Self.colours.indices.contains(index), index > 0 else { return }
            kind = .colour
            colour = index
        case .preset(let at):
            guard AuraGradient.presets.indices.contains(at) else { return }
            gradient = AuraGradient(colours: AuraGradient.presets[at].gradient.colours, angle: gradient.angle, grain: gradient.grain)
            kind = .gradient
        case .custom:
            gradient = shownGradient
            kind = .gradient
        }
    }

    /// The gradient Custom Gradient shows: the one worn, or, with a colour
    /// worn, the one a first change would make from it.
    var shownGradient: AuraGradient {
        kind == .colour ? AuraGradient.starting(from: colour) : gradient
    }

    /// A gradient of one's own, changed by `change`, and worn.
    mutating func editGradient(_ change: (inout AuraGradient) -> Void) {
        var edited = shownGradient
        change(&edited)
        gradient = edited
        kind = .gradient
    }

    /// The grain is a gradient's, as on the Mac.
    var grain: Bool { kind == .gradient && gradient.grain }

    /// How much colour each of the nine points of the mesh lets in, row by
    /// row: most at the corners, least where the light falls.
    static let shares: [Double] = [
        0.30, 0.16, 0.04,
        0.10, 0.12, 0.14,
        0.22, 0.26, 0.30,
    ]

    /// Each of the nine points' colour and share, row by row, before the
    /// strength. Amber on near black reads as olive: orange there instead.
    func mix(dark: Bool) -> [(OKLab, Double)] {
        func hue(_ hue: AuraGradient.Hue) -> OKLab {
            let hue = dark && hue == .amber ? .orange : hue
            return OKLab(hex: AuraGradient.swatch(hue)) ?? OKLab(L: 0.7, a: 0, b: 0)
        }
        switch kind {
        case .none:
            return Self.shares.map { _ in (OKLab(L: 0, a: 0, b: 0), 0) }
        case .lun:
            // Drawn by hand: warm at the top, rosy at the foot.
            return [
                (hue(.amber), 0.30), (hue(.orange), 0.16), (hue(.orange), 0.04),
                (hue(.orange), 0.10), (hue(.pink), 0.12), (hue(.violet), 0.14),
                (hue(.pink), 0.22), (hue(.magenta), 0.26), (hue(.violet), 0.30),
            ]
        case .colour:
            let solid = OKLab(Self.colours[Self.colours.indices.contains(colour) ? colour : 1].rgb)
            return Self.shares.map { (solid, $0) }
        case .gradient:
            let amber = AuraGradient.swatch(.amber), orange = AuraGradient.swatch(.orange)
            var run = gradient
            if dark { run.colours = run.colours.map { $0.caseInsensitiveCompare(amber) == .orderedSame ? orange : $0 } }
            let drawn = run.drawn
            return Self.shares.enumerated().map { index, share in
                let x = Double(index % 3) / 2, y = Double(index / 3) / 2
                return (OKLab.along(drawn, at: run.place(x: x, y: y)), share)
            }
        }
    }
}

/// The grain, the Mac's: noise, half lighter and half darker than what is
/// under it, in one tile made the first time it is wanted, and tiled.
enum Grain {
    /// How much of the tile shows. Faint enough to be felt, not seen as dots.
    static let light = 0.035
    static let dark = 0.04

    @MainActor static let tile: UIImage = {
        let side = 128
        // The same noise every launch: a little generator of our own.
        var seed: UInt32 = 0x9E3779B9
        func next() -> Double {
            seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5
            return Double(seed) / Double(UInt32.max)
        }
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        for i in 0..<(side * side) {
            // Premultiplied: white or black, by how far from the middle.
            let v = next() * 2 - 1
            let alpha = UInt8(min(abs(v), 1) * 255)
            let ink: UInt8 = v > 0 ? alpha : 0
            pixels[i * 4] = ink; pixels[i * 4 + 1] = ink; pixels[i * 4 + 2] = ink; pixels[i * 4 + 3] = alpha
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return UIImage() }
        // Three pixels a point: one grain to a pixel on the iPhone's screen.
        return UIImage(cgImage: image, scale: 3, orientation: .up)
    }()
}

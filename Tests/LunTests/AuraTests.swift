import XCTest
@testable import Lun

// The aura's looks, as the Mac's Colour… picker offers them. Ink and muted
// are solid greys here, so how far the ground under them may move is the
// rule every look and strength is held to.
final class AuraTests: XCTestCase {
    private func luminance(_ c: RGB) -> Double {
        func linear(_ x: Double) -> Double { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(c.0) + 0.7152 * linear(c.1) + 0.0722 * linear(c.2)
    }

    private func contrast(_ a: RGB, _ b: RGB) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    /// Every look there is to choose, and custom gradients of every pair.
    private var looks: [AuraLook] {
        var all: [AuraLook] = []
        var look = AuraLook()
        for choice in [AuraChoice.lun, .none] + (1..<AuraLook.colours.count).map(AuraChoice.colour)
            + AuraGradient.presets.indices.map(AuraChoice.preset) {
            look.choose(choice)
            all.append(look)
        }
        for a in AuraGradient.swatches {
            for b in AuraGradient.swatches where a.hex != b.hex {
                look.editGradient { $0.colours = [a.hex, b.hex] }
                all.append(look)
            }
        }
        return all
    }

    func testMutedAndInkReadOnEveryLookAtEveryStrength() {
        for dark in [false, true] {
            let ink: RGB = dark ? (0.93, 0.93, 0.93) : (0.09, 0.09, 0.09)
            let muted: RGB = dark ? (0.64, 0.64, 0.64) : (0.353, 0.353, 0.353)
            for strength in AuraStrength.allCases {
                for var look in looks {
                    look.strength = strength
                    for point in Aura.rgb(look, dark: dark) {
                        XCTAssertGreaterThanOrEqual(contrast(muted, point), 4.0, "\(look.name) \(strength) dark \(dark)")
                        XCTAssertGreaterThanOrEqual(contrast(ink, point), 7.0, "\(look.name) \(strength) dark \(dark)")
                    }
                }
            }
        }
    }

    func testStrengthOrdersHowFarTheGroundMoves() {
        for dark in [false, true] {
            var look = AuraLook()
            look.choose(.preset(1))
            let moved = AuraStrength.allCases.map { strength -> Double in
                look.strength = strength
                let ground = Aura.ground(look, dark: dark)
                return Aura.rgb(look, dark: dark).map { abs($0.0 - ground.0) + abs($0.1 - ground.1) + abs($0.2 - ground.2) }.reduce(0, +)
            }
            XCTAssertLessThan(moved[0], moved[1])
            XCTAssertLessThan(moved[1], moved[2])
        }
    }

    func testNoneIsThePlainGround() {
        var look = AuraLook()
        look.choose(.none)
        for point in Aura.rgb(look, dark: false) { XCTAssertEqual(point.0, 1); XCTAssertEqual(point.1, 1); XCTAssertEqual(point.2, 1) }
    }

    func testTheSwatchesAreTheMacs() {
        XCTAssertEqual(AuraGradient.swatches.count, 14)
        XCTAssertEqual(AuraGradient.swatch(.red), "#E97871")
        XCTAssertEqual(AuraGradient.swatch(.amber), "#C69612")
        XCTAssertEqual(AuraGradient.swatch(.sand), "#C9B498")
    }

    func testAPresetEditedIsCustomAndAPresetChosenKeepsTheDirection() {
        var look = AuraLook()
        look.choose(.preset(0))
        XCTAssertEqual(look.choice, .preset(0))
        look.editGradient { $0.angle = 90 }
        XCTAssertEqual(look.choice, .preset(0), "the direction alone doesn't make it another gradient")
        look.editGradient { $0.colours.append(AuraGradient.swatch(.violet)) }
        XCTAssertEqual(look.choice, .custom)
        look.choose(.preset(3))
        XCTAssertEqual(look.gradient.angle, 90)
    }

    func testCustomFromAColourStartsFromItsHue() {
        var look = AuraLook()
        look.choose(.colour(1))
        XCTAssertEqual(look.shownGradient.colours, [AuraGradient.swatch(.blue), AuraGradient.swatch(.violet)])
        look.choose(.custom)
        XCTAssertEqual(look.kind, .gradient)
        XCTAssertEqual(look.gradient.colours, [AuraGradient.swatch(.blue), AuraGradient.swatch(.violet)])
    }

    func testTheDirectionRunsAsCSSDoes() {
        let gradient = AuraGradient(colours: [])
        XCTAssertEqual(gradient.place(x: 0, y: 0), 0, accuracy: 1e-9)
        XCTAssertEqual(gradient.place(x: 1, y: 1), 1, accuracy: 1e-9)
        XCTAssertEqual(gradient.place(x: 1, y: 0), 0.5, accuracy: 1e-9)
        let up = AuraGradient(colours: [], angle: 0)
        XCTAssertEqual(up.place(x: 0.5, y: 1), 0, accuracy: 1e-9)
        XCTAssertEqual(up.place(x: 0.5, y: 0), 1, accuracy: 1e-9)
    }

    func testItKeepsAndNeverFailsToRead() throws {
        var look = AuraLook()
        look.editGradient { $0 = AuraGradient(colours: [AuraGradient.swatch(.sand), AuraGradient.swatch(.graphite)], angle: 45, grain: true) }
        look.strength = .vivid
        let back = try JSONDecoder().decode(AuraLook.self, from: JSONEncoder().encode(look))
        XCTAssertEqual(back, look)

        for text in [#"{}"#, #"{"kind":"sparkle","strength":"loud"}"#, #"{"kind":"colour","colour":42}"#,
                     #"{"kind":"gradient","gradient":{"colours":["nope"]}}"#, #"[]"#] {
            let read = try JSONDecoder().decode(AuraLook.self, from: Data(text.utf8))
            XCTAssertEqual(read.choice, .lun, text)
            XCTAssertEqual(read.strength, .rich, text)
        }
    }
}

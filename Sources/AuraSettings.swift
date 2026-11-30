import SwiftUI

/// Settings › Appearance › Colour: what the Mac's Colour… picker offers a
/// space. The colours with None, the ready-made gradients with Lun's own,
/// the strength, and a gradient of one's own a step further in. Every pick
/// is made at once.
struct AuraSection: View {
    @ObservedObject var prefs: Prefs

    var body: some View {
        Section {
            AuraPreview()
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Colour")
                    Spacer()
                    Text(prefs.aura.name).foregroundStyle(.secondary)
                }
                // One column for each of seven, so the two rows line up.
                Grid(horizontalSpacing: 0, verticalSpacing: 10) {
                    GridRow {
                        ForEach(AuraLook.colours.indices, id: \.self) { index in
                            let choice: AuraChoice = index == 0 ? .none : .colour(index)
                            pick(choice, name: AuraLook.colours[index].name) { on in
                                index == 0 ? AuraDot.none(on: on) : AuraDot.run([solid(AuraLook.colours[index].rgb)], on: on)
                            }
                        }
                        Color.clear.frame(width: 1, height: 1)
                    }
                    GridRow {
                        pick(.lun, name: "Lun") { on in AuraDot.run(Self.lunDot, on: on) }
                        ForEach(AuraGradient.presets.indices, id: \.self) { at in
                            let preset = AuraGradient.presets[at]
                            pick(.preset(at), name: preset.name) { on in AuraDot.run(Self.dot(preset.gradient), on: on) }
                        }
                    }
                }
            }
            .padding(.vertical, 4)

            HStack {
                Text("Strength")
                Spacer()
                Picker("Strength", selection: Binding(get: { prefs.aura.strength },
                                                      set: { strength in withAnimation(Motion.settle) { prefs.aura.strength = strength } })) {
                    ForEach(AuraStrength.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            // With no colour there is nothing to strengthen: shown, not to be had.
            .disabled(prefs.aura.kind == .none)
            .opacity(prefs.aura.kind == .none ? 0.45 : 1)

            NavigationLink {
                AuraCustomGradient(prefs: prefs)
            } label: {
                HStack {
                    Text("Custom Gradient")
                    Spacer()
                    if prefs.aura.choice == .custom {
                        AuraDot.run(Self.dot(prefs.aura.gradient), on: false)
                            .scaleEffect(0.7)
                            .accessibilityLabel(Text("Chosen"))
                    }
                }
            }
        } footer: {
            Text("Behind the tabs, a new tab and the field. Pages keep their own colours.")
        }
    }

    private func pick(_ choice: AuraChoice, name: String, _ dot: @escaping (Bool) -> AuraDot<AnyView>) -> some View {
        let on = prefs.aura.choice == choice
        return Button {
            Feel.tick()
            withAnimation(Motion.settle) { prefs.aura.choose(choice) }
        } label: {
            dot(on)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .accessibilityLabel(Text(name))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func solid(_ rgb: RGB) -> Color { Color(.sRGB, red: rgb.0, green: rgb.1, blue: rgb.2) }

    /// Lun's own, as its dot: what it runs through.
    static let lunDot: [Color] = [AuraGradient.Hue.amber, .pink, .violet]
        .compactMap { OKLab(hex: AuraGradient.swatch($0))?.color }

    /// A gradient as its dot: eight stops mixed as it is drawn.
    static func dot(_ gradient: AuraGradient) -> [Color] {
        let drawn = gradient.drawn
        return (0..<8).map { OKLab.along(drawn, at: Double($0) / 7).color }
    }
}

/// A gradient of one's own: two or three of the Mac's colours, the way it
/// runs, and a grain. Every change is worn at once; until one is made, the
/// preview shows what it would be.
struct AuraCustomGradient: View {
    @ObservedObject var prefs: Prefs
    /// The colour the swatches below the wells set.
    @State private var well = 0

    static let directions: [(angle: Int, symbol: String, name: LocalizedStringKey)] = [
        (0, "arrow.up", "Up"), (45, "arrow.up.right", "Up and right"), (90, "arrow.right", "Right"),
        (135, "arrow.down.right", "Down and right"), (180, "arrow.down", "Down"), (225, "arrow.down.left", "Down and left"),
        (270, "arrow.left", "Left"), (315, "arrow.up.left", "Up and left"),
    ]

    private var gradient: AuraGradient { prefs.aura.shownGradient }
    private var chosen: Bool { prefs.aura.choice == .custom }

    /// What the preview draws: the gradient as it would be worn.
    private var shown: AuraLook {
        var look = prefs.aura
        look.gradient = gradient
        look.kind = .gradient
        return look
    }

    var body: some View {
        Form {
            Section {
                AuraPreview(look: shown)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                if !chosen {
                    Button("Use This Gradient") {
                        Feel.tick()
                        withAnimation(Motion.settle) { prefs.aura.choose(.custom) }
                    }
                }
            }

            Section("Colours") {
                HStack(spacing: 6) {
                    ForEach(gradient.colours.indices, id: \.self) { index in
                        Button {
                            well = index
                        } label: {
                            AuraDot.run([colour(gradient.colours[index])], on: well == index)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Colour \(index + 1)"))
                        .accessibilityAddTraits(well == index ? .isSelected : [])
                    }
                    Spacer()
                    if gradient.colours.count < AuraGradient.most {
                        round("plus", "Add a Colour") {
                            edit { $0.colours.append($0.colours.last ?? AuraGradient.swatches[0].hex) }
                            well = min(gradient.colours.count - 1, AuraGradient.most - 1)
                        }
                    } else {
                        round("minus", "Remove the Last Colour") {
                            edit { $0.colours.removeLast() }
                            well = min(well, gradient.colours.count - 1)
                        }
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 10) {
                    ForEach(AuraGradient.swatches, id: \.hex) { pick in
                        let on = gradient.colours.indices.contains(well) && gradient.colours[well] == pick.hex
                        Button {
                            Feel.tick()
                            edit { if $0.colours.indices.contains(well) { $0.colours[well] = pick.hex } }
                        } label: {
                            Circle().fill(colour(pick.hex))
                                .frame(width: AuraDot<AnyView>.size, height: AuraDot<AnyView>.size)
                                .overlay {
                                    if on { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.white) }
                                }
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(pick.name))
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Direction") {
                // An angle that is none of the eight lights none.
                Picker("Direction", selection: Binding(get: { Int(gradient.angle.rounded()) },
                                                       set: { angle in edit { $0.angle = Double(angle) } })) {
                    ForEach(Self.directions, id: \.angle) { direction in
                        Image(systemName: direction.symbol)
                            .accessibilityLabel(Text(direction.name))
                            .tag(direction.angle)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            Section {
                Toggle("Grain", isOn: Binding(get: { gradient.grain }, set: { on in edit { $0.grain = on } }))
                    .tint(.green)
            } footer: {
                Text("A faint, still grain over the colour, as on the Mac.")
            }
        }
        .navigationTitle("Custom Gradient")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func edit(_ change: (inout AuraGradient) -> Void) {
        withAnimation(Motion.settle) { prefs.aura.editGradient(change) }
    }

    private func colour(_ hex: String) -> Color { OKLab(hex: hex)?.color ?? Palette.faint }

    private func round(_ symbol: String, _ name: LocalizedStringKey, _ run: @escaping () -> Void) -> some View {
        Button {
            Feel.tick()
            run()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .frame(width: AuraDot<AnyView>.size, height: AuraDot<AnyView>.size)
                .background(Palette.wash, in: Circle())
                .padding(3)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(name))
    }
}

/// The look as it will be worn, before going back to see it: the tabs in
/// small, in light and in dark side by side, since the aura is tuned for
/// each. Shapes only, no words, so it reads the same in every language.
struct AuraPreview: View {
    /// What to draw: the look worn, or Custom Gradient's not yet worn.
    var look: AuraLook?

    static let height: CGFloat = 210

    var body: some View {
        HStack(spacing: 14) {
            Screen(look: look).environment(\.colorScheme, .light)
            Screen(look: look).environment(\.colorScheme, .dark)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .accessibilityHidden(true)
    }

    /// One iPhone screen in small: the tabs over the aura, as Sheet draws them.
    private struct Screen: View {
        var look: AuraLook?

        private static let width = AuraPreview.height * 0.48
        private static let corner: CGFloat = 20
        /// Glass on the aura, as near as a flat fill gets.
        private static let glass = Palette.tone(1, 0.22).opacity(0.72)

        var body: some View {
            VStack(spacing: 7) {
                HStack(spacing: 4) {
                    Circle().fill(Self.glass).frame(width: 13, height: 13)
                    Capsule().fill(Self.glass).frame(width: 28, height: 13)
                    Spacer(minLength: 0)
                    Circle().fill(Self.glass).frame(width: 13, height: 13)
                }
                Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                    GridRow { card(0.55); card(0.4) }
                    GridRow { card(0.35); card(0.5) }
                }
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    Circle().fill(Self.glass).frame(width: 15, height: 15)
                    Capsule().fill(Self.glass).frame(height: 15)
                        .overlay(Capsule().fill(Palette.ink.opacity(0.55)).frame(width: 16, height: 2.5))
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 16)
            .padding(.bottom, 10)
            .frame(width: Self.width, height: AuraPreview.height)
            .background { Aura(look: look) }
            .clipShape(RoundedRectangle(cornerRadius: Self.corner, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Self.corner, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
        }

        /// A tab: its page, then its name in muted, as long as `name` of it.
        private func card(_ name: CGFloat) -> some View {
            VStack(alignment: .leading, spacing: 3) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Palette.ground)
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 0.5))
                    .aspectRatio(0.78, contentMode: .fit)
                Capsule().fill(Palette.muted.opacity(0.6))
                    .frame(width: (Self.width - 22) / 2 * name, height: 2.5)
            }
        }
    }
}

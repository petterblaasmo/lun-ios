import SwiftUI

// The first launch: four screens on what can't be seen, the gestures, and
// then never again. Each says one thing, with the pill drawn doing it.

struct Welcome: View {
    var done: () -> Void
    @State private var page = 0

    private struct Step: Identifiable {
        let id: Int
        let symbol: String
        let title: LocalizedStringKey
        let words: LocalizedStringKey
    }

    private let steps = [
        Step(id: 0, symbol: "capsule", title: "One pill",
             words: "Tap it to search or type an address. Hold it for the page's menu: back, share, find, text size, pin."),
        Step(id: 1, symbol: "arrow.left.and.right", title: "Slide it",
             words: "Sideways to go from tab to tab, past the last for a new one. Up to see every tab."),
        Step(id: 2, symbol: "hand.draw", title: "Your tabs",
             words: "Swipe a tab left to close it. Hold it to pin it, bookmark it, or move it."),
        Step(id: 3, symbol: Device.pad ? "macbook.and.ipad" : "macbook.and.iphone", title: "With your Mac",
             // Off until its switch is turned on, for now: where the switch
             // is, not that it is already happening (SyncDefault.asksFirst).
             words: Device.pad
                ? SyncDefault.asksFirst
                    ? "Your open tabs, pins and bookmarks can follow you between Lun on your iPad and on your Mac, through your own iCloud. Turn on Sync with iCloud in Lun's Settings, here and on the Mac."
                    : "Your open tabs, pins and bookmarks follow you between Lun on your iPad and on your Mac, through your own iCloud. Turn on Sync with iCloud on the Mac too."
                : SyncDefault.asksFirst
                    ? "Your open tabs, pins and bookmarks can follow you between Lun on your iPhone and on your Mac, through your own iCloud. Turn on Sync with iCloud in Lun's Settings, here and on the Mac."
                    : "Your open tabs, pins and bookmarks follow you between Lun on your iPhone and on your Mac, through your own iCloud. Turn on Sync with iCloud on the Mac too."),
    ]

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                ForEach(steps) { step in
                    VStack(spacing: 22) {
                        Spacer()
                        Image(systemName: step.symbol)
                            .font(.scaled(50, weight: .light))
                            .foregroundStyle(Palette.ink)
                            .frame(width: 136, height: 136)
                            .glass(Circle(), else: Palette.ground.opacity(0.6))
                            .padding(.bottom, 6)
                        Text(step.title)
                            .font(.scaled(34, weight: .bold))
                            .kerning(-0.4)
                            .foregroundStyle(Palette.ink)
                        Text(step.words)
                            .font(.scaled(17))
                            .foregroundStyle(Palette.muted)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 36)
                        Spacer()
                        Spacer()
                    }
                    .tag(step.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))

            Button {
                Feel.tick()
                if page < steps.count - 1 {
                    withAnimation(Motion.glide) { page += 1 }
                } else {
                    done()
                }
            } label: {
                Text(page < steps.count - 1 ? LocalizedStringKey("Next") : LocalizedStringKey("Start browsing"))
                    .font(.scaled(17, weight: .semibold))
                    .foregroundStyle(Palette.ground)
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    // Lun's filled button: ink on ground, the one thing to do.
                    .background(Palette.ink, in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
        }
        .background(Aura().ignoresSafeArea())
    }
}

import SwiftUI

// Asking once to be the default browser. iOS has no dialog an app can raise
// for it: the choice is the person's, in Settings › Apps › Default Apps. So
// Lun asks in its own words, once, and the button goes straight to that
// list. Never asked again, whatever the answer; Settings keeps the row
// (DefaultBrowserSection) for later.
//
// Only in a build that may be the default (DefaultBrowser.eligible), and
// only when iOS says Lun isn't it now: when iOS won't say (it answers a few
// times a day at most), Lun doesn't ask.

enum DefaultAsk {
    /// Whether to ask now: never during the welcome, once in all.
    @MainActor
    static func due(welcoming: Bool) -> Bool {
        #if DEBUG
        // `-askDefault YES`: asked whatever else holds, for pictures.
        if UserDefaults.standard.bool(forKey: "askDefault") { return true }
        #endif
        guard DefaultBrowser.eligible, !welcoming, !Prefs.shared.askedDefault else { return false }
        return DefaultBrowser.isDefault() == false
    }
}

struct DefaultAskView: View {
    var done: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "link")
                .font(.scaled(34, weight: .light))
                .foregroundStyle(Palette.ink)
                .frame(width: 88, height: 88)
                .glass(Circle(), else: Palette.ground.opacity(0.6))
                .padding(.top, 34)
            Text("Open links in Lun")
                .font(.scaled(26, weight: .bold))
                .kerning(-0.3)
                .foregroundStyle(Palette.ink)
            Text("Make Lun your default browser, and links you tap in Mail, Messages and other apps open here. In Settings, choose Lun under Browser App.")
                .font(.scaled(16))
                .foregroundStyle(Palette.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 28)
            Spacer(minLength: 8)
            VStack(spacing: 6) {
                Button {
                    Feel.tick()
                    DefaultBrowser.openSettings()
                    done()
                } label: {
                    Text("Open Settings")
                        .font(.scaled(17, weight: .semibold))
                        .foregroundStyle(Palette.ground)
                        .frame(maxWidth: .infinity)
                        .frame(height: 54)
                        // Lun's filled button: ink on ground, the one thing to do.
                        .background(Palette.ink, in: Capsule())
                }
                .buttonStyle(Squeezed())
                Button {
                    done()
                } label: {
                    Text("Not now")
                        .font(.scaled(16, weight: .medium))
                        .foregroundStyle(Palette.muted)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Aura().ignoresSafeArea())
    }
}

#if os(iOS)
import SwiftUI

/// TRANSITIONAL — Settings is still SwiftUI: it pushes the native
/// `SoundEffectsViewController` (on 预设) through this bridge. Delete with
/// the Settings port.
struct SoundEffectsPage: View {
    var body: some View {
        NativeSoundEffectsPage()
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle("音效")
            .navigationBarTitleDisplayMode(.inline)
    }
}

private struct NativeSoundEffectsPage: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> SoundEffectsViewController {
        SoundEffectsViewController(initialSection: .effects)
    }

    func updateUIViewController(_ controller: SoundEffectsViewController, context: Context) {}
}
#endif

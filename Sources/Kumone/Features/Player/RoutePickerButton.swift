#if os(macOS)
import AppKit
import Combine
import SwiftUI

/// The output-route button among the SwiftUI now-playing controls. iOS has
/// the native `NowPlayingRoutePickerButton` (`AVRoutePickerView`).
struct RoutePickerButton: View {
    var diameter: CGFloat = 40
    var glyphSize: CGFloat = 15
    var request = 0
    /// White-on-glass (now-playing) vs. accent-aware (player bar).
    var tint: Color = .white.opacity(0.8)
    var background: Color = .white.opacity(0.1)

    var body: some View {
        // macOS shows an in-app output-device picker instead of the system
        // one: `AVRoutePickerView` on the Mac routes an `AVPlayer` /
        // `AVSampleBufferAudioRenderer`, and macOS playback is an
        // AVAudioEngine graph with no AVPlayer since the dual-deck engine
        // landed, so that button was inert — selecting an AirPlay speaker did
        // nothing at all. The Mac equivalent is choosing the CoreAudio output
        // device the engine renders to; see `AudioOutputDevices`. `request`
        // is iOS-only (it opens the system route sheet programmatically).
        OutputDevicePicker(
            diameter: diameter, glyphSize: glyphSize, tint: tint, background: background)
    }
}

/// The output-device button for the SwiftUI now-playing page; the popover it
/// opens is the native `OutputDevicePanelController` (see there for the layout).
struct OutputDevicePicker: View {
    var diameter: CGFloat = 40
    var glyphSize: CGFloat = 15
    var tint: Color = .white.opacity(0.8)
    var background: Color = .white.opacity(0.1)

    @ObservedObject private var controller = AudioOutputController.shared
    @State private var isPresented = false
    @State private var isHovering = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Image(systemName: "airplayaudio")
                .font(.system(size: glyphSize, weight: .medium))
                .foregroundStyle(controller.isRoutedAway ? Theme.accent : tint)
                .frame(width: diameter, height: diameter)
                .background { chrome }
                .contentShape(Circle())
        }
        .buttonStyle(.pressable)
        .frame(width: diameter, height: diameter)
        .onHover { isHovering = $0 }
        .animation(AppAnimation.quick, value: isHovering)
        .popover(isPresented: $isPresented, arrowEdge: .top) {
            OutputDevicePanelHost { isPresented = false }
        }
        .help("输出设备：\(controller.currentDisplayName)")
        .accessibilityLabel("输出设备")
        .accessibilityValue(controller.currentDisplayName)
    }

    /// Bare in the player bar (hover fill shaped like its `PlayerIconButton`
    /// neighbours), a filled circle on the now-playing glass.
    @ViewBuilder private var chrome: some View {
        let lit = isHovering || isPresented
        if background == .clear {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill((colorScheme == .dark ? Color.white : .black).opacity(lit ? 0.08 : 0))
        } else {
            Circle()
                .fill(background)
                .overlay(Circle().fill(Color.white.opacity(lit ? 0.08 : 0)))
        }
    }
}

/// Hosts the native `OutputDevicePanelController` in the SwiftUI popover
/// (TRANSITIONAL — until the now-playing page presents it natively).
private struct OutputDevicePanelHost: NSViewControllerRepresentable {
    let dismiss: () -> Void

    func makeNSViewController(context: Context) -> OutputDevicePanelController {
        let controller = OutputDevicePanelController(dismiss: dismiss)
        _ = controller.view
        return controller
    }

    func updateNSViewController(_ controller: OutputDevicePanelController, context: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, nsViewController: OutputDevicePanelController,
                      context: Context) -> CGSize? {
        nsViewController.preferredContentSize
    }
}
#endif

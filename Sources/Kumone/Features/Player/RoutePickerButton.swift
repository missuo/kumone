import AVKit
import Combine
import SwiftUI

/// System AirPlay / output-route picker (`AVRoutePickerView`), styled to sit
/// among the transport controls. Because playback is audio-only (AVPlayer with
/// no video track), selecting a route sends audio to the device — it does not
/// mirror the screen.
struct RoutePickerButton: View {
    var diameter: CGFloat = 40
    var glyphSize: CGFloat = 15
    var request = 0
    /// White-on-glass (now-playing) vs. accent-aware (player bar).
    var tint: Color = .white.opacity(0.8)
    var background: Color = .white.opacity(0.1)

    var body: some View {
        #if os(macOS)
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
        #else
        RoutePickerRepresentable(
            tint: PlatformColor(tint), glyphSize: glyphSize, request: request
        )
            .frame(width: diameter, height: diameter)
            .background(background, in: Circle())
            .help("AirPlay")
        #endif
    }
}

#if os(iOS)
private struct RoutePickerRepresentable: UIViewRepresentable {
    let tint: UIColor
    let glyphSize: CGFloat
    let request: Int

    final class Coordinator {
        var request: Int
        init(request: Int) { self.request = request }
    }

    func makeCoordinator() -> Coordinator { Coordinator(request: request) }

    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.backgroundColor = .clear
        view.tintColor = tint
        view.activeTintColor = UIColor(Theme.accent)
        view.prioritizesVideoDevices = false // audio routing, not screen mirroring
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {
        view.tintColor = tint
        guard request != context.coordinator.request else { return }
        context.coordinator.request = request
        DispatchQueue.main.async {
            view.subviews.compactMap { $0 as? UIButton }.first?
                .sendActions(for: .touchUpInside)
        }
    }
}
#elseif os(macOS)
import AppKit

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

import SwiftUI
import AppKit

final class NonActivatingOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class OverlayWindowController {
    private let panel: NonActivatingOverlayPanel
    private let hostingView: NSHostingView<OverlayPillView>

    init(appState: AppState) {
        let view = OverlayPillView(appState: appState)
        self.hostingView = NSHostingView(rootView: view)

        let p = NonActivatingOverlayPanel(
            contentRect: NSRect(x: 0, y: 0, width: 124, height: 42),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.contentView = hostingView
        self.panel = p
    }

    func update(state: OverlayState) {
        switch state {
        case .hidden:
            panel.orderOut(nil)
        default:
            hostingView.layoutSubtreeIfNeeded()
            let fitting = hostingView.fittingSize
            let width = max(116, min(320, fitting.width + 4))
            let height = max(38, fitting.height + 4)
            positionAtBottomCenter(width: width, height: height)
            panel.orderFrontRegardless()
        }
    }

    private func positionAtBottomCenter(width: CGFloat, height: CGFloat) {
        let mouseLoc = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLoc) }) ?? NSScreen.main ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else { return }
        let x = visible.midX - width / 2.0
        let y = visible.minY + 34.0
        panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
    }
}

struct VisualEffectCapsuleBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .popover
        v.blendingMode = .behindWindow
        v.state = .active
        v.wantsLayer = true
        v.layer?.cornerRadius = 19
        v.layer?.masksToBounds = true
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct PillWaveformCapsule: View {
    let levels: [Float]
    let isProcessing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var sevenBars: [CGFloat] {
        let defaults: [CGFloat] = [0.28, 0.56, 0.38, 0.88, 0.62, 0.44, 0.26]
        guard levels.count >= 7 else { return defaults }
        let step = max(1, levels.count / 7)
        return (0..<7).map { idx in
            let sample = CGFloat(levels[min(idx * step, levels.count - 1)])
            return max(0.18, min(1.0, sample * 1.15 + defaults[idx] * 0.25))
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color(red: 0.94, green: 0.44, blue: 0.42))
                .frame(width: 9, height: 9)
                .opacity(isProcessing ? 0.55 : 1.0)

            if isProcessing {
                HStack(spacing: 5) {
                    ForEach(0..<3, id: \.self) { _ in
                        Circle()
                            .fill(Color.primary.opacity(0.65))
                            .frame(width: 5, height: 5)
                    }
                }
                .frame(width: 48, height: 22)
            } else {
                HStack(alignment: .center, spacing: 3.5) {
                    ForEach(0..<7, id: \.self) { idx in
                        Capsule()
                            .fill(Color.primary.opacity(0.78))
                            .frame(width: 2.5, height: max(5, sevenBars[idx] * 22))
                            .animation(
                                reduceMotion ? nil : .timingCurve(0.23, 1.0, 0.32, 1.0, duration: 0.14),
                                value: sevenBars[idx]
                            )
                    }
                }
                .frame(height: 22)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .background(
            Capsule()
                .fill(.ultraThinMaterial)
        )
        .overlay(
            Capsule()
                .strokeBorder(Color.white.opacity(0.5), lineWidth: 0.75)
                .padding(0.75)
        )
        .overlay(
            Capsule()
                .strokeBorder(Color.black.opacity(0.12), lineWidth: 0.8)
        )
        .shadow(color: Color.black.opacity(0.14), radius: 10, x: 0, y: 4)
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }
}

struct OverlayPillView: View {
    @ObservedObject var appState: AppState

    var body: some View {
        Group {
            switch appState.overlayState {
            case .hidden:
                EmptyView()
            case .listening:
                PillWaveformCapsule(levels: appState.waveformLevels, isProcessing: false)
            case .processing:
                PillWaveformCapsule(levels: appState.waveformLevels, isProcessing: true)
            case let .notice(message, isError):
                HStack(spacing: 8) {
                    Image(systemName: isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(isError ? Color.orange : Color.secondary)
                    Text(message)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    Capsule()
                        .fill(.ultraThinMaterial)
                )
                .overlay(
                    Capsule()
                        .strokeBorder(Color.black.opacity(0.12), lineWidth: 0.8)
                )
            }
        }
        .animation(.timingCurve(0.23, 1.0, 0.32, 1.0, duration: 0.18), value: appState.overlayState)
        .padding(4)
    }
}

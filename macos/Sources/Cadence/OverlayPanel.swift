import SwiftUI
import AppKit

final class OverlayWindowController {
    private let panel: NSPanel
    private let hostingView: NSHostingView<OverlayPillView>

    init(appState: AppState) {
        let view = OverlayPillView(appState: appState)
        self.hostingView = NSHostingView(rootView: view)

        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 64),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.ignoresMouseEvents = false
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
            let width = max(290, min(520, fitting.width + 8))
            let height = max(54, fitting.height + 8)
            positionAtBottomCenter(width: width, height: height)
            panel.orderFrontRegardless()
        }
    }

    private func positionAtBottomCenter(width: CGFloat, height: CGFloat) {
        let mouseLoc = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLoc) }) ?? NSScreen.main ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else { return }
        let x = visible.midX - width / 2.0
        let y = visible.minY + 36.0
        panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
    }
}

struct VisualEffectBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        v.wantsLayer = true
        v.layer?.cornerRadius = 24
        v.layer?.masksToBounds = true
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct OverlayPillView: View {
    @ObservedObject var appState: AppState

    var body: some View {
        Group {
            switch appState.overlayState {
            case .hidden:
                EmptyView()

            case let .listening(duration, handsFree, appName, profileLabel, modeLabel, editMode):
                HStack(spacing: 12) {
                    Circle()
                        .fill(editMode ? Color.purple : (handsFree ? Color.orange : Color.red))
                        .frame(width: 9, height: 9)
                        .shadow(color: (editMode ? Color.purple : Color.red).opacity(0.6), radius: 4)

                    // Real-time 24-bar CoreAudio waveform
                    HStack(alignment: .center, spacing: 2.5) {
                        ForEach(0..<appState.waveformLevels.count, id: \.self) { idx in
                            let h = max(4, CGFloat(appState.waveformLevels[idx]) * 26)
                            Capsule()
                                .fill(editMode ? Color.purple : Color.accentColor)
                                .frame(width: 3, height: h)
                                .animation(.easeOut(duration: 0.08), value: appState.waveformLevels[idx])
                        }
                    }
                    .frame(height: 28)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(editMode ? "Edit Selection" : "\(appName) · \(profileLabel)")
                                .font(.system(size: 11.5, weight: .semibold))
                                .lineLimit(1)
                            Text(modeLabel)
                                .font(.system(size: 10, weight: .medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Color.primary.opacity(0.1))
                                .clipShape(Capsule())
                        }
                        HStack(spacing: 6) {
                            Text(formatDuration(duration))
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Text(handsFree ? "Hands-Free · Tap key to finish · Esc cancels" : "Release to insert · Esc cancels")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    if handsFree {
                        Button(action: { appState.stopAndTranscribe() }) {
                            Image(systemName: "stop.circle.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                        .help("Stop & Transcribe")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(VisualEffectBackdrop())
                .overlay(
                    RoundedRectangle(cornerRadius: 24)
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                )

            case let .processing(stage, appName, profileLabel):
                HStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.small)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(stage)
                            .font(.system(size: 12, weight: .semibold))
                        Text("100% Local Apple Silicon MLX · \(appName) (\(profileLabel))")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(VisualEffectBackdrop())
                .overlay(
                    RoundedRectangle(cornerRadius: 24)
                        .strokeBorder(Color.accentColor.opacity(0.3), lineWidth: 1)
                )

            case let .done(preview, totalMs, method):
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(preview)
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                        Text("\(method) · \(totalMs) ms local MLX")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(VisualEffectBackdrop())
                .overlay(
                    RoundedRectangle(cornerRadius: 24)
                        .strokeBorder(Color.green.opacity(0.35), lineWidth: 1)
                )

            case let .notice(title, detail, isError):
                HStack(spacing: 10) {
                    Image(systemName: isError ? "exclamationmark.triangle.fill" : "info.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(isError ? .orange : .blue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.system(size: 12, weight: .semibold))
                        Text(detail)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(VisualEffectBackdrop())
                .overlay(
                    RoundedRectangle(cornerRadius: 24)
                        .strokeBorder((isError ? Color.orange : Color.blue).opacity(0.35), lineWidth: 1)
                )
            }
        }
        .padding(4)
    }

    private func formatDuration(_ t: TimeInterval) -> String {
        let secs = Int(t)
        let mins = secs / 60
        let rem = secs % 60
        let tenths = Int((t - Double(secs)) * 10)
        return String(format: "%d:%02d.%d", mins, rem, tenths)
    }
}

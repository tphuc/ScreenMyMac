import AppKit
import SwiftUI

/// A small always-on-top control that stays visible while another app is in front,
/// so recording can be stopped without coming back to ScreenMyMac.
@MainActor
final class RecordingHUD {
    private var panel: NSPanel?
    private let appModel: AppModel

    init(appModel: AppModel) {
        self.appModel = appModel
    }

    func show() {
        if panel == nil { panel = makePanel() }
        guard let panel, !panel.isVisible else { return }
        if let screen = NSScreen.main {
            let size = panel.frame.size
            let frame = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.minY + 28))
        }
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 52),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.sharingType = .none
        let host = NSHostingView(rootView: RecordingHUDView().environment(appModel))
        host.sizingOptions = [.intrinsicContentSize]
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        return panel
    }
}

private struct RecordingHUDView: View {
    @Environment(AppModel.self) private var appModel

    private var recorder: WindowRecorder { appModel.recorder }

    var body: some View {
        HStack(spacing: 12) {
            if let countdown = recorder.countdown {
                Text("Recording in \(countdown)")
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                Button("Cancel") { recorder.cancelCountdown() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            } else {
                Circle()
                    .fill(.red)
                    .frame(width: 9, height: 9)
                    .opacity(recorder.isRecording ? 1 : 0.4)
                Text(formatTime(recorder.elapsed))
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .frame(minWidth: 52, alignment: .leading)
                Text(recorder.targetName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: 110, alignment: .leading)
                Button {
                    Task { await appModel.finishRecording() }
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.small)
                .disabled(!recorder.isRecording || recorder.isBusy)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: Capsule())
        .padding(6)
    }
}

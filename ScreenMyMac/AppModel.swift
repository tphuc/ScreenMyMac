import AppKit
import Foundation

enum AppSection: String, CaseIterable, Identifiable {
    case record
    case edit

    var id: String { rawValue }

    var title: String {
        switch self {
        case .record: "Recording"
        case .edit: "Edit"
        }
    }

    var symbol: String {
        switch self {
        case .record: "record.circle"
        case .edit: "timeline.selection"
        }
    }
}

@MainActor
@Observable
final class AppModel {
    var section: AppSection = .record
    let recorder = WindowRecorder()
    let editor = EditorModel()

    @ObservationIgnored private var hud: RecordingHUD?

    init() {
        hud = RecordingHUD(appModel: self)
        trackHUD()
    }

    /// Shows the floating control for the countdown and for the whole recording.
    private func trackHUD() {
        let active = withObservationTracking {
            recorder.isRecording || recorder.countdown != nil
        } onChange: { [weak self] in
            Task { @MainActor in self?.trackHUD() }
        }
        if active { hud?.show() } else { hud?.hide() }
    }

    func finishRecording() async {
        guard let url = await recorder.stop() else {
            bringToFront()
            return
        }
        bringToFront()
        section = .edit
        await editor.open(url)
    }
}

@MainActor
private func bringToFront() {
    NSApp.activate(ignoringOtherApps: true)
    NSApp.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
}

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

    func finishRecording() async {
        guard let url = await recorder.stop() else { return }
        section = .edit
        await editor.open(url)
    }
}

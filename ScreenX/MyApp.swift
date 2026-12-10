import SwiftUI

@main
struct MyApp: App {
    @State private var appModel = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(appModel)
        }
        .defaultSize(width: 1120, height: 740)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Upload MP4…") {
                    appModel.section = .edit
                    appModel.editor.showImporter = true
                }
                .keyboardShortcut("o")
                Button("Cut at Playhead") {
                    appModel.section = .edit
                    appModel.editor.cutAtPlayhead()
                }
                .keyboardShortcut("b", modifiers: [.command])
                .disabled(!appModel.editor.canCut)
                Divider()
                Button("Export Zoomed Video…") {
                    appModel.editor.exportWithPanel()
                }
                .keyboardShortcut("e")
                .disabled(!appModel.editor.hasVideo || appModel.editor.isExporting)
            }
            CommandMenu("Playback") {
                Button(appModel.editor.isPlaying ? "Pause" : "Play") {
                    appModel.editor.togglePlayback()
                }
                .keyboardShortcut(.space, modifiers: [])
                Button("Delete Zoom") {
                    appModel.editor.deleteSelection()
                }
                .keyboardShortcut(.delete, modifiers: [])
                .disabled(appModel.editor.selectedZoomID == nil && (appModel.editor.selectedClipID == nil || appModel.editor.clips.count < 2))
            }
        }

        MenuBarExtra(isInserted: Binding(
            get: { appModel.recorder.isRecording },
            set: { _ in }
        )) {
            Text("Recording \(appModel.recorder.targetName)")
            Button("Stop and Edit") {
                Task { await appModel.finishRecording() }
            }
            .keyboardShortcut(".", modifiers: [.command])
        } label: {
            Label(formatTime(appModel.recorder.elapsed), systemImage: "record.circle.fill")
        }
        .menuBarExtraStyle(.menu)
    }
}

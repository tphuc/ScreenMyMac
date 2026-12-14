import SwiftUI

@main
struct MyApp: App {
    @State private var appModel = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(appModel)
                .onOpenURL { url in
                    guard url.isFileURL, appModel.editor.isVideoFile(url) else { return }
                    appModel.section = .edit
                    Task { await appModel.editor.open(url) }
                }
        }
        .handlesExternalEvents(matching: ["*"])
        .defaultSize(width: 1120, height: 740)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Upload Video…") {
                    appModel.section = .edit
                    appModel.editor.showImporter = true
                }
                .keyboardShortcut("o")
                Button("Cut at Playhead") {
                    appModel.section = .edit
                    appModel.editor.cutAtPlayhead()
                }
                .keyboardShortcut("b", modifiers: [])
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
                Button("Delete Selection") {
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

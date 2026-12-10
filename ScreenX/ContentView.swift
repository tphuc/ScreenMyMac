import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        @Bindable var appModel = appModel
        NavigationStack {
            Group {
                switch appModel.section {
                case .record:
                    RecordView()
                case .edit:
                    EditorView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(WindowDocumentTitle(
                title: windowTitle,
                url: documentURL
            ))
            .toolbar {
                ToolbarItem(placement: .principal) {
                    SectionSwitch(selection: $appModel.section)
                }
                .sharedBackgroundVisibility(.hidden)
            }
        }
        .frame(minWidth: 960, minHeight: 640)
    }

    private var windowTitle: String {
        guard appModel.section == .edit, appModel.editor.hasVideo else { return "ScreenX" }
        let name = appModel.editor.displayName
        return name.isEmpty ? "ScreenX" : name
    }

    private var documentURL: URL? {
        guard appModel.section == .edit, appModel.editor.hasVideo else { return nil }
        return appModel.editor.sourceURL
    }
}

private struct SectionSwitch: View {
    @Binding var selection: AppSection

    var body: some View {
        Picker("Section", selection: $selection) {
            ForEach(AppSection.allCases) { section in
                Text(section.title).tag(section)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 220)
    }
}

private struct WindowDocumentTitle: ViewModifier {
    var title: String
    var url: URL?

    func body(content: Content) -> some View {
        if let url {
            content
                .navigationTitle(title)
                .navigationDocument(url)
        } else {
            content.navigationTitle(title)
        }
    }
}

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
            .navigationTitle("ScreenX")
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Section", selection: $appModel.section) {
                        ForEach(AppSection.allCases) { section in
                            Text(section.title).tag(section)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 260)
                    .labelsHidden()
                }
            }
        }
        .frame(minWidth: 960, minHeight: 640)
    }
}

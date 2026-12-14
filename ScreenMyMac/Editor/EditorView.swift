import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct EditorView: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        EditorScreen(editor: appModel.editor)
    }
}

private struct EditorScreen: View {
    @Bindable var editor: EditorModel
    @State private var dropTargeted = false
    @State private var dragFocus: (x: Double, y: Double)?

    var body: some View {
        Group {
            if editor.hasVideo {
                editingLayout
            } else {
                emptyState
            }
        }
        .toolbar {
            ToolbarItemGroup {
                Button("Upload Video", systemImage: "square.and.arrow.down") {
                    editor.showImporter = true
                }
                Button("Export", systemImage: "square.and.arrow.up") {
                    editor.exportWithPanel()
                }
                .disabled(!editor.hasVideo || editor.isExporting)
                Button("Export Clips", systemImage: "play.square.stack.fill") {
                    editor.exportClipsWithPanel()
                }
                .help("Export each clip as a separate video")
                .disabled(!editor.hasVideo || editor.isExporting)
            }
        }
        .fileImporter(
            isPresented: $editor.showImporter,
            allowedContentTypes: [.movie],
            allowsMultipleSelection: false
        ) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            guard editor.isVideoFile(url) else {
                editor.errorMessage = "Choose a video file such as MP4 or MOV."
                return
            }
            Task { await editor.open(url) }
        }
        .alert("Can't edit this video", isPresented: Binding(
            get: { editor.errorMessage != nil },
            set: { if !$0 { editor.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { editor.errorMessage = nil }
        } message: {
            Text(editor.errorMessage ?? "")
        }
        .onDrop(of: [.movie, .fileURL], isTargeted: $dropTargeted) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { object, _ in
                guard let url = object else { return }
                Task { @MainActor in
                    guard editor.isVideoFile(url) else {
                        editor.errorMessage = "Choose a video file such as MP4 or MOV."
                        return
                    }
                    await editor.open(url)
                }
            }
            return true
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: dropTargeted ? "arrow.down.circle.fill" : "film.stack")
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(dropTargeted ? Color.accentColor : .secondary)
                .symbolRenderingMode(.hierarchical)
            VStack(spacing: 6) {
                Text(dropTargeted ? "Drop to open" : "Drop a video here")
                    .font(.title3.weight(.semibold))
                Text("or choose a file. Double-click the zoom row to add a zoom, and trim the clip from its edges.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }
            Button("Choose Video…") { editor.showImporter = true }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
        .padding(40)
        .frame(maxWidth: 520, maxHeight: 340)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(dropTargeted ? Color.accentColor.opacity(0.1) : Color.primary.opacity(0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(
                    dropTargeted ? Color.accentColor : Color.primary.opacity(0.18),
                    style: StrokeStyle(lineWidth: dropTargeted ? 2 : 1.5, dash: [7, 6])
                )
        )
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.smooth(duration: 0.15), value: dropTargeted)
    }

    private var editingLayout: some View {
        VStack(spacing: 0) {
            preview
            Divider()
            ZoomTimeline(editor: editor)
        }
    }

    private var preview: some View {
        GeometryReader { geo in
            let fitted = aspectFit(editor.videoSize, in: geo.size.insetBy(dx: 24, dy: 20))
            let state = editor.previewState
            ZStack {
                Color.black
                if let player = editor.player {
                    PlayerLayerView(player: player)
                        .frame(width: fitted.width, height: fitted.height)
                        .scaleEffect(state.scale)
                        .offset(
                            x: (0.5 - state.focusX) * fitted.width * state.scale,
                            y: (0.5 - state.focusY) * fitted.height * state.scale
                        )
                        .frame(width: fitted.width, height: fitted.height)
                        .clipped()
                        .gesture(panGesture(fitted: fitted))
                        .overlay {
                            if !editor.isPlaying, state.scale > 1.05 {
                                Image(systemName: "plus")
                                    .font(.title2.weight(.medium))
                                    .foregroundStyle(.white.opacity(0.85))
                                    .shadow(radius: 3)
                                    .allowsHitTesting(false)
                            }
                        }
                }
                if editor.isExporting {
                    VStack(spacing: 10) {
                        ProgressView(value: editor.exportProgress > 0 ? editor.exportProgress : nil)
                            .frame(width: 180)
                        Text(editor.exportProgress > 0 ? "Exporting \(Int(editor.exportProgress * 100))%" : "Exporting")
                            .font(.headline)
                    }
                    .padding(22)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func panGesture(fitted: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                guard !editor.isPlaying, let segment = editor.selectedZoom ?? segmentUnderPlayhead else { return }
                if editor.selectedZoomID != segment.id {
                    editor.selectZoom(segment.id)
                }
                if dragFocus == nil {
                    dragFocus = (segment.focusX, segment.focusY)
                }
                let origin = dragFocus ?? (segment.focusX, segment.focusY)
                let scale = max(segment.scale, 1)
                let dx = value.translation.width / (fitted.width * scale)
                let dy = value.translation.height / (fitted.height * scale)
                editor.setFocus(x: origin.x - dx, y: origin.y - dy)
            }
            .onEnded { _ in
                dragFocus = nil
            }
    }

    private var segmentUnderPlayhead: ZoomSegment? {
        editor.zooms.first { editor.currentTime >= $0.start && editor.currentTime <= $0.end }
    }

    private func aspectFit(_ video: CGSize, in container: CGSize) -> CGSize {
        guard video.width > 0, video.height > 0, container.width > 0, container.height > 0 else {
            return container
        }
        let scale = min(container.width / video.width, container.height / video.height)
        return CGSize(width: video.width * scale, height: video.height * scale)
    }
}

private extension CGSize {
    func insetBy(dx: CGFloat, dy: CGFloat) -> CGSize {
        CGSize(width: max(1, width - dx * 2), height: max(1, height - dy * 2))
    }
}

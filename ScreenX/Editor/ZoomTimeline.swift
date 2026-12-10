import SwiftUI

struct ZoomTimeline: View {
    var editor: EditorModel
    @State private var pixelsPerSecond = 100.0
    @State private var fittedName = ""
    @State private var magnifyBase: Double?
    @State private var popoverZoomID: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            controls
            GeometryReader { geo in
                let contentWidth = max(geo.size.width, CGFloat(editor.duration) * pixelsPerSecond + 32)
                HStack(alignment: .top, spacing: 0) {
                    rowLabels
                    ScrollView(.horizontal, showsIndicators: true) {
                        timeline(width: contentWidth)
                            .frame(width: contentWidth, alignment: .leading)
                    }
                    .gesture(magnify)
                }
                .onAppear { fit(to: geo.size.width) }
                .onChange(of: editor.displayName) {
                    fittedName = ""
                    fit(to: geo.size.width)
                }
            }
            .frame(height: 168)

            Text("Drag the time ruler to move the playhead. Double-click the zoom row to add a zoom. Hover either end of a block to trim it. Cut splits the media clip at the playhead.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Button("Cut", systemImage: "scissors") {
                editor.cutAtPlayhead()
            }
            .disabled(!editor.canCut)
            .help("Split the media clip at the playhead")

            Spacer()

            Image(systemName: "minus.magnifyingglass")
                .foregroundStyle(.secondary)
            Slider(value: $pixelsPerSecond, in: 48...520)
                .frame(width: 140)
                .help("Zoom the timeline")
            Image(systemName: "plus.magnifyingglass")
                .foregroundStyle(.secondary)
            Text(String(format: "%.0f px/s", pixelsPerSecond))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .trailing)
        }
    }

    private var rowLabels: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear.frame(height: 22)
            Text("Media")
                .frame(height: 48, alignment: .leading)
            Text("Zoom")
                .frame(height: 48, alignment: .leading)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .frame(width: 52, alignment: .leading)
    }

    private func timeline(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ruler
                .frame(height: 22)
                .gesture(scrub)
            mediaRow
                .frame(height: 48)
            zoomRow
                .frame(height: 48)
        }
        .frame(width: width, alignment: .leading)
        .overlay(alignment: .topLeading) {
            Rectangle()
                .fill(Color.primary)
                .frame(width: 1.5, height: 22 + 6 + 48 + 6 + 48)
                .offset(x: xPosition(editor.currentTime) - 0.75)
                .allowsHitTesting(false)
        }
    }

    private var mediaRow: some View {
        ZStack(alignment: .leading) {
            track
            ForEach(TimelineMap.placements(in: editor.clips)) { placement in
                MediaBlock(editor: editor, placement: placement, pixelsPerSecond: pixelsPerSecond)
            }
        }
    }

    private var zoomRow: some View {
        ZStack(alignment: .leading) {
            track
                .simultaneousGesture(trackScrub)
                .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { value in
                    editor.addZoom(at: time(at: value.location.x))
                    popoverZoomID = editor.selectedZoomID
                })
            ForEach(editor.zooms) { zoom in
                ZoomBlock(
                    editor: editor,
                    zoom: zoom,
                    pixelsPerSecond: pixelsPerSecond,
                    popoverZoomID: $popoverZoomID
                )
            }
        }
    }

    private var track: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color.primary.opacity(0.06))
    }

    private var ruler: some View {
        let step = tickStep
        return Canvas { context, size in
            var time = 0.0
            while time <= editor.duration + 0.001 {
                let x = xPosition(time)
                var tick = Path()
                tick.move(to: CGPoint(x: x, y: size.height - 7))
                tick.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(tick, with: .color(.secondary.opacity(0.75)), lineWidth: 1)
                context.draw(
                    Text(formatTime(time)).font(.caption2).foregroundStyle(.secondary),
                    at: CGPoint(x: x + 22, y: 8),
                    anchor: .center
                )
                time += step
            }
        }
        .contentShape(Rectangle())
    }

    private var scrub: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                editor.scrub(to: time(at: value.location.x))
            }
            .onEnded { value in
                editor.scrub(to: time(at: value.location.x))
                editor.endScrub()
            }
    }

    private var trackScrub: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                editor.scrub(to: time(at: value.location.x))
            }
            .onEnded { value in
                editor.scrub(to: time(at: value.location.x))
                editor.endScrub()
            }
    }

    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if magnifyBase == nil { magnifyBase = pixelsPerSecond }
                let base = magnifyBase ?? pixelsPerSecond
                pixelsPerSecond = min(520, max(48, base * value.magnification))
            }
            .onEnded { _ in
                magnifyBase = nil
            }
    }

    private var tickStep: Double {
        let raw = 90 / pixelsPerSecond
        let steps = [0.1, 0.25, 0.5, 1, 2, 5, 10, 15, 30, 60, 120]
        return steps.first { $0 >= raw } ?? 120
    }

    private func xPosition(_ time: Double) -> CGFloat {
        CGFloat(max(0, time)) * pixelsPerSecond
    }

    private func time(at x: CGFloat) -> Double {
        min(max(0, Double(x) / pixelsPerSecond), editor.duration)
    }

    private func fit(to viewport: CGFloat) {
        guard fittedName != editor.displayName, editor.duration > 0, viewport > 80 else { return }
        pixelsPerSecond = min(180, max(48, (viewport - 60) / editor.duration))
        fittedName = editor.displayName
    }
}

extension TimelinePlacement: Identifiable {
    var id: UUID { clip.id }
}

private struct MediaBlock: View {
    var editor: EditorModel
    var placement: TimelinePlacement
    var pixelsPerSecond: Double
    @State private var isHovering = false
    @State private var resizeOrigin: Double?

    private var clip: MediaClip { placement.clip }
    private var isSelected: Bool { editor.selectedClipID == clip.id }
    private var blockX: CGFloat { CGFloat(placement.timelineStart) * pixelsPerSecond }
    private var blockWidth: CGFloat { max(12, CGFloat(clip.duration) * pixelsPerSecond) }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isSelected ? Color.primary.opacity(0.28) : Color.primary.opacity(0.16))
            if blockWidth > 70 {
                Text("Clip \(placement.index + 1)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
            }
        }
        .frame(width: blockWidth, height: 48)
        .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(isSelected ? Color.primary.opacity(0.9) : Color.clear, lineWidth: 1.5)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .leading) { handle(isStart: true) }
        .overlay(alignment: .trailing) { handle(isStart: false) }
        .offset(x: blockX)
        .onHover { isHovering = $0 }
        .onTapGesture { editor.selectClip(clip.id) }
    }

    private func handle(isStart: Bool) -> some View {
        RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(Color.primary)
            .frame(width: 4, height: 22)
            .padding(isStart ? .leading : .trailing, 4)
            .frame(width: 12, height: 48, alignment: isStart ? .leading : .trailing)
            .contentShape(Rectangle())
            .opacity(isHovering ? 1 : 0)
            .allowsHitTesting(isHovering)
            .pointerStyle(.columnResize)
            .highPriorityGesture(resizeGesture(isStart: isStart))
    }

    private func resizeGesture(isStart: Bool) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                editor.selectClip(clip.id)
                if resizeOrigin == nil {
                    resizeOrigin = isStart ? clip.sourceStart : clip.sourceEnd
                }
                let delta = Double(value.translation.width) / pixelsPerSecond
                let proposed = (resizeOrigin ?? 0) + delta
                if isStart {
                    editor.trimClipStart(id: clip.id, to: proposed)
                } else {
                    editor.trimClipEnd(id: clip.id, to: proposed)
                }
            }
            .onEnded { _ in
                resizeOrigin = nil
                editor.endScrub()
            }
    }
}

private struct ZoomBlock: View {
    var editor: EditorModel
    var zoom: ZoomSegment
    var pixelsPerSecond: Double
    @Binding var popoverZoomID: UUID?
    @State private var isHovering = false
    @State private var moveOrigin: Double?
    @State private var resizeOrigin: Double?

    private var isSelected: Bool { editor.selectedZoomID == zoom.id }
    private var showsPopover: Bool { popoverZoomID == zoom.id }
    private var blockX: CGFloat { CGFloat(zoom.start) * pixelsPerSecond }
    private var blockWidth: CGFloat { max(12, CGFloat(zoom.duration) * pixelsPerSecond) }

    var body: some View {
        block
            .overlay(alignment: .leading) { handle(isStart: true) }
            .overlay(alignment: .trailing) { handle(isStart: false) }
            .offset(x: blockX)
            .onHover { isHovering = $0 }
            .highPriorityGesture(moveGesture)
            .onTapGesture {
                editor.selectZoom(zoom.id)
                popoverZoomID = zoom.id
            }
            .popover(isPresented: popoverPresented, arrowEdge: .top) {
                ZoomAdjustPopover(editor: editor, zoomID: zoom.id)
            }
    }

    private var block: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.accentColor.opacity(isSelected ? 0.95 : 0.7))
            if blockWidth > 64 {
                Text(String(format: "%.1f×", zoom.scale))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: blockWidth, height: 48)
        .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(.white.opacity(isSelected ? 0.9 : 0), lineWidth: 1.5)
                .allowsHitTesting(false)
        }
    }

    private var popoverPresented: Binding<Bool> {
        Binding(
            get: { showsPopover },
            set: { isPresented in
                if !isPresented, popoverZoomID == zoom.id {
                    popoverZoomID = nil
                }
            }
        )
    }

    private func handle(isStart: Bool) -> some View {
        RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(Color.white)
            .frame(width: 4, height: 22)
            .padding(isStart ? .leading : .trailing, 4)
            .frame(width: 12, height: 48, alignment: isStart ? .leading : .trailing)
            .contentShape(Rectangle())
            .opacity(isHovering ? 1 : 0)
            .allowsHitTesting(isHovering)
            .pointerStyle(.columnResize)
            .highPriorityGesture(resizeGesture(isStart: isStart))
    }

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                editor.selectZoom(zoom.id)
                popoverZoomID = nil
                if moveOrigin == nil { moveOrigin = zoom.start }
                let delta = Double(value.translation.width) / pixelsPerSecond
                editor.moveZoom(id: zoom.id, to: (moveOrigin ?? zoom.start) + delta)
            }
            .onEnded { _ in
                moveOrigin = nil
            }
    }

    private func resizeGesture(isStart: Bool) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                editor.selectZoom(zoom.id)
                popoverZoomID = nil
                if resizeOrigin == nil { resizeOrigin = isStart ? zoom.start : zoom.end }
                let delta = Double(value.translation.width) / pixelsPerSecond
                let proposed = (resizeOrigin ?? 0) + delta
                if isStart {
                    editor.resizeZoomStart(id: zoom.id, to: proposed)
                } else {
                    editor.resizeZoomEnd(id: zoom.id, to: proposed)
                }
            }
            .onEnded { _ in
                resizeOrigin = nil
            }
    }
}

private struct ZoomAdjustPopover: View {
    var editor: EditorModel
    var zoomID: UUID

    private var zoom: ZoomSegment? { editor.zooms.first { $0.id == zoomID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let zoom {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Amount")
                        Spacer()
                        Text(String(format: "%.1f×", zoom.scale))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: Binding(get: { zoom.scale }, set: { editor.setScale($0) }), in: 1.2...3.5, step: 0.1)
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Ease")
                        Spacer()
                        Text(String(format: "%.2fs", zoom.ease))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: Binding(get: { zoom.ease }, set: { editor.setEase($0) }), in: 0.15...1.2, step: 0.05)
                }
                Button("Delete Zoom", role: .destructive) {
                    editor.deleteSelection()
                }
            }
        }
        .padding(16)
        .frame(width: 240)
    }
}

import SwiftUI

private enum TimelineSpace {
    static let name = "timeline"
}

private enum TimelineMetrics {
    static let inset: CGFloat = 8
    static let ruler: CGFloat = 24
    static let track: CGFloat = 44
    static let trackGap: CGFloat = 6
    static let clip: CGFloat = 40
    static var lanes: CGFloat { ruler + track + trackGap + track }
    static let canvas = Color(red: 20 / 255, green: 20 / 255, blue: 22 / 255)
    static let zoomBlue = Color(red: 10 / 255, green: 132 / 255, blue: 255 / 255)
    static let zoomBlueDeep = Color(red: 0, green: 102 / 255, blue: 220 / 255)
    static let clipTop = Color(red: 58 / 255, green: 58 / 255, blue: 62 / 255)
    static let clipBottom = Color(red: 46 / 255, green: 46 / 255, blue: 50 / 255)
}

struct ZoomTimeline: View {
    var editor: EditorModel
    @State private var pixelsPerSecond = 100.0
    @State private var fittedName = ""
    @State private var viewportWidth: CGFloat = 0
    @State private var magnifyBase: Double?
    @State private var popoverZoomID: UUID?
    @State private var cutHovering = false
    @State private var deleteHovering = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            controls
            GeometryReader { geo in
                let scrollWidth = geo.size.width
                let contentWidth = max(
                    scrollWidth,
                    TimelineMetrics.inset + CGFloat(editor.duration) * pixelsPerSecond + 28
                )
                ScrollView(.horizontal, showsIndicators: true) {
                    timeline(width: contentWidth)
                        .frame(width: contentWidth, alignment: .leading)
                }
                .gesture(magnify)
                .onAppear {
                    viewportWidth = scrollWidth
                    fit(to: scrollWidth)
                }
                .onChange(of: geo.size.width) {
                    viewportWidth = scrollWidth
                }
                .onChange(of: editor.displayName) {
                    fittedName = ""
                    fit(to: scrollWidth)
                }
            }
            .frame(height: TimelineMetrics.lanes)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(TimelineMetrics.canvas)
        .environment(\.colorScheme, .dark)
    }

    private var controls: some View {
        ZStack {
            HStack(spacing: 0) {
                leadingCluster
                Spacer(minLength: 12)
                trailingCluster
            }
            cutCapsule
        }
        .padding(.horizontal, 10)
        .frame(height: 44)
        .background {
            if reduceTransparency {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(white: contrast == .increased ? 0.22 : 0.14))
            }
        }
        .modifier(TimelineGlassBar(enabled: !reduceTransparency))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(contrast == .increased ? 0.5 : 0.22),
                            Color.white.opacity(contrast == .increased ? 0.16 : 0.05)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        }
        .shadow(color: .black.opacity(reduceTransparency ? 0.2 : 0.4), radius: 12, y: 8)
        .padding(.bottom, 8)
    }

    private var leadingCluster: some View {
        HStack(spacing: 8) {
            Button {
                editor.seek(to: 0)
            } label: {
                Image(systemName: "backward.end.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Skip to Start")

            Button {
                editor.togglePlayback()
            } label: {
                Image(systemName: editor.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .offset(x: editor.isPlaying ? 0 : 1)
                    .frame(width: 32, height: 32)
                    .background(Color.white.opacity(0.08), in: Circle())
                    .overlay {
                        Circle().strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.28), Color.white.opacity(0.06)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1
                        )
                    }
            }
            .buttonStyle(.plain)
            .help(editor.isPlaying ? "Pause" : "Play")

            HStack(spacing: 0) {
                Text(formatTime(editor.currentTime))
                    .foregroundStyle(Color.white)
                Text(" / ")
                    .foregroundStyle(Color.white.opacity(0.45))
                Text(formatTime(editor.duration))
                    .foregroundStyle(Color.white.opacity(0.45))
            }
            .font(.system(size: 13, weight: .medium).monospacedDigit())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Playhead")
            .accessibilityValue("\(formatTime(editor.currentTime)) of \(formatTime(editor.duration))")
        }
    }

    private var cutCapsule: some View {
        HStack(spacing: 2) {
            // Extra shortcuts: B is the menu command, C and forward-delete are aliases.
            Group {
                Button("Cut") { if editor.canCut { editor.cutAtPlayhead() } }
                    .keyboardShortcut("c", modifiers: [])
                Button("Delete") { editor.deleteSelection() }
                    .keyboardShortcut(.deleteForward, modifiers: [])
            }
            .frame(width: 0, height: 0)
            .opacity(0)
            .accessibilityHidden(true)

            toolButton(
                title: "Cut",
                symbol: "scissors",
                help: "Split the media clip at the playhead (B)",
                isEnabled: editor.canCut,
                isHovering: cutHovering
            ) {
                editor.cutAtPlayhead()
            }
            .onHover { cutHovering = $0 }

            toolButton(
                title: "Delete",
                symbol: "trash",
                help: "Delete the selected zoom (⌫)",
                isEnabled: editor.selectedZoomID != nil,
                isHovering: deleteHovering
            ) {
                editor.deleteSelectedZoom()
            }
            .onHover { deleteHovering = $0 }
        }
        .padding(2)
        .background(Color.white.opacity(0.06), in: Capsule())
        .overlay {
            Capsule().strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
        }
    }

    private func toolButton(
        title: String,
        symbol: String,
        help: String,
        isEnabled: Bool,
        isHovering: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .medium))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Color.white.opacity(isHovering && isEnabled ? 0.12 : 0), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .help(help)
        .accessibilityLabel(title)
    }

    private var trailingCluster: some View {
        HStack(spacing: 12) {
            Button {
                stepZoom(1 / 1.35)
            } label: {
                Image(systemName: "minus.magnifyingglass")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Zoom out")

            TimelineZoomSlider(value: $pixelsPerSecond, range: 48...520)
                .help("Zoom the timeline")

            Button {
                stepZoom(1.35)
            } label: {
                Image(systemName: "plus.magnifyingglass")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Zoom in")

            Button {
                fitToWindow()
            } label: {
                Text(String(format: "%.0f px/s", pixelsPerSecond))
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.45))
                    .padding(.horizontal, 7)
                    .frame(height: 20)
                    .background(Color.white.opacity(0.06), in: Capsule())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("z", modifiers: .shift)
            .help("Fit to Window (⇧Z)")
        }
    }

    private func timeline(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ruler
                .frame(height: TimelineMetrics.ruler)
                .overlay { rulerScrub }
            mediaRow
                .frame(height: TimelineMetrics.track)
            Color.clear.frame(height: TimelineMetrics.trackGap)
            zoomRow
                .frame(height: TimelineMetrics.track)
        }
        .frame(width: width, height: TimelineMetrics.lanes, alignment: .topLeading)
        .coordinateSpace(.named(TimelineSpace.name))
        .overlay(alignment: .topLeading) {
            playhead
                .allowsHitTesting(false)
        }
    }

    private var playhead: some View {
        let x = xPosition(editor.currentTime) - 5.5
        return VStack(spacing: 0) {
            Color.clear.frame(width: 11, height: TimelineMetrics.ruler - 13)
            ScrubberCap()
                .fill(Color.white)
                .frame(width: 11, height: 13)
                .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
            Rectangle()
                .fill(Color.white)
                .frame(width: 1.5, height: TimelineMetrics.track + TimelineMetrics.trackGap + TimelineMetrics.track)
                .shadow(color: .black.opacity(0.6), radius: 2)
        }
        .frame(width: 11, height: TimelineMetrics.lanes, alignment: .top)
        .alignmentGuide(.leading) { _ in -x }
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
                .simultaneousGesture(SpatialTapGesture(count: 2, coordinateSpace: .named(TimelineSpace.name)).onEnded { value in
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
        Color.clear
            .contentShape(Rectangle())
    }

    private var ruler: some View {
        let intervals = rulerIntervals
        return Canvas { context, size in
            var baseline = Path()
            baseline.move(to: CGPoint(x: 0, y: size.height - 0.5))
            baseline.addLine(to: CGPoint(x: size.width, y: size.height - 0.5))
            context.stroke(baseline, with: .color(.white.opacity(0.1)), lineWidth: 0.5)

            let minor = intervals.minor
            guard minor > 0 else { return }
            let count = Int((editor.duration / minor).rounded(.up))
            for index in 0...count {
                let time = Double(index) * minor
                let x = xPosition(time)
                guard x >= 0, x <= size.width + 1 else { continue }
                let kind = tickKind(time, intervals: intervals)
                let tickHeight: CGFloat = kind == .major ? 8 : kind == .medium ? 5 : 3
                let alpha = kind == .major ? 0.35 : kind == .medium ? 0.20 : 0.10
                var tick = Path()
                tick.move(to: CGPoint(x: x, y: size.height - tickHeight))
                tick.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(tick, with: .color(.white.opacity(alpha)), lineWidth: 1)
                if kind == .major {
                    context.draw(
                        Text(rulerLabel(time))
                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                            .foregroundStyle(Color.white.opacity(0.55)),
                        at: CGPoint(x: x + 4, y: 8),
                        anchor: .leading
                    )
                }
            }
        }
        .contentShape(Rectangle())
    }

    private var rulerScrub: some View {
        GeometryReader { geo in
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .global)
                        .onChanged { value in
                            let x = value.location.x - geo.frame(in: .global).minX
                            editor.scrub(to: time(at: x))
                        }
                        .onEnded { value in
                            let x = value.location.x - geo.frame(in: .global).minX
                            editor.scrub(to: time(at: x))
                            editor.endScrub()
                        }
                )
        }
    }

    private var trackScrub: some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .named(TimelineSpace.name))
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

    private var rulerIntervals: (major: Double, medium: Double, minor: Double) {
        let minMajor = 80 / pixelsPerSecond
        let candidates = [1.0, 2, 5, 10, 15, 30, 60, 120, 300]
        let major = candidates.first { $0 >= minMajor } ?? 300
        return (major, major / 2, major / 10)
    }

    private func tickKind(_ time: Double, intervals: (major: Double, medium: Double, minor: Double)) -> TickKind {
        if isMultiple(time, of: intervals.major) { return .major }
        if isMultiple(time, of: intervals.medium) { return .medium }
        return .minor
    }

    private func isMultiple(_ time: Double, of step: Double) -> Bool {
        guard step > 0 else { return false }
        let quotient = time / step
        return abs(quotient - quotient.rounded()) < 0.02
    }

    private func rulerLabel(_ time: Double) -> String {
        let whole = max(0, time.rounded())
        let minutes = Int(whole) / 60
        let seconds = Int(whole) % 60
        return String(format: "%d:%02d", minutes, seconds)
    }

    private func xPosition(_ time: Double) -> CGFloat {
        TimelineMetrics.inset + CGFloat(max(0, time)) * pixelsPerSecond
    }

    private func time(at x: CGFloat) -> Double {
        min(max(0, Double(x - TimelineMetrics.inset) / pixelsPerSecond), editor.duration)
    }

    private func fit(to viewport: CGFloat) {
        guard fittedName != editor.displayName, editor.duration > 0, viewport > 80 else { return }
        pixelsPerSecond = fittedScale(for: viewport)
        fittedName = editor.displayName
    }

    private func fitToWindow() {
        guard editor.duration > 0, viewportWidth > 80 else { return }
        pixelsPerSecond = fittedScale(for: viewportWidth)
    }

    private func fittedScale(for viewport: CGFloat) -> Double {
        min(180, max(48, (viewport - TimelineMetrics.inset - 28) / editor.duration))
    }

    private func stepZoom(_ factor: Double) {
        pixelsPerSecond = min(520, max(48, pixelsPerSecond * factor))
    }
}

private enum TickKind {
    case major, medium, minor
}

private struct TimelineGlassBar: ViewModifier {
    var enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else {
            content
        }
    }
}

private struct ScrubberCap: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let radius: CGFloat = 2.5
        let shoulder = rect.minY + rect.height * 0.58
        path.move(to: CGPoint(x: rect.minX + radius, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - radius, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY + radius),
            control: CGPoint(x: rect.maxX, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: shoulder))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: shoulder))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + radius, y: rect.minY),
            control: CGPoint(x: rect.minX, y: rect.minY)
        )
        path.closeSubpath()
        return path
    }
}

private struct EaseRamp: Shape {
    var leading: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        if leading {
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        } else {
            path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        }
        path.closeSubpath()
        return path
    }
}

private struct TimelineZoomSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double>

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let span = range.upperBound - range.lowerBound
            let progress = span > 0 ? (value - range.lowerBound) / span : 0
            let thumb: CGFloat = 12
            let travel = max(0, width - thumb)
            let x = travel * progress
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.16))
                    .frame(height: 3)
                Capsule()
                    .fill(Color.white.opacity(0.72))
                    .frame(width: max(3, x + thumb / 2), height: 3)
                Circle()
                    .fill(Color.white)
                    .frame(width: thumb, height: thumb)
                    .shadow(color: .black.opacity(0.35), radius: 1.5, y: 1)
                    .offset(x: x)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { gesture in
                        let localX = gesture.location.x - geo.frame(in: .global).minX
                        let t = min(max(0, localX / width), 1)
                        value = range.lowerBound + t * span
                    }
            )
        }
        .frame(width: 100, height: 20)
        .accessibilityElement()
        .accessibilityLabel("Timeline zoom")
        .accessibilityValue("\(Int(value.rounded())) pixels per second")
        .accessibilityAdjustableAction { direction in
            let step = (range.upperBound - range.lowerBound) * 0.08
            switch direction {
            case .increment:
                value = min(range.upperBound, value + step)
            case .decrement:
                value = max(range.lowerBound, value - step)
            @unknown default:
                break
            }
        }
    }
}

extension TimelinePlacement: Identifiable {
    var id: UUID { clip.id }
}

private struct MediaBlock: View {
    var editor: EditorModel
    var placement: TimelinePlacement
    var pixelsPerSecond: Double
    @State private var edgeHovering = false
    @State private var resizeOrigin: Double?

    private var clip: MediaClip { placement.clip }
    private var isSelected: Bool { editor.selectedClipID == clip.id }
    private var blockX: CGFloat { TimelineMetrics.inset + CGFloat(placement.timelineStart) * pixelsPerSecond }
    private var blockWidth: CGFloat { max(12, CGFloat(clip.duration) * pixelsPerSecond) }
    private var showsHandles: Bool { edgeHovering || isSelected }

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [TimelineMetrics.clipTop, TimelineMetrics.clipBottom],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            LinearGradient(
                colors: [Color.white.opacity(0.15), Color.white.opacity(0)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 10)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            waveform
            if blockWidth > 56 {
                Text("Clip \(placement.index + 1)")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.black.opacity(0.42), in: Capsule())
                    .padding(.top, 6)
                    .padding(.leading, 8)
            }
        }
        .frame(width: blockWidth, height: TimelineMetrics.clip)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.white.opacity(isSelected ? 0.5 : 0.08), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .leading) { handle(isStart: true) }
        .overlay(alignment: .trailing) { handle(isStart: false) }
        .onHover { edgeHovering = $0 }
        .onTapGesture { editor.selectClip(clip.id) }
        .placed(at: blockX)
    }

    private var waveform: some View {
        Canvas { context, size in
            var path = Path()
            let count = max(6, Int(size.width / 4))
            let seed = clip.id.hashValue
            for index in 0..<count {
                let noise = abs((seed &+ index &* 1_103_515_245) % 1000)
                let height = 4 + CGFloat(noise % 100) / 100 * (size.height * 0.42)
                let x = CGFloat(index) * 4 + 6
                let midY = size.height / 2
                path.move(to: CGPoint(x: x, y: midY - height / 2))
                path.addLine(to: CGPoint(x: x, y: midY + height / 2))
            }
            context.stroke(path, with: .color(.white.opacity(0.16)), lineWidth: 1.5)
        }
        .allowsHitTesting(false)
    }

    private func handle(isStart: Bool) -> some View {
        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
            .fill(Color.white)
            .frame(width: 3, height: 14)
            .padding(isStart ? .leading : .trailing, 4)
            .frame(width: 20, height: TimelineMetrics.clip, alignment: isStart ? .leading : .trailing)
            .contentShape(Rectangle())
            .opacity(showsHandles ? 1 : 0)
            .allowsHitTesting(showsHandles)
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
    @State private var edgeHovering = false
    @State private var moveOrigin: Double?
    @State private var resizeOrigin: Double?
    @State private var resizeAnchorX: CGFloat?

    private var isSelected: Bool { editor.selectedZoomID == zoom.id }
    private var showsPopover: Bool { popoverZoomID == zoom.id }
    private var blockX: CGFloat { TimelineMetrics.inset + CGFloat(zoom.start) * pixelsPerSecond }
    private var blockWidth: CGFloat { max(12, CGFloat(zoom.duration) * pixelsPerSecond) }
    private var showsHandles: Bool { edgeHovering || isSelected }
    private func rampWidth(_ seconds: Double) -> CGFloat {
        guard seconds > 0.001 else { return 0 }
        return min(max(6, CGFloat(seconds) * pixelsPerSecond), blockWidth * 0.42)
    }

    var body: some View {
        block
            .contentShape(Rectangle())
            .gesture(moveGesture)
            .overlay(alignment: .leading) { handle(isStart: true) }
            .overlay(alignment: .trailing) { handle(isStart: false) }
            .onHover { edgeHovering = $0 }
            .onTapGesture {
                editor.selectZoom(zoom.id)
                popoverZoomID = zoom.id
            }
            .popover(isPresented: popoverPresented, arrowEdge: .top) {
                ZoomAdjustPopover(editor: editor, zoomID: zoom.id)
            }
            .placed(at: blockX)
    }

    private var block: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            TimelineMetrics.zoomBlue.opacity(0.85),
                            TimelineMetrics.zoomBlueDeep.opacity(0.90)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            LinearGradient(
                colors: [Color.white.opacity(0.28), Color.white.opacity(0.02), Color.clear],
                startPoint: .top,
                endPoint: .center
            )
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            if blockWidth > 28 {
                let lead = rampWidth(zoom.easeIn)
                let trail = rampWidth(zoom.easeOut)
                if lead > 0 || trail > 0 {
                    HStack(spacing: 0) {
                        if lead > 0 {
                            EaseRamp(leading: true)
                                .fill(Color.white.opacity(0.2))
                                .frame(width: lead)
                        }
                        Spacer(minLength: 0)
                        if trail > 0 {
                            EaseRamp(leading: false)
                                .fill(Color.white.opacity(0.2))
                                .frame(width: trail)
                        }
                    }
                }
            }
            if blockWidth > 64 {
                Text(String(format: "%.1f×", zoom.scale))
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
            }
        }
        .frame(width: blockWidth, height: TimelineMetrics.clip)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.white.opacity(isSelected ? 0.85 : 0.65), lineWidth: 1.5)
                .allowsHitTesting(false)
        }
        .shadow(
            color: TimelineMetrics.zoomBlue.opacity(isSelected ? 0.45 : 0.28),
            radius: isSelected ? 8 : 5
        )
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
        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
            .fill(Color.white)
            .frame(width: 3, height: 14)
            .padding(isStart ? .leading : .trailing, 4)
            .frame(width: 20, height: TimelineMetrics.clip, alignment: isStart ? .leading : .trailing)
            .contentShape(Rectangle())
            .opacity(showsHandles ? 1 : 0)
            .pointerStyle(.columnResize)
            .onHover { hovering in
                if hovering { popoverZoomID = nil }
            }
            .highPriorityGesture(resizeGesture(isStart: isStart))
    }

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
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
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { value in
                editor.selectZoom(zoom.id)
                if resizeAnchorX == nil {
                    resizeAnchorX = value.startLocation.x
                    resizeOrigin = isStart ? zoom.start : zoom.end
                }
                let anchor = resizeAnchorX ?? value.startLocation.x
                let delta = Double(value.location.x - anchor) / pixelsPerSecond
                let proposed = (resizeOrigin ?? (isStart ? zoom.start : zoom.end)) + delta
                if isStart {
                    editor.resizeZoomStart(id: zoom.id, to: proposed)
                } else {
                    editor.resizeZoomEnd(id: zoom.id, to: proposed)
                }
            }
            .onEnded { _ in
                resizeAnchorX = nil
                resizeOrigin = nil
            }
    }
}

private extension View {
    func placed(at x: CGFloat) -> some View {
        HStack(spacing: 0) {
            Color.clear
                .frame(width: max(0, x))
                .allowsHitTesting(false)
            self
            Spacer(minLength: 0)
                .allowsHitTesting(false)
        }
    }
}

/// Drag-to-scrub number. The fill shows where the value sits in its range.
private struct ScrubField: View {
    var title: String
    @Binding var value: Double
    var range: ClosedRange<Double>
    var step: Double = 0.05
    var fractionDigits: Int = 2
    var zeroLabel: String? = nil
    var suffix: String = ""
    var help: String = "Drag left or right"

    @Environment(\.colorScheme) private var colorScheme
    @State private var isScrubbing = false
    @State private var width: CGFloat = 1
    @State private var lastTranslation: CGFloat = 0
    @State private var lastTime: Date?
    @State private var filteredSpeed: CGFloat = 0
    @State private var accumulated: Double = 0
    @State private var tick = 0

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 10, style: .continuous) }

    private var progress: CGFloat {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        return CGFloat(min(1, max(0, (value - range.lowerBound) / span)))
    }

    private var readout: String {
        if let zeroLabel, value <= range.lowerBound + step * 0.45 {
            return zeroLabel
        }
        return String(format: "%.\(fractionDigits)f%@", value, suffix)
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(readout)
                .font(.system(.subheadline, design: .monospaced))
                .contentTransition(.numericText())
        }
        .font(.subheadline)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 32)
        .background {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    shape.fill(colorScheme == .dark ? Color.black.opacity(0.28) : Color.primary.opacity(0.08))
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.10))
                        .frame(width: geo.size.width * progress)
                    if isScrubbing {
                        Canvas { context, size in
                            for x in stride(from: CGFloat(8), through: size.width, by: 8) {
                                var line = Path()
                                line.move(to: CGPoint(x: x, y: 6))
                                line.addLine(to: CGPoint(x: x, y: size.height - 6))
                                context.stroke(line, with: .color(.primary.opacity(0.12)), lineWidth: 0.5)
                            }
                        }
                        .allowsHitTesting(false)
                    }
                }
                .clipShape(shape)
            }
        }
        .background {
            shape.fill(.clear)
                .glassEffect(.regular, in: shape)
        }
        .overlay {
            shape.strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
        }
        .contentShape(shape)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = max(1, $0) }
        .scaleEffect(isScrubbing ? 1.03 : 1)
        .zIndex(isScrubbing ? 1 : 0)
        .padding(.vertical, 2)
        .animation(.easeOut(duration: 0.15), value: isScrubbing)
        .pointerStyle(.columnResize)
        .gesture(DragGesture(minimumDistance: 2).onChanged { drag in
            if !isScrubbing {
                isScrubbing = true
                lastTranslation = 0
                lastTime = drag.time.addingTimeInterval(-0.1)
                filteredSpeed = 0
                accumulated = value
                tick += 1
            }
            let distance = drag.translation.width
            let movement = distance - lastTranslation
            let elapsed = max(1.0 / 240.0, min(0.2, drag.time.timeIntervalSince(lastTime ?? drag.time)))
            let speed = abs(movement) / elapsed
            filteredSpeed = filteredSpeed * 0.75 + speed * 0.25
            let multiplier = 1 + 3 * min(1, max(0, (filteredSpeed - 180) / 1000))
            lastTranslation = distance
            lastTime = drag.time
            let span = range.upperBound - range.lowerBound
            accumulated += Double(movement / width * multiplier) * span
            let limited = min(range.upperBound, max(range.lowerBound, accumulated))
            accumulated = limited
            let snapped = snap(limited)
            if abs(snapped - value) > step * 0.45 {
                tick += 1
            }
            value = snapped
        }.onEnded { _ in finish() })
        .onDisappear { finish() }
        .sensoryFeedback(.alignment, trigger: tick)
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(readout)
        .accessibilityAdjustableAction { direction in
            let candidate = value + (direction == .increment ? step : -step)
            value = min(range.upperBound, max(range.lowerBound, candidate))
        }
    }

    private func snap(_ raw: Double) -> Double {
        guard step > 0 else { return raw }
        let steps = ((raw - range.lowerBound) / step).rounded()
        let snapped = range.lowerBound + steps * step
        let places = pow(10, Double(fractionDigits))
        return (snapped * places).rounded() / places
    }

    private func finish() {
        guard isScrubbing else { return }
        isScrubbing = false
        lastTime = nil
        filteredSpeed = 0
    }
}

private struct ZoomAdjustPopover: View {
    var editor: EditorModel
    var zoomID: UUID

    private var zoom: ZoomSegment? { editor.zooms.first { $0.id == zoomID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let zoom {
                ScrubField(
                    title: "Amount",
                    value: Binding(get: { zoom.scale }, set: { editor.setScale($0) }),
                    range: 1.2...3.5,
                    step: 0.1,
                    fractionDigits: 1,
                    suffix: "×",
                    help: "Drag to change how far this zoom pushes in"
                )
                VStack(alignment: .leading, spacing: 6) {
                    Text("Curve")
                    HStack(spacing: 6) {
                        choiceButton("Smooth", isOn: zoom.curve == .smooth) { editor.setCurve(.smooth) }
                        choiceButton("Linear", isOn: zoom.curve == .linear) { editor.setCurve(.linear) }
                    }
                }
                ScrubField(
                    title: "In",
                    value: Binding(get: { zoom.easeIn }, set: { editor.setEaseIn($0) }),
                    range: 0...1.2,
                    zeroLabel: "Cut",
                    help: "Drag to set how long the zoom takes to arrive. Zero cuts in"
                )
                ScrubField(
                    title: "Out",
                    value: Binding(get: { zoom.easeOut }, set: { editor.setEaseOut($0) }),
                    range: 0...1.2,
                    zeroLabel: "Hold",
                    help: "Drag to set how long the zoom takes to release. Zero keeps this zoom"
                )
                Text(blendSummary(zoom))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(width: 248)
    }

    private func choiceButton(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .frame(maxWidth: .infinity)
                .frame(height: 26)
                .foregroundStyle(isOn ? Color.primary : Color.secondary)
                .background(isOn ? Color.primary.opacity(0.12) : Color.clear, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(Color.primary.opacity(isOn ? 0.28 : 0.14), lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func blendSummary(_ zoom: ZoomSegment) -> String {
        switch (zoom.easeIn > 0.001, zoom.easeOut > 0.001) {
        case (true, true): "Eases in, then releases to normal"
        case (true, false): "Eases in, then stays at this zoom"
        case (false, true): "Cuts in, then releases to normal"
        case (false, false): "Cuts in and stays at this zoom"
        }
    }
}

#Preview("Zoom blend") {
    ZoomBlendPreview()
}

struct ZoomBlendPreview: View {
    var firstBlendOut: Bool = true
    @State private var editor: EditorModel
    @State private var selectedID = ZoomBlendPreview.firstID

    private static let firstID = UUID()
    private static let secondID = UUID()

    init(firstBlendOut: Bool = true) {
        self.firstBlendOut = firstBlendOut
        _editor = State(initialValue: Self.makeEditor(firstBlendOut: firstBlendOut))
    }

    var body: some View {
        HStack(alignment: .top, spacing: 28) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Zoom")
                    .font(.headline)
                ZoomAdjustPopover(editor: editor, zoomID: selectedID)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Scale over time")
                    .font(.headline)
                Text("This zoom runs 1–3s at 2.2×. Another starts at 4.5s. Set Out to 0 and this zoom stays until then.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 360, alignment: .leading)
                BlendScaleChart(segments: editor.zooms)
                    .frame(width: 360, height: 180)
                    .padding(12)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private static func makeEditor(firstBlendOut: Bool = true) -> EditorModel {
        let editor = EditorModel()
        editor.clips = [MediaClip(id: UUID(), sourceStart: 0, sourceEnd: 8)]
        editor.zooms = [
            ZoomSegment(
                id: firstID,
                start: 1,
                end: 3,
                focusX: 0.35,
                focusY: 0.4,
                scale: 2.2,
                curve: .smooth,
                easeIn: 0.45,
                easeOut: firstBlendOut ? 0.45 : 0
            ),
            ZoomSegment(
                id: secondID,
                start: 4.5,
                end: 6.5,
                focusX: 0.62,
                focusY: 0.45,
                scale: 1.6,
                curve: .smooth,
                easeIn: 0.4,
                easeOut: 0.4
            )
        ]
        editor.selectedZoomID = firstID
        return editor
    }
}

private struct BlendScaleChart: View {
    var segments: [ZoomSegment]

    var body: some View {
        Canvas { context, size in
            let duration = 8.0
            let maxScale = 2.6
            var path = Path()
            let samples = 160
            for index in 0...samples {
                let time = duration * Double(index) / Double(samples)
                let scale = ZoomMath.state(at: time, segments: segments).scale
                let x = size.width * CGFloat(time / duration)
                let y = size.height - size.height * CGFloat((scale - 1) / (maxScale - 1))
                if index == 0 {
                    path.move(to: CGPoint(x: x, y: y))
                } else {
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            }
            context.stroke(path, with: .color(.blue), lineWidth: 2)

            var baseline = Path()
            let baseY = size.height
            baseline.move(to: CGPoint(x: 0, y: baseY - 0.5))
            baseline.addLine(to: CGPoint(x: size.width, y: baseY - 0.5))
            context.stroke(baseline, with: .color(.secondary.opacity(0.4)), lineWidth: 1)
        }
        .accessibilityLabel("Zoom scale from 1× to 2.6× across 8 seconds")
    }
}

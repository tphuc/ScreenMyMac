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
    static let headerWidth: CGFloat = 80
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
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            controls
            GeometryReader { geo in
                let scrollWidth = max(0, geo.size.width - TimelineMetrics.headerWidth)
                let contentWidth = max(
                    scrollWidth,
                    TimelineMetrics.inset + CGFloat(editor.duration) * pixelsPerSecond + 28
                )
                HStack(alignment: .top, spacing: 0) {
                    rowLabels
                    ScrollView(.horizontal, showsIndicators: true) {
                        timeline(width: contentWidth)
                            .frame(width: contentWidth, alignment: .leading)
                    }
                    .gesture(magnify)
                }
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

            footer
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
        Button {
            editor.cutAtPlayhead()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "scissors")
                    .font(.system(size: 13, weight: .medium))
                Text("Cut")
                    .font(.system(size: 12, weight: .medium))
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(Color.white.opacity(cutHovering ? 0.12 : 0.06), in: Capsule())
            .overlay {
                Capsule().strokeBorder(Color.white.opacity(cutHovering ? 0.22 : 0.1), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .disabled(!editor.canCut)
        .onHover { cutHovering = $0 }
        .help("Split the media clip at the playhead (⌘B)")
        .accessibilityLabel("Cut")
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

    private var footer: some View {
        Text("Drag ruler to scrub  ·  Double-click the Zoom track to add a zoom  ·  Drag block edges to trim")
            .font(.system(size: 11))
            .foregroundStyle(Color.white.opacity(0.38))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 12)
    }

    private var rowLabels: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: TimelineMetrics.ruler)
            trackHeader("film", "Media")
            Color.clear.frame(height: TimelineMetrics.trackGap)
            trackHeader("plus.magnifyingglass", "Zoom")
        }
        .frame(width: TimelineMetrics.headerWidth, alignment: .leading)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(width: 1)
        }
    }

    private func trackHeader(_ symbol: String, _ title: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
            Text(title)
                .font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(Color.white.opacity(0.55))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 2)
        .frame(height: TimelineMetrics.track)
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
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(Color.white.opacity(0.03))
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5)
            }
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(Color.black.opacity(0.45))
                    .frame(height: 1)
                    .padding(.horizontal, 10)
                    .padding(.top, 1)
            }
            .padding(.vertical, 2)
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
        .alignmentGuide(.leading) { _ in -blockX }
        .onHover { edgeHovering = $0 }
        .onTapGesture { editor.selectClip(clip.id) }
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
        DragGesture(minimumDistance: 1, coordinateSpace: .named(TimelineSpace.name))
            .onChanged { value in
                editor.selectClip(clip.id)
                if resizeOrigin == nil {
                    resizeOrigin = isStart ? clip.sourceStart : clip.sourceEnd
                }
                let delta = Double(value.location.x - value.startLocation.x) / pixelsPerSecond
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

    private var isSelected: Bool { editor.selectedZoomID == zoom.id }
    private var showsPopover: Bool { popoverZoomID == zoom.id }
    private var blockX: CGFloat { TimelineMetrics.inset + CGFloat(zoom.start) * pixelsPerSecond }
    private var blockWidth: CGFloat { max(12, CGFloat(zoom.duration) * pixelsPerSecond) }
    private var showsHandles: Bool { edgeHovering || isSelected }
    private var easeWidth: CGFloat {
        min(max(6, CGFloat(zoom.ease) * pixelsPerSecond), blockWidth * 0.42)
    }

    var body: some View {
        block
            .overlay(alignment: .leading) { handle(isStart: true) }
            .overlay(alignment: .trailing) { handle(isStart: false) }
            .alignmentGuide(.leading) { _ in -blockX }
            .onHover { edgeHovering = $0 }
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
                HStack(spacing: 0) {
                    EaseRamp(leading: true)
                        .fill(Color.white.opacity(0.2))
                        .frame(width: easeWidth)
                    Spacer(minLength: 0)
                    EaseRamp(leading: false)
                        .fill(Color.white.opacity(0.2))
                        .frame(width: easeWidth)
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
            .allowsHitTesting(showsHandles)
            .pointerStyle(.columnResize)
            .highPriorityGesture(resizeGesture(isStart: isStart))
    }

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(TimelineSpace.name))
            .onChanged { value in
                editor.selectZoom(zoom.id)
                popoverZoomID = nil
                if moveOrigin == nil { moveOrigin = zoom.start }
                let delta = Double(value.location.x - value.startLocation.x) / pixelsPerSecond
                editor.moveZoom(id: zoom.id, to: (moveOrigin ?? zoom.start) + delta)
            }
            .onEnded { _ in
                moveOrigin = nil
            }
    }

    private func resizeGesture(isStart: Bool) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(TimelineSpace.name))
            .onChanged { value in
                editor.selectZoom(zoom.id)
                popoverZoomID = nil
                if resizeOrigin == nil { resizeOrigin = isStart ? zoom.start : zoom.end }
                let delta = Double(value.location.x - value.startLocation.x) / pixelsPerSecond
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

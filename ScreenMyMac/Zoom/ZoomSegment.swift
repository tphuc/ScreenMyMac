import CoreGraphics
import CoreImage
import Foundation

/// A used slice of the source file. Clips play back to back on the timeline.
nonisolated struct MediaClip: Identifiable, Equatable, Sendable {
    var id: UUID
    var sourceStart: Double
    var sourceEnd: Double

    var duration: Double { max(0, sourceEnd - sourceStart) }
}

nonisolated struct TimelinePlacement: Equatable, Sendable {
    var index: Int
    var timelineStart: Double
    var clip: MediaClip

    var timelineEnd: Double { timelineStart + clip.duration }
}

nonisolated enum TimelineMap {
    static func duration(of clips: [MediaClip]) -> Double {
        clips.reduce(0) { $0 + $1.duration }
    }

    static func placements(in clips: [MediaClip]) -> [TimelinePlacement] {
        var cursor = 0.0
        return clips.enumerated().map { index, clip in
            let placement = TimelinePlacement(index: index, timelineStart: cursor, clip: clip)
            cursor += clip.duration
            return placement
        }
    }

    static func placement(at time: Double, in clips: [MediaClip]) -> TimelinePlacement? {
        let spans = placements(in: clips)
        guard !spans.isEmpty else { return nil }
        if time <= 0 { return spans[0] }
        for span in spans where time < span.timelineEnd - 0.0001 {
            return span
        }
        return spans.last
    }

    static func sourceTime(at timelineTime: Double, in clips: [MediaClip]) -> Double {
        guard let span = placement(at: timelineTime, in: clips) else { return 0 }
        let local = min(max(0, timelineTime - span.timelineStart), span.clip.duration)
        return span.clip.sourceStart + local
    }
}

nonisolated enum TimelineEdit {
    /// Deletes the timeline range and pulls everything after it backward.
    static func closeGap(in zooms: [ZoomSegment], from start: Double, to end: Double) -> [ZoomSegment] {
        let removed = end - start
        guard removed > 0.0001 else { return zooms }
        return zooms.compactMap { zoom in
            var zoom = zoom
            if zoom.end <= start + 0.0001 { return zoom }
            if zoom.start >= end - 0.0001 {
                zoom.start -= removed
                zoom.end -= removed
                return sanitized(zoom)
            }
            if zoom.start >= start - 0.0001 && zoom.end <= end + 0.0001 { return nil }
            if zoom.start < start && zoom.end > end {
                zoom.end -= removed
            } else if zoom.start < start {
                zoom.end = start
            } else {
                let tail = zoom.end - end
                zoom.start = start
                zoom.end = start + max(0, tail)
            }
            return sanitized(zoom)
        }
    }

    /// Opens a gap at `time` and pushes later zooms forward. A zoom that covers `time` grows.
    static func insertTime(_ length: Double, at time: Double, in zooms: [ZoomSegment]) -> [ZoomSegment] {
        guard length > 0.0001 else { return zooms }
        return zooms.map { zoom in
            var zoom = zoom
            if zoom.end <= time + 0.0001 { return zoom }
            if zoom.start >= time - 0.0001 {
                zoom.start += length
                zoom.end += length
                return zoom
            }
            zoom.end += length
            return zoom
        }
    }

    private static func sanitized(_ zoom: ZoomSegment) -> ZoomSegment? {
        guard zoom.duration >= 0.2 else { return nil }
        var zoom = zoom
        zoom.easeIn = min(max(0, zoom.easeIn), zoom.duration)
        zoom.easeOut = min(max(0, zoom.easeOut), zoom.duration)
        return zoom
    }
}

nonisolated enum ZoomCurve: String, Equatable, Sendable, CaseIterable {
    case smooth
    case linear

    var title: String {
        switch self {
        case .smooth: "Smooth"
        case .linear: "Linear"
        }
    }

    func progress(_ value: Double) -> Double {
        let x = min(max(value, 0), 1)
        switch self {
        case .linear:
            return x
        case .smooth:
            return x * x * x * (x * (x * 6 - 15) + 10)
        }
    }
}

nonisolated struct ZoomSegment: Identifiable, Equatable, Sendable {
    var id: UUID
    var start: Double
    var end: Double
    var focusX: Double
    var focusY: Double
    var scale: Double
    var curve: ZoomCurve
    /// Seconds to ease in from the zoom already on screen. Zero cuts in.
    var easeIn: Double
    /// Seconds to ease back to normal. Zero keeps this zoom after the block ends.
    var easeOut: Double

    var duration: Double { end - start }
}

nonisolated struct ZoomState: Equatable, Sendable {
    var scale: Double
    var focusX: Double
    var focusY: Double

    static let identity = ZoomState(scale: 1, focusX: 0.5, focusY: 0.5)

    func clamped() -> ZoomState {
        let safeScale = max(scale, 1)
        return ZoomState(
            scale: safeScale,
            focusX: ZoomMath.clampedFocus(focusX, scale: safeScale),
            focusY: ZoomMath.clampedFocus(focusY, scale: safeScale)
        )
    }
}

nonisolated enum ZoomMath {
    static func state(at time: Double, segments: [ZoomSegment]) -> ZoomState {
        guard time.isFinite else { return .identity }
        let ordered = segments.sorted { $0.start < $1.start }
        if let segment = ordered.last(where: { time >= $0.start - 0.0001 && time <= $0.end + 0.0001 }) {
            let previous = ordered
                .filter { $0.id != segment.id && $0.end <= segment.start + 0.0001 }
                .max { $0.end < $1.end }
            return blended(time, segment: segment, previous: previous)
        }
        guard let held = ordered.filter({ $0.end <= time + 0.0001 }).max(by: { $0.end < $1.end }) else {
            return .identity
        }
        return held.easeOut > 0.0001 ? .identity : target(held)
    }

    private static func blended(_ time: Double, segment: ZoomSegment, previous: ZoomSegment?) -> ZoomState {
        let destination = target(segment)
        let incoming = previous.map { $0.easeOut > 0.0001 ? ZoomState.identity : target($0) } ?? .identity
        let windows = blendWindows(segment)
        if windows.easeIn > 0.0001, time < segment.start + windows.easeIn {
            let progress = segment.curve.progress((time - segment.start) / windows.easeIn)
            return mix(incoming, destination, progress)
        }
        if windows.easeOut > 0.0001, time > segment.end - windows.easeOut {
            let progress = segment.curve.progress((time - (segment.end - windows.easeOut)) / windows.easeOut)
            return mix(destination, .identity, progress)
        }
        return destination
    }

    /// Keeps the two ramps inside the block when their durations overlap.
    private static func blendWindows(_ segment: ZoomSegment) -> (easeIn: Double, easeOut: Double) {
        let duration = max(0, segment.duration)
        var easeIn = min(max(0, segment.easeIn), duration)
        var easeOut = min(max(0, segment.easeOut), duration)
        let total = easeIn + easeOut
        if total > duration, duration > 0 {
            let scale = duration / total
            easeIn *= scale
            easeOut *= scale
        }
        return (easeIn, easeOut)
    }

    private static func target(_ segment: ZoomSegment) -> ZoomState {
        ZoomState(scale: max(1, segment.scale), focusX: segment.focusX, focusY: segment.focusY).clamped()
    }

    private static func mix(_ start: ZoomState, _ end: ZoomState, _ progress: Double) -> ZoomState {
        ZoomState(
            scale: lerp(start.scale, end.scale, progress),
            focusX: lerp(start.focusX, end.focusX, progress),
            focusY: lerp(start.focusY, end.focusY, progress)
        ).clamped()
    }

    /// Crops around the focus point and scales it back to `renderSize`.
    /// `focusY` is measured from the top, matching the preview.
    static func apply(to image: CIImage, state: ZoomState, renderSize: CGSize) -> CIImage {
        let extent = image.extent
        let output = CGRect(origin: .zero, size: renderSize)
        guard extent.width > 1, extent.height > 1, output.width > 1, output.height > 1, !extent.isInfinite else {
            return image.cropped(to: output)
        }

        let safe = state.clamped()
        let visibleWidth = extent.width / safe.scale
        let visibleHeight = extent.height / safe.scale
        var originX = extent.minX + safe.focusX * extent.width - visibleWidth / 2
        var originY = extent.minY + (1 - safe.focusY) * extent.height - visibleHeight / 2
        originX = min(max(extent.minX, originX), extent.maxX - visibleWidth)
        originY = min(max(extent.minY, originY), extent.maxY - visibleHeight)

        let cropped = image.cropped(to: CGRect(x: originX, y: originY, width: visibleWidth, height: visibleHeight))
        let shifted = cropped.transformed(by: CGAffineTransform(
            translationX: -cropped.extent.origin.x,
            y: -cropped.extent.origin.y
        ))
        let scaled = shifted.transformed(by: CGAffineTransform(
            scaleX: output.width / visibleWidth,
            y: output.height / visibleHeight
        ))
        let background = CIImage(color: CIColor.black).cropped(to: output)
        return scaled.composited(over: background).cropped(to: output)
    }

    static func oriented(_ image: CIImage, transform: CGAffineTransform, renderSize: CGSize) -> CIImage {
        let extent = image.extent
        let alreadyOriented = abs(extent.width - renderSize.width) < 2 && abs(extent.height - renderSize.height) < 2
        let source = if alreadyOriented || transform.isIdentity {
            image
        } else {
            image.transformed(by: transform)
        }
        let origin = source.extent.origin
        guard abs(origin.x) > 0.5 || abs(origin.y) > 0.5 else { return source }
        return source.transformed(by: CGAffineTransform(translationX: -origin.x, y: -origin.y))
    }

    static func clampedFocus(_ value: Double, scale: Double) -> Double {
        let inset = 0.5 / max(scale, 1)
        if inset >= 0.5 { return 0.5 }
        return min(max(value, inset), 1 - inset)
    }

    private static func lerp(_ start: Double, _ end: Double, _ progress: Double) -> Double {
        start + (end - start) * progress
    }
}

func formatTime(_ time: Double) -> String {
    guard time.isFinite else { return "0:00.0" }
    let clamped = max(0, time)
    let minutes = Int(clamped) / 60
    let seconds = Int(clamped) % 60
    let tenths = Int((clamped - floor(clamped)) * 10)
    return String(format: "%d:%02d.%d", minutes, seconds, tenths)
}

import AVFoundation
import AppKit
import Foundation
import UniformTypeIdentifiers

@MainActor
@Observable
final class EditorModel {
    var player: AVPlayer?
    var currentTime: Double = 0
    var isPlaying = false
    var isScrubbing = false
    var clips: [MediaClip] = []
    var zooms: [ZoomSegment] = []
    var selectedZoomID: UUID?
    var selectedClipID: UUID?
    var videoSize = CGSize(width: 16, height: 9)
    var sourceURL: URL?
    var sourceDuration: Double = 0
    var displayName = ""
    var isExporting = false
    var exportProgress: Double = 0
    var errorMessage: String?
    var showImporter = false

    var hasVideo: Bool { player != nil }
    var duration: Double { TimelineMap.duration(of: clips) }
    var selectedZoom: ZoomSegment? { zooms.first { $0.id == selectedZoomID } }
    var previewState: ZoomState { ZoomMath.state(at: currentTime, segments: zooms) }
    var canCut: Bool {
        guard let place = TimelineMap.placement(at: currentTime, in: clips) else { return false }
        let local = currentTime - place.timelineStart
        return local > 0.12 && place.clip.duration - local > 0.12
    }

    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var scopedURL: URL?
    private var activeClipIndex = 0
    private var isJumping = false

    func isVideoFile(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .movie)
    }

    func open(_ url: URL) async {
        teardownPlayer()
        if let scopedURL {
            scopedURL.stopAccessingSecurityScopedResource()
            self.scopedURL = nil
        }
        if url.startAccessingSecurityScopedResource() {
            scopedURL = url
        }

        let asset = AVURLAsset(url: url)
        do {
            let tracks = try await asset.loadTracks(withMediaType: .video)
            guard let track = tracks.first else { throw EditorError.noVideo }
            let natural = try await track.load(.naturalSize)
            let transform = try await track.load(.preferredTransform)
            let oriented = CGRect(origin: .zero, size: natural).applying(transform)
            let seconds = try await asset.load(.duration).seconds
            guard seconds.isFinite, seconds > 0.05 else { throw EditorError.unreadable }
            videoSize = CGSize(width: max(2, abs(oriented.width)), height: max(2, abs(oriented.height)))
            sourceDuration = seconds
            clips = [MediaClip(id: UUID(), sourceStart: 0, sourceEnd: seconds)]
            zooms = []
            selectedZoomID = nil
            selectedClipID = clips.first?.id
            currentTime = 0
            activeClipIndex = 0
            sourceURL = url
            displayName = url.deletingPathExtension().lastPathComponent
            let item = AVPlayerItem(asset: asset)
            let player = AVPlayer(playerItem: item)
            player.actionAtItemEnd = .pause
            self.player = player
            installObservers(player: player, item: item)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
            sourceURL = nil
            clips = []
            player = nil
        }
    }

    func togglePlayback() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
            return
        }
        if currentTime >= duration - 0.05 {
            seek(to: 0)
        }
        player.play()
        isPlaying = true
    }

    func seek(to time: Double, precise: Bool = true) {
        let clamped = min(max(0, time), duration)
        currentTime = clamped
        guard let place = TimelineMap.placement(at: clamped, in: clips) else { return }
        activeClipIndex = place.index
        let source = place.clip.sourceStart + min(max(0, clamped - place.timelineStart), place.clip.duration)
        isJumping = true
        let tolerance: CMTime = precise ? .zero : CMTime(seconds: 0.08, preferredTimescale: 600)
        player?.seek(
            to: CMTime(seconds: source, preferredTimescale: 600),
            toleranceBefore: tolerance,
            toleranceAfter: tolerance
        ) { [weak self] _ in
            let editor = self
            Task { @MainActor in
                editor?.isJumping = false
            }
        }
    }

    func scrub(to time: Double) {
        isScrubbing = true
        if isPlaying {
            player?.pause()
            isPlaying = false
        }
        seek(to: time, precise: false)
    }

    func endScrub() {
        isScrubbing = false
        seek(to: currentTime)
    }

    func cutAtPlayhead() {
        guard let place = TimelineMap.placement(at: currentTime, in: clips) else { return }
        let local = currentTime - place.timelineStart
        guard local > 0.12, place.clip.duration - local > 0.12 else { return }
        let sourceCut = place.clip.sourceStart + local
        let left = MediaClip(id: place.clip.id, sourceStart: place.clip.sourceStart, sourceEnd: sourceCut)
        let right = MediaClip(id: UUID(), sourceStart: sourceCut, sourceEnd: place.clip.sourceEnd)
        clips[place.index] = left
        clips.insert(right, at: place.index + 1)
        selectedClipID = right.id
        selectedZoomID = nil
    }

    func deleteSelection() {
        if selectedZoomID != nil {
            deleteSelectedZoom()
            return
        }
        guard let id = selectedClipID else { return }
        deleteClip(id: id)
    }

    func deleteSelectedZoom() {
        guard let id = selectedZoomID else { return }
        zooms.removeAll { $0.id == id }
        selectedZoomID = nil
    }

    func addZoom(at time: Double) {
        let length = min(2.0, duration)
        guard length >= 0.35 else { return }
        let sorted = zooms.sorted { $0.start < $1.start }
        var gaps: [(Double, Double)] = []
        var cursor = 0.0
        for zoom in sorted {
            if zoom.start - cursor >= 0.35 { gaps.append((cursor, zoom.start)) }
            cursor = max(cursor, zoom.end)
        }
        if duration - cursor >= 0.35 { gaps.append((cursor, duration)) }
        guard let gap = gaps.first(where: { time >= $0.0 - 0.001 && time < $0.1 - 0.001 }) ?? gaps.first else {
            return
        }
        let room = gap.1 - gap.0
        let use = min(length, room)
        let start = min(max(gap.0, time), gap.1 - use)
        let zoom = ZoomSegment(
            id: UUID(),
            start: start,
            end: start + use,
            focusX: 0.5,
            focusY: 0.5,
            scale: 2,
            curve: .smooth,
            easeIn: min(0.45, use / 2),
            easeOut: min(0.45, use / 2)
        )
        zooms.append(zoom)
        zooms.sort { $0.start < $1.start }
        selectZoom(zoom.id)
        if currentTime < zoom.start || currentTime > zoom.end {
            seek(to: (zoom.start + zoom.end) / 2)
        }
    }

    func selectZoom(_ id: UUID) {
        selectedZoomID = id
        selectedClipID = nil
    }

    func selectClip(_ id: UUID) {
        selectedClipID = id
        selectedZoomID = nil
    }

    func setScale(_ scale: Double) {
        updateSelectedZoom { zoom in
            zoom.scale = scale
            zoom.focusX = ZoomMath.clampedFocus(zoom.focusX, scale: scale)
            zoom.focusY = ZoomMath.clampedFocus(zoom.focusY, scale: scale)
        }
    }

    func setCurve(_ curve: ZoomCurve) {
        updateSelectedZoom { zoom in
            zoom.curve = curve
        }
    }

    func setEaseIn(_ ease: Double) {
        updateSelectedZoom { zoom in
            zoom.easeIn = min(max(0, ease), max(0, zoom.duration - zoom.easeOut))
        }
    }

    func setEaseOut(_ ease: Double) {
        updateSelectedZoom { zoom in
            zoom.easeOut = min(max(0, ease), max(0, zoom.duration - zoom.easeIn))
        }
    }

    func setFocus(x: Double, y: Double) {
        updateSelectedZoom { zoom in
            zoom.focusX = ZoomMath.clampedFocus(x, scale: zoom.scale)
            zoom.focusY = ZoomMath.clampedFocus(y, scale: zoom.scale)
        }
    }

    func moveZoom(id: UUID, to proposedStart: Double) {
        guard let index = zooms.firstIndex(where: { $0.id == id }) else { return }
        let length = zooms[index].duration
        let gap = freeGap(around: zooms[index])
        let start = min(max(gap.lower, proposedStart), gap.upper - length)
        zooms[index].start = start
        zooms[index].end = start + length
    }

    func resizeZoomStart(id: UUID, to proposed: Double) {
        guard let index = zooms.firstIndex(where: { $0.id == id }) else { return }
        let gap = freeGap(around: zooms[index])
        let end = zooms[index].end
        let start = min(max(gap.lower, proposed), end - 0.35)
        zooms[index].start = start
        clampEase(at: index)
    }

    func resizeZoomEnd(id: UUID, to proposed: Double) {
        guard let index = zooms.firstIndex(where: { $0.id == id }) else { return }
        let gap = freeGap(around: zooms[index])
        let start = zooms[index].start
        let end = max(start + 0.35, min(gap.upper, proposed))
        zooms[index].end = end
        clampEase(at: index)
    }

    func trimClipStart(id: UUID, to proposedSourceStart: Double) {
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return }
        let clip = clips[index]
        let newStart = min(max(0, proposedSourceStart), clip.sourceEnd - 0.15)
        let delta = newStart - clip.sourceStart
        guard abs(delta) > 0.0001 else { return }
        let timelineStart = TimelineMap.placements(in: clips)[index].timelineStart
        if delta > 0 {
            zooms = TimelineEdit.closeGap(in: zooms, from: timelineStart, to: timelineStart + delta)
        } else {
            zooms = TimelineEdit.insertTime(-delta, at: timelineStart, in: zooms)
        }
        clips[index].sourceStart = newStart
        finishTimelineEdit()
    }

    func trimClipEnd(id: UUID, to proposedSourceEnd: Double) {
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return }
        let clip = clips[index]
        let newEnd = min(max(clip.sourceStart + 0.15, proposedSourceEnd), sourceDuration)
        let delta = clip.sourceEnd - newEnd
        guard abs(delta) > 0.0001 else { return }
        let timelineEnd = TimelineMap.placements(in: clips)[index].timelineEnd
        if delta > 0 {
            zooms = TimelineEdit.closeGap(in: zooms, from: timelineEnd - delta, to: timelineEnd)
        } else {
            zooms = TimelineEdit.insertTime(-delta, at: timelineEnd, in: zooms)
        }
        clips[index].sourceEnd = newEnd
        finishTimelineEdit()
    }

    func exportWithPanel() {
        guard let sourceURL, hasVideo, !isExporting else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "\(displayName)-zoomed.mp4"
        let source = sourceURL
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            let accessing = url.startAccessingSecurityScopedResource()
            let editor = self
            Task { @MainActor in
                defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                guard let editor else { return }
                await editor.render(source: source, to: url)
            }
        }
    }

    /// Exports every timeline clip as its own mp4 into a chosen folder.
    func exportClipsWithPanel() {
        guard let sourceURL, hasVideo, !isExporting else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Export Clips"
        panel.message = "Choose a folder for \(clips.count) separate clips."
        let source = sourceURL
        panel.begin { [weak self] response in
            guard response == .OK, let folder = panel.url else { return }
            let accessing = folder.startAccessingSecurityScopedResource()
            let editor = self
            Task { @MainActor in
                defer { if accessing { folder.stopAccessingSecurityScopedResource() } }
                guard let editor else { return }
                await editor.renderClips(source: source, into: folder)
            }
        }
    }

    private func deleteClip(id: UUID) {
        guard clips.count > 1, let place = TimelineMap.placements(in: clips).first(where: { $0.clip.id == id }) else { return }
        zooms = TimelineEdit.closeGap(in: zooms, from: place.timelineStart, to: place.timelineEnd)
        clips.removeAll { $0.id == id }
        selectedClipID = nil
        finishTimelineEdit()
    }

    private func finishTimelineEdit() {
        let limit = duration
        if currentTime > limit { currentTime = limit }
        if let id = selectedZoomID, zooms.contains(where: { $0.id == id }) == false {
            selectedZoomID = nil
        }
        seek(to: currentTime, precise: false)
    }

    private func render(source: URL, to url: URL) async {
        isExporting = true
        exportProgress = 0
        if isPlaying {
            player?.pause()
            isPlaying = false
        }
        defer { isExporting = false }
        do {
            let clips = clips
            let zooms = zooms
            let editor = self
            try await VideoExporter.export(source: source, clips: clips, zooms: zooms, to: url) { progress in
                Task { @MainActor in
                    editor.exportProgress = progress
                }
            }
            exportProgress = 1
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func renderClips(source: URL, into folder: URL) async {
        isExporting = true
        exportProgress = 0
        if isPlaying {
            player?.pause()
            isPlaying = false
        }
        defer { isExporting = false }
        let placements = TimelineMap.placements(in: clips).filter { $0.clip.duration > 0.01 }
        let zooms = zooms
        let base = displayName
        let total = Double(placements.count)
        let editor = self
        do {
            for (n, place) in placements.enumerated() {
                let shifted = zooms.map { zoom -> ZoomSegment in
                    var zoom = zoom
                    zoom.start -= place.timelineStart
                    zoom.end -= place.timelineStart
                    return zoom
                }
                let url = folder.appendingPathComponent("\(base)-clip-\(n + 1).mp4")
                let done = Double(n)
                try await VideoExporter.export(source: source, clips: [place.clip], zooms: shifted, to: url) { progress in
                    Task { @MainActor in
                        editor.exportProgress = (done + progress) / total
                    }
                }
            }
            exportProgress = 1
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func clampEase(at index: Int) {
        let duration = zooms[index].duration
        zooms[index].easeIn = min(max(0, zooms[index].easeIn), duration)
        zooms[index].easeOut = min(max(0, zooms[index].easeOut), duration)
        // In and Out share the block, so resizing never lets them overlap.
        let total = zooms[index].easeIn + zooms[index].easeOut
        if total > duration, total > 0 {
            let factor = duration / total
            zooms[index].easeIn *= factor
            zooms[index].easeOut *= factor
        }
    }

    private func updateSelectedZoom(_ change: (inout ZoomSegment) -> Void) {
        guard let id = selectedZoomID, let index = zooms.firstIndex(where: { $0.id == id }) else { return }
        change(&zooms[index])
    }

    private func freeGap(around zoom: ZoomSegment) -> (lower: Double, upper: Double) {
        let others = zooms.filter { $0.id != zoom.id }.sorted { $0.start < $1.start }
        var lower = 0.0
        var upper = duration
        for other in others {
            if other.end <= zoom.start + 0.0001 {
                lower = max(lower, other.end)
            } else if other.start >= zoom.end - 0.0001 {
                upper = min(upper, other.start)
                break
            }
        }
        return (lower, upper)
    }

    private func notePlayback(sourceTime: Double, playing: Bool) {
        guard !isScrubbing, !isJumping, clips.indices.contains(activeClipIndex) else { return }
        let clip = clips[activeClipIndex]
        let spans = TimelineMap.placements(in: clips)
        let span = spans[activeClipIndex]
        let local = min(max(0, sourceTime - clip.sourceStart), clip.duration)
        currentTime = min(span.timelineStart + local, duration)
        isPlaying = playing
        if playing, sourceTime >= clip.sourceEnd - 0.05 {
            advanceToNextClip()
        }
    }

    private func advanceToNextClip() {
        guard !isJumping else { return }
        let next = activeClipIndex + 1
        guard next < clips.count else {
            player?.pause()
            isPlaying = false
            currentTime = duration
            return
        }
        isJumping = true
        activeClipIndex = next
        currentTime = TimelineMap.placements(in: clips)[next].timelineStart
        let start = clips[next].sourceStart
        player?.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            let editor = self
            Task { @MainActor in
                guard let editor else { return }
                editor.isJumping = false
                if editor.isPlaying { editor.player?.play() }
            }
        }
    }

    private func installObservers(player: AVPlayer, item: AVPlayerItem) {
        let interval = CMTime(value: 1, timescale: 60)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            let seconds = time.seconds
            let playing = player.timeControlStatus == .playing || player.timeControlStatus == .waitingToPlayAtSpecifiedRate
            let editor = self
            Task { @MainActor in
                editor?.notePlayback(sourceTime: seconds, playing: playing)
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: item,
            queue: .main
        ) { [weak self] _ in
            let editor = self
            Task { @MainActor in
                guard let editor else { return }
                editor.isPlaying = false
                editor.currentTime = editor.duration
            }
        }
    }

    private func teardownPlayer() {
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
        player?.pause()
        player = nil
    }
}

private enum EditorError: LocalizedError {
    case noVideo
    case unreadable

    var errorDescription: String? {
        switch self {
        case .noVideo: "That file has no video track."
        case .unreadable: "That video couldn't be read."
        }
    }
}

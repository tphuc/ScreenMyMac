import AVFoundation
import CoreGraphics
import CoreImage
import Foundation

nonisolated enum VideoExporter {
    static func export(
        source: URL,
        clips: [MediaClip],
        zooms: [ZoomSegment],
        to output: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        if FileManager.default.fileExists(atPath: output.path) {
            try FileManager.default.removeItem(at: output)
        }

        let asset = AVURLAsset(url: source)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw ExportError.message("That file has no video track.")
        }
        let preferred = try await videoTrack.load(.preferredTransform)
        let composition = AVMutableComposition()
        var cursor = CMTime.zero
        for clip in clips where clip.duration > 0.01 {
            let range = CMTimeRange(
                start: CMTime(seconds: clip.sourceStart, preferredTimescale: 600),
                duration: CMTime(seconds: clip.duration, preferredTimescale: 600)
            )
            try await composition.insertTimeRange(range, of: asset, at: cursor)
            cursor = CMTimeAdd(cursor, range.duration)
        }
        if let compositionVideo = composition.tracks(withMediaType: .video).first as? AVMutableCompositionTrack {
            compositionVideo.preferredTransform = preferred
        }

        let filter = try await AVVideoComposition(applyingFiltersTo: composition) { parameters in
            let oriented = ZoomMath.oriented(parameters.sourceImage, transform: preferred, renderSize: parameters.renderSize)
            let state = ZoomMath.state(at: parameters.compositionTime.seconds, segments: zooms)
            let image = ZoomMath.apply(to: oriented, state: state, renderSize: parameters.renderSize)
            return AVCIImageFilteringResult(resultImage: image)
        }

        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw ExportError.message("Couldn't start the export.")
        }
        session.videoComposition = filter

        let progressTask = Task {
            for await state in session.states(updateInterval: 0.2) {
                if case .exporting(let progress) = state {
                    onProgress(progress.fractionCompleted)
                }
            }
        }
        defer { progressTask.cancel() }

        do {
            try await session.export(to: output, as: .mp4)
        } catch {
            throw ExportError.message(error.localizedDescription)
        }
        onProgress(1)
    }
}

private enum ExportError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self {
        case .message(let message): message
        }
    }
}

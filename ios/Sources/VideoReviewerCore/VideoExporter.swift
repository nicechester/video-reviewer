import AVFoundation
import Foundation

public enum VideoExportError: LocalizedError, Equatable {
    case invalidRange
    case exportFailed(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .invalidRange: "The selected range is empty."
        case .exportFailed(let message): "Export failed: \(message)"
        case .cancelled: "The export was cancelled."
        }
    }
}

public enum VideoExporter {
    /// Writes the trimmed range of `sourceURL` to a new temporary .mov file and returns its URL.
    /// The caller owns the returned file and should delete it when finished. The source is not modified.
    public static func exportTrimmed(sourceURL: URL, trim: TrimRange, frameDuration: CMTime) async throws -> URL {
        let asset = AVURLAsset(url: sourceURL)
        let duration = try await asset.load(.duration).seconds
        let frame = frameDuration.seconds
        let start = trim.lowerBound(duration: duration)
        let end = trim.endBoundary(duration: duration, frameDuration: frame)
        guard duration > 0, frame > 0, end > start else { throw VideoExportError.invalidRange }

        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw VideoExportError.exportFailed("this video cannot be exported.")
        }
        let outputURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mov")
        try? FileManager.default.removeItem(at: outputURL)
        session.outputURL = outputURL
        session.outputFileType = .mov
        session.timeRange = CMTimeRange(
            start: CMTime(seconds: start, preferredTimescale: 60000),
            end: CMTime(seconds: end, preferredTimescale: 60000)
        )

        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                session.exportAsynchronously {
                    switch session.status {
                    case .completed:
                        continuation.resume()
                    case .cancelled:
                        continuation.resume(throwing: VideoExportError.cancelled)
                    default:
                        continuation.resume(throwing: VideoExportError.exportFailed(session.error?.localizedDescription ?? "unknown error"))
                    }
                }
            }
        } catch {
            try? FileManager.default.removeItem(at: outputURL)
            throw error
        }
        return outputURL
    }
}

import Foundation

public struct TrimRange: Codable, Equatable, Hashable {
    /// First included frame time in seconds. Nil means the clip start.
    public var start: Double?
    /// Last included frame time in seconds, inclusive. Nil means the clip end.
    public var end: Double?

    public init(start: Double? = nil, end: Double? = nil) {
        self.start = start
        self.end = end
    }

    /// Nil when neither bound is set, so an empty trim is stored as no trim.
    public var normalized: TrimRange? {
        start == nil && end == nil ? nil : self
    }

    public func lowerBound(duration: Double) -> Double {
        min(max(start ?? 0, 0), duration)
    }

    public func lastFrameTime(duration: Double) -> Double {
        let upper = min(max(end ?? duration, 0), duration)
        return max(upper, lowerBound(duration: duration))
    }

    public func endBoundary(duration: Double, frameDuration: Double) -> Double {
        guard let end = end else { return duration }
        return min(duration, end + frameDuration)
    }

    public func clamp(_ seconds: Double, duration: Double) -> Double {
        min(max(seconds, lowerBound(duration: duration)), lastFrameTime(duration: duration))
    }

    public func progress(of seconds: Double, duration: Double) -> Double {
        let lower = lowerBound(duration: duration)
        let span = lastFrameTime(duration: duration) - lower
        guard span > 0 else { return 0 }
        return min(max((seconds - lower) / span, 0), 1)
    }

    public func time(forProgress progress: Double, duration: Double) -> Double {
        let lower = lowerBound(duration: duration)
        let span = lastFrameTime(duration: duration) - lower
        return lower + min(max(progress, 0), 1) * span
    }

    public static func snap(_ seconds: Double, frameDuration: Double) -> Double {
        guard frameDuration > 0 else { return seconds }
        return (seconds / frameDuration).rounded() * frameDuration
    }
}

public struct VideoSession: Identifiable, Codable, Hashable {
    public let id: UUID
    public var name: String
    public var sport: String
    public var createdAt: Date
    public var videoFileName: String
    public var annotations: [Annotation]
    public var lastPlaybackTime: Double?
    public var lastPlaybackRate: Float?
    public var trim: TrimRange? = nil

    public init(name: String, sport: String, videoFileName: String) {
        self.id = UUID()
        self.name = name
        self.sport = sport
        self.createdAt = Date()
        self.videoFileName = videoFileName
        self.annotations = []
    }
}

public final class VideoStorageManager {
    public static let shared = VideoStorageManager()
    
    private let fileManager = FileManager.default
    private var baseDirectory: URL {
        fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("VideoReviewer")
    }
    private var videosDirectory: URL { baseDirectory.appendingPathComponent("Videos") }
    private var sessionsFile: URL { baseDirectory.appendingPathComponent("sessions.json") }
    
    private init() { createDirectoriesIfNeeded() }
    
    private func createDirectoriesIfNeeded() {
        try? fileManager.createDirectory(at: videosDirectory, withIntermediateDirectories: true)
    }
    
    public func newRecordingURL() -> URL {
        videosDirectory.appendingPathComponent("\(UUID().uuidString).mov")
    }
    
    public func videoURL(for session: VideoSession) -> URL {
        videosDirectory.appendingPathComponent(session.videoFileName)
    }
    
    public func saveSession(_ session: VideoSession) throws {
        var sessions = loadSessions()
        if let index = sessions.firstIndex(where: { $0.id == session.id }) {
            sessions[index] = session
        } else {
            sessions.append(session)
        }
        let data = try JSONEncoder().encode(sessions)
        try data.write(to: sessionsFile)
    }
    
    public func loadSessions() -> [VideoSession] {
        guard let data = try? Data(contentsOf: sessionsFile),
              let sessions = try? JSONDecoder().decode([VideoSession].self, from: data) else { return [] }
        return sessions.sorted { $0.createdAt > $1.createdAt }
    }

    public func loadSession(id: UUID) -> VideoSession? {
        loadSessions().first { $0.id == id }
    }
    
    public enum SessionName {
        /// Trims surrounding whitespace; returns nil when nothing is left.
        public static func validated(_ raw: String) -> String? {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
    }

    public func updateTrim(sessionID: UUID, trim: TrimRange?) throws {
        guard var session = loadSession(id: sessionID) else { return }
        session.trim = trim?.normalized
        try saveSession(session)
    }

    /// Saves a new display name. Blank names are ignored; only `name` changes.
    public func updateName(sessionID: UUID, name: String) throws {
        guard let clean = SessionName.validated(name), var session = loadSession(id: sessionID) else { return }
        session.name = clean
        try saveSession(session)
    }

    public func deleteSession(_ session: VideoSession) throws {
        try? fileManager.removeItem(at: videoURL(for: session))
        var sessions = loadSessions()
        sessions.removeAll { $0.id == session.id }
        let data = try JSONEncoder().encode(sessions)
        try data.write(to: sessionsFile)
    }
    
    public func importVideo(from sourceURL: URL, name: String, sport: String) throws -> VideoSession {
        let fileName = "\(UUID().uuidString).mov"
        let destURL = videosDirectory.appendingPathComponent(fileName)
        try fileManager.copyItem(at: sourceURL, to: destURL)
        let session = VideoSession(name: name, sport: sport, videoFileName: fileName)
        try saveSession(session)
        return session
    }
}

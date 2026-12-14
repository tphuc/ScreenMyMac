import AppKit
import Foundation

/// Decides where finished recordings live. Recordings are captured into the app
/// container, then moved to a visible folder: the one the user picked (kept via a
/// security-scoped bookmark so the sandbox allows access next launch), or
/// `~/Movies/ScreenMyMac` which the Movies entitlement covers.
@MainActor
@Observable
final class RecordingStore {
    private static let bookmarkKey = "recordingFolderBookmark"

    private(set) var customFolder: URL?
    private var scopedFolder: URL?

    init() {
        restoreBookmark()
    }

    /// The user's real home folder (the sandbox rewrites NSHomeDirectory to the container).
    private static var realHome: URL {
        if let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    var defaultFolder: URL {
        Self.realHome.appendingPathComponent("Movies/ScreenMyMac", isDirectory: true)
    }

    var folder: URL { customFolder ?? defaultFolder }

    var displayPath: String {
        let path = folder.path
        let home = Self.realHome.path
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }

    /// Scratch location the capture stream writes into while recording.
    func makeTemporaryURL() throws -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ScreenMyMac/Recordings", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("ScreenMyMac-\(Self.stamp.string(from: Date())).mp4")
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Save Recordings Here"
        panel.message = "Choose where ScreenMyMac saves finished recordings."
        panel.directoryURL = Self.realHome.appendingPathComponent("Documents", isDirectory: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
            UserDefaults.standard.set(data, forKey: Self.bookmarkKey)
        } catch {
            return
        }
        releaseScope()
        _ = url.startAccessingSecurityScopedResource()
        scopedFolder = url
        customFolder = url
    }

    func resetFolder() {
        UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
        releaseScope()
        customFolder = nil
    }

    struct SaveResult {
        var url: URL
        var warning: String?
    }

    /// Moves a finished capture into the save folder. Falls back to leaving it in the
    /// app container so a recording is never lost.
    func save(_ temporary: URL) -> SaveResult {
        let fm = FileManager.default
        var targets = [folder]
        if customFolder != nil { targets.append(defaultFolder) }
        var lastError: Error?
        for target in targets {
            do {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                var destination = target.appendingPathComponent(temporary.lastPathComponent)
                var counter = 2
                while fm.fileExists(atPath: destination.path) {
                    let base = temporary.deletingPathExtension().lastPathComponent
                    destination = target.appendingPathComponent("\(base)-\(counter).mp4")
                    counter += 1
                }
                try fm.moveItem(at: temporary, to: destination)
                let warning = target == folder ? nil : "Couldn't write to your chosen folder, so the recording was saved to \(displayPath(of: target))."
                return SaveResult(url: destination, warning: warning)
            } catch {
                lastError = error
            }
        }
        let reason = lastError?.localizedDescription ?? "unknown error"
        return SaveResult(url: temporary, warning: "Couldn't move the recording to \(displayPath). It is still available at \(temporary.path) (\(reason)).")
    }

    private func displayPath(of url: URL) -> String {
        let home = Self.realHome.path
        return url.path.hasPrefix(home) ? "~" + url.path.dropFirst(home.count) : url.path
    }

    private func restoreBookmark() {
        guard let data = UserDefaults.standard.data(forKey: Self.bookmarkKey) else { return }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale) else {
            UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
            return
        }
        guard url.startAccessingSecurityScopedResource() else { return }
        scopedFolder = url
        customFolder = url
        if stale, let fresh = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(fresh, forKey: Self.bookmarkKey)
        }
    }

    private func releaseScope() {
        scopedFolder?.stopAccessingSecurityScopedResource()
        scopedFolder = nil
    }

    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter
    }()
}

import AVFoundation
import AppKit
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit

struct CaptureWindow: Identifiable {
    var id: CGWindowID { window.windowID }
    let window: SCWindow
    var title: String
    var appName: String
    var bundleID: String
    var processID: pid_t
}

@MainActor
@Observable
final class WindowRecorder: NSObject, SCStreamDelegate, SCRecordingOutputDelegate, SCContentSharingPickerObserver {
    var windows: [CaptureWindow] = []
    var previews: [CGWindowID: NSImage] = [:]
    var isLoading = false
    var captureAccess: ScreenCaptureAccess = CGPreflightScreenCaptureAccess() ? .ready : .denied
    var isRecording = false
    var isBusy = false
    var elapsed: TimeInterval = 0
    var targetName = ""
    var errorMessage: String?
    var countdown: Int?
    var savedURL: URL?
    let store = RecordingStore()

    private var stream: SCStream?
    private var recordingOutput: SCRecordingOutput?
    private var outputURL: URL?
    private var clockTask: Task<Void, Never>?
    private var countdownTask: Task<Void, Never>?
    private var didInstallPicker = false
    private var finishWaiter: CheckedContinuation<Void, Never>?
    private var didFinishFile = false
    private var previewGeneration = 0
    private var sawDeniedThisLaunch = !CGPreflightScreenCaptureAccess()

    var needsPermission: Bool { captureAccess != .ready }

    enum ScreenCaptureAccess: Equatable {
        case denied
        case grantedNeedsRelaunch
        case ready
    }

    /// `force` also asks ScreenCaptureKit when the quick permission check says no, which is
    /// what "Check Again" does. Automatic refreshes skip that so macOS isn't prompted repeatedly.
    func refresh(force: Bool = false) async {
        guard !isRecording else { return }
        previewGeneration += 1
        let generation = previewGeneration
        isLoading = true
        defer { isLoading = false }

        captureAccess = currentAccess()
        guard captureAccess == .ready else {
            windows = []
            previews = [:]
            return
        }

        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            let ignored: Set<String> = [
                Bundle.main.bundleIdentifier ?? "",
                "com.apple.dock",
                "com.apple.WindowManager",
                "com.apple.controlcenter",
                "com.apple.notificationcenterui",
                "com.apple.systemuiserver"
            ]
            windows = content.windows.compactMap { window in
                guard window.isOnScreen, window.windowLayer == 0 else { return nil }
                guard window.frame.width >= 80, window.frame.height >= 80 else { return nil }
                guard let owner = window.owningApplication else { return nil }
                guard !ignored.contains(owner.bundleIdentifier) else { return nil }
                let title = window.title?.trimmingCharacters(in: .whitespacesAndNewlines)
                let visibleTitle = (title?.isEmpty == false) ? title! : "Untitled window"
                return CaptureWindow(
                    window: window,
                    title: visibleTitle,
                    appName: owner.applicationName,
                    bundleID: owner.bundleIdentifier,
                    processID: owner.processID
                )
            }
            .sorted {
                if $0.appName == $1.appName { return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
                return $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending
            }
            captureAccess = .ready
            errorMessage = nil
            let visible = Set(windows.map(\.id))
            previews = previews.filter { visible.contains($0.key) }
            let snapshot = windows
            isLoading = false
            await loadPreviews(snapshot, generation: generation)
        } catch {
            captureAccess = currentAccess()
            if isUserDeclined(error) {
                sawDeniedThisLaunch = true
                captureAccess = .denied
            } else if captureAccess == .ready {
                errorMessage = error.localizedDescription
            }
            windows = []
            previews = [:]
        }
    }

    private func currentAccess() -> ScreenCaptureAccess {
        if CGPreflightScreenCaptureAccess() {
            return sawDeniedThisLaunch ? .grantedNeedsRelaunch : .ready
        }
        sawDeniedThisLaunch = true
        return .denied
    }

    private func isUserDeclined(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == SCStreamErrorDomain
            && nsError.code == SCStreamError.Code.userDeclined.rawValue
    }

    private func loadPreviews(_ items: [CaptureWindow], generation: Int) async {
        let limit = 3
        var nextIndex = 0
        await withTaskGroup(of: (CGWindowID, NSImage?).self) { group in
            func enqueue() {
                guard nextIndex < items.count else { return }
                let item = items[nextIndex]
                nextIndex += 1
                group.addTask { @MainActor in
                    let image = try? await Self.previewImage(for: item.window)
                    return (item.id, image)
                }
            }
            for _ in 0..<limit { enqueue() }
            while let (id, image) = await group.next() {
                if generation == previewGeneration, let image {
                    previews[id] = image
                }
                enqueue()
            }
        }
    }

    private static func previewImage(for window: SCWindow) async throws -> NSImage {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let configuration = SCStreamConfiguration()
        let longest = max(window.frame.width, window.frame.height, 1)
        let fit = min(1, 640 / longest)
        let pixelScale: CGFloat = 2
        let width = max(2, Int((window.frame.width * pixelScale * fit).rounded()) / 2 * 2)
        let height = max(2, Int((window.frame.height * pixelScale * fit).rounded()) / 2 * 2)
        configuration.width = width
        configuration.height = height
        configuration.scalesToFit = true
        configuration.preservesAspectRatio = true
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        configuration.captureResolution = .nominal
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        return NSImage(cgImage: image, size: NSSize(width: window.frame.width, height: window.frame.height))
    }

    func requestPermission() {
        let granted = CGRequestScreenCaptureAccess()
        captureAccess = currentAccess()
        if granted || captureAccess != .denied { return }
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func relaunch() {
        let url = Bundle.main.bundleURL
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }

    func presentSystemPicker() {
        let picker = SCContentSharingPicker.shared
        if !didInstallPicker {
            picker.add(self)
            didInstallPicker = true
        }
        var configuration = SCContentSharingPickerConfiguration()
        configuration.allowedPickerModes = .singleWindow
        if let bundleID = Bundle.main.bundleIdentifier {
            configuration.excludedBundleIDs = [bundleID]
        }
        picker.defaultConfiguration = configuration
        picker.isActive = true
        picker.present(using: .window)
    }

    func beginCountdown(window: CaptureWindow) {
        let filter = SCContentFilter(desktopIndependentWindow: window.window)
        beginCountdown(filter: filter, title: "\(window.appName) — \(window.title)")
    }

    func beginCountdown(filter: SCContentFilter, title: String) {
        guard !isRecording, countdown == nil else { return }
        countdownTask?.cancel()
        countdownTask = Task {
            for tick in [3, 2, 1] {
                countdown = tick
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            countdown = nil
            await record(filter: filter, title: title)
        }
    }

    func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        countdown = nil
    }

    func record(filter: SCContentFilter, title: String) async {
        guard !isRecording, !isBusy else { return }
        errorMessage = nil
        isBusy = true
        defer { isBusy = false }

        do {
            let url = try store.makeTemporaryURL()
            let configuration = streamConfiguration(for: filter)
            let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
            let outputConfiguration = SCRecordingOutputConfiguration()
            outputConfiguration.outputURL = url
            outputConfiguration.outputFileType = .mp4
            outputConfiguration.videoCodecType = .h264
            let output = SCRecordingOutput(configuration: outputConfiguration, delegate: self)
            try stream.addRecordingOutput(output)
            self.stream = stream
            self.recordingOutput = output
            self.outputURL = url
            self.targetName = title
            try await stream.startCapture()
            elapsed = 0
            isRecording = true
            startClock()
        } catch {
            captureAccess = currentAccess()
            if captureAccess != .ready {
                errorMessage = captureAccess == .grantedNeedsRelaunch
                    ? "Screen Recording is on. Restart ScreenMyMac so capture can start."
                    : "Screen Recording isn't allowed for ScreenMyMac yet. Turn it on in System Settings, then restart ScreenMyMac."
            } else {
                errorMessage = error.localizedDescription
            }
            clearCapture()
        }
    }

    func stop() async -> URL? {
        guard let stream else { return nil }
        clockTask?.cancel()
        clockTask = nil
        isBusy = true
        defer { isBusy = false }
        let url = outputURL
        didFinishFile = false
        do {
            try await stream.stopCapture()
        } catch {
            errorMessage = error.localizedDescription
        }
        await waitForFileFinalized()
        isRecording = false
        clearCapture()

        guard let url, FileManager.default.fileExists(atPath: url.path) else {
            if errorMessage == nil {
                errorMessage = "The recording file was not created."
            }
            return nil
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
        guard size > 1000 else {
            errorMessage = "That recording was too short to open."
            return nil
        }
        let result = store.save(url)
        savedURL = result.url
        if let warning = result.warning { errorMessage = warning }
        return result.url
    }

    nonisolated func stream(_ stream: SCStream, didStopWith error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in
            guard self.isRecording else { return }
            self.errorMessage = message
            self.isRecording = false
            self.clockTask?.cancel()
            self.clearCapture()
        }
    }

    /// The mp4 isn't playable until the recording output has written its trailer.
    private func waitForFileFinalized() async {
        if didFinishFile { return }
        await withCheckedContinuation { continuation in
            finishWaiter = continuation
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(5))
                self.resumeFinishWaiter()
            }
        }
    }

    private func resumeFinishWaiter() {
        didFinishFile = true
        finishWaiter?.resume()
        finishWaiter = nil
    }

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in self.resumeFinishWaiter() }
    }

    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in
            self.errorMessage = message
        }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {}

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        let window = filter.includedWindows.first
        let appName = window?.owningApplication?.applicationName ?? "Window"
        let title = window?.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = if let title, !title.isEmpty {
            "\(appName) — \(title)"
        } else {
            appName
        }
        Task { @MainActor in
            self.beginCountdown(filter: filter, title: label)
        }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in
            self.errorMessage = message
        }
    }

    private func startClock() {
        clockTask?.cancel()
        let started = Date()
        clockTask = Task { @MainActor in
            while !Task.isCancelled {
                let sample = self.recordingOutput?.recordedDuration.seconds ?? 0
                if sample.isFinite, sample > 0 {
                    self.elapsed = sample
                } else {
                    self.elapsed = Date().timeIntervalSince(started)
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private func clearCapture() {
        stream = nil
        recordingOutput = nil
        outputURL = nil
    }

    private func streamConfiguration(for filter: SCContentFilter) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale == 0 ? 2 : filter.pointPixelScale)
        var width = Int((filter.contentRect.width * scale).rounded())
        var height = Int((filter.contentRect.height * scale).rounded())
        if width < 2 || height < 2 {
            width = 1920
            height = 1080
        }
        let maxEdge = 2560
        if width > maxEdge || height > maxEdge {
            let factor = min(Double(maxEdge) / Double(width), Double(maxEdge) / Double(height))
            width = Int((Double(width) * factor).rounded())
            height = Int((Double(height) * factor).rounded())
        }
        configuration.width = max(2, width - width % 2)
        configuration.height = max(2, height - height % 2)
        configuration.scalesToFit = true
        configuration.preservesAspectRatio = true
        configuration.showsCursor = true
        configuration.showMouseClicks = true
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        configuration.queueDepth = 6
        return configuration
    }
}

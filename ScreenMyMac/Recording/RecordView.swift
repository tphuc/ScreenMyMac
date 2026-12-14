import AppKit
import ScreenCaptureKit
import SwiftUI

struct RecordView: View {
    @Environment(AppModel.self) private var appModel
    @State private var selectedID: CGWindowID?

    private var recorder: WindowRecorder { appModel.recorder }

    var body: some View {
        @Bindable var recorder = recorder
        ZStack {
            VStack(spacing: 0) {
                if !showsPermission {
                    header
                    Divider()
                }
                content
            }
            .toolbar {
                ToolbarItemGroup {
                    Button("Refresh", systemImage: "arrow.clockwise") {
                        Task { await recorder.refresh() }
                    }
                    .disabled(recorder.isRecording || recorder.countdown != nil)
                    Button("System Picker", systemImage: "macwindow.badge.plus") {
                        recorder.presentSystemPicker()
                    }
                    .disabled(recorder.isRecording || recorder.countdown != nil || recorder.isBusy)
                    .help("Choose a window with the system picker, the same style as the screenshot toolbar.")
                }
            }

            if let countdown = recorder.countdown {
                countdownOverlay(countdown)
            }
        }
        .safeAreaInset(edge: .bottom) { controlBar }
        .task {
            await recorder.refresh()
        }
        .task(id: showsPermission) {
            // While the permission screen is up, notice the toggle without a button press.
            guard showsPermission else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.5))
                if CGPreflightScreenCaptureAccess() { await recorder.refresh() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if recorder.needsPermission { Task { await recorder.refresh() } }
        }
        .alert("Can't record", isPresented: Binding(
            get: { recorder.errorMessage != nil },
            set: { if !$0 { recorder.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { recorder.errorMessage = nil }
        } message: {
            Text(recorder.errorMessage ?? "")
        }
    }

    private var header: some View {
        Text("Select a window. Its live preview is captured from that window, the same way the screenshot tool shows windows.")
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 8)
    }

    private var showsPermission: Bool { recorder.needsPermission && recorder.windows.isEmpty }

    @ViewBuilder
    private var content: some View {
        if showsPermission {
            permissionState
        } else if recorder.windows.isEmpty {
            emptyState
        } else {
            windowList
        }
    }

    private var windowList: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 240, maximum: 340), spacing: 16)],
                spacing: 16
            ) {
                ForEach(recorder.windows) { item in
                    WindowPreviewCard(
                        item: item,
                        preview: recorder.previews[item.id],
                        icon: icon(for: item),
                        isSelected: selectedID == item.id
                    )
                    .onTapGesture { selectedID = item.id }
                    .onTapGesture(count: 2) {
                        selectedID = item.id
                        recorder.beginCountdown(window: item)
                    }
                }
            }
            .padding(20)
        }
        .disabled(recorder.isRecording || recorder.countdown != nil)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No windows yet", systemImage: recorder.isLoading ? "hourglass" : "macwindow")
        } description: {
            Text(recorder.isLoading ? "Looking for on-screen windows." : "Open the app you want to record, then refresh.")
        } actions: {
            Button("Refresh") { Task { await recorder.refresh() } }
        }
    }

    private var permissionState: some View {
        let needsRelaunch = recorder.captureAccess == .grantedNeedsRelaunch
        return VStack(spacing: 22) {
            Image(systemName: needsRelaunch ? "arrow.clockwise" : "record.circle")
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 68, height: 68)
                .background(
                    LinearGradient(
                        colors: needsRelaunch ? [.blue, .blue.opacity(0.7)] : [.red, .red.opacity(0.7)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    in: RoundedRectangle(cornerRadius: 17, style: .continuous)
                )
                .shadow(color: (needsRelaunch ? Color.blue : Color.red).opacity(0.3), radius: 14, y: 6)

            VStack(spacing: 6) {
                Text(needsRelaunch ? "Restart to start capturing" : "Allow Screen Recording")
                    .font(.title2.weight(.semibold))
                Text(needsRelaunch
                     ? "Screen Recording is on. macOS only applies that permission after ScreenMyMac launches again."
                     : "ScreenMyMac needs permission to capture the window you choose.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }

            if !needsRelaunch {
                VStack(alignment: .leading, spacing: 12) {
                    permissionStep(1, "Open Privacy & Security → Screen Recording")
                    permissionStep(2, "Turn on ScreenMyMac, not an older ScreenX copy")
                    permissionStep(3, "Come back and choose Restart ScreenMyMac")
                }
                .padding(16)
                .frame(maxWidth: 380, alignment: .leading)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            HStack(spacing: 10) {
                if needsRelaunch {
                    Button("Restart ScreenMyMac") { recorder.relaunch() }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("Open System Settings") { recorder.requestPermission() }
                        .buttonStyle(.borderedProminent)
                    Button("Restart ScreenMyMac") { recorder.relaunch() }
                        .buttonStyle(.bordered)
                }
                Button("Check Again") { Task { await recorder.refresh(force: true) } }
                    .buttonStyle(.borderless)
            }
            .controlSize(.large)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func permissionStep(_ number: Int, _ text: String) -> some View {
        HStack(spacing: 12) {
            Text("\(number)")
                .font(.caption.weight(.bold))
                .frame(width: 22, height: 22)
                .background(Color.accentColor.opacity(0.2), in: Circle())
            Text(text)
        }
    }

    private var controlBar: some View {
        HStack(spacing: 14) {
            if recorder.isRecording {
                Button {
                    Task { await appModel.finishRecording() }
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(recorder.isBusy && !recorder.isRecording)

                Circle()
                    .fill(.red)
                    .frame(width: 8, height: 8)
                Text(formatTime(recorder.elapsed))
                    .monospacedDigit()
                    .font(.headline)
                Text(recorder.targetName)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                Button {
                    guard let item = recorder.windows.first(where: { $0.id == selectedID }) else { return }
                    recorder.beginCountdown(window: item)
                } label: {
                    Label("Record", systemImage: "record.circle")
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(selectedID == nil || recorder.countdown != nil || recorder.isBusy)
                .keyboardShortcut(.return, modifiers: [])

                Text(selectedID == nil ? "Select a window to record." : "Recording starts after a short countdown.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !recorder.isRecording {
                saveLocation
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private var saveLocation: some View {
        HStack(spacing: 6) {
            Image(systemName: "folder")
                .foregroundStyle(.secondary)
            Text(recorder.store.displayPath)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Button("Change…") { recorder.store.chooseFolder() }
                .controlSize(.small)
            if recorder.store.customFolder != nil {
                Button("Reset") { recorder.store.resetFolder() }
                    .controlSize(.small)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .help("Where finished recordings are saved")
    }

    private func countdownOverlay(_ value: Int) -> some View {
        ZStack {
            Color.black.opacity(0.35)
            VStack(spacing: 16) {
                Text("\(value)")
                    .font(.system(size: 88, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text("Switch to the window you want to record")
                    .font(.title3)
                Button("Cancel") { recorder.cancelCountdown() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(36)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .ignoresSafeArea()
    }

    private func icon(for item: CaptureWindow) -> NSImage {
        if let icon = NSRunningApplication(processIdentifier: item.processID)?.icon {
            return icon
        }
        return NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil) ?? NSImage()
    }
}

private struct WindowPreviewCard: View {
    var item: CaptureWindow
    var preview: NSImage?
    var icon: NSImage
    var isSelected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                Color.black
                if let preview {
                    Image(nsImage: preview)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .frame(height: 150)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            HStack(spacing: 8) {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 16, height: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                    Text(item.appName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: isSelected ? 2 : 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

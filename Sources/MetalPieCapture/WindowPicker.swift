import AppKit
import MetalPieCore
import ScreenCaptureKit

/// The filter returned by macOS is the authorization. Never rebuild it from a window ID.
/// ScreenCaptureKit filters are only read after delivery to the observer.
public struct WindowSelection: @unchecked Sendable {
    let filter: SCContentFilter
    public let window: WindowDescriptor

    init(filter: SCContentFilter) throws {
        guard filter.style == .window, filter.includedWindows.count == 1,
              let selected = filter.includedWindows.first,
              var descriptor = WindowEnumerator.windowDescriptor(for: selected.windowID),
              descriptor.pid == selected.owningApplication?.processID
        else {
            throw EngineError.targetWindowNotCapturable("Choose a single available window.")
        }
        descriptor.title = selected.title ?? descriptor.title
        self.window = descriptor
        self.filter = filter
    }
}

@MainActor
public final class WindowPicker: NSObject, SCContentSharingPickerObserver {
    private var pending: CheckedContinuation<WindowSelection?, Error>?

    public func choose(excluding windowIDs: [CGWindowID] = []) async throws -> WindowSelection? {
        guard pending == nil else { return nil }
        let picker = SCContentSharingPicker.shared
        var configuration = SCContentSharingPickerConfiguration()
        configuration.allowedPickerModes = [.singleWindow]
        configuration.excludedWindowIDs = windowIDs.map(Int.init)
        configuration.allowsChangingSelectedContent = false
        if let id = Bundle.main.bundleIdentifier {
            configuration.excludedBundleIDs = [id]
        }
        picker.defaultConfiguration = configuration
        return try await withCheckedThrowingContinuation { continuation in
            pending = continuation
            picker.add(self)
            picker.isActive = true
            picker.present(using: .window)
        }
    }

    public func endSession() {
        finish(.success(nil))
        SCContentSharingPicker.shared.isActive = false
    }

    private func finish(_ result: Result<WindowSelection?, Error>) {
        guard let pending else { return }
        self.pending = nil
        SCContentSharingPicker.shared.remove(self)
        pending.resume(with: result)
    }

    nonisolated public func contentSharingPicker(
        _ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?
    ) {
        guard stream == nil else { return }
        let selection = Result<WindowSelection?, Error> { try WindowSelection(filter: filter) }
        Task { @MainActor in self.finish(selection) }
    }

    nonisolated public func contentSharingPicker(
        _ picker: SCContentSharingPicker, didCancelFor stream: SCStream?
    ) {
        guard stream == nil else { return }
        Task { @MainActor in self.finish(.success(nil)) }
    }

    nonisolated public func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor in self.finish(.failure(error)) }
    }
}

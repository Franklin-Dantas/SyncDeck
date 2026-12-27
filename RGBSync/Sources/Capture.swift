import Foundation
import ScreenCaptureKit

/// Streams a downscaled copy of the main display and keeps only the newest frame. Frames never leave memory.
final class ScreenCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    private let lock = NSLock()
    private var latest: Frame?
    private var stream: SCStream?
    private var running = false
    private let queue = DispatchQueue(label: "rgbsync.capture")

    private static let width = 640

    var frame: Frame? { lock.withLock { latest } }

    func start() {
        running = true
        Task { await open() }
    }

    func stop() {
        running = false
        stream?.stopCapture { _ in }
        stream = nil
        lock.withLock { latest = nil }
    }

    private func open() async {
        do {
            let content = try await SCShareableContent.current
            guard running, let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) else { return retry() }
            let config = SCStreamConfiguration()
            config.width = Self.width
            config.height = Self.width * display.height / display.width
            config.pixelFormat = kCVPixelFormatType_32BGRA
            config.colorSpaceName = CGColorSpace.sRGB
            config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
            config.showsCursor = false
            let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: config, delegate: self)
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            try await stream.startCapture()
            guard running else { return try await stream.stopCapture() }
            self.stream = stream
        } catch { retry() }
    }

    private func retry() {
        queue.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, running else { return }
            Task { await self.open() }
        }
    }

    // Fires on display sleep, lock or resolution changes.
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        self.stream = nil
        if running { retry() }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard let pixels = sample.imageBuffer else { return }
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixels) else { return }
        let stride = CVPixelBufferGetBytesPerRow(pixels), height = CVPixelBufferGetHeight(pixels)
        let data = [UInt8](UnsafeRawBufferPointer(start: base, count: stride * height))
        let frame = Frame(width: CVPixelBufferGetWidth(pixels), height: height, stride: stride, data: data)
        lock.withLock { if running { latest = frame } }
    }
}

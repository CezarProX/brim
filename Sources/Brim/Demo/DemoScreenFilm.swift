import AVFoundation
import AppKit
import ScreenCaptureKit

/// Films the real screen around the island (what the window server actually shows, glass included) into
/// a movie, so a transition can be checked frame by frame. Uses the app's own Screen Recording access.
@MainActor
final class DemoScreenFilm: NSObject, SCStreamOutput {
  static let shared = DemoScreenFilm()
  private var stream: SCStream?
  nonisolated(unsafe) private var writer: AVAssetWriter?
  nonisolated(unsafe) private var input: AVAssetWriterInput?
  private let queue = DispatchQueue(label: "Brim.DemoScreenFilm")
  nonisolated(unsafe) private var started = false

  /// Records `seconds` of the top-centre of the screen with the camera housing (or the main screen).
  func record(seconds: Double, to url: URL) {
    guard stream == nil else { return }
    Task { @MainActor in
      do {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main ?? NSScreen.screens[0]
        let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        guard let display = content.displays.first(where: { $0.displayID == id }) ?? content.displays.first else { return }
        let region = CGSize(width: min(1000, CGFloat(display.width)), height: min(620, CGFloat(display.height)))
        let scale = screen.backingScaleFactor
        let config = SCStreamConfiguration()
        config.sourceRect = CGRect(x: (CGFloat(display.width) - region.width) / 2, y: 0, width: region.width, height: region.height)
        config.width = Int(region.width * scale)
        config.height = Int(region.height * scale)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 120)
        config.showsCursor = false
        config.queueDepth = 8
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
          AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: config.width, AVVideoHeightKey: config.height,
          AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 40_000_000, AVVideoExpectedSourceFrameRateKey: 120],
        ])
        input.expectsMediaDataInRealTime = true
        writer.add(input)
        self.writer = writer
        self.input = input
        started = false
        let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: config, delegate: nil)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        self.stream = stream
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        try? await stream.stopCapture()
        self.stream = nil
        input.markAsFinished()
        await writer.finishWriting()
        self.writer = nil
        self.input = nil
      } catch {
        try? "FAILED \(error)".write(to: url.appendingPathExtension("txt"), atomically: true, encoding: .utf8)
        stream = nil
      }
    }
  }

  nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
    guard type == .screen, buffer.isValid,
      let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
      let raw = attachments.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete
    else { return }
    // Appended on the capture queue, so a busy main thread in the app cannot hide dropped frames.
    guard let writer, let input else { return }
    if !started {
      guard writer.startWriting() else { return }
      writer.startSession(atSourceTime: CMSampleBufferGetPresentationTimeStamp(buffer))
      started = true
    }
    if input.isReadyForMoreMediaData { input.append(buffer) }
  }
}

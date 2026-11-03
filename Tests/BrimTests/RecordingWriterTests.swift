import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import Testing

@testable import Brim

/// The raw recording file: written in fragments, so a recording cut off part-way still plays.
@MainActor
@Suite("Recording · writer", .serialized)
struct RecordingWriterTests {
    private func frame(at seconds: Double, size: Int = 128) throws -> CMSampleBuffer {
        var pixels: CVPixelBuffer?
        CVPixelBufferCreate(nil, size, size, kCVPixelFormatType_32BGRA, nil, &pixels)
        let buffer = try #require(pixels)
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
                                        presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: 600),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: buffer, formatDescription: try #require(format),
                                                 sampleTiming: &timing, sampleBufferOut: &sample)
        return try #require(sample)
    }

    /// Appends `seconds` of 30 fps video, pacing so the encoder keeps up.
    private func record(_ writer: RecordingWriter, from start: Double, seconds: Double) async throws {
        for index in 0..<Int(seconds * 30) {
            writer.appendVideo(try frame(at: start + Double(index) / 30))
            try await Task.sleep(nanoseconds: 2_000_000)
        }
    }

    private func url() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("QS-Writer-\(UUID().uuidString).mov")
    }

    @Test func finishedRecordingPlaysInFull() async throws {
        let file = url()
        defer { try? FileManager.default.removeItem(at: file) }
        let writer = try RecordingWriter(url: file, pixelSize: CGSize(width: 128, height: 128), fps: 30,
                                         systemAudio: false, microphone: false)
        try await record(writer, from: 1000, seconds: 7)
        let (duration, _) = try await writer.finish(at: 1007)
        #expect(abs(duration - 7) < 0.2)
        let metadata = try #require(await StudioWindowController.metadata(forVideoAt: file))
        #expect(abs(metadata.duration - 7) < 0.2)
    }

    /// Never finished (a crash, a failed disk): what reached the disk up to the last fragment plays.
    @Test func unfinishedRecordingKeepsWhatWasWritten() async throws {
        let file = url()
        defer { try? FileManager.default.removeItem(at: file) }
        let writer = try RecordingWriter(url: file, pixelSize: CGSize(width: 128, height: 128), fps: 30,
                                         systemAudio: false, microphone: false)
        try await record(writer, from: 2000, seconds: 12)
        try await Task.sleep(nanoseconds: 300_000_000)
        let metadata = try #require(await StudioWindowController.metadata(forVideoAt: file))
        #expect(metadata.duration >= RecordingWriter.fragmentInterval.seconds - 0.5)
        writer.cancel()
    }

    /// What a crash or a failed write leaves on disk (the bytes as they stand, never finalized)
    /// reads to its last frame, exports like a finished recording, and gets its project back.
    @Test func unfinalizedRecordingPlaysToTheEndExportsAndIsRecovered() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("QS-Writer-\(UUID().uuidString)", isDirectory: true)
        let live = url()
        let exported = FileManager.default.temporaryDirectory.appendingPathComponent("QS-Writer-\(UUID().uuidString).mp4")
        defer { [root, live, exported].forEach { try? FileManager.default.removeItem(at: $0) } }
        let project = try RecordingProject.create(in: root)
        let crashed = project.videoURL
        let writer = try RecordingWriter(url: live, pixelSize: CGSize(width: 128, height: 128), fps: 30,
                                         systemAudio: false, microphone: false)
        try await record(writer, from: 3000, seconds: 12)
        try await Task.sleep(nanoseconds: 300_000_000)
        try FileManager.default.copyItem(at: live, to: crashed)
        writer.cancel()

        let metadata = try #require(await StudioWindowController.metadata(forVideoAt: crashed))
        #expect(metadata.duration >= 2 * RecordingWriter.fragmentInterval.seconds - 0.5)
        // Every frame up to the reported end decodes.
        let asset = AVURLAsset(url: crashed)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        #expect(reader.startReading())
        var frames = 0
        var last = CMTime.zero
        while let sample = output.copyNextSampleBuffer() {
            frames += 1
            last = CMSampleBufferGetPresentationTimeStamp(sample)
        }
        #expect(reader.status == .completed)
        #expect(abs(last.seconds + 1.0 / 30 - metadata.duration) < 0.1)
        #expect(abs(Double(frames) - metadata.duration * 30) <= 2)

        var settings = ExportSettings()
        settings.resolution = .p480
        settings.fps = 30
        let inputs = StudioRenderInputs(edit: StudioEdit(sourceDuration: metadata.duration), metadata: metadata, track: .empty)
        try await StudioExporter().export(asset: asset, inputs: inputs, settings: settings, to: exported) { _ in }
        #expect(abs(try await AVURLAsset(url: exported).load(.duration).seconds - metadata.duration) < 0.2)

        // The next launch lists it again, as long as what plays.
        let swept = await RecordingCleanup.sweep(root: root, referenced: [], now: Date().addingTimeInterval(120),
                                                 probe: { await StudioWindowController.metadata(forVideoAt: $0) },
                                                 trash: { _ in Issue.record("a playable recording was trashed") })
        #expect(swept.recovered.map(\.lastPathComponent) == [project.folder.lastPathComponent])
        #expect(abs(try project.loadMetadata().duration - metadata.duration) < 0.01)
        #expect(try StudioModel(project: project).metadata.duration == project.loadMetadata().duration)
    }

    /// Cancelling a writer throws its file away: never do it to a recording that may still play.
    @Test func cancellingDeletesTheFile() async throws {
        let file = url()
        defer { try? FileManager.default.removeItem(at: file) }
        let writer = try RecordingWriter(url: file, pixelSize: CGSize(width: 128, height: 128), fps: 30,
                                         systemAudio: false, microphone: false)
        try await record(writer, from: 4000, seconds: 6)
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(FileManager.default.fileExists(atPath: file.path))
        writer.cancel()
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
}

/// GIF export streams frames to disk; the file must still read as a normal looping animation.
@Suite("Recording · GIF stream")
struct GIFStreamWriterTests {
    private func frame(red: CGFloat) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue))
        context.setFillColor(CGColor(red: red, green: 0.4, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        return try #require(context.makeImage())
    }

    @Test func writesALoopingAnimationFrameByFrame() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("QS-GIF-\(UUID().uuidString).gif")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try GIFStreamWriter(url: url, width: 64, height: 48, fps: 15)
        for index in 0..<30 { try writer.add(try frame(red: CGFloat(index) / 30)) }
        try writer.finish()

        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        #expect(CGImageSourceGetCount(source) == 30)
        let file = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
        let loop = (file?[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFLoopCount] as? Int
        #expect(loop == 0)
        let total = (0..<30).reduce(0.0) { sum, index in
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            return sum + ((gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? 0)
        }
        #expect(abs(total - 2) < 0.011)
        let last = try #require(CGImageSourceCreateImageAtIndex(source, 29, nil))
        #expect(last.width == 64 && last.height == 48)
    }

    @Test func delaysAddUpToTheFrameRate() {
        #expect((0..<15).map { Int(GIFStreamWriter.delay(frame: $0, fps: 15)) }.reduce(0, +) == 100)
        #expect((0..<24).map { Int(GIFStreamWriter.delay(frame: $0, fps: 24)) }.reduce(0, +) == 100)
        #expect(GIFStreamWriter.delay(frame: 0, fps: 10) == 10)
    }

    @Test func cancelRemovesThePartialFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("QS-GIF-\(UUID().uuidString).gif")
        let writer = try GIFStreamWriter(url: url, width: 64, height: 48, fps: 10)
        try writer.add(try frame(red: 0.5))
        writer.cancel()
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }
}

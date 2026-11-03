import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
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
}

// GIFStreamWriter.swift
// Brim
//
// Writes an animated GIF to disk one frame at a time. ImageIO's animated GIF destination keeps
// every frame until `CGImageDestinationFinalize` and then decodes them all at once (about 6 MB
// per 720p frame at its peak: 900 frames of a 60 s GIF is several GB). Here ImageIO still does the
// colour quantisation and LZW of each frame, as a one-frame GIF; this file only moves that frame's
// image block, with its palette as a local colour table, into the open file. Memory stays flat.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

final class GIFStreamWriter {
    enum WriterError: Error {
        case cannotCreate
        case encodeFailed
        case malformedFrame
    }

    private let url: URL
    private let handle: FileHandle
    private let fps: Int
    private var frameIndex = 0

    /// Opens `url` and writes the header: `width` x `height`, looping forever.
    init(url: URL, width: Int, height: Int, fps: Int) throws {
        self.url = url
        self.fps = max(1, fps)
        guard FileManager.default.createFile(atPath: url.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: url) else { throw WriterError.cannotCreate }
        self.handle = handle
        var header = Data("GIF89a".utf8)
        header.appendLittleEndian(UInt16(clamping: width))
        header.appendLittleEndian(UInt16(clamping: height))
        // No global colour table (each frame carries its own), 8-bit colour resolution.
        header.append(contentsOf: [0x70, 0x00, 0x00])
        // NETSCAPE2.0 application extension: loop count 0 = forever.
        header.append(contentsOf: [0x21, 0xFF, 0x0B])
        header.append(Data("NETSCAPE2.0".utf8))
        header.append(contentsOf: [0x03, 0x01, 0x00, 0x00, 0x00])
        try handle.write(contentsOf: header)
    }

    func add(_ image: CGImage) throws {
        let frame = try Self.imageBlock(of: Self.encodeSingleFrame(image))
        var block = Data()
        // Graphics control extension: "do not dispose", this frame's delay, no transparency.
        block.append(contentsOf: [0x21, 0xF9, 0x04, 0x04])
        block.appendLittleEndian(Self.delay(frame: frameIndex, fps: fps))
        block.append(contentsOf: [0x00, 0x00])
        block.append(frame)
        try handle.write(contentsOf: block)
        frameIndex += 1
    }

    func finish() throws {
        try handle.write(contentsOf: Data([0x3B]))
        try handle.close()
    }

    /// Closes and removes the half-written file.
    func cancel() {
        try? handle.close()
        try? FileManager.default.removeItem(at: url)
    }

    /// Centiseconds for frame `frame`, spread so the total matches the frame rate exactly
    /// (15 fps is 7, 7, 6, ... rather than 7 every time).
    static func delay(frame: Int, fps: Int) -> UInt16 {
        let rate = Double(max(1, fps))
        let start = (Double(frame) * 100 / rate).rounded()
        let end = (Double(frame + 1) * 100 / rate).rounded()
        return UInt16(clamping: max(2, Int(end - start)))
    }

    private static func encodeSingleFrame(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, 1, nil)
        else { throw WriterError.encodeFailed }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw WriterError.encodeFailed }
        return data as Data
    }

    /// The image descriptor, colour table and LZW data of a one-frame GIF, rewritten so the
    /// palette travels as a local colour table.
    static func imageBlock(of gif: Data) throws -> Data {
        let bytes = [UInt8](gif)
        guard bytes.count > 13, bytes.starts(with: Array("GIF".utf8)) else { throw WriterError.malformedFrame }
        let screenFlags = bytes[10]
        var index = 13
        var globalTable: ArraySlice<UInt8> = []
        if screenFlags & 0x80 != 0 {
            let length = 3 << (Int(screenFlags & 0x07) + 1)
            guard index + length <= bytes.count else { throw WriterError.malformedFrame }
            globalTable = bytes[index..<index + length]
            index += length
        }
        while index < bytes.count {
            switch bytes[index] {
            case 0x21:
                // An extension (ImageIO's own control block): skipped, ours replaces it.
                index += 2
                try skipSubBlocks(bytes, &index)
            case 0x2C:
                guard index + 10 <= bytes.count else { throw WriterError.malformedFrame }
                let descriptor = bytes[index..<index + 9]
                let flags = bytes[index + 9]
                index += 10
                var table = globalTable
                var sizeBits = screenFlags & 0x07
                if flags & 0x80 != 0 {
                    let length = 3 << (Int(flags & 0x07) + 1)
                    guard index + length <= bytes.count else { throw WriterError.malformedFrame }
                    table = bytes[index..<index + length]
                    index += length
                    sizeBits = flags & 0x07
                }
                guard !table.isEmpty else { throw WriterError.malformedFrame }
                let dataStart = index
                index += 1  // LZW minimum code size
                try skipSubBlocks(bytes, &index)
                var block = Data(descriptor)
                block.append(0x80 | (flags & 0x40) | sizeBits)  // local table, keep interlacing
                block.append(contentsOf: table)
                block.append(contentsOf: bytes[dataStart..<index])
                return block
            default:
                throw WriterError.malformedFrame
            }
        }
        throw WriterError.malformedFrame
    }

    private static func skipSubBlocks(_ bytes: [UInt8], _ index: inout Int) throws {
        while true {
            guard index < bytes.count else { throw WriterError.malformedFrame }
            let length = Int(bytes[index])
            index += 1
            if length == 0 { return }
            index += length
        }
    }
}

private extension Data {
    mutating func appendLittleEndian(_ value: UInt16) {
        append(UInt8(value & 0xFF))
        append(UInt8(value >> 8))
    }
}

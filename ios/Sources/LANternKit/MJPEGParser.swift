import Foundation

/// Splits a byte stream into JPEG frames by their start/end markers. Multipart headers are ignored,
/// so it works whether or not URLSession has already stripped the boundaries.
public struct MJPEGParser {
    private var buffer = Data()
    private let limit: Int

    public init(limit: Int = 8 << 20) { self.limit = limit }

    public mutating func append(_ chunk: Data) -> [Data] {
        buffer.append(chunk)
        var frames: [Data] = []
        while let start = buffer.range(of: Data([0xFF, 0xD8])),
              let end = buffer.range(of: Data([0xFF, 0xD9]), in: start.upperBound..<buffer.endIndex) {
            frames.append(Data(buffer[start.lowerBound..<end.upperBound]))
            buffer = Data(buffer[end.upperBound...])
        }
        if buffer.count > limit { buffer = Data() }
        return frames
    }
}

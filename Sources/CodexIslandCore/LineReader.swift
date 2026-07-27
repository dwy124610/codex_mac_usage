import Foundation

/// Cleaner streaming reader used by TokensCollector file ingest.
enum LineReader {
    static let maxLineBytes = 1_048_576

    static func readNewLines(
        file: URL,
        startOffset: UInt64,
        maxLineBytes: Int = maxLineBytes
    ) throws -> (lines: [Data], newOffset: UInt64) {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let size = handle.seekToEndOfFile()
        var offset = startOffset
        if offset > size { offset = 0 }
        try handle.seek(toOffset: offset)
        var buffer = Data()
        var lines: [Data] = []
        while true {
            let chunk = handle.readData(ofLength: 256 * 1024)
            if chunk.isEmpty { break }
            buffer.append(chunk)
            while let range = buffer.range(of: Data([0x0A])) {
                let line = Data(buffer[..<range.lowerBound])
                buffer.removeSubrange(...range.lowerBound)
                offset += UInt64(line.count + 1)
                if line.count <= maxLineBytes {
                    lines.append(line)
                }
            }
            if buffer.count > maxLineBytes {
                offset += UInt64(buffer.count)
                buffer.removeAll(keepingCapacity: true)
            }
        }
        // Do not consume incomplete trailing line.
        return (lines, offset)
    }
}

import Foundation

// Only the read-only target-info command is exposed in Alpha 1.
struct RCSPFrame {
    let flags: UInt8
    let opcode: UInt8
    let payload: [UInt8]
    static func targetInfo(sequence: UInt8) -> Data {
        Data([0xFE, 0xDC, 0xBA, 0xC4, 0x02, 0x00, 0x05,
              sequence, 0xFF, 0xFF, 0xFF, 0xFF, 0xEF])
    }
}
struct RCSPDecoder {
    private var buffer: [UInt8] = []
    mutating func feed(_ data: Data) -> [RCSPFrame] {
        buffer.append(contentsOf: data)
        var frames: [RCSPFrame] = []
        while buffer.count >= 3 {
            guard Array(buffer.prefix(3)) == [0xFE, 0xDC, 0xBA] else {
                buffer.removeFirst(); continue
            }
            guard buffer.count >= 7 else { break }
            let length = Int(buffer[5]) * 256 + Int(buffer[6])
            guard length <= 4096 else { buffer.removeFirst(); continue }
            let total = length + 8
            guard buffer.count >= total else { break }
            guard buffer[total - 1] == 0xEF else { buffer.removeFirst(); continue }
            frames.append(RCSPFrame(flags: buffer[3], opcode: buffer[4], payload: Array(buffer[7..<(total-1)])))
            buffer.removeFirst(total)
        }
        return frames
    }
}

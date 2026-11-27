import Foundation

/// Newer Messages keeps a message's words only in `attributedBody`, an archived NSAttributedString
/// ("typedstream"). Case pulls the plain text out by hand rather than unarchiving objects from it.
enum MessageText {
    static func plain(fromArchive data: Data) -> String? {
        let bytes = [UInt8](data)
        for marker in ["NSString", "NSMutableString"] {
            guard let end = bytes.firstRange(of: Array(marker.utf8))?.upperBound else { continue }
            // The string follows a "+" type mark a few bytes on, then its length, then UTF-8.
            guard let plus = bytes[end..<min(end + 12, bytes.count)].firstIndex(of: 0x2B) else { continue }
            var index = plus + 1
            guard let length = length(in: bytes, at: &index), index + length <= bytes.count else { continue }
            let text = String(decoding: bytes[index..<index + length], as: UTF8.self)
            return text.isEmpty ? nil : text
        }
        return nil
    }

    /// One byte below 0x80; 0x81 then two bytes; 0x82 then four (little-endian).
    private static func length(in bytes: [UInt8], at index: inout Int) -> Int? {
        guard index < bytes.count else { return nil }
        let first = bytes[index]
        index += 1
        let size = switch first {
        case 0x81: 2
        case 0x82: 4
        default: 0
        }
        if size == 0 { return first < 0x80 ? Int(first) : nil }
        guard index + size <= bytes.count else { return nil }
        let value = bytes[index..<index + size].reversed().reduce(0) { $0 << 8 | Int($1) }
        index += size
        return value
    }
}

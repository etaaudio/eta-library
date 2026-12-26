// A FLAC file's tags, length and cover from its first bytes: two or three reads over the network, where AVFoundation
// needs dozens. Format: RFC 9639. SPDX-License-Identifier: MIT
import Foundation

struct FLACHeader {
    private(set) var tags: [String: String] = [:]   // keys in capitals; of several values the first
    private(set) var seconds = 0.0
    private(set) var picture: Data?
    private(set) var format = SoundFormat()

    /// Nil if it isn't a FLAC file or can't be read. The picture only when asked for, as it is the largest part.
    init?(_ url: URL, picture wanted: Bool = false) {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        func bytes(_ at: Int, _ n: Int) -> Data? {
            var d = Data(count: n)
            let got = d.withUnsafeMutableBytes { pread(fd, $0.baseAddress, n, off_t(at)) }
            return got > 0 ? d.prefix(got) : nil
        }
        guard let start = bytes(0, 32 << 10), start.starts(with: Array("fLaC".utf8)) else { return nil }
        func part(_ at: Int, _ n: Int) -> Data? {   // from what was read already, where possible
            if at + n <= start.count { return Data(start[at..<at + n]) }
            guard let d = bytes(at, n), d.count == n else { return nil }
            return Data(d)
        }
        var at = 4, last = false
        while !last {
            guard let h = part(at, 4) else { return nil }   // cut short, or the NAS went off: not a song without tags
            let kind = h[0] & 127, size = Int(h[1]) << 16 | Int(h[2]) << 8 | Int(h[3])
            last = h[0] >= 128
            switch kind {
            case 0:
                guard size >= 34, let b = part(at + 4, 34) else { return nil }
                format = .flac(b)
                let samples = (14...17).reduce(Int(b[13] & 15)) { $0 << 8 | Int(b[$1]) }
                if format.rate > 0 { seconds = Double(samples) / Double(format.rate) }
            case 4:
                guard let b = part(at + 4, size) else { return nil }
                read(tags: b)
            case 6 where wanted:
                if let b = part(at + 4, size), let p = Self.picture(b), picture == nil || p.front { picture = p.data }
            default: break
            }
            at += 4 + size
        }
    }

    private mutating func read(tags b: Data) {
        var at = 0
        func text() -> String? {
            guard at + 4 <= b.count else { return nil }
            let n = (0..<4).reduce(0) { $0 | Int(b[at + $1]) << (8 * $1) }
            guard n <= b.count - at - 4 else { return nil }
            defer { at += 4 + n }
            return String(decoding: b[(at + 4)..<(at + 4 + n)], as: UTF8.self)
        }
        guard text() != nil, at + 4 <= b.count else { return }   // the program that wrote it
        at += 4
        while let t = text() {
            guard let eq = t.firstIndex(of: "=") else { continue }
            let k = t[..<eq].uppercased(), v = t[t.index(after: eq)...].trimmingCharacters(in: .whitespacesAndNewlines)
            if tags[k] == nil, !v.isEmpty { tags[k] = v }
        }
    }

    private static func picture(_ b: Data) -> (data: Data, front: Bool)? {
        func number(_ i: Int) -> Int? { i + 4 <= b.count ? (0..<4).reduce(0) { $0 << 8 | Int(b[i + $1]) } : nil }
        guard let kind = number(0), let mime = number(4), let text = number(8 + mime), let n = number(28 + mime + text) else { return nil }
        let from = 32 + mime + text
        return n > 0 && n <= b.count - from ? (Data(b[from..<from + n]), kind == 3) : nil
    }
}

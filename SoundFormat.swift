// What a music file holds, from its first bytes: its type, sample rate and bit depth. SPDX-License-Identifier: MIT
import AudioToolbox
import Foundation

/// Nothing in it: the file can't be understood.
struct SoundFormat: Codable, Hashable {
    var kind = ""   // "FLAC", "ALAC", "WAV", "AIFF", "CAF", "DSF", "DFF", "AAC", "MP3"
    var rate = 0    // samples a second: 96000, and 11289600 for DSD256
    var bits = 0    // of a sample as it was made. 1: DSD. 0: MP3 and the like, which have none

    /// "DSD256", "96 kHz / 24-bit" or "AAC 44.1 kHz".
    var label: String {
        if bits == 1 { return dsdName(rate) }
        if kind.isEmpty || rate <= 0 { return "" }
        return bits > 0 ? "\(khz) / \(bits)-bit" : "\(kind) \(khz)"
    }

    private var khz: String { let n = (rate + 50) / 100; return "\(n / 10)\(n % 10 == 0 ? "" : ".\(n % 10)") kHz" }   // no number formatter: for a large library that takes as long as all the rest

    /// Where it stands in the library, by its sample rate: "DSD256", "96 kHz", and "Other" for MP3 and the like; empty: not known.
    var section: String { bits == 1 ? label : kind.isEmpty || rate <= 0 ? "" : bits == 0 ? "Other" : khz }

    /// The colour of a section's sample rate, red, green and blue, as on some DACs: from red for 44.1 kHz up to pale pink for 768, and white for DSD. Nil for MP3 and the like, and for other rates.
    static func tint(_ section: String) -> SIMD3<Double>? { section.hasPrefix("DSD") ? [0.86, 0.87, 0.87] : tints[section] }
    private static let tints: [String: SIMD3<Double>] = [
        "44.1 kHz": [0.90, 0.28, 0.21], "48 kHz": [0.93, 0.61, 0.22], "88.2 kHz": [0.92, 0.86, 0.27], "96 kHz": [0.46, 0.75, 0.32], "176.4 kHz": [0.45, 0.78, 0.82],
        "192 kHz": [0.29, 0.45, 0.76], "352.8 kHz": [0.72, 0.31, 0.65], "384 kHz": [0.52, 0.41, 0.73], "705.6 kHz": [0.80, 0.68, 0.79], "768 kHz": [0.80, 0.68, 0.79]]

    /// What `format:` calls it: "DSD256" and the like, "Hi-Res" for lossless above 48 kHz or 16 bits, "CD", "Other"; empty: not known.
    var quality: String {
        if bits == 1 { return label }
        if kind.isEmpty || rate <= 0 { return "" }
        return bits == 0 ? "Other" : rate > 48000 || bits > 16 ? "Hi-Res" : bits == 16 && rate >= 44100 ? "CD" : "Other"
    }

    /// Higher comes first: DSD above everything, then lossless, then MP3 and the like. In each by sample rate, then by type, and by bits last.
    var worth: Double { (bits == 1 ? 2e13 : bits > 0 ? 1e13 : 0) + Double(rate) * 1e4 + Double(Self.kinds.count - (Self.kinds.firstIndex(of: kind) ?? Self.kinds.count)) * 100 + Double(bits) }
    private static let kinds = ["DSF", "DFF", "FLAC", "ALAC", "WAV", "AIFF", "CAF"]

    /// Does `format:` with this find it? The start of its quality or its type: "dsd", "hires", "flac".
    func fits(_ v: String) -> Bool { let v = Self.bare(v); return [quality, kind].contains { Self.bare($0).hasPrefix(v) } }
    private static func bare(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// What `format:` lists, high to low: DSD by its rate, then these.
    static func rank(_ name: String) -> Double { ["Hi-Res", "CD", "FLAC", "ALAC", "WAV", "AIFF", "CAF"].firstIndex(of: name).map { Double($0) } ?? (name.hasPrefix("DSD") ? -(Double(name.dropFirst(3)) ?? 1) : .infinity) }

    /// As macOS sees the file.
    init(_ d: AudioStreamBasicDescription, _ url: URL) {
        rate = d.mSampleRate.isFinite ? Int(min(max(d.mSampleRate, 0), 1e9)) : 0
        switch d.mFormatID {
        case kAudioFormatLinearPCM:
            let e = url.pathExtension.lowercased()
            kind = e.hasPrefix("wav") ? "WAV" : e.hasPrefix("aif") ? "AIFF" : e.uppercased(); bits = Int(d.mBitsPerChannel)
        case kAudioFormatFLAC, kAudioFormatAppleLossless:
            kind = d.mFormatID == kAudioFormatFLAC ? "FLAC" : "ALAC"
            bits = [kAppleLosslessFormatFlag_16BitSourceData: 16, kAppleLosslessFormatFlag_20BitSourceData: 24, kAppleLosslessFormatFlag_24BitSourceData: 24, kAppleLosslessFormatFlag_32BitSourceData: 32][d.mFormatFlags] ?? 0
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2, kAudioFormatMPEG4AAC_LD: kind = "AAC"
        case kAudioFormatMPEGLayer3: kind = "MP3"
        default: kind = url.pathExtension.uppercased()
        }
    }
    init(kind: String = "", rate: Int = 0, bits: Int = 0) { self.kind = kind; self.rate = rate; self.bits = bits }

    /// Without the song's tags, cover or sound. Nil if the file can't be read now.
    static func read(_ url: URL) -> SoundFormat? {
        guard let h = try? FileHandle(forReadingFrom: url), let b = try? h.read(upToCount: 42) else { return nil }
        if ["dsf", "dff"].contains(url.pathExtension.lowercased()) { return DSDHeader(url)?.format ?? SoundFormat() }
        if b.count == 42, b.starts(with: Array("fLaC".utf8)), b[4] & 127 == 0 { return flac(Data(b[8...])) }
        var f: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &f) == noErr, let f else { return SoundFormat() }
        defer { AudioFileClose(f) }
        return of(f, url)
    }

    static func of(_ f: AudioFileID, _ url: URL) -> SoundFormat {
        var d = AudioStreamBasicDescription(), n = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        return AudioFileGetProperty(f, kAudioFilePropertyDataFormat, &n, &d) == noErr ? SoundFormat(d, url) : SoundFormat()
    }

    /// From a FLAC file's first block, STREAMINFO.
    static func flac(_ b: Data) -> SoundFormat {
        SoundFormat(kind: "FLAC", rate: Int(b[10]) << 12 | Int(b[11]) << 4 | Int(b[12]) >> 4, bits: (Int(b[12] & 1) << 4 | Int(b[13]) >> 4) + 1)
    }
}

/// "DSD256" for multiples of 2.8224 MHz, else the rate in MHz ("DSD 3.072 MHz").
func dsdName(_ fs: Int) -> String { fs <= 0 ? "DSD" : fs % 2822400 == 0 ? "DSD\(fs / 44100)" : "DSD \(String(format: "%.3f", Double(fs) / 1e6)) MHz" }

/// The start of a DSF or DFF file, which macOS doesn't read: the fields that etad's decode.c checks. Nil if it is neither.
struct DSDHeader {
    let format: SoundFormat, channels: Int, seconds: Double

    init?(_ url: URL) {
        guard let h = try? FileHandle(forReadingFrom: url), let b = try? h.read(upToCount: 4096), b.count >= 92 else { return nil }
        let u = [UInt8](b)
        func le(_ i: Int, _ n: Int) -> UInt64 { (0..<n).reduce(0) { $0 | UInt64(u[i + $1]) << (8 * $1) } }
        func be(_ i: Int, _ n: Int) -> UInt64 { (0..<n).reduce(0) { $0 << 8 | UInt64(u[i + $1]) } }
        var fs: UInt64 = 0, ch: UInt64 = 0, length = 0.0
        let dsf = u.starts(with: Array("DSD ".utf8))
        if dsf {   // fmt chunk at 28
            ch = le(52, 4); fs = le(56, 4)
            if fs > 0 { length = Double(le(64, 8)) / Double(fs) }
        } else if u.starts(with: Array("FRM8".utf8)) {   // DFF: look for FS and CHNL in the first 4 KB
            var i = 16
            while i + 16 <= u.count {
                let id = String(bytes: u[i..<i + 4], encoding: .ascii) ?? ""
                if id == "FS  " { fs = be(i + 12, 4) }
                if id == "CHNL" { ch = be(i + 12, 2) }
                if id == "PROP" { i += 16; continue }   // step into PROP: "SND " then its sub-chunks
                if id == "DSD ", fs > 0 { length = Double(be(i + 4, 8)) / 2 / (Double(fs) / 8) }
                let len = Int(min(be(i + 4, 8), UInt64(u.count)))
                i += 12 + len + (len & 1)
            }
        } else { return nil }
        format = SoundFormat(kind: dsf ? "DSF" : "DFF", rate: Int(fs), bits: 1); channels = Int(ch); seconds = length
    }
}

// Hears how fast a song is, where no tag says so, and its key. SPDX-License-Identifier: MIT
import Accelerate
import AVFoundation
import MetalPerformanceShadersGraph

struct Heard: Sendable { var bpm: Double?, key: Int? }   // the key as in LibrarySong; nil: none found

enum Tempo {
    static let rate = 22050.0, hop = 256, size = 1024

    /// Beats per minute and key from a minute of the song, each nil if it isn't clear. Nil: a file macOS can't decode (DSD).
    /// Like all such guesses it can be half or double what a listener would tap.
    static func hear(_ url: URL, seconds: Double) async -> Heard? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first else { return nil }
        return await onThread { samples(asset, track, seconds: seconds).map { Heard(bpm: of($0), key: Key.of($0)) } }
    }

    private static func samples(_ asset: AVAsset, _ track: AVAssetTrack, seconds: Double) -> [Float]? {
        guard let r = try? AVAssetReader(asset: asset) else { return nil }
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
                                           AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        guard r.canAdd(out) else { return nil }
        r.add(out)
        r.timeRange = CMTimeRange(start: CMTime(seconds: max(0, min(seconds * 0.25, seconds - 60)), preferredTimescale: 1000), duration: CMTime(seconds: 60, preferredTimescale: 1000))
        guard r.startReading() else { return nil }
        var x: [Float] = []
        while let b = out.copyNextSampleBuffer() {
            guard let d = CMSampleBufferGetDataBuffer(b) else { continue }
            let n = CMBlockBufferGetDataLength(d) / 4, at = x.count
            x += [Float](repeating: 0, count: n)
            _ = x.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(d, atOffset: 0, dataLength: n * 4, destination: $0.baseAddress! + at * 4) }
        }
        return x
    }

    static let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)

    /// How much louder each moment is than the one before, over all pitches: where notes start. On the processor, for Macs and lengths Spectra doesn't take.
    static func starts(_ x: [Float], frames: Int) -> [Float]? {
        guard let dft = try? vDSP.DiscreteFourierTransform(count: size, direction: .forward, transformType: .complexComplex, ofType: Float.self) else { return nil }
        let none = [Float](repeating: 0, count: size)
        var last = [Float](repeating: 0, count: size / 2), starts = [Float](repeating: 0, count: frames)
        for f in 0..<frames {
            let s = dft.transform(real: vDSP.multiply(x[(f * hop)..<(f * hop + size)], window), imaginary: none)
            let loud = vForce.log1p(vDSP.hypot(s.real[0..<size / 2], s.imaginary[0..<size / 2]))
            if f > 0 { starts[f] = vDSP.sum(vDSP.threshold(vDSP.subtract(loud, last), to: 0, with: .clampToThreshold)) }
            last = loud
        }
        return starts
    }

    /// The beat is the distance at which the starts of the notes repeat best.
    static func of(_ x: [Float]) -> Double? {
        let frames = (x.count - size) / hop
        guard frames > 500 else { return nil }
        let peak = vDSP.maximumMagnitude(x)
        guard peak > 1e-4 else { return nil }   // silence
        let x = vDSP.multiply(1 / peak, x)      // a quiet recording counts like a loud one
        guard var starts = Spectra.chip?.starts(x, frames: frames) ?? starts(x, frames: frames) else { return nil }
        starts = vDSP.add(-vDSP.mean(starts), starts)
        let fps = rate / Double(hop), most = Int(4 * fps * 60 / 60) + 2
        let same = (0...most).map { lag in vDSP.dot(starts[0..<(frames - lag)], starts[lag..<frames]) / Float(frames - lag) }
        guard same[0] > 45 else { return nil }   // measured: a steady tone up to 23 (macOS's reader adds a little noise, another each time), the softest song 98
        func at(_ lag: Double) -> Double { let i = Int(lag), d = lag - Double(i); return Double(same[i]) * (1 - d) + Double(same[i + 1]) * d }
        var best = (bpm: 0.0, score: 0.0)
        for bpm in stride(from: 60.0, through: 200, by: 0.5) {
            let lag = fps * 60 / bpm, beats = (1...4).map { at(lag * Double($0)) }.reduce(0, +) / 4
            let score = beats * exp(-0.5 * pow(log2(bpm / 120) / 0.8, 2))   // of a tempo, its half and its double: the one nearest to 120
            if score > best.score { best = (bpm, score) }
        }
        return best.score > 0.08 * Double(same[0]) ? best.bpm : nil
    }
}

/// Hears the key: which of the twelve notes sound how much, low and high apart, compared with what each key has.
/// Measured on 300 songs put together from Apple Loops whose key is known, from packs it wasn't fitted on: 65% right, 70% the right Camelot number.
// ponytail: always its best guess, one key for the whole song; leave out the unsure ones if they ever annoy.
enum Key {
    private static let size = 8192, hop = 4096, low = Int(50 / step), high = Int(2100 / step), window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
    // From C on, for C major and C minor: below 52 (E3), then above. Fitted on 560 such songs.
    private static let fits: [[Double]] = [
        [5.75, 1.04, -1.18, 0.48, -0.11, -0.87, 2.01, 1.27, -0.03, 1.34, -1.58, -3.35, 21.77, -20.63, -4.23, -22.01, 26.40, -11.02, -1.02, 25.80, -7.58, -14.43, 4.28, 1.99],
        [8.79, -3.94, -2.78, -1.89, -0.60, -3.77, 1.10, 1.86, -1.49, 0.39, -1.58, -0.84, 17.54, -13.01, 5.50, 15.48, -4.17, -7.30, -6.01, 17.46, -8.74, -21.64, 9.82, -4.25]]
    private static let bias = [-1.475, 1.475], step = Tempo.rate / Double(size)

    /// How loud each pitch from one below `low` to one above `high` is, one moment after the other. On the processor: measured on an M1, 4 ms a song, and the graphics chip took 5 and still 2 of the processor's.
    private static func loud(_ x: [Float], frames: Int) -> [Float]? {
        guard let dft = try? vDSP.DiscreteFourierTransform(count: size, direction: .forward, transformType: .complexComplex, ofType: Float.self) else { return nil }
        let none = [Float](repeating: 0, count: size)
        return (0..<frames).flatMap { f in
            let s = dft.transform(real: vDSP.multiply(x[(f * hop)..<(f * hop + size)], window), imaginary: none)
            return vDSP.hypot(s.real[(low - 1)...(high + 1)], s.imaginary[(low - 1)...(high + 1)])
        }
    }

    /// 0 to 23 as in LibrarySong, or nil: too short, silence, or nothing with a pitch.
    static func of(_ x: [Float]) -> Int? {
        let frames = (x.count - size) / hop, wide = high - low + 3
        guard frames > 20, vDSP.maximumMagnitude(x) > 1e-4, let m = loud(x, frames: frames) else { return nil }
        let least = 0.004 * vDSP.maximum(m)
        var peaks: [(frame: Int, pitch: Double, loud: Double)] = []
        m.withUnsafeBufferPointer { m in
            for f in 0..<frames {
                for i in (f * wide + 1)..<((f + 1) * wide - 1) where m[i] > least && m[i] > m[i - 1] && m[i] >= m[i + 1] {
                    let a = Double(m[i - 1]), b = Double(m[i]), c = Double(m[i + 1]), k = Double(i - f * wide + low - 1)
                    peaks.append((f, 69 + 12 * log2((k + 0.5 * (a - c) / (a - 2 * b + c)) * step / 440), b))   // between two bins, as MIDI counts
                }
            }
        }
        guard !peaks.isEmpty else { return nil }
        let turn = peaks.reduce(into: SIMD2<Double>.zero) { $0 += $1.loud.squareRoot() * [cos(2 * .pi * $1.pitch), sin(2 * .pi * $1.pitch)] }, tuning = atan2(turn.y, turn.x) / (2 * .pi)   // not every recording has A at 440 Hz
        var now = [[Double]](repeating: [Double](repeating: 0, count: 12), count: 2), notes = now, at = 0
        func add() { for b in 0..<2 { let t = now[b].reduce(0, +); if t > 0 { for i in 0..<12 { notes[b][i] += now[b][i] / t.squareRoot(); now[b][i] = 0 } } } }   // a loud moment counts for less than it is loud
        for p in peaks {
            if p.frame != at { add(); at = p.frame }
            let n = (p.pitch - tuning).rounded(), off = cos(.pi * (p.pitch - tuning - n))
            now[n < 52 ? 0 : 1][(Int(n) % 12 + 12) % 12] += p.loud.squareRoot() * off * off
        }
        add()
        let had = notes.flatMap { b in let t = max(b.reduce(0, +), 1e-9); return b.map { ($0 / t).squareRoot() } }
        let score = (0..<24).map { k in (0..<24).reduce(bias[k / 12]) { $0 + fits[k / 12][$1] * had[$1 / 12 * 12 + ($1 + k) % 12] } }
        return score.indices.max { score[$0] < score[$1] }
    }
}

/// The same starts from the graphics chip, a minute at once: measured on an M1, 1.5 ms of the processor's time instead of 21.
final class Spectra: @unchecked Sendable {   // the lock: songs are heard side by side
    static let chip = MTLCreateSystemDefaultDevice().flatMap { $0.hasUnifiedMemory ? Spectra($0) : nil }
    private static let frames = 5200, hops = Tempo.size / Tempo.hop   // a little over the minute that is read; shorter songs end in silence
    private let graph = MPSGraph(), queue: MTLCommandQueue, sound: MPSGraphTensor, out: MPSGraphTensor, lock = NSLock()

    private init?(_ d: MTLDevice) {
        guard let q = d.makeCommandQueue() else { return nil }
        let g = graph, n = Self.frames, x = g.placeholder(shape: [n + Self.hops - 1, Tempo.hop] as [NSNumber], dataType: .float32, name: nil)
        let windows = g.concatTensors((0..<Self.hops).map { g.sliceTensor(x, dimension: 0, start: $0, length: n, name: nil) }, dimension: 1, name: nil)
        let shape = g.constant(Tempo.window.withUnsafeBytes { Data($0) }, shape: [1, Tempo.size] as [NSNumber], dataType: .float32)
        let s = g.sliceTensor(g.realToHermiteanFFT(g.multiplication(windows, shape, name: nil), axes: [1], descriptor: MPSGraphFFTDescriptor(), name: nil), dimension: 1, start: 0, length: Tempo.size / 2, name: nil)
        let power = g.addition(g.square(with: g.realPartOfTensor(tensor: s, name: nil), name: nil), g.square(with: g.imaginaryPartOfTensor(tensor: s, name: nil), name: nil), name: nil)
        let loud = g.logarithm(with: g.addition(g.squareRoot(with: power, name: nil), g.constant(1, dataType: .float32), name: nil), name: nil)
        let louder = g.subtraction(g.sliceTensor(loud, dimension: 0, start: 1, length: n - 1, name: nil), g.sliceTensor(loud, dimension: 0, start: 0, length: n - 1, name: nil), name: nil)
        out = g.reductionSum(with: g.reLU(with: louder, name: nil), axis: 1, name: nil); sound = x; queue = q
    }

    func starts(_ x: [Float], frames: Int) -> [Float]? {
        let n = (Self.frames + Self.hops - 1) * Tempo.hop
        guard frames <= Self.frames, let b = queue.device.makeBuffer(length: n * 4, options: .storageModeShared) else { return nil }   // new: all zero
        x.withUnsafeBytes { b.contents().copyMemory(from: $0.baseAddress!, byteCount: min($0.count, n * 4)) }
        var s = [Float](repeating: 0, count: Self.frames - 1)
        lock.withLock { graph.run(with: queue, feeds: [sound: MPSGraphTensorData(b, shape: sound.shape!, dataType: .float32)], targetTensors: [out], targetOperations: nil)[out]!.mpsndarray().readBytes(&s, strideBytes: nil) }
        return [0] + s.prefix(frames - 1)
    }
}

// Hears how fast a song is, where no tag says so. SPDX-License-Identifier: MIT
import Accelerate
import AVFoundation
import MetalPerformanceShadersGraph

enum Tempo {
    static let rate = 22050.0, hop = 256, size = 1024

    /// Beats per minute from a minute of the song, or nil: no clear beat, or a file macOS can't decode (DSD).
    /// Like all such guesses it can be half or double what a listener would tap.
    static func of(_ url: URL, seconds: Double) async -> Double? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first else { return nil }
        return await onThread { samples(asset, track, seconds: seconds) }.flatMap(of)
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

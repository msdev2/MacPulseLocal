import AVFoundation
import Foundation

// Capture in the device's native format. The input device may expose multiple
// channels or a sample rate that the requested recorder format cannot deliver.
final class MicrophoneCapture: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var samples: [Float] = []
    private var rate: Double = 0
    private var level: Double = -160
    private var peak: Double = -160
    private var lastBuffer = Date.distantPast

    func start() throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw CocoaError(.fileReadUnknown) }
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            self?.append(buffer)
        }
        do {
            engine.prepare()
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
    }

    private func append(_ buffer: AVAudioPCMBuffer) {
        guard let channels = buffer.floatChannelData, buffer.frameLength > 0 else { return }
        let count = Int(buffer.frameLength)
        let channelCount = Int(buffer.format.channelCount)
        var best = 0
        var bestEnergy: Float = -1
        for channel in 0..<channelCount {
            var energy: Float = 0
            for i in 0..<count { let x = channels[channel][i]; energy += x * x }
            if energy > bestEnergy { best = channel; bestEnergy = energy }
        }
        var maxSample: Float = 0
        for i in 0..<count { maxSample = max(maxSample, abs(channels[best][i])) }
        let rms = sqrt(max(0, bestEnergy) / Float(count))
        lock.lock()
        rate = buffer.format.sampleRate
        samples.append(contentsOf: UnsafeBufferPointer(start: channels[best], count: count))
        level = 20 * log10(Double(max(rms, 0.00000001)))
        peak = 20 * log10(Double(max(maxSample, 0.00000001)))
        lastBuffer = Date()
        lock.unlock()
    }

    func meter() -> (Double, Double, Bool) {
        lock.lock(); defer { lock.unlock() }
        return (level, peak, Date().timeIntervalSince(lastBuffer) < 1)
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    // Proper anti-aliased resampling to 16 kHz mono via AVAudioConverter.
    private static func resampleTo16k(_ data: [Float], sampleRate: Double) -> [Float]? {
        let targetRate = 16000.0
        if abs(sampleRate - targetRate) < 1.0 { return data }
        guard let srcFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
              let dstFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: targetRate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: srcFormat, to: dstFormat),
              let srcBuffer = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: AVAudioFrameCount(data.count)) else {
            return nil
        }
        converter.sampleRateConverterQuality = .max
        srcBuffer.frameLength = AVAudioFrameCount(data.count)
        guard let srcChannel = srcBuffer.floatChannelData?[0] else { return nil }
        data.withUnsafeBufferPointer { ptr in
            if let base = ptr.baseAddress { srcChannel.update(from: base, count: data.count) }
        }
        let estimatedFrames = AVAudioFrameCount(ceil(Double(data.count) * targetRate / sampleRate)) + 64
        guard let dstBuffer = AVAudioPCMBuffer(pcmFormat: dstFormat, frameCapacity: estimatedFrames) else { return nil }

        var provided = false
        var error: NSError?
        let status = converter.convert(to: dstBuffer, error: &error) { _, outStatus in
            if provided {
                outStatus.pointee = .endOfStream
                return nil
            }
            provided = true
            outStatus.pointee = .haveData
            return srcBuffer
        }
        guard status != .error, error == nil, let dstChannel = dstBuffer.floatChannelData?[0], dstBuffer.frameLength > 0 else {
            return nil
        }
        return Array(UnsafeBufferPointer(start: dstChannel, count: Int(dstBuffer.frameLength)))
    }

    // Trim long leading/trailing silence while keeping generous padding so
    // Whisper starts cleanly near speech and runs faster.
    private static func trimSilence(_ samples: [Float], sampleRate: Int = 16000) -> [Float] {
        let frameSize = sampleRate / 50 // 20 ms
        guard samples.count > frameSize * 20 else { return samples }
        var frameRMS: [Float] = []
        frameRMS.reserveCapacity(samples.count / frameSize)
        var peakRMS: Float = 0
        var offset = 0
        while offset + frameSize <= samples.count {
            var sumSq: Float = 0
            for i in offset..<(offset + frameSize) {
                let s = samples[i]
                sumSq += s * s
            }
            let rms = sqrt(sumSq / Float(frameSize))
            frameRMS.append(rms)
            if rms > peakRMS { peakRMS = rms }
            offset += frameSize
        }
        guard peakRMS > 0.002 else { return samples }
        let threshold = max(0.0015, peakRMS * 0.05)
        guard let first = frameRMS.firstIndex(where: { $0 >= threshold }),
              let last = frameRMS.lastIndex(where: { $0 >= threshold }) else {
            return samples
        }
        let padSamples = Int(Double(sampleRate) * 0.3) // 300 ms pad on each side
        let start = max(0, first * frameSize - padSamples)
        let end = min(samples.count, (last + 1) * frameSize + padSamples)
        return end > start ? Array(samples[start..<end]) : samples
    }

    // Robust gain normalization that ignores isolated loud clicks/pops.
    private static func normalize(_ samples: [Float]) -> [Float] {
        guard !samples.isEmpty else { return samples }
        let step = max(1, samples.count / 8000)
        var mags: [Float] = []
        mags.reserveCapacity(samples.count / step + 1)
        var i = 0
        while i < samples.count {
            mags.append(abs(samples[i]))
            i += step
        }
        mags.sort()
        let p995 = mags[min(mags.count - 1, Int(Double(mags.count) * 0.995))]
        let ref = max(p995, 0.0005)
        let gain = min(Float(10), 0.78 / ref)
        return samples.map { max(-0.98, min(0.98, $0 * gain)) }
    }

    // Produce a finalized 16 kHz mono PCM WAV for Whisper.
    func snapshot() -> URL? {
        lock.lock()
        let data = samples
        let sampleRate = rate
        lock.unlock()
        guard sampleRate > 0, Double(data.count) / sampleRate >= 0.25 else { return nil }
        guard let resampled = Self.resampleTo16k(data, sampleRate: sampleRate), !resampled.isEmpty else {
            return nil
        }
        let trimmed = Self.trimSilence(resampled)
        guard trimmed.count >= 3200 else { return nil } // >= 0.2s at 16 kHz
        let normalized = Self.normalize(trimmed)
        let count = normalized.count

        var wav = Data()
        wav.reserveCapacity(44 + count * 2)
        func ascii(_ s: String) { wav.append(contentsOf: s.utf8) }
        func u16(_ n: UInt16) { var v = n.littleEndian; withUnsafeBytes(of: &v) { wav.append(contentsOf: $0) } }
        func u32(_ n: UInt32) { var v = n.littleEndian; withUnsafeBytes(of: &v) { wav.append(contentsOf: $0) } }
        ascii("RIFF"); u32(UInt32(36 + count * 2)); ascii("WAVEfmt "); u32(16)
        u16(1); u16(1); u32(16000); u32(32000); u16(2); u16(16)
        ascii("data"); u32(UInt32(count * 2))
        var pcm = [Int16]()
        pcm.reserveCapacity(count)
        for sample in normalized {
            pcm.append(Int16(max(-32767, min(32767, sample * 32767))).littleEndian)
        }
        pcm.withUnsafeBytes { wav.append(contentsOf: $0) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        do { try wav.write(to: url, options: .atomic); return url } catch { return nil }
    }
}

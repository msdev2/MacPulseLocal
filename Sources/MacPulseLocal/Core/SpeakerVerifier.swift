import Accelerate
import AVFoundation
import Foundation

struct VoiceProfile: Codable, Equatable {
    var name: String
    var mfccMean: [Double]
    var mfccStd: [Double]
    var pitchHz: Double
    var sampleCount: Int
    var createdAt: Date
}

enum VoiceMatchMode: String, CaseIterable, Identifiable {
    case all
    case enrolled
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: "All voices"
        case .enrolled: "Only enrolled voice"
        }
    }
}

struct SpeakerVerificationResult: Equatable {
    let accepted: Bool
    let score: Double
    let profileName: String?
    let reason: String?
}

/// 100% local, zero-download acoustic speaker verification using Accelerate (vDSP).
/// Extracts voiced-frame MFCC mean/std (dropping c0 for loudness invariance) and
/// autocorrelation pitch (F0), then scores similarity against an enrolled profile.
@MainActor
final class SpeakerVerifier: ObservableObject {
    static let shared = SpeakerVerifier()

    @Published private(set) var profile: VoiceProfile?
    @Published private(set) var lastScore: Double?
    @Published private(set) var lastDecision: String = ""
    @Published private(set) var enrolling = false
    @Published private(set) var enrollmentStatus = ""
    @Published private(set) var enrollmentProgress: Double = 0

    private var enrollmentRecorder: AVAudioRecorder?
    private var enrollmentTask: Task<Void, Never>?

    private static var profileURL: URL {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return root.appending(path: "MacPulse Local/voice-profile.json")
    }

    init() {
        load()
    }

    var mode: VoiceMatchMode {
        guard profile != nil else { return .all }
        return VoiceMatchMode(rawValue: UserDefaults.standard.string(forKey: "voiceMatchMode") ?? "") ?? .all
    }

    var threshold: Double {
        let stored = UserDefaults.standard.object(forKey: "voiceMatchThreshold") as? Double
        return stored ?? 0.80
    }

    func load() {
        guard let data = try? Data(contentsOf: Self.profileURL),
              let saved = try? JSONDecoder().decode(VoiceProfile.self, from: data) else {
            profile = nil
            UserDefaults.standard.set(VoiceMatchMode.all.rawValue, forKey: "voiceMatchMode")
            return
        }
        profile = saved
    }

    func renameProfile(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var current = profile else { return }
        current.name = trimmed
        _ = save(current)
    }

    func clearProfile() {
        cancelEnrollment()
        profile = nil
        UserDefaults.standard.set(VoiceMatchMode.all.rawValue, forKey: "voiceMatchMode")
        lastScore = nil
        lastDecision = ""
        enrollmentStatus = "Voice profile हटा दिया गया है।"
        try? FileManager.default.removeItem(at: Self.profileURL)
    }

    private func save(_ newProfile: VoiceProfile) -> Bool {
        let url = Self.profileURL
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(newProfile)
            try data.write(to: url, options: .atomic)
            profile = newProfile
            return true
        } catch {
            enrollmentStatus = "Profile save नहीं हो सका: \(error.localizedDescription)"
            return false
        }
    }

    func cancelEnrollment() {
        enrollmentTask?.cancel()
        enrollmentTask = nil
        if let recorder = enrollmentRecorder {
            let url = recorder.url
            recorder.stop()
            try? FileManager.default.removeItem(at: url)
        }
        enrollmentRecorder = nil
        enrolling = false
        enrollmentProgress = 0
    }

    func enrollFromMicrophone(name: String, durationSeconds: Double = 5.0, bilingual: Bool = false, stopVoiceFirst: () -> Void) {
        guard !enrolling else { return }
        stopVoiceFirst()
        enrolling = true
        enrollmentProgress = 0
        enrollmentStatus = "Mic access check हो रहा है…"
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("enroll-" + UUID().uuidString + ".wav")
        enrollmentTask = Task { @MainActor in
            defer {
                enrolling = false
                enrollmentRecorder = nil
                try? FileManager.default.removeItem(at: tempURL)
            }
            let allowed = await AVCaptureDevice.requestAccess(for: .audio)
            guard !Task.isCancelled else { return }
            guard allowed else {
                enrollmentStatus = "Microphone permission Settings में enable करें।"
                return
            }
            do {
                let recorder = try AVAudioRecorder(url: tempURL, settings: [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVSampleRateKey: 16000,
                    AVNumberOfChannelsKey: 1,
                    AVLinearPCMBitDepthKey: 16
                ])
                guard recorder.record() else {
                    enrollmentStatus = "Recording start नहीं हुई।"
                    return
                }
                enrollmentRecorder = recorder
                enrollmentStatus = bilingual ? "Hindi text padhein." : "सामान्य आवाज़ में बोलें…"
                let steps = max(1, Int(durationSeconds * 10))
                for step in 1...steps {
                    try await Task.sleep(for: .milliseconds(100))
                    enrollmentProgress = Double(step) / Double(steps)
                    if bilingual && step == steps / 2 { enrollmentStatus = "Now read the English text." }
                }
                recorder.stop()
                enrollmentRecorder = nil
                guard let samples = Self.readMono16k(from: tempURL) else {
                    enrollmentStatus = "Audio पढ़ नहीं सका। फिर से कोशिश करें।"
                    return
                }
                let profileName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? (profile?.name ?? "My Voice")
                    : name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let extracted = Self.extractProfile(from: samples, name: profileName) else {
                    enrollmentStatus = "पर्याप्त स्पष्ट आवाज़ नहीं मिली। Mic के पास सामान्य आवाज़ में फिर से रिकॉर्ड करें।"
                    return
                }
                guard save(extracted) else { return }
                UserDefaults.standard.set(VoiceMatchMode.enrolled.rawValue, forKey: "voiceMatchMode")
                lastScore = nil
                lastDecision = ""
                enrollmentStatus = "Voice profile '\(extracted.name)' save हो गया है।"
            } catch is CancellationError {
                enrollmentStatus = "Enrollment रद्द किया गया।"
            } catch {
                enrollmentStatus = "Enrollment fail हुआ: \(error.localizedDescription)"
            }
        }
    }

    func verify(audioURL: URL, report: Bool = true) -> SpeakerVerificationResult {
        guard mode == .enrolled else {
            return SpeakerVerificationResult(accepted: true, score: 1, profileName: nil, reason: nil)
        }
        guard let enrolled = profile else {
            return SpeakerVerificationResult(accepted: false, score: 0, profileName: nil, reason: "no_profile")
        }
        guard let samples = Self.readMono16k(from: audioURL),
              let candidate = Self.extractProfile(from: samples, name: "candidate") else {
            if report {
                lastScore = nil
                lastDecision = "आवाज़ स्पष्ट नहीं थी (verify नहीं हो सकी)"
            }
            return SpeakerVerificationResult(accepted: false, score: 0, profileName: enrolled.name, reason: "insufficient_speech")
        }
        let score = Self.similarity(enrolled, candidate)
        let accepted = score >= threshold
        if report {
            lastScore = score
            lastDecision = accepted
                ? "Matched \(enrolled.name) (\(Int((score * 100).rounded()))%)"
                : "Rejected (\(Int((score * 100).rounded()))% < \(Int((threshold * 100).rounded()))%)"
        }
        return SpeakerVerificationResult(
            accepted: accepted,
            score: score,
            profileName: enrolled.name,
            reason: accepted ? nil : "speaker_mismatch"
        )
    }

    // MARK: - Signal Processing (nonisolated for unit testing)

    nonisolated static func readMono16k(from url: URL) -> [Float]? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let inputFormat = file.processingFormat
        let frameCount = AVAudioFrameCount(file.length)
        guard frameCount > 0, let inputBuffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: frameCount) else { return nil }
        do { try file.read(into: inputBuffer) } catch { return nil }
        guard let channelData = inputBuffer.floatChannelData else { return nil }
        let count = Int(inputBuffer.frameLength)
        let mono: [Float]
        if inputFormat.channelCount == 1 {
            mono = Array(UnsafeBufferPointer(start: channelData[0], count: count))
        } else {
            let channels = Int(inputFormat.channelCount)
            var mixed = [Float](repeating: 0, count: count)
            for c in 0..<channels {
                let ptr = channelData[c]
                for i in 0..<count { mixed[i] += ptr[i] }
            }
            let scale = 1.0 / Float(channels)
            vDSP_vsmul(mixed, 1, [scale], &mixed, 1, vDSP_Length(count))
            mono = mixed
        }
        if abs(inputFormat.sampleRate - 16000) < 1 {
            return mono
        }
        let ratio = 16000.0 / inputFormat.sampleRate
        let outCount = max(1, Int(Double(mono.count) * ratio))
        var resampled = [Float](repeating: 0, count: outCount)
        for i in 0..<outCount {
            let pos = Double(i) / ratio
            let idx = min(mono.count - 1, Int(pos))
            let next = min(mono.count - 1, idx + 1)
            let frac = Float(pos - Double(idx))
            resampled[i] = mono[idx] * (1 - frac) + mono[next] * frac
        }
        return resampled
    }

    nonisolated static func extractProfile(from samples: [Float], name: String, sampleRate: Double = 16000) -> VoiceProfile? {
        let frameSize = 400      // 25 ms at 16 kHz
        let hopSize = 160        // 10 ms at 16 kHz
        let fftSize = 512
        let halfFFT = fftSize / 2
        let numMelBands = 26
        let numCepstra = 19      // c1..c19 (drop c0 energy for volume invariance)

        guard samples.count >= frameSize * 12 else { return nil }

        // Pre-emphasis to sharpen vocal tract formants
        var preEmph = samples
        for i in stride(from: samples.count - 1, through: 1, by: -1) {
            preEmph[i] = samples[i] - 0.97 * samples[i - 1]
        }

        var energies: [Double] = []
        var frameStarts: [Int] = []
        var start = 0
        while start + frameSize <= preEmph.count {
            var meanSquare: Float = 0
            preEmph.withUnsafeBufferPointer { ptr in
                vDSP_measqv(ptr.baseAddress! + start, 1, &meanSquare, vDSP_Length(frameSize))
            }
            energies.append(Double(meanSquare))
            frameStarts.append(start)
            start += hopSize
        }
        guard energies.count >= 12 else { return nil }

        let sortedEnergies = energies.sorted()
        let noiseFloor = sortedEnergies[sortedEnergies.count / 5]
        let peakEnergy = sortedEnergies.last ?? 0
        guard peakEnergy >= 1e-5 else { return nil }
        let energyThreshold = min(peakEnergy * 0.5, max(noiseFloor * 2.5, peakEnergy * 0.05, 1e-6))

        var window = [Float](repeating: 0, count: frameSize)
        vDSP_hamm_window(&window, vDSP_Length(frameSize), 0)

        guard let fftSetup = vDSP_create_fftsetup(vDSP_Length(9), FFTRadix(kFFTRadix2)) else { return nil }
        defer { vDSP_destroy_fftsetup(fftSetup) }

        let filterbank = makeMelFilterbank(numBands: numMelBands, fftSize: fftSize, sampleRate: sampleRate, minHz: 80, maxHz: 7600)
        let dctMatrix = makeDCTMatrix(numCepstra: numCepstra, numBands: numMelBands)

        var mfccFrames: [[Double]] = []
        var pitches: [Double] = []

        var windowed = [Float](repeating: 0, count: fftSize)
        var realp = [Float](repeating: 0, count: halfFFT)
        var imagp = [Float](repeating: 0, count: halfFFT)
        var powerSpec = [Double](repeating: 0, count: halfFFT + 1)
        var logMel = [Double](repeating: 0, count: numMelBands)

        for (idx, frameStart) in frameStarts.enumerated() where energies[idx] >= energyThreshold {
            for i in 0..<frameSize { windowed[i] = preEmph[frameStart + i] * window[i] }
            for i in frameSize..<fftSize { windowed[i] = 0 }

            realp.withUnsafeMutableBufferPointer { rBuf in
                imagp.withUnsafeMutableBufferPointer { iBuf in
                    var split = DSPSplitComplex(realp: rBuf.baseAddress!, imagp: iBuf.baseAddress!)
                    windowed.withUnsafeBufferPointer { wBuf in
                        wBuf.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: halfFFT) { complexPtr in
                            vDSP_ctoz(complexPtr, 2, &split, 1, vDSP_Length(halfFFT))
                        }
                    }
                    vDSP_fft_zrip(fftSetup, &split, 1, vDSP_Length(9), FFTDirection(FFT_FORWARD))
                    powerSpec[0] = Double(split.realp[0] * split.realp[0])
                    powerSpec[halfFFT] = Double(split.imagp[0] * split.imagp[0])
                    for k in 1..<halfFFT {
                        let re = Double(split.realp[k])
                        let im = Double(split.imagp[k])
                        powerSpec[k] = re * re + im * im
                    }
                }
            }

            for m in 0..<numMelBands {
                var sum = 1e-10
                let row = filterbank[m]
                for k in 0...halfFFT { sum += powerSpec[k] * row[k] }
                logMel[m] = log(sum)
            }

            var cepstra = [Double](repeating: 0, count: numCepstra)
            for c in 0..<numCepstra {
                var sum = 0.0
                let row = dctMatrix[c]
                for m in 0..<numMelBands { sum += logMel[m] * row[m] }
                cepstra[c] = sum
            }
            mfccFrames.append(cepstra)

            if let f0 = estimatePitch(samples: samples, start: frameStart, length: frameSize, sampleRate: sampleRate) {
                pitches.append(f0)
            }
        }

        guard mfccFrames.count >= 12 else { return nil }

        let count = Double(mfccFrames.count)
        var mean = [Double](repeating: 0, count: numCepstra)
        for frame in mfccFrames {
            for i in 0..<numCepstra { mean[i] += frame[i] }
        }
        for i in 0..<numCepstra { mean[i] /= count }

        var std = [Double](repeating: 0, count: numCepstra)
        for frame in mfccFrames {
            for i in 0..<numCepstra {
                let d = frame[i] - mean[i]
                std[i] += d * d
            }
        }
        for i in 0..<numCepstra { std[i] = sqrt(std[i] / count) }

        let pitchHz: Double
        if pitches.isEmpty {
            pitchHz = 0
        } else {
            let sorted = pitches.sorted()
            pitchHz = sorted[sorted.count / 2]
        }

        return VoiceProfile(
            name: name,
            mfccMean: mean,
            mfccStd: std,
            pitchHz: pitchHz,
            sampleCount: mfccFrames.count,
            createdAt: Date()
        )
    }

    nonisolated static func similarity(_ a: VoiceProfile, _ b: VoiceProfile) -> Double {
        let meanSim = max(0, cosine(a.mfccMean, b.mfccMean))
        let stdSim = max(0, cosine(a.mfccStd, b.mfccStd))
        if a.pitchHz > 0 && b.pitchHz > 0 {
            let octaveDelta = abs(log2(a.pitchHz / b.pitchHz))
            let pitchSim = exp(-octaveDelta * 3.0)
            return min(1.0, max(0.0, 0.65 * meanSim + 0.15 * stdSim + 0.20 * pitchSim))
        }
        return min(1.0, max(0.0, 0.80 * meanSim + 0.20 * stdSim))
    }

    nonisolated private static func cosine(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot = 0.0, normA = 0.0, normB = 0.0
        for i in 0..<a.count {
            dot += a[i] * b[i]
            normA += a[i] * a[i]
            normB += b[i] * b[i]
        }
        let denom = sqrt(normA) * sqrt(normB)
        return denom > 1e-12 ? dot / denom : 0
    }

    nonisolated private static func hzToMel(_ hz: Double) -> Double { 2595.0 * log10(1.0 + hz / 700.0) }
    nonisolated private static func melToHz(_ mel: Double) -> Double { 700.0 * (pow(10.0, mel / 2595.0) - 1.0) }

    nonisolated private static func makeMelFilterbank(numBands: Int, fftSize: Int, sampleRate: Double, minHz: Double, maxHz: Double) -> [[Double]] {
        let minMel = hzToMel(minHz)
        let maxMel = hzToMel(maxHz)
        let melPoints = (0...(numBands + 1)).map { minMel + (maxMel - minMel) * Double($0) / Double(numBands + 1) }
        let bins = melPoints.map { Int(floor(Double(fftSize + 1) * melToHz($0) / sampleRate)) }
        let numBins = fftSize / 2 + 1
        var bank = [[Double]](repeating: [Double](repeating: 0, count: numBins), count: numBands)
        for m in 1...numBands {
            let left = bins[m - 1], center = bins[m], right = bins[m + 1]
            if center > left {
                for k in max(0, left)..<min(numBins, center) {
                    bank[m - 1][k] = Double(k - left) / Double(center - left)
                }
            }
            if right > center {
                for k in max(0, center)..<min(numBins, right) {
                    bank[m - 1][k] = Double(right - k) / Double(right - center)
                }
            }
        }
        return bank
    }

    nonisolated private static func makeDCTMatrix(numCepstra: Int, numBands: Int) -> [[Double]] {
        let scale = sqrt(2.0 / Double(numBands))
        return (1...numCepstra).map { c in
            (0..<numBands).map { m in
                scale * cos(.pi * Double(c) * (Double(m) + 0.5) / Double(numBands))
            }
        }
    }

    nonisolated private static func estimatePitch(samples: [Float], start: Int, length: Int, sampleRate: Double) -> Double? {
        let minLag = Int(sampleRate / 350.0) // 45
        let maxLag = min(length / 2, Int(sampleRate / 65.0)) // 200
        guard maxLag > minLag else { return nil }
        var zeroLag = 0.0
        for i in 0..<length {
            let s = Double(samples[start + i])
            zeroLag += s * s
        }
        guard zeroLag > 1e-5 else { return nil }
        var bestLag = 0
        var bestCorr = 0.0
        for lag in minLag...maxLag {
            var sum = 0.0
            let limit = length - lag
            for i in 0..<limit {
                sum += Double(samples[start + i]) * Double(samples[start + i + lag])
            }
            let norm = sum / zeroLag
            if norm > bestCorr {
                bestCorr = norm
                bestLag = lag
            }
        }
        guard bestLag > 0, bestCorr >= 0.42 else { return nil }
        return sampleRate / Double(bestLag)
    }
}

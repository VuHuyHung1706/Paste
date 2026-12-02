import Foundation
import AVFoundation

/// Synthesizes crisp, subtle original tactile UI sounds in memory for Copy and Paste events.
final class SoundManager {
    static let shared = SoundManager()

    private var copyPlayer: AVAudioPlayer?
    private var pastePlayer: AVAudioPlayer?

    private init() {
        if let copyData = Self.makeChimeWAV(frequency: 880, endFrequency: 1180, duration: 0.055, gain: 0.14) {
            copyPlayer = try? AVAudioPlayer(data: copyData)
            copyPlayer?.prepareToPlay()
        }
        if let pasteData = Self.makeChimeWAV(frequency: 660, endFrequency: 520, duration: 0.05, gain: 0.16) {
            pastePlayer = try? AVAudioPlayer(data: pasteData)
            pastePlayer?.prepareToPlay()
        }
    }

    func playCopy(enabled: Bool) {
        guard enabled else { return }
        copyPlayer?.currentTime = 0
        copyPlayer?.play()
    }

    func playPaste(enabled: Bool) {
        guard enabled else { return }
        pastePlayer?.currentTime = 0
        pastePlayer?.play()
    }

    /// Generates a short soft sine-pop PCM WAV in memory.
    private static func makeChimeWAV(frequency: Double, endFrequency: Double, duration: Double, gain: Double) -> Data? {
        let sampleRate: Int = 44100
        let sampleCount = Int(Double(sampleRate) * duration)
        var pcm = Data(capacity: sampleCount * 2)

        for i in 0..<sampleCount {
            let t = Double(i) / Double(sampleRate)
            let progress = Double(i) / Double(sampleCount)
            let freq = frequency + (endFrequency - frequency) * progress
            // Smooth attack and exponential decay envelope
            let attack = min(1.0, progress / 0.08)
            let decay = pow(1.0 - progress, 2.2)
            let env = attack * decay
            let value = sin(2.0 * .pi * freq * t) * env * gain
            var sample = Int16(max(-32767, min(32767, value * 32767.0)))
            pcm.append(Data(bytes: &sample, count: 2))
        }

        var wav = Data()
        let byteRate = UInt32(sampleRate * 2)
        let dataSize = UInt32(pcm.count)
        let chunkSize = 36 + dataSize

        wav.append("RIFF".data(using: .ascii)!)
        wav.append(withUnsafeBytes(of: chunkSize.littleEndian) { Data($0) })
        wav.append("WAVE".data(using: .ascii)!)
        wav.append("fmt ".data(using: .ascii)!)
        wav.append(withUnsafeBytes(of: UInt32(16).littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: UInt16(1).littleEndian) { Data($0) }) // PCM
        wav.append(withUnsafeBytes(of: UInt16(1).littleEndian) { Data($0) }) // Mono
        wav.append(withUnsafeBytes(of: UInt32(sampleRate).littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: byteRate.littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: UInt16(2).littleEndian) { Data($0) }) // BlockAlign
        wav.append(withUnsafeBytes(of: UInt16(16).littleEndian) { Data($0) }) // BitsPerSample
        wav.append("data".data(using: .ascii)!)
        wav.append(withUnsafeBytes(of: dataSize.littleEndian) { Data($0) })
        wav.append(pcm)

        return wav
    }
}

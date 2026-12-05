import Foundation

/// Minimal 16-bit mono PCM WAV writer. ElevenLabs STT wants a real audio file,
/// not raw samples, so this is the one formatting detail between a captured
/// utterance and a transcript.
public enum WAVWriter {

    public static func pcm16Mono(samples: [Float], sampleRate: Double = 16_000) -> Data {
        let bytesPerSample = 2
        let dataBytes = samples.count * bytesPerSample

        var data = Data(capacity: 44 + dataBytes)
        data.append(contentsOf: Array("RIFF".utf8))
        data.append(le32(UInt32(36 + dataBytes)))
        data.append(contentsOf: Array("WAVE".utf8))

        data.append(contentsOf: Array("fmt ".utf8))
        data.append(le32(16))                       // PCM chunk size
        data.append(le16(1))                        // format: PCM
        data.append(le16(1))                        // channels
        data.append(le32(UInt32(sampleRate)))
        data.append(le32(UInt32(sampleRate) * UInt32(bytesPerSample)))  // byte rate
        data.append(le16(UInt16(bytesPerSample)))   // block align
        data.append(le16(16))                       // bits per sample

        data.append(contentsOf: Array("data".utf8))
        data.append(le32(UInt32(dataBytes)))

        var pcm = Data(capacity: dataBytes)
        for sample in samples {
            let clamped = max(-1, min(1, sample))
            let scaled = Int16((clamped * 32_767).rounded())
            pcm.append(le16(UInt16(bitPattern: scaled)))
        }
        data.append(pcm)
        return data
    }

    private static func le16(_ value: UInt16) -> Data {
        withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }

    private static func le32(_ value: UInt32) -> Data {
        withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }
}

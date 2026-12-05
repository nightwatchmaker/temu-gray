import Foundation

/// Amplitude envelope of a decoded TTS clip, one value per 40ms window.
///
/// The mouth is driven by this instead of a timer, so it moves with the actual
/// audio: silence in the clip means a closed mouth, and the loudest part of the
/// clip reaches 1.0 regardless of how quietly the voice rendered.
public enum Envelope {

    public static func from(samples: [Float], sampleRate: Double, window: Double = 0.04) -> [Float] {
        let windowSamples = max(1, Int((window * sampleRate).rounded()))
        guard !samples.isEmpty else { return [] }

        var rmsValues: [Float] = []
        var index = 0
        while index < samples.count {
            let end = min(index + windowSamples, samples.count)
            rmsValues.append(VoiceActivityDetector.rms(Array(samples[index..<end])))
            index = end
        }

        guard let peak = percentile(rmsValues, 0.95), peak > 0 else {
            return Array(repeating: 0, count: rmsValues.count)
        }

        var normalized = rmsValues.map { min(1.0, $0 / peak) }
        // 3-tap moving average so a single loud window does not pop the mouth.
        guard normalized.count >= 3 else { return normalized }
        var smoothed = normalized
        for i in 1..<(normalized.count - 1) {
            smoothed[i] = (normalized[i - 1] + normalized[i] + normalized[i + 1]) / 3
        }
        normalized = smoothed
        return normalized
    }

    /// `true` where the mouth should be open, with each open run extended by
    /// `holdWindows` so it cannot strobe between adjacent windows.
    public static func openMask(_ envelope: [Float], threshold: Float = 0.12, holdWindows: Int = 2) -> [Bool] {
        var mask = envelope.map { $0 > threshold }
        guard holdWindows > 0 else { return mask }

        // Collect the extension targets from the *original* mask first, so one
        // extension can never cascade into the next run.
        var extendTo = Set<Int>()
        var i = 0
        while i < mask.count {
            guard mask[i] else { i += 1; continue }
            var runEnd = i
            while runEnd + 1 < mask.count, mask[runEnd + 1] { runEnd += 1 }
            for offset in 1...holdWindows {
                let target = runEnd + offset
                if target < mask.count { extendTo.insert(target) }
            }
            i = runEnd + 1
        }
        for target in extendTo { mask[target] = true }
        return mask
    }

    static func percentile(_ values: [Float], _ p: Double) -> Float? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let position = Int((Double(sorted.count - 1) * p).rounded())
        return sorted[min(max(position, 0), sorted.count - 1)]
    }
}

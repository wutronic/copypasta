import Foundation
import AVFoundation
import CSherpa

/// Local speech-to-text with NVIDIA Canary 180M Flash (int8) via sherpa-onnx.
/// Runs fully on-device; no audio leaves the Mac.
final class Transcriber {
    static let languages: [(code: String, name: String)] = [
        ("en", "English"), ("es", "Spanish"), ("de", "German"), ("fr", "French"),
    ]

    static var modelDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CopyPasta/models/canary-180m-flash", isDirectory: true)
    }

    private let recognizer: OpaquePointer

    init?(modelDir: URL = Transcriber.modelDir, language: String = "en") {
        let files = ["encoder.int8.onnx", "decoder.int8.onnx", "tokens.txt"]
            .map { modelDir.appendingPathComponent($0).path }
        guard files.allSatisfy(FileManager.default.fileExists) else { return nil }

        // C strings must stay alive until the recognizer is created (it copies them).
        var owned: [UnsafeMutablePointer<CChar>] = []
        func c(_ s: String) -> UnsafePointer<CChar> {
            let p = strdup(s)!
            owned.append(p)
            return UnsafePointer(p)
        }
        defer { owned.forEach { free($0) } }

        var config = SherpaOnnxOfflineRecognizerConfig()
        config.feat_config.sample_rate = 16000
        config.feat_config.feature_dim = 128
        config.model_config.canary.encoder = c(files[0])
        config.model_config.canary.decoder = c(files[1])
        config.model_config.canary.src_lang = c(language)
        config.model_config.canary.tgt_lang = c(language)
        config.model_config.canary.use_pnc = 1
        config.model_config.tokens = c(files[2])
        config.model_config.num_threads = Int32(max(2, min(4, ProcessInfo.processInfo.activeProcessorCount / 2)))
        config.model_config.provider = c("cpu")
        config.decoding_method = c("greedy_search")

        guard let r = SherpaOnnxCreateOfflineRecognizer(&config) else { return nil }
        recognizer = r
    }

    deinit { SherpaOnnxDestroyOfflineRecognizer(recognizer) }

    /// `samples`: 16 kHz mono float PCM in [-1, 1].
    /// Canary is trained on clips up to ~40 s and degrades beyond that, so long
    /// recordings are split at quiet moments and transcribed piece by piece.
    func transcribe(_ samples: [Float]) -> String {
        Self.chunks(samples).map(decode).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Splits audio into pieces of at most 30 s, cutting at the quietest 0.2 s between 20 s and 30 s.
    static func chunks(_ samples: [Float], rate: Int = 16000) -> [ArraySlice<Float>] {
        let maxLen = 30 * rate, minLen = 20 * rate, window = rate / 5
        var out: [ArraySlice<Float>] = []
        var start = 0
        while samples.count - start > maxLen {
            var cut = start + maxLen
            var quietest = Float.infinity
            var i = start + minLen
            while i + window <= start + maxLen {
                var energy: Float = 0
                for j in i..<(i + window) { energy += samples[j] * samples[j] }
                if energy < quietest { quietest = energy; cut = i + window / 2 }
                i += window / 2
            }
            out.append(samples[start..<cut])
            start = cut
        }
        out.append(samples[start...])
        return out
    }

    private func decode(_ samples: ArraySlice<Float>) -> String {
        guard !samples.isEmpty, let stream = SherpaOnnxCreateOfflineStream(recognizer) else { return "" }
        defer { SherpaOnnxDestroyOfflineStream(stream) }

        // A little trailing silence helps the decoder finish the last word.
        let padded = Array(samples) + [Float](repeating: 0, count: 16000 / 4)
        padded.withUnsafeBufferPointer {
            SherpaOnnxAcceptWaveformOffline(stream, 16000, $0.baseAddress, Int32($0.count))
        }
        SherpaOnnxDecodeOfflineStream(recognizer, stream)

        guard let result = SherpaOnnxGetOfflineStreamResult(stream) else { return "" }
        defer { SherpaOnnxDestroyOfflineRecognizerResult(result) }
        guard let text = result.pointee.text else { return "" }
        return String(cString: text).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Reads any audio file and converts it to 16 kHz mono float (used for the self-test).
    static func loadAudio(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let inBuf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: inBuf)
        return Resampler(from: file.processingFormat).convert(inBuf)
    }
}

/// Converts any PCM buffer to 16 kHz mono float.
final class Resampler {
    static let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    private let converter: AVAudioConverter
    private let inRate: Double

    init(from format: AVAudioFormat) {
        converter = AVAudioConverter(from: format, to: Self.target)!
        inRate = format.sampleRate
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> [Float] {
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * 16000 / inRate) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: Self.target, frameCapacity: capacity) else { return [] }
        var fed = false
        _ = converter.convert(to: out, error: nil) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard let ch = out.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: ch[0], count: Int(out.frameLength)))
    }
}

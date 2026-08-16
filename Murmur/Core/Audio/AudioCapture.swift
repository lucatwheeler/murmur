@preconcurrency import AVFoundation
import Speech

/// Microphone capture that feeds `SpeechAnalyzer` and drives the waveform.
///
/// The engine's native input format rarely matches what the analyser wants, so buffers are
/// converted on the fly. Level metering happens on the raw buffer before conversion, which
/// keeps the bar responsive even if conversion hiccups.
///
/// `nonisolated` is load-bearing, not style: the project defaults every type to MainActor,
/// but AVAudioEngine delivers tap callbacks on a realtime audio thread. A MainActor-
/// isolated tap closure trips Swift's runtime isolation check on the first buffer and
/// kills the process with SIGTRAP — the app crashed this way on every dictation until
/// this annotation. Nothing in the tap may touch actor-isolated state.
nonisolated final class AudioCapture {

    enum CaptureError: Error {
        case noAnalyzerFormat
        case converterUnavailable
    }

    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?

    /// Smoothed 0...1 microphone level, read by the bar's waveform.
    private(set) nonisolated(unsafe) var level: Float = 0
    /// Diagnostics for --miccheck: proof that audio actually flowed.
    private(set) nonisolated(unsafe) var buffersDelivered: Int = 0
    private(set) nonisolated(unsafe) var peakLevel: Float = 0

    /// Called on every buffer with the smoothed level, for UI updates.
    var onLevel: (@Sendable (Float) -> Void)?

    private(set) var isRunning = false

    /// Starts capture and returns the stream of analyzer inputs.
    /// - Parameter analyzerFormat: the format `SpeechAnalyzer.bestAvailableAudioFormat` gave us.
    func start(analyzerFormat: AVAudioFormat) throws -> AsyncStream<AnalyzerInput> {
        stop()

        let input = engine.inputNode
        let nativeFormat = input.outputFormat(forBus: 0)

        guard let converter = AVAudioConverter(from: nativeFormat, to: analyzerFormat) else {
            throw CaptureError.converterUnavailable
        }
        converter.primeMethod = .none
        self.converter = converter

        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        self.continuation = continuation

        let onLevel = self.onLevel
        input.installTap(onBus: 0, bufferSize: 2048, format: nativeFormat) { [weak self] buffer, _ in
            guard let self else { return }

            let rms = Self.rms(of: buffer)
            // Attack fast, release slow — makes the bar feel alive rather than twitchy.
            let smoothed = rms > self.level ? self.level * 0.2 + rms * 0.8
                                            : self.level * 0.8 + rms * 0.2
            self.level = smoothed
            self.buffersDelivered += 1
            self.peakLevel = max(self.peakLevel, rms)
            onLevel?(smoothed)

            if let converted = Self.convert(buffer, using: converter, to: analyzerFormat) {
                continuation.yield(AnalyzerInput(buffer: converted))
            }
        }

        engine.prepare()
        try engine.start()
        isRunning = true
        return stream
    }

    func stop() {
        guard isRunning || engine.isRunning else {
            continuation?.finish()
            continuation = nil
            return
        }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        continuation?.finish()
        continuation = nil
        converter = nil
        isRunning = false
        level = 0
    }

    // MARK: - Helpers

    private static func convert(_ buffer: AVAudioPCMBuffer,
                                using converter: AVAudioConverter,
                                to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        // Allow for sample-rate expansion so the output buffer is never short.
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 1024)
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }

        // The converter calls this block synchronously, but the compiler can't know that,
        // so the one-shot flag lives in a reference box rather than a captured var.
        nonisolated final class Once: @unchecked Sendable { var done = false }
        let once = Once()

        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if once.done {
                status.pointee = .noDataNow
                return nil
            }
            once.done = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, out.frameLength > 0 else { return nil }
        return out
    }

    private static func rms(of buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { return 0 }
        let frames = Int(buffer.frameLength)
        var sum: Float = 0
        for i in 0..<frames {
            let s = data[0][i]
            sum += s * s
        }
        let rms = (sum / Float(frames)).squareRoot()

        // Conversational speech on a laptop mic sits around -35..-15 dBFS, so map that
        // band across most of the range instead of wasting half of it on silence. The
        // 0.6 exponent lifts the mid-levels, which is where a voice actually lives.
        let db = 20 * log10(max(rms, 1e-7))
        let linear = min(1, max(0, (db + 42) / 30))
        return pow(linear, 0.6)
    }
}

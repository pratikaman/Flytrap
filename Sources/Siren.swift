import AVFoundation

/// Synthesized two-tone klaxon so no audio asset needs shipping.
final class Siren {
    private var engine: AVAudioEngine?
    private(set) var isPlaying = false

    // Render state lives in a reference type captured by the audio thread.
    private final class RenderState {
        var phase: Double = 0
        var clock: Double = 0
    }

    func start(volume: Float = 1.0) {
        guard !isPlaying else { return }
        let engine = AVAudioEngine()
        let sampleRate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        let sr = sampleRate > 0 ? sampleRate : 48_000
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1) else { return }

        let state = RenderState()
        let node = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            for frame in 0..<Int(frameCount) {
                // Two alternating 1.5 s phases so nobody habituates to either:
                //  A: personal-attack-alarm whoop — 6 sweeps/s through 2–3.4 kHz,
                //     the band where the ear is most sensitive.
                //  B: harsh hi-lo klaxon at 1400/1000 Hz, 4 alternations/s.
                let cycle = state.clock.truncatingRemainder(dividingBy: 3.0)
                let freq: Double
                if cycle < 1.5 {
                    let sweep = (cycle * 6.0).truncatingRemainder(dividingBy: 1.0)
                    freq = 2000.0 + 1400.0 * sweep
                } else {
                    freq = cycle.truncatingRemainder(dividingBy: 0.25) < 0.125 ? 1400.0 : 1000.0
                }
                state.phase += 2.0 * .pi * freq / sr
                if state.phase > 2.0 * .pi { state.phase -= 2.0 * .pi }
                state.clock += 1.0 / sr
                // tanh-clipped sine ≈ square wave: adds odd harmonics for bite
                // without the aliasing of a true square.
                let value = Float(tanh(4.0 * sin(state.phase))) * 0.95
                for buffer in buffers {
                    buffer.mData?.assumingMemoryBound(to: Float.self)[frame] = value
                }
            }
            return noErr
        }

        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = volume
        do {
            try engine.start()
            self.engine = engine
            isPlaying = true
        } catch {
            NSLog("Siren failed to start: \(error)")
        }
    }

    func stop() {
        engine?.stop()
        engine = nil
        isPlaying = false
    }
}

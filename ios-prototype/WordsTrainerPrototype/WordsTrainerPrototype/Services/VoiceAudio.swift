import AVFoundation

/// Microphone in and tutor's voice out for one call, with echo cancellation.
final class VoiceAudio {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let playFormat: AVAudioFormat
    private let sendFormat: AVAudioFormat
    private let onMicrophone: (Data) -> Void
    private var observers: [NSObjectProtocol] = []

    /// A phone call or another app has taken the audio away.
    var onInterrupted: (() -> Void)?

    init(sampleRate: Double, onMicrophone: @escaping (Data) -> Void) throws {
        guard let play = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let send = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 1, interleaved: true)
        else { throw CocoaError(.featureUnsupported) }
        playFormat = play
        sendFormat = send
        self.onMicrophone = onMicrophone
    }

    func start() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true)
        #if !targetEnvironment(simulator)
        // Without it the tutor would hear its own voice through the speaker.
        try engine.inputNode.setVoiceProcessingEnabled(true)
        #endif
        engine.attach(player)
        try connectAndRun()

        let center = NotificationCenter.default
        observers = [
            // Headphones were connected or removed.
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                guard let self else { return }
                do { try self.connectAndRun() } catch { self.onInterrupted?() }
            },
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { [weak self] note in
                let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                if raw == AVAudioSession.InterruptionType.began.rawValue { self?.onInterrupted?() }
            }
        ]
    }

    private func connectAndRun() throws {
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        engine.connect(player, to: engine.mainMixerNode, format: playFormat)
        let source = input.outputFormat(forBus: 0)
        guard source.sampleRate > 0, source.channelCount > 0,
              let converter = AVAudioConverter(from: source, to: sendFormat)
        else { throw CocoaError(.featureUnsupported) }
        converter.channelMap = [0]
        let sendFormat = sendFormat, onMicrophone = onMicrophone
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(source.sampleRate / 10), format: source) { buffer, _ in
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * sendFormat.sampleRate / source.sampleRate) + 32
            guard let out = AVAudioPCMBuffer(pcmFormat: sendFormat, frameCapacity: capacity) else { return }
            var isUsed = false
            converter.convert(to: out, error: nil) { _, status in
                status.pointee = isUsed ? .noDataNow : .haveData
                defer { isUsed = true }
                return isUsed ? nil : buffer
            }
            guard out.frameLength > 0, let samples = out.int16ChannelData else { return }
            onMicrophone(Data(bytes: samples[0], count: Int(out.frameLength) * 2))
        }
        engine.prepare()
        try engine.start()
        player.play()
    }

    /// 16-bit little-endian mono samples.
    func play(_ data: Data) {
        let count = data.count / 2
        guard count > 0, engine.isRunning,
              let buffer = AVAudioPCMBuffer(pcmFormat: playFormat, frameCapacity: AVAudioFrameCount(count)),
              let out = buffer.floatChannelData else { return }
        buffer.frameLength = AVAudioFrameCount(count)
        data.withUnsafeBytes { raw in
            for index in 0..<count {
                let sample = raw.loadUnaligned(fromByteOffset: index * 2, as: Int16.self)
                out[0][index] = Float(Int16(littleEndian: sample)) / 32768
            }
        }
        player.scheduleBuffer(buffer)
    }

    /// The learner started to speak, so the tutor stops at once.
    func stopPlaying() {
        player.stop()
        if engine.isRunning { player.play() }
    }

    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        engine.inputNode.removeTap(onBus: 0)
        player.stop()
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

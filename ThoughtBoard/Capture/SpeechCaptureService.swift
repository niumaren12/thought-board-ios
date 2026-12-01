import AVFoundation
import Foundation
import Speech

@MainActor
final class OnDeviceSpeechCapture: SpeechCaptureService {
    private let session = AVAudioSession.sharedInstance()
    private var engine: AVAudioEngine?
    private var input: SpeechAudioInput?
    private var task: SFSpeechRecognitionTask?
    private var captureID = UUID()
    private var ownsSession = false

    var needsPermission: Bool {
        let speech = SFSpeechRecognizer.authorizationStatus()
        return speech == .notDetermined
            || (speech == .authorized && AVAudioApplication.shared.recordPermission == .undetermined)
    }

    /// 只在用户显式按下语音键时请求权限。
    func requestAccess() async -> SpeechCaptureAccess {
        var speechStatus = SFSpeechRecognizer.authorizationStatus()
        if speechStatus == .notDetermined {
            speechStatus = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
        }
        guard speechStatus != .restricted else { return .restricted }
        guard speechStatus == .authorized, !Task.isCancelled else { return .denied }

        switch AVAudioApplication.shared.recordPermission {
        case .granted: return .granted
        case .denied: return .denied
        case .undetermined:
            let granted = await withCheckedContinuation { continuation in
                AVAudioApplication.requestRecordPermission { continuation.resume(returning: $0) }
            }
            return granted ? .granted : .denied
        @unknown default: return .restricted
        }
    }

    /// 一次按住只用同一个音频引擎，本机语音不可用时直接结束。
    func start(receive: @escaping @MainActor @Sendable (SpeechCaptureEvent) -> Void) throws {
        cancel()
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
              recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
            throw SpeechCaptureError.unavailable
        }
        do {
            try session.setCategory(.record, mode: .measurement, options: .allowBluetoothHFP)
            try session.setActive(true)
            ownsSession = true

            let engine = AVAudioEngine()
            let node = engine.inputNode
            let format = node.outputFormat(forBus: 0)
            guard format.channelCount > 0, format.sampleRate > 0 else { throw SpeechCaptureError.missingInput }

            self.engine = engine
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = true
            request.addsPunctuation = true
            request.taskHint = .dictation
            let input = SpeechAudioInput(request: request)
            self.input = input
            let captureID = self.captureID
            node.installTap(onBus: 0, bufferSize: 1_024, format: format) { [weak self] buffer, _ in
                if input.append(buffer) {
                    Task { @MainActor in
                        guard let self, self.captureID == captureID else { return }
                        receive(.speechPause)
                    }
                }
            }
            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                let update = result.map {
                    SpeechTranscriptUpdate(
                        text: $0.bestTranscription.formattedString,
                        utteranceStart: $0.speechRecognitionMetadata?.speechStartTimestamp,
                        utteranceDuration: $0.speechRecognitionMetadata?.speechDuration
                    )
                }
                let final = result?.isFinal ?? false
                let failed = error != nil
                Task { @MainActor in
                    guard let self, self.captureID == captureID else { return }
                    if let update { receive(.transcript(update)) }
                    if final, !failed, let update,
                       !update.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        receive(.finished)
                    } else if final || failed {
                        receive(.failure)
                    }
                }
            }
            engine.prepare()
            try engine.start()
        } catch {
            cancel()
            throw error
        }
    }

    /// 松手停麦，保留当前识别任务供回传最后的文字。
    func finishInput() {
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            self.engine = nil
            input?.finish()
            input = nil
        }
        if ownsSession {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            ownsSession = false
        }
    }

    /// 完整结束一次按压，并使已排队的旧回调失效。
    func cancel() {
        captureID = UUID()
        finishInput()
        task?.cancel()
        task = nil
    }
}

/// 音频只在内存里喂给当前请求。静音只给文字归并提供线索。
private final class SpeechAudioInput: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var lastSampleTime: TimeInterval = 0
    private var lastSpeechTime: TimeInterval?
    private var pauseReported = false

    init(request: SFSpeechAudioBufferRecognitionRequest) {
        self.request = request
    }

    /// 与音频 tap 同步，确保结束输入后不会再追加缓冲。
    func finish() {
        lock.lock()
        defer { lock.unlock() }
        request?.endAudio()
        request = nil
    }

    /// 识别自然停顿，录音和识别任务持续进行。
    func append(_ buffer: AVAudioPCMBuffer) -> Bool {
        let time = ProcessInfo.processInfo.systemUptime
        lock.lock()
        defer { lock.unlock() }
        request?.append(buffer)
        guard request != nil, time - lastSampleTime >= 1.0 / 18.0 else { return false }
        lastSampleTime = time

        let count = Int(buffer.frameLength)
        guard count > 0, let channel = buffer.floatChannelData?.pointee else { return false }
        var squareSum: Double = 0
        for index in stride(from: 0, to: count, by: 4) {
            let sample = Double(channel[index])
            squareSum += sample * sample
        }
        let decibels = 20 * log10(max(1e-7, sqrt(squareSum / Double((count + 3) / 4))))
        if decibels >= -42 {
            lastSpeechTime = time
            pauseReported = false
        }
        let pause = !pauseReported && (lastSpeechTime.map { time - $0 >= 0.75 } ?? false)
        if pause { pauseReported = true }
        return pause
    }
}

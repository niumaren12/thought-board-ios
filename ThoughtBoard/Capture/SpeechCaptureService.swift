import AVFoundation
import Foundation
import Speech

enum SpeechCaptureAccess {
    case granted, denied, restricted
}

enum SpeechCaptureError: Error {
    case unavailable, missingInput
}

enum SpeechCaptureEvent: Sendable {
    case transcript(String, isFinal: Bool)
    case level(Double)
    case failure
}

@MainActor
protocol SpeechCaptureService: AnyObject {
    func requestAccess() async -> SpeechCaptureAccess
    func start(receive: @escaping @MainActor @Sendable (SpeechCaptureEvent) -> Void) throws
    func finishInput()
    func cancel()
}

@MainActor
final class OnDeviceSpeechCapture: SpeechCaptureService {
    private let session = AVAudioSession.sharedInstance()
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var ownsSession = false

    /// 只在用户显式进入语音快记时请求权限。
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

    /// 每个段落独立建立收音和转写任务，本机识别不可用时终止，不走网络。
    func start(receive: @escaping @MainActor @Sendable (SpeechCaptureEvent) -> Void) throws {
        cancel()
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
              recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
            throw SpeechCaptureError.unavailable
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.taskHint = .dictation

        do {
            try session.setCategory(.record, mode: .measurement, options: .allowBluetoothHFP)
            try session.setActive(true)
            ownsSession = true

            let engine = AVAudioEngine()
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.channelCount > 0, format.sampleRate > 0 else { throw SpeechCaptureError.missingInput }

            let meter = SpeechLevelMeter()
            input.installTap(onBus: 0, bufferSize: 1_024, format: format) { buffer, _ in
                request.append(buffer)
                if let level = meter.read(buffer) {
                    Task { @MainActor in receive(.level(level)) }
                }
            }
            self.engine = engine
            self.request = request
            self.recognizer = recognizer
            task = recognizer.recognitionTask(with: request) { result, error in
                let text = result?.bestTranscription.formattedString
                let isFinal = result?.isFinal ?? false
                let failed = error != nil
                Task { @MainActor in
                    if let text { receive(.transcript(text, isFinal: isFinal)) }
                    if failed && !isFinal { receive(.failure) }
                }
            }
            engine.prepare()
            try engine.start()
        } catch {
            cancel()
            throw error
        }
    }

    /// 释放收音资源，允许识别器处理已进缓冲区的最后一段。
    func finishInput() {
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            self.engine = nil
            request?.endAudio()
        }
        if ownsSession {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            ownsSession = false
        }
    }

    /// 放弃本段任务，仅调用方已有的文字继续保留。
    func cancel() {
        finishInput()
        task?.cancel()
        task = nil
        request = nil
        recognizer = nil
    }
}

/// 由收音 tap 调用，节流后只向页面发送电平值。
private final class SpeechLevelMeter: @unchecked Sendable {
    private let lock = NSLock()
    private var lastTime: TimeInterval = 0

    func read(_ buffer: AVAudioPCMBuffer) -> Double? {
        let time = ProcessInfo.processInfo.systemUptime
        lock.lock()
        let shouldRead = time - lastTime >= 1.0 / 18.0
        if shouldRead { lastTime = time }
        lock.unlock()

        let count = Int(buffer.frameLength)
        guard shouldRead, count > 0, let channel = buffer.floatChannelData?.pointee else { return nil }
        var squareSum: Double = 0
        for index in stride(from: 0, to: count, by: 4) {
            let sample = Double(channel[index])
            squareSum += sample * sample
        }
        let decibels = 20 * log10(max(1e-7, sqrt(squareSum / Double((count + 3) / 4))))
        return min(1, max(0, (decibels + 58) / 46))
    }
}

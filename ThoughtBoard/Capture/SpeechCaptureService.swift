import AVFoundation
import Foundation
import Speech
import UIKit
#if DEBUG
import OSLog
#endif

@MainActor
final class OnDeviceSpeechCapture: SpeechCaptureService {
    private let session = AVAudioSession.sharedInstance()
    private var engine: AVAudioEngine?
    private var input: SpeechAudioInput?
    private var task: SFSpeechRecognitionTask?
    private var captureID = UUID()
    private var ownsSession = false
    private var previousHapticsSetting: Bool?
    #if DEBUG
    private let logger = Logger(subsystem: "app.local.c53a19.thoughtboard", category: "VoiceCapture")
    #endif

    var needsPermission: Bool {
        let speech = SFSpeechRecognizer.authorizationStatus()
        return speech == .notDetermined
            || (speech == .authorized && AVAudioApplication.shared.recordPermission == .undetermined)
    }

    /// 由按住录音或明确的预授权操作请求系统权限。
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

    /// 一次录音使用同一个音频引擎，按住录音继续沿用原来的停顿行为。
    func start(autoStopAfter: TimeInterval?, isQuickCapture: Bool,
               receive: @escaping @MainActor @Sendable (SpeechCaptureEvent) -> Void) throws {
        cancel()
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
              recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
            throw SpeechCaptureError.unavailable
        }
        do {
            try session.setCategory(.record, mode: .measurement, options: .allowBluetoothHFP)
            try session.setActive(true)
            ownsSession = true
            if isQuickCapture {
                previousHapticsSetting = session.allowHapticsAndSystemSoundsDuringRecording
                try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
            }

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
            let input = SpeechAudioInput(request: request, autoStopAfter: autoStopAfter)
            self.input = input
            let captureID = self.captureID
            node.installTap(onBus: 0, bufferSize: 1_024, format: format) { [weak self] buffer, _ in
                if let event = input.append(buffer) {
                    Task { @MainActor in
                        guard let self, self.captureID == captureID else { return }
                        receive(event)
                    }
                }
            }
            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                let update = result.map {
                    let transcription = $0.bestTranscription
                    var update = SpeechTranscriptUpdate(
                        text: transcription.formattedString,
                        utteranceStart: $0.speechRecognitionMetadata?.speechStartTimestamp,
                        utteranceDuration: $0.speechRecognitionMetadata?.speechDuration
                    )
                    if let first = transcription.segments.first, let last = transcription.segments.last {
                        update.useSegmentRange(start: first.timestamp, lastStart: last.timestamp, lastDuration: last.duration)
                    }
                    return update
                }
                let final = result?.isFinal ?? false
                let failed = error != nil
                let timedOut = (error as? SFSpeechError)?.code == .timeout
                Task { @MainActor in
                    guard let self, self.captureID == captureID else { return }
                    if let update {
                        if autoStopAfter != nil, !update.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            input.noteTranscript()
                        }
                        receive(.transcript(update))
                    }
                    if timedOut {
                        receive(.timedOut)
                    } else if final, !failed {
                        receive(.finished)
                    } else if failed {
                        receive(.failure)
                    }
                }
            }
            engine.prepare()
            try engine.start()
            if isQuickCapture {
                #if DEBUG
                logger.notice("语音快记已开始收音")
                #endif
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        } catch {
            cancel()
            throw error
        }
    }

    /// 移除输入后保留识别任务。自动停麦的触感避开权限恢复和录音会话关闭之间。
    func finishInput(automaticStop: Bool) {
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            self.engine = nil
            input?.finish()
            input = nil
        }
        let feedbackWhileAllowed = automaticStop && ownsSession && session.allowHapticsAndSystemSoundsDuringRecording
        if feedbackWhileAllowed { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
        if let previousHapticsSetting {
            try? session.setAllowHapticsAndSystemSoundsDuringRecording(previousHapticsSetting)
            self.previousHapticsSetting = nil
        }
        if ownsSession {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            ownsSession = false
        }
        if automaticStop && !feedbackWhileAllowed { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
    }

    /// 完整结束一次按压，并使已排队的旧回调失效。
    func cancel() {
        captureID = UUID()
        finishInput(automaticStop: false)
        task?.cancel()
        task = nil
    }
}

/// 音频只在内存里喂给当前请求，并报告短停顿和可配置的结束停顿。
private final class SpeechAudioInput: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var lastSampleTime: TimeInterval = 0
    private var silence: SpeechSilenceDetector

    init(request: SFSpeechAudioBufferRecognitionRequest, autoStopAfter: TimeInterval?) {
        self.request = request
        silence = SpeechSilenceDetector(autoStopAfter: autoStopAfter)
    }

    /// 与音频 tap 同步，确保结束输入后不会再追加缓冲。
    func finish() {
        lock.lock()
        defer { lock.unlock() }
        request?.endAudio()
        request = nil
    }

    /// 已收到文字才允许静音结束，开麦触感或单纯噪声不会提前结束快记。
    func noteTranscript() {
        lock.lock()
        defer { lock.unlock() }
        silence.noteTranscript(at: ProcessInfo.processInfo.systemUptime)
    }

    /// 保留原来的声音能量采样，只将采样结果交给停顿检测。
    func append(_ buffer: AVAudioPCMBuffer) -> SpeechCaptureEvent? {
        let time = ProcessInfo.processInfo.systemUptime
        lock.lock()
        defer { lock.unlock() }
        request?.append(buffer)
        guard request != nil, time - lastSampleTime >= 1.0 / 18.0 else { return nil }
        lastSampleTime = time

        let count = Int(buffer.frameLength)
        guard count > 0, let channel = buffer.floatChannelData?.pointee else { return nil }
        var squareSum: Double = 0
        for index in stride(from: 0, to: count, by: 4) {
            let sample = Double(channel[index])
            squareSum += sample * sample
        }
        let decibels = 20 * log10(max(1e-7, sqrt(squareSum / Double((count + 3) / 4))))
        return silence.sample(voiced: decibels >= -42, at: time)
    }
}

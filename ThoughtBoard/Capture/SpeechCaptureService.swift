import AVFoundation
import Foundation
import Speech

@MainActor
final class OnDeviceSpeechCapture: SpeechCaptureService {
    private let session = AVAudioSession.sharedInstance()
    private var engine: AVAudioEngine?
    private var input: SpeechAudioInput?
    private var task: SFSpeechRecognitionTask?
    private var pendingRequest: SFSpeechAudioBufferRecognitionRequest?
    private var rolloverTimer: Task<Void, Never>?
    private var recognizer: SFSpeechRecognizer?
    private var receive: (@MainActor @Sendable (SpeechCaptureEvent) -> Void)?
    private var taskID = UUID()
    private var captureID = UUID()
    private var taskStartedAt: TimeInterval = 0
    private var taskHasTranscript = false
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
            self.recognizer = recognizer
            self.receive = receive
            let input = SpeechAudioInput()
            self.input = input
            let captureID = self.captureID
            node.installTap(onBus: 0, bufferSize: 1_024, format: format) { [weak self] buffer, _ in
                if let sample = input.append(buffer) {
                    Task { @MainActor in
                        guard let self, self.captureID == captureID else { return }
                        receive(.level(sample.level))
                        if sample.pause { self.notePause() }
                    }
                }
            }
            let request = makeRequest()
            input.setRequest(request)
            startTask(recognizer, request: request)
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
            // 暂存请求先脱离麦克风，等接上识别任务后再发送输入结束标志。
            input?.setRequest(nil, finishPrevious: pendingRequest == nil)
        }
        if ownsSession {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            ownsSession = false
        }
    }

    /// 完整结束一次按压，并使已排队的旧回调失效。
    func cancel() {
        taskID = UUID()
        captureID = UUID()
        finishInput()
        rolloverTimer?.cancel()
        rolloverTimer = nil
        task?.cancel()
        task = nil
        pendingRequest = nil
        input = nil
        recognizer = nil
        receive = nil
    }

    /// 每个分段用请求自己的内存缓冲，并始终强制设备端中文识别。
    private func makeRequest() -> SFSpeechAudioBufferRecognitionRequest {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        return request
    }

    /// 上一个任务已结束或主动取消后，才启动该请求的识别。
    private func startTask(_ recognizer: SFSpeechRecognizer, request: SFSpeechAudioBufferRecognitionRequest) {
        let id = UUID()
        taskID = id
        taskStartedAt = ProcessInfo.processInfo.systemUptime
        taskHasTranscript = false
        task?.cancel()
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let update = result.map {
                SpeechTranscriptUpdate(
                    text: $0.bestTranscription.formattedString,
                    utteranceStart: $0.speechRecognitionMetadata?.speechStartTimestamp,
                    utteranceDuration: $0.speechRecognitionMetadata?.speechDuration
                )
            }
            let isFinal = result?.isFinal ?? false
            let failure = error as NSError?
            let noSpeech = failure?.domain == "kAFAssistantErrorDomain" && failure?.code == 1110
            let failed = failure != nil
            Task { @MainActor in
                guard let self, self.taskID == id, let receive = self.receive else { return }
                if let update {
                    if !update.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        self.taskHasTranscript = true
                    }
                    receive(.transcript(update))
                }
                guard isFinal || failed else { return }
                self.endTask(id: id, succeeded: isFinal, noSpeech: noSpeech)
            }
        }
    }

    /// 一句话结束后，把后续麦克风缓冲交给新请求，同时给旧任务短暂时间处理尾句。
    private func notePause() {
        guard engine != nil, pendingRequest == nil, let receive, let recognizer, let input else { return }
        guard taskHasTranscript, input.isQuiet, recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
            receive(.speechPause)
            return
        }

        let request = makeRequest()
        pendingRequest = request
        input.setRequest(request)
        let id = taskID
        rolloverTimer = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            self?.continueWithPendingRequest(after: id)
        }
    }

    /// 确认旧文字后转写新段。即使已经松手，也处理目前已收集的新段声音。
    private func continueWithPendingRequest(after id: UUID) {
        guard taskID == id, let request = pendingRequest, let recognizer, let receive else { return }
        rolloverTimer?.cancel()
        rolloverTimer = nil
        pendingRequest = nil
        receive(.segmentEnded)
        startTask(recognizer, request: request)
        if engine == nil { request.endAudio() }
    }

    /// 系统也可以自行结束当前任务；若用户仍按住就接续转写。
    private func endTask(id: UUID, succeeded: Bool, noSpeech: Bool) {
        guard taskID == id, let receive else { return }
        if pendingRequest != nil {
            continueWithPendingRequest(after: id)
            return
        }
        guard engine != nil, let recognizer, let input else {
            receive(succeeded || noSpeech ? .finished : .failure)
            return
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - taskStartedAt
        guard elapsed >= 0.5, succeeded || noSpeech,
              recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
            receive(.failure)
            return
        }
        let request = makeRequest()
        input.setRequest(request)
        receive(.segmentEnded)
        startTask(recognizer, request: request)
    }
}

/// 由音频 tap 逐帧喂给本机识别器。切换请求时同步结束旧段，原始音频不落盘。
private final class SpeechAudioInput: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var lastMeterTime: TimeInterval = 0
    private var lastSpeechTime: TimeInterval?
    private var pauseReported = false

    /// 音频线程发布停顿后主线程可能晚到。只在麦克风仍然安静时主动换段。
    var isQuiet: Bool {
        lock.lock()
        defer { lock.unlock() }
        return pauseReported
    }

    func setRequest(_ request: SFSpeechAudioBufferRecognitionRequest?, finishPrevious: Bool = true) {
        lock.lock()
        defer { lock.unlock() }
        if finishPrevious { self.request?.endAudio() }
        self.request = request
    }

    /// 节流返回电平，记录安静间隔以区分后续辨认的下一句。
    func append(_ buffer: AVAudioPCMBuffer) -> (level: Double, pause: Bool)? {
        let time = ProcessInfo.processInfo.systemUptime
        lock.lock()
        defer { lock.unlock() }
        request?.append(buffer)
        guard time - lastMeterTime >= 1.0 / 18.0 else { return nil }
        lastMeterTime = time

        let count = Int(buffer.frameLength)
        guard count > 0, let channel = buffer.floatChannelData?.pointee else { return nil }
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
        return (min(1, max(0, (decibels + 58) / 46)), pause)
    }
}

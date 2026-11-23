import Foundation
import Observation

struct VoiceCaptureDraft: Codable {
    let id: UUID
    let projectID: UUID?
    var text: String
    var updatedAt = Date()
    var recordedDuration: TimeInterval? = nil
}

struct VoiceCaptureDraftFile {
    private let url: URL

    init(url: URL = URL.applicationSupportDirectory
        .appending(path: "VoiceCapture", directoryHint: .isDirectory)
        .appending(path: "draft.json")) {
        self.url = url
    }

    func load() throws -> VoiceCaptureDraft? {
        do {
            return try JSONDecoder().decode(VoiceCaptureDraft.self, from: Data(contentsOf: url))
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
            return nil
        }
    }

    /// 原子地替换受系统保护的文字草稿。
    func save(_ draft: VoiceCaptureDraft) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        try JSONEncoder().encode(draft).write(to: url, options: [.atomic, .completeFileProtection])
    }

    func remove() throws {
        do {
            try FileManager.default.removeItem(at: url)
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileNoSuchFileError {
            // 草稿已经不存在，无需清理。
        }
    }
}

@MainActor
@Observable
final class VoiceCaptureState {
    enum Phase: Equatable {
        case idle, requestingPermission, preparing, recording, paused, finalizing, ready, editing
        case denied, restricted, unavailable, draftUnavailable, saved, closed
    }

    private(set) var phase: Phase = .idle
    private(set) var draft: VoiceCaptureDraft
    private(set) var committed = ""
    private(set) var partial = ""
    private(set) var level = 0.0
    private(set) var usingLocalRecognition = false
    private(set) var notice: String?
    private(set) var draftWriteFailed = false
    private(set) var unstableSuffixLength = 0

    @ObservationIgnored private let service: any SpeechCaptureService
    @ObservationIgnored private let file: VoiceCaptureDraftFile
    @ObservationIgnored private let isAlreadySaved: (UUID) -> Bool
    @ObservationIgnored private var recognitionID = UUID()
    @ObservationIgnored private var silenceTimer: Task<Void, Never>?
    @ObservationIgnored private var finishTimer: Task<Void, Never>?
    @ObservationIgnored private var resumedAt: TimeInterval?
    @ObservationIgnored private var recorded: TimeInterval = 0
    @ObservationIgnored private var appInBackground = false
    @ObservationIgnored private var lastPersistedText: String?

    init(projectID: UUID?, service: (any SpeechCaptureService)? = nil,
         file: VoiceCaptureDraftFile = VoiceCaptureDraftFile(),
         isAlreadySaved: @escaping (UUID) -> Bool = { _ in false }) {
        self.service = service ?? OnDeviceSpeechCapture()
        self.file = file
        self.isAlreadySaved = isAlreadySaved
        self.draft = VoiceCaptureDraft(id: UUID(), projectID: projectID, text: "")
    }

    var hasText: Bool { !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var canSave: Bool {
        hasText && [.recording, .paused, .editing, .denied, .restricted, .unavailable].contains(phase)
    }

    var canRetryAudio: Bool { [.paused, .denied, .unavailable].contains(phase) }

    var canSwitchToText: Bool { [.paused, .denied, .restricted, .unavailable].contains(phase) }

    /// 已恢复的草稿回到暂停状态，需要显式开始下一段录音。
    func open() async {
        guard [.idle, .draftUnavailable].contains(phase) else { return }
        do {
            if let existing = try file.load(), !existing.text.isEmpty {
                if isAlreadySaved(existing.id) {
                    // 提交后如果应用先退出，旧草稿不能继续写入已经保存的 ID。
                    try? file.remove()
                } else {
                    draft = existing
                    committed = existing.text
                    lastPersistedText = existing.text
                    recorded = existing.recordedDuration ?? 0
                    notice = "上次的文字还在。"
                    phase = .paused
                    return
                }
            }
        } catch {
            notice = "暂时读不到上次的草稿，解锁后可以再试。"
            phase = .draftUnavailable
            return
        }
        await resume()
    }

    /// 新段的识别回调只修改当前段落，迟到的旧回调会被丢弃。
    func resume() async {
        guard [.idle, .paused, .denied, .unavailable].contains(phase), !appInBackground else { return }
        let requestID = UUID()
        recognitionID = requestID
        phase = .requestingPermission
        notice = nil
        let access = await service.requestAccess()
        guard recognitionID == requestID, !appInBackground else { return }
        switch access {
        case .denied:
            phase = .denied
            notice = "语音快记需要麦克风和语音识别权限。"
            return
        case .restricted:
            phase = .restricted
            notice = "这台设备限制了语音识别，可先输入文字。"
            return
        case .granted: break
        }

        phase = .preparing
        await Task.yield()
        guard recognitionID == requestID, !appInBackground else { return }
        do {
            try service.start { [weak self] event in self?.receive(event, id: requestID) }
            phase = .recording
            usingLocalRecognition = true
            resumedAt = ProcessInfo.processInfo.systemUptime
            silenceTimer = Task { [weak self] in
                try? await Task.sleep(for: .seconds(8))
                guard !Task.isCancelled, let self, self.recognitionID == requestID,
                      self.phase == .recording, self.partial.isEmpty else { return }
                self.notice = "没听清，可以再说一次。"
            }
        } catch SpeechCaptureError.unavailable {
            phase = .unavailable
            notice = "这台设备暂不能本机转写，可先输入文字。"
        } catch {
            phase = .paused
            notice = "暂时无法用麦克风，刚才的文字还在。"
        }
    }

    func pause() {
        guard phase == .recording else { return }
        stopActiveSegment()
        phase = .paused
    }

    /// 等待最后识别结果；超时保留在编辑态，避免自动提交不完整内容。
    func confirm() {
        guard canSave else { return }
        guard phase == .recording else {
            phase = .ready
            return
        }
        phase = .finalizing
        silenceTimer?.cancel()
        freezeTimer()
        service.finishInput()
        finishTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self, self.phase == .finalizing else { return }
            self.stopActiveSegment()
            self.phase = .editing
            self.notice = "已保留当前文字，可再校对。"
        }
    }

    func useEditableText() {
        stopActiveSegment()
        notice = nil
        phase = .editing
    }

    func updateText(_ value: String) {
        guard phase == .editing else { return }
        committed = value
        persist(value)
    }

    func saved() {
        service.cancel()
        phase = .saved
        // 已保存的记录与草稿共享 UUID。即便清理失败，重新提交也不会重复创建。
        try? file.remove()
    }

    func saveFailed() {
        phase = .editing
        notice = "文字还在，没能保存，请再试一次。"
    }

    @discardableResult
    func discard() -> Bool {
        stopActiveSegment()
        do {
            try file.remove()
            phase = .closed
            return true
        } catch {
            notice = "没能清除草稿，可以再试一次。"
            phase = .editing
            return false
        }
    }

    func sceneActive() { appInBackground = false }

    func sceneInactive(background: Bool) {
        appInBackground = background || appInBackground
        if phase == .recording || phase == .finalizing {
            interrupted()
        } else if background && [.requestingPermission, .preparing].contains(phase) {
            stopActiveSegment()
            phase = .paused
        }
    }

    func interrupted() {
        guard [.recording, .finalizing].contains(phase) else { return }
        stopActiveSegment()
        notice = "转写暂停了，刚才的文字还在。"
        phase = .paused
    }

    /// 离开录音界面时结束监听，并保留尚未明确保存或放弃的文字。
    func leave() {
        guard ![.saved, .closed, .draftUnavailable].contains(phase) else { return }
        stopActiveSegment()
        phase = .closed
    }

    func formattedDuration() -> String {
        let running = resumedAt.map { ProcessInfo.processInfo.systemUptime - $0 } ?? 0
        let seconds = Int(max(0, recorded + running))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    private func receive(_ event: SpeechCaptureEvent, id: UUID) {
        guard recognitionID == id, [.recording, .finalizing].contains(phase) else { return }
        switch event {
        case .level(let rms):
            if phase == .recording { level = level * 0.38 + rms * 0.62 }
        case .transcript(let text, let isFinal):
            if !text.isEmpty {
                let matchingPrefix = zip(partial, text).prefix { $0.0 == $0.1 }.count
                unstableSuffixLength = isFinal ? 0 : min(9, text.count - matchingPrefix)
                partial = text
                persist(joining(committed, partial))
                if phase == .recording { notice = nil }
            }
            guard isFinal else { return }
            let shouldSave = phase == .finalizing
            stopActiveSegment()
            phase = shouldSave && hasText ? .ready : .paused
            if !hasText { notice = "没听清，可以再说一次。" }
        case .failure:
            let wasFinalizing = phase == .finalizing
            stopActiveSegment()
            phase = wasFinalizing ? .editing : .paused
            notice = wasFinalizing ? "已保留当前文字，可再校对。" : "转写暂停了，刚才的文字还在。"
        }
    }

    private func stopActiveSegment() {
        recognitionID = UUID()
        silenceTimer?.cancel()
        finishTimer?.cancel()
        freezeTimer()
        service.cancel()
        level = 0
        committed = joining(committed, partial)
        partial = ""
        unstableSuffixLength = 0
        persist(committed, force: draftWriteFailed || (draft.recordedDuration ?? 0) != recorded)
    }

    private func freezeTimer() {
        if let resumedAt { recorded += ProcessInfo.processInfo.systemUptime - resumedAt }
        resumedAt = nil
    }

    private func joining(_ prefix: String, _ suffix: String) -> String {
        guard !prefix.isEmpty, !suffix.isEmpty else { return prefix + suffix }
        return prefix + (prefix.hasSuffix("\n") || suffix.hasPrefix("\n") ? "" : "\n") + suffix
    }

    private func persist(_ text: String, force: Bool = false) {
        draft.text = text
        guard force || lastPersistedText != text else { return }
        draft.updatedAt = Date()
        draft.recordedDuration = recorded + (resumedAt.map { ProcessInfo.processInfo.systemUptime - $0 } ?? 0)
        do {
            let hasContent = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if !hasContent {
                if lastPersistedText != nil { try file.remove() }
            } else {
                try file.save(draft)
            }
            lastPersistedText = hasContent ? text : nil
            draftWriteFailed = false
        } catch {
            draftWriteFailed = true
        }
    }
}

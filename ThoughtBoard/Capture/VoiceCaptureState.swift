import Foundation
import Observation

enum SpeechCaptureAccess {
    case granted, denied, restricted
}

enum SpeechCaptureError: Error {
    case unavailable, missingInput
}

enum SpeechCaptureEvent: Sendable {
    case transcript(SpeechTranscriptUpdate)
    case speechPause
    case finished
    case failure
}

enum VoicePressEvent {
    case began, ended, cancelled, accessibilityActivate
}

@MainActor
protocol SpeechCaptureService: AnyObject {
    var needsPermission: Bool { get }
    func requestAccess() async -> SpeechCaptureAccess
    func start(receive: @escaping @MainActor @Sendable (SpeechCaptureEvent) -> Void) throws
    func finishInput()
    func cancel()
}

struct VoiceCaptureDraft: Codable {
    let id: UUID
    let projectID: UUID?
    var text: String
    var updatedAt = Date()
}

struct VoiceCaptureDraftFile {
    private let url: URL

    init(url: URL = URL.applicationSupportDirectory
        .appending(path: "VoiceCapture", directoryHint: .isDirectory)
        .appending(path: "draft.json")) {
        self.url = url
    }

    /// 各项目独立保留原始转写，首页继续使用旧版的草稿路径。
    init(projectID: UUID?) {
        if let projectID {
            self.init(url: URL.applicationSupportDirectory
                .appending(path: "VoiceCapture", directoryHint: .isDirectory)
                .appending(path: projectID.uuidString + ".json"))
        } else {
            self.init()
        }
    }

    /// 将上一版本留在共用路径的项目草稿移到原项目。
    static func migrateLegacyProjectDraft() throws {
        let source = VoiceCaptureDraftFile()
        guard let draft = try source.load(), let projectID = draft.projectID else { return }
        let target = VoiceCaptureDraftFile(projectID: projectID)
        if let current = try target.load() {
            if current.id == draft.id { try source.remove() }
        } else {
            try target.save(draft)
            try source.remove()
        }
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
        case idle, requestingPermission, preparing, recording, finalizing, editing
        case denied, restricted, unavailable, draftUnavailable, saved, closed
    }

    private(set) var phase: Phase = .idle
    private(set) var draft: VoiceCaptureDraft
    private(set) var notice: String?
    private(set) var draftWriteFailed = false
    private(set) var accessibilityRecording = false

    @ObservationIgnored private let projectID: UUID?
    @ObservationIgnored private let write: (String, UUID, UUID?) throws -> Void
    @ObservationIgnored private let service: any SpeechCaptureService
    @ObservationIgnored private let file: VoiceCaptureDraftFile
    @ObservationIgnored private let isAlreadySaved: (UUID) -> Bool
    @ObservationIgnored private let finalizationTimeout: Duration
    @ObservationIgnored private var recognitionID = UUID()
    @ObservationIgnored private var permissionTask: Task<Void, Never>?
    @ObservationIgnored private var silenceTimer: Task<Void, Never>?
    @ObservationIgnored private var finishTimer: Task<Void, Never>?
    @ObservationIgnored private var pressActive = false
    @ObservationIgnored private var appIsActive = true
    @ObservationIgnored private var committed = ""
    @ObservationIgnored private var transcript = SpeechTranscript()
    @ObservationIgnored private var lastPersistedText: String?

    init(projectID: UUID?, service: any SpeechCaptureService,
         file: VoiceCaptureDraftFile = VoiceCaptureDraftFile(), finalizationTimeout: Duration = .seconds(2),
         isAlreadySaved: @escaping (UUID) -> Bool = { _ in false },
         write: @escaping (String, UUID, UUID?) throws -> Void) {
        self.projectID = projectID
        self.write = write
        self.service = service
        self.file = file
        self.finalizationTimeout = finalizationTimeout
        self.isAlreadySaved = isAlreadySaved
        self.draft = VoiceCaptureDraft(id: UUID(), projectID: projectID, text: "")
    }

    var hasText: Bool { !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var canSave: Bool {
        hasText && [.editing, .denied, .restricted, .unavailable].contains(phase)
    }
    var canBeginPress: Bool { [.idle, .editing, .saved, .closed].contains(phase) }
    var isCapturing: Bool { [.requestingPermission, .preparing, .recording, .finalizing].contains(phase) }
    var canSwitchToText: Bool { [.denied, .restricted, .unavailable, .draftUnavailable].contains(phase) }

    /// 进入归属范围时恢复草稿，收音始终由明确的按压事件启动。
    func open() {
        guard [.idle, .draftUnavailable].contains(phase) else { return }
        do {
            if let existing = try file.load(), !existing.text.isEmpty {
                guard existing.projectID == projectID else {
                    phase = .draftUnavailable
                    notice = "暂时读不到上次的草稿，稍后可以再试。"
                    return
                }
                if isAlreadySaved(existing.id) {
                    try? file.remove()
                } else {
                    draft = existing
                    committed = existing.text
                    lastPersistedText = existing.text
                    notice = "上次的文字还在。"
                    phase = .editing
                    return
                }
            }
            phase = .idle
            notice = nil
        } catch {
            notice = "暂时读不到上次的草稿，解锁后可以再试。"
            phase = .draftUnavailable
        }
    }

    /// 无障碍激活可用两次操作完成录音，触摸则由按住、松手或取消收尾。
    func press(_ event: VoicePressEvent) {
        switch event {
        case .began:
            beginPress(accessible: false)
        case .accessibilityActivate:
            if accessibilityRecording { release() }
            else { beginPress(accessible: true) }
        case .ended:
            if !accessibilityRecording { release() }
        case .cancelled:
            if !accessibilityRecording { interrupted() }
        }
    }

    /// 权限弹窗会接管当前按压，授权后等下一次明确操作再开麦。
    private func beginPress(accessible: Bool) {
        if phase == .draftUnavailable { open() }
        guard canBeginPress, appIsActive else { return }
        if phase == .saved || phase == .closed {
            draft = VoiceCaptureDraft(id: UUID(), projectID: projectID, text: "")
            committed = ""
            lastPersistedText = nil
            draftWriteFailed = false
        }
        pressActive = true
        accessibilityRecording = accessible
        let requestID = UUID()
        recognitionID = requestID
        let needsNewPress = service.needsPermission
        phase = .requestingPermission
        notice = nil
        permissionTask = Task { [weak self] in
            await self?.prepare(id: requestID, needsNewPress: needsNewPress)
        }
    }

    /// 同一次按压仍有效并且界面仍在前台，才开启音频会话。
    private func prepare(id: UUID, needsNewPress: Bool) async {
        let access = await service.requestAccess()
        guard recognitionID == id, !Task.isCancelled else { return }
        permissionTask = nil
        switch access {
        case .denied:
            stop(phase: .denied, notice: "语音快记需要麦克风和语音识别权限。")
        case .restricted:
            stop(phase: .restricted, notice: "这台设备限制了语音识别，可先输入文字。")
        case .granted:
            guard pressActive, appIsActive, !needsNewPress else {
                stop(phase: hasText ? .editing : .idle)
                return
            }
            phase = .preparing
            await Task.yield()
            guard recognitionID == id, pressActive, appIsActive else { return }
            do {
                phase = .recording
                try service.start { [weak self] event in self?.receive(event, id: id) }
                guard recognitionID == id, phase == .recording else { return }
                silenceTimer = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(8))
                    guard !Task.isCancelled, let self, self.recognitionID == id,
                          self.phase == .recording, self.transcript.text.isEmpty else { return }
                    self.notice = "没听清，可以再说一次。"
                }
            } catch SpeechCaptureError.unavailable {
                stop(phase: .unavailable, notice: "这台设备暂不能本机转写，可先输入文字。")
            } catch {
                stop(phase: .unavailable, notice: "暂时无法用麦克风，刚才的文字还在。")
            }
        }
    }

    /// 松手立即停止收音，最多等待两秒后进入可编辑草稿。
    private func release() {
        guard pressActive else { return }
        pressActive = false
        accessibilityRecording = false
        if phase == .preparing {
            stop(phase: .editing)
            return
        }
        guard phase == .recording else { return }
        let id = recognitionID
        phase = .finalizing
        silenceTimer?.cancel()
        service.finishInput()
        guard phase == .finalizing else { return }
        finishTimer = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: self.finalizationTimeout)
            guard !Task.isCancelled, self.recognitionID == id, self.phase == .finalizing else { return }
            self.stop(phase: .editing, notice: self.hasText ? "已保留当前文字，可再校对。" : "没听清，可以再说一次。")
        }
    }

    /// 权限或设备能力不可用时，让用户返回文字输入。
    func useEditableText() {
        guard phase != .draftUnavailable else { return }
        stop(phase: .editing)
    }

    /// 点编辑区直接用文字输入，也保留未能读出的磁盘草稿。
    func useEditableTextIfNeeded() {
        if canSwitchToText { useEditableText() }
    }

    /// 收起失败提示并保留最后一份转写。
    func dismissNotice() {
        useEditableTextIfNeeded()
        notice = nil
    }

    func updateText(_ value: String) {
        guard phase == .editing else { return }
        committed = value
        persist(value)
    }

    /// 自然结束及手动校对共用同一保存路径，同一草稿 ID 在重试时保持不变。
    @discardableResult
    func confirmSave() -> Bool {
        guard canSave else { return false }
        do {
            try write(draft.text, draft.id, draft.projectID)
            phase = .saved
            try? file.remove()
            return true
        } catch {
            phase = .editing
            notice = "文字还在，没能保存，请再试一次。"
            return false
        }
    }

    func sceneActive() { appIsActive = true }

    /// 跳去系统设置后允许下一次按压重新检查授权。
    func willOpenSettings() {
        if phase == .denied || phase == .restricted { useEditableText() }
    }

    /// 系统授权面板可能导致 inactive，仍让权限流程结束，但丢弃开麦意图。
    func sceneInactive(background: Bool) {
        appIsActive = false
        interrupted()
        if background, phase == .requestingPermission { stop(phase: .editing) }
    }

    func interrupted() {
        if phase == .requestingPermission {
            pressActive = false
            accessibilityRecording = false
        } else if [.preparing, .recording, .finalizing].contains(phase) {
            stop(phase: .editing, notice: "转写暂停了，刚才的文字还在。")
        }
    }

    /// 离开界面后，权限结果和识别结果都不能重新开启或改变草稿。
    func leave() {
        guard ![.saved, .closed, .draftUnavailable].contains(phase) else { return }
        stop(phase: .closed)
    }

    /// 一次按住只收一个任务。仅松手后的正常最终结果自动保存。
    private func receive(_ event: SpeechCaptureEvent, id: UUID) {
        guard recognitionID == id, [.recording, .finalizing].contains(phase) else { return }
        switch event {
        case .speechPause:
            transcript.notePause()
        case .transcript(let update):
            transcript.update(update)
            persist(SpeechTranscript.join(committed, transcript.text))
            if !transcript.text.isEmpty { silenceTimer?.cancel(); notice = nil }
        case .finished:
            let saveOnRelease = phase == .finalizing && !transcript.text.isEmpty
            if phase == .recording {
                interrupted()
            } else {
                stop(phase: .editing, notice: saveOnRelease ? nil : "没听清，可以再说一次。")
                if saveOnRelease { confirmSave() }
            }
        case .failure:
            if phase == .recording {
                interrupted()
            } else {
                stop(phase: .editing, notice: hasText ? "已保留当前文字，可再校对。" : "没听清，可以再说一次。")
            }
        }
    }

    /// 先作废当前回调，再释放资源和保留已收到的文字。
    private func stop(phase: Phase, notice: String? = nil) {
        recognitionID = UUID()
        permissionTask?.cancel()
        permissionTask = nil
        silenceTimer?.cancel()
        finishTimer?.cancel()
        pressActive = false
        accessibilityRecording = false
        service.cancel()
        committed = SpeechTranscript.join(committed, transcript.text)
        transcript = SpeechTranscript()
        persist(committed, force: draftWriteFailed)
        self.notice = notice
        self.phase = phase
    }

    /// 写回实际文本。清空已恢复草稿时移除原文件。
    private func persist(_ text: String, force: Bool = false) {
        draft.text = text
        guard force || lastPersistedText != text else { return }
        draft.updatedAt = Date()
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

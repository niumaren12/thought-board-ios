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
    case silenceLimit
    case finished
    case timedOut
    case failure
}

enum VoicePressEvent: Equatable {
    case drag(upward: CGFloat)
    case began, ended, cancelled, accessibilityActivate
}

@MainActor
protocol SpeechCaptureService: AnyObject {
    var needsPermission: Bool { get }
    func requestAccess() async -> SpeechCaptureAccess
    func start(autoStopAfter: TimeInterval?, isQuickCapture: Bool,
               receive: @escaping @MainActor @Sendable (SpeechCaptureEvent) -> Void) throws
    func finishInput(automaticStop: Bool)
    func cancel()
}

struct VoiceCaptureDraft: Codable {
    let id: UUID
    let projectID: UUID?
    var text: String
    var updatedAt = Date()
    // 旧草稿文件只会存语音，因此缺省值也视为含语音。
    var containsSpeech: Bool? = false

    var source: IdeaSource { containsSpeech == false ? .typed : .speech }
}

struct VoiceCaptureDraftFile {
    private let url: URL

    init(url: URL = URL.applicationSupportDirectory
        .appending(path: "VoiceCapture", directoryHint: .isDirectory)
        .appending(path: "draft.json")) {
        self.url = url
    }

    /// 首页与各项目分别保留转写草稿。
    init(projectID: UUID?) {
        if let projectID {
            self.init(url: URL.applicationSupportDirectory
                .appending(path: "VoiceCapture", directoryHint: .isDirectory)
                .appending(path: projectID.uuidString + ".json"))
        } else {
            self.init()
        }
    }

    /// 先持久化目标草稿再移除源文件，重试时保留两份不同的草稿。
    func move(_ draft: VoiceCaptureDraft, to target: VoiceCaptureDraftFile, projectID: UUID?) throws {
        if let current = try target.load(), !current.text.isEmpty {
            if current.id == draft.id { try remove() }
            return
        }
        try target.save(VoiceCaptureDraft(id: draft.id, projectID: projectID, text: draft.text,
                                          updatedAt: draft.updatedAt, containsSpeech: draft.containsSpeech))
        try remove()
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
    private(set) var dictatedCaret: Int?
    private(set) var keyboardRequest: UUID?

    enum QuickCaptureTiming {
        /// 菜单偏好只影响下一次快记。首次使用时由用户主动结束。
        static let pauseAutoStopPreferenceKey = "quickCapturePauseAutoStop"
        static let pauseAutoStopDefault = false

        /// 首段非空转写后允许的连续静音时长，之后的有声采样会重置计时。
        static let pauseAfterTranscript: TimeInterval = 3
        /// 从开麦到仍无转写时显示提示的时长。
        static let noTranscriptNoticeDelay: Duration = .seconds(8)
        /// 从开麦起一直没有非空转写时的停麦时长。
        static let noTranscriptTimeout: Duration = .seconds(30)
        /// 首段非空转写后，从最近一次文字变化起算的停麦时长。
        static let unchangedTranscriptTimeout: Duration = .seconds(5)
        /// 从实际开麦起算的单次语音快记绝对时限。
        static let hardCaptureTimeout: Duration = .seconds(50)
    }

    private static let noTranscriptNotice = "没听清，可以再说一次。"
    private static let waitingForTranscriptNotice = "还在听，想好了再说。"
    private static let manualNoTranscriptEndNotice = "录音已结束，没有新增文字。"
    private static let recognitionTimedOutNotice = "本次语音识别已到时限，可再次开麦。"
    private static let retainedTranscriptNotice = "草稿已保留，可再次开麦。"

    var isQuickCapture: Bool { quickBaseline != nil }

    @ObservationIgnored private let projectID: UUID?
    @ObservationIgnored private let write: ((VoiceCaptureDraft) throws -> Void)?
    @ObservationIgnored private let service: any SpeechCaptureService
    @ObservationIgnored private let file: VoiceCaptureDraftFile?
    @ObservationIgnored private let recoverDraft: (() throws -> Void)?
    @ObservationIgnored private let isAlreadySaved: (UUID) -> Bool
    @ObservationIgnored private let finalizationTimeout: Duration
    @ObservationIgnored private let quickCaptureSilence: TimeInterval
    @ObservationIgnored private let noTranscriptNoticeDelay: Duration
    @ObservationIgnored private let noTranscriptTimeout: Duration
    @ObservationIgnored private let unchangedTranscriptTimeout: Duration
    @ObservationIgnored private let hardCaptureTimeout: Duration
    @ObservationIgnored private var reachedHardLimit = false
    @ObservationIgnored private var authorizingQuickCapture = false
    @ObservationIgnored private var pendingTyping: Task<Void, Never>?
    private(set) var undoSpeech: VoiceCaptureDraft?
    private(set) var secondsLeft: Int?
    @ObservationIgnored private var countdown: Task<Void, Never>?
    private var quickBaseline: VoiceCaptureDraft?
    @ObservationIgnored private var holdBaseline: VoiceCaptureDraft?
    private(set) var cancelArmed = false
    @ObservationIgnored private var pauseAutoStop = false
    @ObservationIgnored private var recognitionID = UUID()
    @ObservationIgnored private var permissionTask: Task<Void, Never>?
    @ObservationIgnored private var noTranscriptTimer: Task<Void, Never>?
    @ObservationIgnored private var unchangedTranscriptTimer: Task<Void, Never>?
    @ObservationIgnored private var hardLimitTimer: Task<Void, Never>?
    @ObservationIgnored private var finishTimer: Task<Void, Never>?
    @ObservationIgnored private var pressActive = false
    @ObservationIgnored private var appIsActive = true
    @ObservationIgnored private var insertion: Insertion?
    @ObservationIgnored private var queued: PendingPress?
    @ObservationIgnored private var transcript = SpeechTranscript()
    @ObservationIgnored private var lastPersistedText: String?

    init(projectID: UUID?, service: any SpeechCaptureService,
         file: VoiceCaptureDraftFile? = VoiceCaptureDraftFile(), initialText: String = "",
         finalizationTimeout: Duration = .seconds(2),
         quickCaptureSilence: TimeInterval = VoiceCaptureState.QuickCaptureTiming.pauseAfterTranscript,
         noTranscriptNoticeDelay: Duration = VoiceCaptureState.QuickCaptureTiming.noTranscriptNoticeDelay,
         noTranscriptTimeout: Duration = VoiceCaptureState.QuickCaptureTiming.noTranscriptTimeout,
         unchangedTranscriptTimeout: Duration = VoiceCaptureState.QuickCaptureTiming.unchangedTranscriptTimeout,
         hardCaptureTimeout: Duration = VoiceCaptureState.QuickCaptureTiming.hardCaptureTimeout,
         isAlreadySaved: @escaping (UUID) -> Bool = { _ in false },
         recoverDraft: (() throws -> Void)? = nil,
         write: ((VoiceCaptureDraft) throws -> Void)? = nil) {
        self.projectID = projectID
        self.write = write
        self.service = service
        self.file = file
        self.recoverDraft = recoverDraft
        self.finalizationTimeout = finalizationTimeout
        self.quickCaptureSilence = quickCaptureSilence
        self.noTranscriptNoticeDelay = noTranscriptNoticeDelay
        self.noTranscriptTimeout = noTranscriptTimeout
        self.unchangedTranscriptTimeout = unchangedTranscriptTimeout
        self.hardCaptureTimeout = hardCaptureTimeout
        self.isAlreadySaved = isAlreadySaved
        self.draft = VoiceCaptureDraft(id: UUID(), projectID: projectID, text: initialText)
    }

    private struct PendingPress {
        var accessible: Bool
        var selection: NSRange?
    }

    private struct Insertion {
        let prefix: String
        let suffix: String
    }

    var hasText: Bool { !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var canSave: Bool {
        hasText && !isCapturing && phase != .saved && phase != .closed
    }
    var canBeginPress: Bool { !isCapturing }
    var isCapturing: Bool { [.requestingPermission, .preparing, .recording, .finalizing].contains(phase) }

    /// 进入归属范围时恢复草稿，等待明确的语音操作再收音。
    func open() {
        guard [.idle, .closed, .saved, .draftUnavailable].contains(phase) else { return }
        if phase == .saved {
            draft = VoiceCaptureDraft(id: UUID(), projectID: projectID, text: "")
            lastPersistedText = nil
            dictatedCaret = nil
        }
        do {
            var existing = try file?.load()
            if let saved = existing, isAlreadySaved(saved.id) {
                try? file?.remove()
                existing = nil
            }
            if existing?.text.isEmpty != false, let recoverDraft {
                try recoverDraft()
                existing = try file?.load()
            }
            if let existing, !existing.text.isEmpty, !isAlreadySaved(existing.id) {
                guard existing.projectID == projectID else {
                    phase = .draftUnavailable
                    notice = "暂时读不到上次的草稿，稍后可以再试。"
                    return
                }
                draft = existing
                lastPersistedText = existing.text
                notice = "上次的文字还在。"
                phase = .editing
                return
            }
            phase = .idle
            notice = nil
        } catch {
            notice = "暂时读不到上次的草稿，解锁后可以再试。"
            phase = .draftUnavailable
        }
    }

    /// 无障碍激活可用两次操作完成录音，触摸则由按住、松手或取消收尾。
    func press(_ event: VoicePressEvent, selection: NSRange? = nil) {
        guard !isQuickCapture else { return }
        if phase == .finalizing {
            switch event {
            case .began: queued = PendingPress(accessible: false, selection: selection)
            case .accessibilityActivate:
                queued = queued == nil ? PendingPress(accessible: true, selection: selection) : nil
            case .drag: break
            case .ended, .cancelled: queued = nil
            }
            return
        }
        switch event {
        case .began:
            beginPress(PendingPress(accessible: false, selection: selection))
        case .accessibilityActivate:
            if accessibilityRecording { release() }
            else { beginPress(PendingPress(accessible: true, selection: selection)) }
        case .drag(let upward):
            guard pressActive, holdBaseline != nil else { return }
            // 手指明显上滑才准备取消，回落后解除，避免在临界位置来回跳动。
            cancelArmed = upward > (cancelArmed ? 46 : 76)
        case .ended:
            guard !accessibilityRecording else { return }
            if cancelArmed, let original = holdBaseline {
                restoreBeforeRecording(original)
            } else {
                release()
            }
        case .cancelled:
            if !accessibilityRecording { interrupted() }
        }
    }

    /// 提前申请系统权限，授权后继续等待明确的语音入口。
    func authorizeQuickCapture() async {
        guard !authorizingQuickCapture, !isCapturing else { return }
        authorizingQuickCapture = true
        defer { authorizingQuickCapture = false }
        switch await service.requestAccess() {
        case .granted: notice = "语音快记已授权，下次可直接开麦。"
        case .denied: notice = "请在系统设置中允许小念头使用麦克风和语音识别。"
        case .restricted: notice = "这台设备限制了语音识别，可先输入文字。"
        }
    }

    /// 仅在明确的语音入口开麦。首次需要权限时先进入键盘，不弹出权限请求。
    func beginQuickCapture(pauseAutoStop: Bool = QuickCaptureTiming.pauseAutoStopDefault) {
        if [.idle, .saved, .closed, .draftUnavailable].contains(phase) { open() }
        guard canBeginPress, appIsActive, !authorizingQuickCapture else { return }
        guard phase != .draftUnavailable else {
            requestKeyboard()
            return
        }
        guard !service.needsPermission else {
            notice = "请先在本机设置中选择「启用语音快记」。现在可以输入文字。"
            requestKeyboard()
            return
        }
        quickBaseline = draft
        self.pauseAutoStop = pauseAutoStop
        beginPress(PendingPress(accessible: false, selection: nil))
    }

    /// 深链的键盘入口和语音失败都只请求一次输入框焦点。
    func requestKeyboard() { keyboardRequest = UUID() }

    func takeKeyboardRequest() -> Bool {
        guard keyboardRequest != nil else { return false }
        keyboardRequest = nil
        return true
    }

    /// 点击结束与连续静音使用同一套停麦及最终转写处理。
    func endQuickCapture() {
        guard isQuickCapture else { return }
        if phase == .requestingPermission || phase == .preparing {
            stop(phase: hasText ? .editing : .idle)
        } else {
            release()
        }
    }

    /// 只撤销本次转写，恢复开麦前的草稿及其来源。
    func cancelQuickCapture() {
        guard let original = quickBaseline else { return }
        restoreBeforeRecording(original)
    }

    /// 仅用户主动取消才回退，系统中断或丢失触点仍保留已经转写的文字。
    private func restoreBeforeRecording(_ original: VoiceCaptureDraft) {
        pendingTyping?.cancel()
        let hadDraft = !original.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        do {
            if hadDraft { try file?.save(original) }
            else if lastPersistedText != nil { try file?.remove() }
            draft = original
            lastPersistedText = hadDraft ? original.text : nil
            undoSpeech = nil
            dictatedCaret = nil
            draftWriteFailed = false
            stop(phase: hasText ? .editing : .idle)
        } catch {
            stop(phase: .editing, notice: "没能撤销本次转写，文字仍保留在这里。")
        }
    }

    /// 撤销刚刚结束的一次语音。用户手动改字后立即失效。
    func undoLastSpeech() {
        guard !isCapturing, let original = undoSpeech else { return }
        restoreBeforeRecording(original)
    }

    private func beginPress(_ press: PendingPress) {
        if phase == .draftUnavailable, !hasText { open() }
        if phase == .saved || phase == .closed { open() }
        guard canBeginPress, appIsActive, !authorizingQuickCapture, phase != .draftUnavailable else { return }
        let text = draft.text
        if let selection = press.selection, let range = Range(selection, in: text) {
            insertion = Insertion(prefix: String(text[..<range.lowerBound]), suffix: String(text[range.upperBound...]))
        } else {
            insertion = Insertion(prefix: text, suffix: "")
        }
        dictatedCaret = nil
        holdBaseline = isQuickCapture || press.accessible ? nil : draft
        flushTyping()
        pressActive = true
        accessibilityRecording = press.accessible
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
            stopForSpeechFailure(.denied, notice: "语音快记需要麦克风和语音识别权限。")
        case .restricted:
            stopForSpeechFailure(.restricted, notice: "这台设备限制了语音识别，可先输入文字。")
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
                let autoStopAfter = isQuickCapture && pauseAutoStop ? quickCaptureSilence : nil
                try service.start(autoStopAfter: autoStopAfter, isQuickCapture: isQuickCapture) { [weak self] event in
                    self?.receive(event, id: id)
                }
                guard recognitionID == id, phase == .recording else { return }
                startCaptureTimers(for: id)
            } catch SpeechCaptureError.unavailable {
                let message = isQuickCapture ? "这台设备暂不能使用本机中文转写，已切回键盘。"
                    : "这台设备暂不能本机转写，可先输入文字。"
                stopForSpeechFailure(.unavailable, notice: message)
            } catch {
                stopForSpeechFailure(.unavailable, notice: "暂时无法用麦克风，刚才的文字还在。")
            }
        }
    }

    /// 两种语音快记共用无转写和总时长兜底，按住说话只沿用原来的无字提示。
    private func startCaptureTimers(for id: UUID) {
        let clock = ContinuousClock()
        let startedAt = clock.now
        let noticeAt = startedAt + noTranscriptNoticeDelay
        let stopAt = startedAt + noTranscriptTimeout
        let quickCapture = isQuickCapture
        let manualQuickCapture = quickCapture && !pauseAutoStop
        noTranscriptTimer = Task { [weak self] in
            try? await clock.sleep(until: noticeAt)
            guard !Task.isCancelled, self?.isAwaitingTranscript(id: id) == true else { return }
            self?.notice = manualQuickCapture ? Self.waitingForTranscriptNotice : Self.noTranscriptNotice

            guard quickCapture else { return }
            try? await clock.sleep(until: stopAt)
            guard !Task.isCancelled, let self, self.appIsActive, self.isAwaitingTranscript(id: id) else { return }
            let endNotice = manualQuickCapture ? Self.manualNoTranscriptEndNotice : Self.noTranscriptNotice
            self.stop(phase: self.hasText ? .editing : .idle, notice: endNotice, automaticStop: true)
        }
        guard quickCapture else { return }
        let hardLimitAt = startedAt + hardCaptureTimeout
        countdown = Task { [weak self] in
            for second in (1...5).reversed() {
                try? await clock.sleep(until: hardLimitAt - .seconds(second))
                guard !Task.isCancelled, self?.recognitionID == id else { return }
                self?.secondsLeft = second
            }
        }
        hardLimitTimer = Task { [weak self] in
            try? await clock.sleep(until: hardLimitAt)
            guard !Task.isCancelled, let self, self.recognitionID == id else { return }
            self.endQuickCaptureAutomatically(reachingHardLimit: true)
        }
    }

    /// 只在可见转写文字实际改变时重置计时。
    private func startUnchangedTranscriptTimer(for id: UUID) {
        unchangedTranscriptTimer?.cancel()
        let deadline = ContinuousClock.now + unchangedTranscriptTimeout
        unchangedTranscriptTimer = Task { [weak self] in
            try? await ContinuousClock().sleep(until: deadline)
            guard !Task.isCancelled, let self, self.recognitionID == id else { return }
            self.endQuickCaptureAutomatically()
        }
    }

    /// 录音状态只接纳第一个自动结束事件，后续事件只用于完成转写。
    private func endQuickCaptureAutomatically(reachingHardLimit: Bool = false) {
        guard appIsActive, isQuickCapture, phase == .recording else { return }
        reachedHardLimit = reachingHardLimit
        release(automaticStop: true)
    }

    private func cancelCaptureTimers() {
        countdown?.cancel()
        secondsLeft = nil
        noTranscriptTimer?.cancel()
        unchangedTranscriptTimer?.cancel()
        hardLimitTimer?.cancel()
    }

    private func isAwaitingTranscript(id: UUID) -> Bool {
        recognitionID == id && phase == .recording && transcript.text.isEmpty
    }

    /// 开麦或转写失败时，语音快记请求键盘焦点。
    private func stopForSpeechFailure(_ phase: Phase, notice: String) {
        let useKeyboard = isQuickCapture
        stop(phase: phase, notice: notice)
        if useKeyboard { requestKeyboard() }
    }

    /// 停止收音，最多等待两秒后进入可编辑草稿。
    private func release(automaticStop: Bool = false) {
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
        cancelCaptureTimers()
        service.finishInput(automaticStop: automaticStop)
        guard phase == .finalizing else { return }
        finishTimer = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: self.finalizationTimeout)
            guard !Task.isCancelled, self.recognitionID == id, self.phase == .finalizing else { return }
            self.completeReleasedCapture(notice: self.hasText ? "已保留当前文字，可再校对。" : Self.noTranscriptNotice)
        }
    }

    private func completeReleasedCapture(notice: String?, continueQueuedPress: Bool = true) {
        let reachedLimit = reachedHardLimit
        stop(phase: .editing, notice: notice, continueQueuedPress: continueQueuedPress)
        guard reachedLimit else { return }
        if draftWriteFailed {
            self.notice = "已到单次录音上限，文字暂时保留在本页。"
        } else if hasText {
            self.notice = "已到单次录音上限，草稿已保留，可再次开麦。"
        } else {
            self.notice = "已到单次录音上限，没听清，可以再说一次。"
        }
    }

    func updateText(_ value: String) {
        guard !isCapturing, phase != .saved, value != draft.text else { return }
        dictatedCaret = nil
        undoSpeech = nil
        draft.text = value
        pendingTyping?.cancel()
        if draft.source == .speech || value.isEmpty {
            persist(value)
        } else if file != nil {
            pendingTyping = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(280))
                if !Task.isCancelled { self?.flushTyping() }
            }
        }
    }

    /// 输入停顿或离开时写入本机，切换页面和开麦先保存键盘原稿。
    private func flushTyping() {
        pendingTyping?.cancel()
        pendingTyping = nil
        guard phase != .saved, phase != .closed, file != nil else { return }
        persist(draft.text)
    }

    /// 仅明确确认才保存，同一草稿 ID 在重试时保持不变。
    @discardableResult
    func confirmSave() -> Bool {
        guard canSave, let write else { return false }
        do {
            try write(draft)
            phase = .saved
            pendingTyping?.cancel()
            undoSpeech = nil
            if lastPersistedText != nil { try? file?.remove() }
            return true
        } catch {
            phase = .editing
            notice = "文字还在，没能保存，请再试一次。"
            return false
        }
    }

    /// 放弃失败时保留全文，只有磁盘草稿移除成功才允许关闭。
    func discard() -> Bool {
        interrupted()
        do {
            pendingTyping?.cancel()
            undoSpeech = nil
            try file?.remove()
            transcript = SpeechTranscript()
            draft = VoiceCaptureDraft(id: UUID(), projectID: projectID, text: "")
            lastPersistedText = nil
            notice = nil
            draftWriteFailed = false
            phase = .closed
            return true
        } catch {
            notice = "没能放弃草稿，文字仍保留在这里。"
            return false
        }
    }

    func sceneActive() {
        appIsActive = true
        if draftWriteFailed { persist(draft.text, force: true) }
    }

    /// 系统授权面板可能导致 inactive，仍让权限流程结束，但丢弃开麦意图。
    func sceneInactive(background: Bool) {
        appIsActive = false
        interrupted()
        if background, phase == .requestingPermission { stop(phase: .editing) }
    }

    func interrupted() {
        flushTyping()
        if phase == .requestingPermission, isQuickCapture {
            stop(phase: hasText ? .editing : .idle)
        } else if phase == .requestingPermission {
            pressActive = false
            holdBaseline = nil
            cancelArmed = false
            accessibilityRecording = false
        } else if [.preparing, .recording, .finalizing].contains(phase) {
            stop(phase: .editing, notice: "转写暂停了，刚才的文字还在。")
        }
    }

    /// 离开界面后，权限结果和识别结果都不能重新开启或改变草稿。
    func leave() {
        guard ![.saved, .closed, .draftUnavailable].contains(phase) else { return }
        flushTyping()
        stop(phase: .closed)
    }

    /// 一次按住只收一个任务，最终回调仅落定草稿。
    private func receive(_ event: SpeechCaptureEvent, id: UUID) {
        guard recognitionID == id, [.recording, .finalizing].contains(phase) else { return }
        switch event {
        case .speechPause:
            transcript.notePause()
        case .silenceLimit:
            if pauseAutoStop { endQuickCaptureAutomatically() }
        case .transcript(let update):
            let previousText = transcript.text
            transcript.update(update)
            let text = transcript.text
            if let insertion, !text.isEmpty {
                if text != previousText, phase == .recording, isQuickCapture, pauseAutoStop {
                    startUnchangedTranscriptTimer(for: id)
                }
                let prefix = insertion.prefix + text
                if let baseline = quickBaseline ?? holdBaseline { undoSpeech = baseline }
                draft.containsSpeech = true
                dictatedCaret = prefix.utf16.count
                persist(prefix + insertion.suffix)
                noTranscriptTimer?.cancel()
                notice = nil
            }
        case .finished, .timedOut:
            let hasResult = !transcript.text.isEmpty
            if phase == .recording {
                if isQuickCapture {
                    let timedOut: Bool
                    if case .timedOut = event { timedOut = true } else { timedOut = false }
                    if hasResult {
                        stopWithQuickCaptureDraft(automaticStop: true,
                                                  notice: timedOut ? Self.recognitionTimedOutNotice : Self.retainedTranscriptNotice)
                    } else {
                        let endNotice = timedOut ? Self.recognitionTimedOutNotice : Self.noTranscriptNotice
                        stop(phase: hasText ? .editing : .idle, notice: endNotice, automaticStop: true)
                    }
                } else {
                    interrupted()
                }
            } else {
                completeReleasedCapture(notice: hasResult ? nil : Self.noTranscriptNotice)
            }
        case .failure:
            if phase == .recording, isQuickCapture {
                if transcript.text.isEmpty {
                    stopForSpeechFailure(.unavailable, notice: "本机中文转写已停止，已切回键盘并保留已有文字。")
                } else {
                    stopWithQuickCaptureDraft(useKeyboard: true)
                }
            } else if phase == .recording {
                interrupted()
            } else {
                completeReleasedCapture(notice: hasText ? "已保留当前文字，可再校对。" : Self.noTranscriptNotice,
                                        continueQueuedPress: false)
            }
        }
    }

    /// 停麦后沿用草稿重试结果，写入失败时让界面说明文字暂时留在本页。
    private func stopWithQuickCaptureDraft(useKeyboard: Bool = false, automaticStop: Bool = false,
                                           notice: String? = nil) {
        stop(phase: .editing, automaticStop: automaticStop)
        if !draftWriteFailed { self.notice = notice ?? Self.retainedTranscriptNotice }
        if useKeyboard { requestKeyboard() }
    }

    /// 先作废当前回调，再释放资源和保留已收到的文字。
    private func stop(phase: Phase, notice: String? = nil,
                      continueQueuedPress: Bool = false, automaticStop: Bool = false) {
        let next = continueQueuedPress ? queued : nil
        queued = nil
        let caret = dictatedCaret
        recognitionID = UUID()
        permissionTask?.cancel()
        permissionTask = nil
        cancelCaptureTimers()
        finishTimer?.cancel()
        pressActive = false
        accessibilityRecording = false
        quickBaseline = nil
        holdBaseline = nil
        cancelArmed = false
        pauseAutoStop = false
        reachedHardLimit = false
        if automaticStop { service.finishInput(automaticStop: true) }
        service.cancel()
        insertion = nil
        transcript = SpeechTranscript()
        if draftWriteFailed { persist(draft.text, force: true) }
        self.notice = notice
        self.phase = phase
        if var next {
            if next.selection != nil, let caret { next.selection = NSRange(location: caret, length: 0) }
            beginPress(next)
        }
    }

    /// 写回实际文本。清空已恢复草稿时移除原文件。
    private func persist(_ text: String, force: Bool = false) {
        draft.text = text
        guard let file, phase != .draftUnavailable else { return }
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

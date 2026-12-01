import XCTest
@testable import ThoughtBoard

@MainActor
final class VoiceCaptureTests: XCTestCase {
    /// 三次独立按压共用同一份草稿，松手零写入，勾选后只提交一次。
    func testThreePressesKeepOneDraftAndDoNotInsertNewlines() async throws {
        var writes: [String] = []
        let (capture, speech, file) = try fixture { text, _, _ in writes.append(text) }
        capture.open()
        let draftID = capture.draft.id
        XCTAssertEqual(speech.starts, 0)
        for sentence in ["第一句。", "第二句，", "第三句。"] {
            capture.press(.began)
            await waitUntil { capture.phase == .recording }
            speech.emit(.transcript(.init(text: sentence)))
            speech.emit(.transcript(.init(text: sentence)))
            capture.press(.ended)
            speech.emit(.finished)
            XCTAssertTrue(writes.isEmpty)
            XCTAssertEqual(capture.draft.id, draftID)
        }
        XCTAssertEqual(capture.draft.text, "第一句。第二句，第三句。")
        XCTAssertEqual(try file.load()?.text, capture.draft.text)
        XCTAssertEqual(speech.starts, 3)
        XCTAssertTrue(capture.confirmSave())
        XCTAssertFalse(capture.confirmSave())
        XCTAssertEqual(writes, ["第一句。第二句，第三句。"])
    }

    /// 关闭页面后恢复原草稿，明确放弃才清除持久草稿。
    func testReopenPreservesDraftAndDiscardRemovesIt() async throws {
        let (capture, speech, file) = try fixture()
        capture.open()
        capture.press(.began)
        await waitUntil { capture.phase == .recording }
        speech.emit(.transcript(.init(text: "保留的文字")))
        capture.leave()
        capture.open()
        XCTAssertEqual(capture.draft.text, "保留的文字")
        XCTAssertEqual(capture.phase, .editing)
        XCTAssertEqual(speech.starts, 1)
        XCTAssertTrue(capture.discard())
        XCTAssertNil(try file.load())
        XCTAssertFalse(capture.hasText)
    }

    /// 保存后再次进入建立空草稿，页面打开本身不启动识别。
    func testOpenAfterSaveStartsFreshDraftWithoutRecording() async throws {
        let (capture, speech, _) = try fixture()
        capture.press(.began)
        await waitUntil { capture.phase == .recording }
        speech.emit(.transcript(.init(text: "已保存")))
        capture.press(.ended)
        speech.emit(.finished)
        let originalID = capture.draft.id
        XCTAssertTrue(capture.confirmSave())
        capture.open()
        XCTAssertEqual(capture.phase, .idle)
        XCTAssertFalse(capture.hasText)
        XCTAssertNotEqual(capture.draft.id, originalID)
        XCTAssertEqual(speech.starts, 1)
    }

    func testSilencePreservesEarlierUtteranceAndCorrectionDoesNotDuplicate() async throws {
        let (capture, speech, file) = try fixture()
        capture.open()
        capture.press(.began)
        await waitUntil { capture.phase == .recording }
        speech.emit(.transcript(.init(text: "先记录第一句。")))
        speech.emit(.speechPause)
        speech.emit(.transcript(.init(text: "明天去图书观。")))
        speech.emit(.transcript(.init(text: "明天去图书馆。")))
        // 识别器有时会在单句结果之后再次返回已收到的全文。
        speech.emit(.transcript(.init(text: "先记录第一句，明天去图书馆。")))
        XCTAssertEqual(capture.draft.text, "先记录第一句。明天去图书馆。")
        XCTAssertEqual(try file.load()?.text, capture.draft.text)
        XCTAssertEqual(speech.starts, 1)
    }

    func testTimingsPreserveNewUtteranceAndRepeatedCallbacks() async throws {
        let (capture, speech, _) = try fixture()
        capture.press(.began)
        await waitUntil { capture.phase == .recording }
        speech.emit(.transcript(.init(text: "喜欢这一句", utteranceStart: 0, utteranceDuration: 1)))
        speech.emit(.transcript(.init(text: "喜欢这一句。", utteranceStart: 0, utteranceDuration: 1)))
        speech.emit(.transcript(.init(text: "喜欢这一句。", utteranceStart: 2, utteranceDuration: 1)))
        speech.emit(.transcript(.init(text: "喜欢这一句。", utteranceStart: 2, utteranceDuration: 1)))
        XCTAssertEqual(capture.draft.text, "喜欢这一句。喜欢这一句。")
    }

    func testTimedWholeTaskCorrectionReplacesOlderPartialRanges() async throws {
        let (capture, speech, _) = try fixture()
        capture.press(.began)
        await waitUntil { capture.phase == .recording }
        speech.emit(.transcript(.init(text: "旧的纪念册", utteranceStart: 0, utteranceDuration: 1)))
        speech.emit(.transcript(.init(text: "带上雨伞", utteranceStart: 2, utteranceDuration: 1)))
        speech.emit(.transcript(.init(text: "新的纪念册，带上雨伞", utteranceStart: 0, utteranceDuration: 3)))
        XCTAssertEqual(capture.draft.text, "新的纪念册，带上雨伞")
        speech.emit(.transcript(.init(text: "带上雨伞", utteranceStart: 2, utteranceDuration: 1)))
        XCTAssertEqual(capture.draft.text, "新的纪念册，带上雨伞")
    }

    func testPauseWithSharedPrefixDoesNotEraseEarlierUtterance() async throws {
        let (capture, speech, _) = try fixture()
        capture.press(.began)
        await waitUntil { capture.phase == .recording }
        speech.emit(.transcript(.init(text: "今天去超市")))
        speech.emit(.speechPause)
        speech.emit(.transcript(.init(text: "今天去公司")))
        speech.emit(.transcript(.init(text: "今天去超市，今天去公司。")))
        XCTAssertEqual(capture.draft.text, "今天去超市今天去公司。")
    }

    func testReleaseKeepsDraftAndExplicitConfirmationSavesOnceToOriginalProject() async throws {
        let projectID = UUID()
        var writes = [VoiceCaptureDraft]()
        let (capture, speech, file) = try fixture(projectID: projectID) { text, id, target in
            writes.append(.init(id: id, projectID: target, text: text))
        }
        capture.press(.began)
        await waitUntil { capture.phase == .recording }
        speech.emit(.transcript(.init(text: "先说第一段。")))
        speech.emit(.speechPause)
        speech.emit(.transcript(.init(text: "然后说第二段")))
        let late = try XCTUnwrap(speech.sink)
        XCTAssertTrue(writes.isEmpty)
        XCTAssertEqual(speech.starts, 1)
        capture.press(.ended)
        XCTAssertEqual(speech.finishes, 1)
        XCTAssertEqual(capture.phase, .finalizing)
        XCTAssertTrue(writes.isEmpty)
        speech.emit(.transcript(.init(text: "然后说第二段。")))
        speech.emit(.finished)
        late(.finished)
        capture.press(.ended)
        XCTAssertEqual(capture.phase, .editing)
        XCTAssertTrue(writes.isEmpty)
        XCTAssertTrue(capture.confirmSave())
        XCTAssertFalse(capture.confirmSave())
        XCTAssertEqual(writes.map(\.text), ["先说第一段。然后说第二段。"])
        XCTAssertEqual(writes.first?.id, capture.draft.id)
        XCTAssertEqual(writes.first?.projectID, projectID)
        XCTAssertNil(try file.load())
    }

    func testFinalDuringHoldKeepsDraftAndDoesNotRestartOrSaveOnRelease() async throws {
        var writes = 0
        let (capture, speech, file) = try fixture { _, _, _ in writes += 1 }
        capture.press(.began)
        await waitUntil { capture.phase == .recording }
        speech.emit(.transcript(.init(text: "系统提前结束了转写。")))
        speech.emit(.finished)
        capture.press(.ended)
        XCTAssertEqual(capture.phase, .editing)
        XCTAssertEqual(writes, 0)
        XCTAssertEqual(speech.starts, 1)
        XCTAssertEqual(speech.finishes, 0)
        XCTAssertEqual(try file.load()?.text, "系统提前结束了转写。")
    }

    func testFailedFinalSaveCanBeEditedAndRetriedWithSameDraftID() async throws {
        enum Expected: Error { case writeFailed }
        var ids = [UUID]()
        var savedText: String?
        let (capture, speech, file) = try fixture { text, id, _ in
            ids.append(id)
            if ids.count == 1 { throw Expected.writeFailed }
            savedText = text
        }
        capture.press(.began)
        await waitUntil { capture.phase == .recording }
        speech.emit(.transcript(.init(text: "写入失败后的草稿")))
        capture.press(.ended)
        speech.emit(.finished)
        XCTAssertEqual(capture.phase, .editing)
        XCTAssertEqual(try file.load()?.text, "写入失败后的草稿")
        XCTAssertFalse(capture.confirmSave())
        capture.updateText("修订后的草稿")
        XCTAssertTrue(capture.confirmSave())
        XCTAssertEqual(ids, [capture.draft.id, capture.draft.id])
        XCTAssertEqual(savedText, "修订后的草稿")
        XCTAssertNil(try file.load())
    }

    func testDeniedPermissionAndEmptyFinalCreateNoIdea() async throws {
        var writes = 0
        let (capture, speech, file) = try fixture { _, _, _ in writes += 1 }
        capture.updateText("已有文字")
        speech.delaysAccess = true
        capture.press(.began)
        await waitUntil { speech.pendingAccess != nil }
        speech.completeAccess(.denied)
        await waitUntil { capture.phase == .denied }
        XCTAssertEqual(speech.starts, 0)
        XCTAssertEqual(capture.draft.text, "已有文字")
        capture.updateText("")
        speech.delaysAccess = false
        capture.press(.accessibilityActivate)
        await waitUntil { capture.phase == .recording }
        capture.press(.accessibilityActivate)
        speech.emit(.finished)
        XCTAssertEqual(capture.phase, .editing)
        XCTAssertEqual(capture.notice, "没听清，可以再说一次。")
        XCTAssertNil(try file.load())
        XCTAssertEqual(writes, 0)
    }

    func testPendingPermissionNeverStartsAfterReleaseOrNewViewOpen() async throws {
        let (capture, speech, _) = try fixture()
        speech.delaysAccess = true
        capture.open()
        XCTAssertEqual(speech.starts, 0)
        capture.press(.began)
        await waitUntil { speech.pendingAccess != nil }
        capture.press(.ended)
        speech.completeAccess(.granted)
        await waitUntil { capture.phase == .idle }
        XCTAssertEqual(speech.starts, 0)
        capture.leave()
        capture.open()
        XCTAssertEqual(speech.starts, 0)
    }

    func testSystemPermissionPromptRequiresAnotherHoldAndDoesNotLoseDraft() async throws {
        let (capture, speech, file) = try fixture()
        try file.save(.init(id: UUID(), projectID: nil, text: "之前的草稿"))
        speech.needsPermission = true
        speech.delaysAccess = true
        capture.open()
        capture.press(.began)
        await waitUntil { speech.pendingAccess != nil }
        capture.sceneInactive(background: false)
        capture.press(.cancelled)
        speech.completeAccess(.granted)
        await waitUntil { capture.phase == .editing }
        capture.sceneActive()
        XCTAssertEqual(speech.starts, 0)
        XCTAssertEqual(try file.load()?.text, "之前的草稿")

        speech.needsPermission = false
        speech.delaysAccess = false
        capture.press(.began)
        await waitUntil { capture.phase == .recording }
        XCTAssertEqual(speech.starts, 1)
        capture.press(.ended)
        speech.emit(.finished)
    }

    func testInterruptionRejectsOldCallbacksAcrossNewHold() async throws {
        let (capture, speech, file) = try fixture()
        capture.press(.began)
        await waitUntil { capture.phase == .recording }
        speech.emit(.transcript(.init(text: "已经保留")))
        let previous = try XCTUnwrap(speech.sink)
        capture.sceneInactive(background: true)
        XCTAssertEqual(capture.phase, .editing)
        capture.sceneActive()
        XCTAssertEqual(speech.starts, 1)

        capture.press(.began)
        await waitUntil { capture.phase == .recording }
        previous(.transcript(.init(text: "不应出现")))
        previous(.finished)
        XCTAssertEqual(capture.phase, .recording)
        speech.emit(.transcript(.init(text: "新的文字")))
        capture.press(.ended)
        speech.emit(.failure)
        XCTAssertEqual(try file.load()?.text, "已经保留新的文字")
    }

    func testTimeoutKeepsLatestVisibleTextAndRejectsLateFinal() async throws {
        let (capture, speech, file) = try fixture(timeout: .milliseconds(10))
        capture.press(.accessibilityActivate)
        await waitUntil { capture.phase == .recording }
        speech.emit(.transcript(.init(text: "最后收到的草稿")))
        let late = try XCTUnwrap(speech.sink)
        capture.press(.accessibilityActivate)
        await waitUntil { capture.phase == .editing }
        late(.transcript(.init(text: "已经过时的结果")))
        late(.finished)
        XCTAssertEqual(try file.load()?.text, "最后收到的草稿")
        XCTAssertEqual(capture.notice, "已保留当前文字，可再校对。")
        XCTAssertTrue(capture.canSave)
    }

    func testSelectionReplacementAndInsertionPreserveSurroundingText() async throws {
        let (capture, speech, _) = try fixture()
        let original = "🙂开头旧词结尾"
        capture.updateText(original)
        capture.press(.began, selection: (original as NSString).range(of: "旧词"))
        await waitUntil { capture.phase == .recording }
        speech.emit(.transcript(.init(text: "新")))

        XCTAssertEqual(capture.draft.text, "🙂开头新结尾")
        XCTAssertFalse(capture.canSave)
        speech.emit(.transcript(.init(text: "新词")))
        capture.press(.ended)
        XCTAssertFalse(capture.canSave)
        speech.emit(.finished)
        XCTAssertEqual(capture.draft.text, "🙂开头新词结尾")
        XCTAssertEqual(capture.dictatedCaret, "🙂开头新词".utf16.count)

        capture.press(.began, selection: try NSRange(location: XCTUnwrap(capture.dictatedCaret), length: 0))
        await waitUntil { capture.phase == .recording }
        speech.emit(.transcript(.init(text: "！")))
        capture.press(.ended)
        speech.emit(.finished)
        XCTAssertEqual(capture.draft.text, "🙂开头新词！结尾")
    }

    func testQuickNextHoldWaitsForOldFinalAndRejectsLateCallbacks() async throws {
        let (capture, speech, _) = try fixture()
        capture.updateText("已有文字：")
        capture.press(.began)
        await waitUntil { capture.phase == .recording }
        let previous = try XCTUnwrap(speech.sink)
        speech.emit(.transcript(.init(text: "甲")))
        capture.press(.ended)
        capture.press(.began)
        XCTAssertEqual(speech.starts, 1)
        speech.emit(.transcript(.init(text: "甲。")))
        speech.emit(.finished)
        await waitUntil { capture.phase == .recording }
        XCTAssertEqual(speech.starts, 2)
        previous(.transcript(.init(text: "串入的字")))
        speech.emit(.transcript(.init(text: "乙")))
        capture.press(.ended)
        capture.press(.began)
        capture.press(.ended)
        speech.emit(.finished)
        XCTAssertEqual(speech.starts, 2)
        XCTAssertEqual(capture.draft.text, "已有文字：甲。乙")
    }

    func testLegacyDraftWithoutSourceStillSavesAsSpeech() throws {
        let original = VoiceCaptureDraft(id: UUID(), projectID: nil, text: "旧版语音")
        let exported = try JSONEncoder().encode(original)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: exported) as? [String: Any])
        legacy.removeValue(forKey: "containsSpeech")
        let decoded = try JSONDecoder().decode(VoiceCaptureDraft.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertEqual(decoded.id, original.id)
        XCTAssertEqual(decoded.text, original.text)
        XCTAssertEqual(decoded.source, .speech)
    }

    /// 旧首页草稿等待原目标空出，迁移后仍需用户主动提交。
    func testLegacyHomeDraftDoesNotReplaceAnotherProjectDraft() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let source = VoiceCaptureDraftFile(url: directory.appending(path: "home.json"))
        let target = VoiceCaptureDraftFile(url: directory.appending(path: "project.json"))
        let projectID = UUID()
        let legacy = VoiceCaptureDraft(id: UUID(), projectID: nil, text: "留住旧草稿", containsSpeech: nil)
        let existing = VoiceCaptureDraft(id: UUID(), projectID: projectID, text: "新项目草稿")
        try source.save(legacy)
        try target.save(existing)
        try source.move(legacy, to: target, projectID: projectID)
        XCTAssertEqual(try source.load()?.id, legacy.id)
        XCTAssertEqual(try target.load()?.id, existing.id)

        try target.remove()
        try source.move(legacy, to: target, projectID: projectID)
        let migrated = try XCTUnwrap(target.load())
        XCTAssertNil(try source.load())
        XCTAssertEqual(migrated.id, legacy.id)
        XCTAssertEqual(migrated.projectID, projectID)
        XCTAssertEqual(migrated.text, legacy.text)
        XCTAssertEqual(migrated.updatedAt, legacy.updatedAt)
        XCTAssertEqual(migrated.source, .speech)
    }

    /// 两份旧首页草稿分别保留，先提交当前草稿时才恢复另一份。
    func testHomeRecoversSecondLegacyDraftAfterExplicitSend() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let home = VoiceCaptureDraftFile(url: folder.appending(path: "home.json"))
        let legacy = VoiceCaptureDraftFile(url: folder.appending(path: "legacy.json"))
        let currentDraft = VoiceCaptureDraft(id: UUID(), projectID: nil, text: "独立首页草稿", containsSpeech: true)
        let oldDraft = VoiceCaptureDraft(id: UUID(), projectID: UUID(), text: "默认项目草稿", containsSpeech: true)
        try home.save(currentDraft)
        try legacy.save(oldDraft)
        var saved: [UUID] = []
        let capture = VoiceCaptureState(projectID: nil, service: FakeSpeechCapture(), file: home,
                                        isAlreadySaved: { saved.contains($0) }, recoverDraft: {
            if let draft = try legacy.load() { try legacy.move(draft, to: home, projectID: nil) }
        }, write: { saved.append($0.id) })
        capture.open()
        XCTAssertEqual(capture.draft.id, currentDraft.id)
        XCTAssertEqual(try legacy.load()?.id, oldDraft.id)
        XCTAssertTrue(capture.confirmSave())
        capture.open()
        XCTAssertEqual(saved, [currentDraft.id])
        XCTAssertEqual(capture.draft.id, oldDraft.id)
        XCTAssertEqual(capture.draft.text, oldDraft.text)
        XCTAssertNil(capture.draft.projectID)
        XCTAssertNil(try legacy.load())
    }

    func testTypingSavesWithTypedSourceAndNoSpeechDraftFile() throws {
        var saved: VoiceCaptureDraft?
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let file = VoiceCaptureDraftFile(url: folder.appending(path: "draft.json"))
        let capture = VoiceCaptureState(projectID: nil, service: FakeSpeechCapture(), file: file, write: { saved = $0 })
        capture.updateText("   ")
        XCTAssertFalse(capture.canSave)
        capture.updateText("纯文字")
        XCTAssertTrue(capture.canSave)
        XCTAssertNil(try file.load())
        XCTAssertTrue(capture.confirmSave())
        XCTAssertEqual(saved?.source, .typed)
        XCTAssertEqual(saved?.text, "纯文字")
    }

    /// 草稿和录音服务都在进程内隔离，测试无需麦克风及系统权限。
    private func fixture(projectID: UUID? = nil, timeout: Duration = .seconds(2),
                         write: @escaping (String, UUID, UUID?) throws -> Void = { _, _, _ in })
        throws -> (VoiceCaptureState, FakeSpeechCapture, VoiceCaptureDraftFile) {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let file = VoiceCaptureDraftFile(url: folder.appending(path: "draft.json"))
        let speech = FakeSpeechCapture()
        return (VoiceCaptureState(projectID: projectID, service: speech, file: file, finalizationTimeout: timeout,
                                  write: { try write($0.text, $0.id, $0.projectID) }),
                speech, file)
    }

    /// 等待异步权限或结束回调对应的状态变化。
    private func waitUntil(_ predicate: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = ContinuousClock.now + .seconds(1)
        while !predicate(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(2))
        }
        XCTAssertTrue(predicate(), "未到达预期录音状态", file: file, line: line)
    }
}

@MainActor
private final class FakeSpeechCapture: SpeechCaptureService {
    var needsPermission = false
    var delaysAccess = false
    var pendingAccess: CheckedContinuation<SpeechCaptureAccess, Never>?
    var starts = 0
    var finishes = 0
    var sink: (@MainActor @Sendable (SpeechCaptureEvent) -> Void)?

    func requestAccess() async -> SpeechCaptureAccess {
        guard delaysAccess else { return .granted }
        return await withCheckedContinuation { pendingAccess = $0 }
    }

    func completeAccess(_ access: SpeechCaptureAccess) {
        pendingAccess?.resume(returning: access)
        pendingAccess = nil
    }

    func start(receive: @escaping @MainActor @Sendable (SpeechCaptureEvent) -> Void) throws {
        starts += 1
        sink = receive
    }

    func finishInput() { finishes += 1 }
    func cancel() { sink = nil }
    func emit(_ event: SpeechCaptureEvent) { sink?(event) }
}

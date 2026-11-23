import XCTest
@testable import ThoughtBoard

@MainActor
final class VoiceCaptureTests: XCTestCase {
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
        XCTAssertEqual(capture.draft.text, "先记录第一句。\n明天去图书馆。")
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
        XCTAssertEqual(capture.draft.text, "喜欢这一句。\n喜欢这一句。")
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
        XCTAssertEqual(capture.draft.text, "今天去超市\n今天去公司。")
    }

    func testIdenticalWordsInSeparateTasksAreKeptOncePerTask() async throws {
        let (capture, speech, _) = try fixture()
        capture.press(.began)
        await waitUntil { capture.phase == .recording }
        for _ in 0..<2 { speech.emit(.transcript(.init(text: "再见。"))) }
        speech.emit(.segmentEnded)
        for _ in 0..<2 { speech.emit(.transcript(.init(text: "再见。"))) }
        XCTAssertEqual(capture.draft.text, "再见。\n再见。")
    }

    func testReleaseAndFinalResultRequireExplicitSaveAndRetainProject() async throws {
        let projectID = UUID()
        let (capture, speech, file) = try fixture(projectID: projectID)
        capture.press(.began)
        await waitUntil { capture.phase == .recording }
        speech.emit(.transcript(.init(text: "先说第一段。")))
        speech.emit(.segmentEnded)
        speech.emit(.transcript(.init(text: "然后说第二段")))
        XCTAssertEqual(capture.phase, .recording)
        capture.press(.ended)
        XCTAssertEqual(speech.finishes, 1)
        XCTAssertEqual(capture.phase, .finalizing)
        XCTAssertFalse(capture.canSave)
        speech.emit(.transcript(.init(text: "然后说第二段。")))
        speech.emit(.finished)
        XCTAssertEqual(capture.phase, .editing)
        XCTAssertEqual(try file.load()?.text, "先说第一段。\n然后说第二段。")

        capture.updateText("校对后的两段")
        XCTAssertTrue(capture.confirmSave { text, id, target in
            XCTAssertEqual(text, "校对后的两段")
            XCTAssertEqual(id, capture.draft.id)
            XCTAssertEqual(target, projectID)
        })
        XCTAssertNil(try file.load())
    }

    func testReleaseDuringTaskRolloverAcceptsBothPendingFinals() async throws {
        let (capture, speech, file) = try fixture()
        capture.press(.began)
        await waitUntil { capture.phase == .recording }
        speech.emit(.transcript(.init(text: "之前识别错的句子")))
        // 已经暂存下一请求，旧任务的最终回调仍可以整句更正。
        capture.press(.ended)
        speech.emit(.transcript(.init(text: "计划下周一开会。")))
        speech.emit(.segmentEnded)
        XCTAssertEqual(capture.phase, .finalizing)
        speech.emit(.transcript(.init(text: "提前准备材料。")))
        speech.emit(.finished)
        XCTAssertEqual(capture.phase, .editing)
        XCTAssertEqual(try file.load()?.text, "计划下周一开会。\n提前准备材料。")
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
        speech.emit(.finished)
        XCTAssertEqual(try file.load()?.text, "已经保留\n新的文字")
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

    /// 草稿和录音服务都在进程内隔离，测试无需麦克风及系统权限。
    private func fixture(projectID: UUID? = nil, timeout: Duration = .seconds(2))
        throws -> (VoiceCaptureState, FakeSpeechCapture, VoiceCaptureDraftFile) {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let file = VoiceCaptureDraftFile(url: folder.appending(path: "draft.json"))
        let speech = FakeSpeechCapture()
        return (VoiceCaptureState(projectID: projectID, service: speech, file: file, finalizationTimeout: timeout),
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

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

    /// 识别器把叠字修正的同时继续补完句子；同一轮内不要把两个版本都写入草稿。
    func testCorrectedGrowingPhraseAfterPauseOverwritesOnlyThisDictation() async throws {
        let (capture, speech, file) = try fixture()
        capture.open()
        capture.updateText("保留原稿。")
        capture.press(.began)
        await waitUntil { capture.phase == .recording }
        speech.emit(.transcript(.init(text: "打开提醒之后后提醒的铃声")))
        speech.emit(.speechPause)
        let revised = "打开提醒之后，提醒的铃声和振动怎么设置？"
        speech.emit(.transcript(.init(text: revised)))
        speech.emit(.transcript(.init(text: revised)))
        capture.press(.ended)
        speech.emit(.finished)
        XCTAssertEqual(capture.draft.text, "保留原稿。" + revised)
        XCTAssertEqual(try file.load()?.text, capture.draft.text)
    }

    /// 在同一段识别里，短暂的同音错词和多报的叠字会随补全一起被系统更正。
    func testGrowingRevisionsAfterShortPausePreserveOnlyLatestDraft() async throws {
        let (capture, speech, file) = try fixture()
        capture.open()
        capture.updateText("原草稿。")
        capture.press(.began)
        await waitUntil { capture.phase == .recording }
        speech.emit(.transcript(.init(text: "待办上面有一周的的时")))
        speech.emit(.speechPause)
        let final = "待办上面有一周的时间显示。"
        speech.emit(.transcript(.init(text: final)))
        speech.emit(.transcript(.init(text: final)))
        capture.press(.ended)
        speech.emit(.finished)
        XCTAssertEqual(capture.draft.text, "原草稿。" + final)
        XCTAssertEqual(try file.load()?.text, capture.draft.text)
    }

    func testHomophoneCorrectionCanRecoverShortLeadingWordsButNotSeparateSpeech() {
        let old = "就像在守约一样左右"
        let new = "刚才就像在首页一样左右翻页"
        for timed in [false, true] {
            var speech = SpeechTranscript()
            speech.update(.init(text: old, utteranceStart: timed ? 0.3 : nil, utteranceDuration: timed ? 2 : nil))
            speech.notePause()
            speech.update(.init(text: new, utteranceStart: timed ? 0 : nil, utteranceDuration: timed ? 3 : nil))
            XCTAssertEqual(speech.text, new)
        }
        var separate = SpeechTranscript()
        separate.update(.init(text: old, utteranceStart: 0, utteranceDuration: 2))
        separate.notePause()
        separate.update(.init(text: new, utteranceStart: 3, utteranceDuration: 3))
        XCTAssertEqual(separate.text, old + new)
    }

    func testParallelSentencesAndIntentionalRepetitionSurvivePause() {
        for (a, b) in [("这周三去上海开会。", "这周四去上海开会再回家。"),
                       ("今天先去书店", "今天先去公园跑步"),
                       ("上午先去看看", "下午先去看看情况")] {
            var text = SpeechTranscript()
            text.update(.init(text: a))
            text.notePause()
            text.update(.init(text: b))
            XCTAssertEqual(text.text, a + b)
        }
    }

    func testOverlappingCorrectionAndNewUtteranceRemainDistinct() {
        var text = SpeechTranscript()
        text.update(.init(text: "今天会议以后以后整理记录", utteranceStart: 0, utteranceDuration: 3))
        text.notePause()
        let revised = "今天会议以后整理记录，发给大家。"
        text.update(.init(text: revised, utteranceStart: 0.2, utteranceDuration: 4))
        XCTAssertEqual(text.text, revised)
        // 确实开始了另一句，即使与上句相似也保留。
        let next = "今天会议以后整理记录，发给大家。"
        text.update(.init(text: next, utteranceStart: 5, utteranceDuration: 4))
        XCTAssertEqual(text.text, revised + next)
    }

    func testSimilarPhrasesInSeparateTimeRangesAndSharedPrefixesAreKept() {
        let first = "今天确认之后后准备材料"
        let second = "今天确认之后准备材料和清单"
        var text = SpeechTranscript()
        text.update(.init(text: first, utteranceStart: 0, utteranceDuration: 2))
        text.notePause()
        text.update(.init(text: second, utteranceStart: 3, utteranceDuration: 3))
        XCTAssertEqual(text.text, first + second)
        var deliberate = SpeechTranscript()
        let words = "注意注意，明天上午开会。"
        deliberate.update(.init(text: words))
        deliberate.update(.init(text: words))
        XCTAssertEqual(deliberate.text, words)
        var separate = SpeechTranscript()
        separate.update(.init(text: "今天会议结束以后去书店。"))
        separate.notePause()
        separate.update(.init(text: "今天会议结束以后回家拿资料。"))
        XCTAssertEqual(separate.text, "今天会议结束以后去书店。今天会议结束以后回家拿资料。")
    }

    func testWholeTranscriptionWithLastSentenceMetadataDoesNotRepeatText() {
        var transcript = SpeechTranscript()
        transcript.update(.init(text: "今天去超市", utteranceStart: 0, utteranceDuration: 1))
        transcript.notePause()
        var whole = SpeechTranscriptUpdate(text: "今天去超市回来买杯咖啡", utteranceStart: 2, utteranceDuration: 1)
        whole.useSegmentRange(start: 0, lastStart: 2, lastDuration: 1)
        transcript.update(whole)
        transcript.update(whole)
        XCTAssertEqual(transcript.text, "今天去超市回来买杯咖啡")
        var next = SpeechTranscriptUpdate(text: "带上伞", utteranceStart: 4, utteranceDuration: 1)
        next.useSegmentRange(start: 0, lastStart: 0, lastDuration: 0)
        transcript.update(next)
        XCTAssertEqual(transcript.text, "今天去超市回来买杯咖啡带上伞")
    }

    func testOverlappingTimestampCorrectionDoesNotDoubleShortSpeech() {
        var transcript = SpeechTranscript()
        transcript.update(.init(text: "好的", utteranceStart: 0, utteranceDuration: 0.4))
        transcript.update(.init(text: "好的。", utteranceStart: 0.31, utteranceDuration: 0.4))
        XCTAssertEqual(transcript.text, "好的。")
    }

    func testSwipeCancelRestoresSpeechDraftAndRejectsLateResult() async throws {
        let (capture, speech, file) = try fixture()
        capture.open()
        capture.press(.began)
        await waitUntil { capture.phase == .recording }
        speech.emit(.transcript(.init(text: "保留原话")))
        capture.press(.ended)
        speech.emit(.finished)
        let original = capture.draft
        capture.press(.began, selection: NSRange(location: 2, length: 2))
        await waitUntil { capture.phase == .recording }
        let late = speech.sink
        speech.emit(.transcript(.init(text: "替换文字")))
        XCTAssertEqual(capture.draft.text, "保留替换文字")
        capture.press(.drag(upward: 80))
        capture.press(.drag(upward: 60))
        XCTAssertTrue(capture.cancelArmed)
        capture.press(.ended)
        late?(.transcript(.init(text: "迟到结果")))
        XCTAssertFalse(capture.cancelArmed)
        XCTAssertEqual(capture.draft.id, original.id)
        XCTAssertEqual(capture.draft.text, original.text)
        XCTAssertEqual(try file.load()?.text, original.text)
        XCTAssertEqual(speech.finishes, 1)
    }

    func testSwipeCancelRestoresTypedTextAndRemovesTransientSpeech() async throws {
        let (capture, speech, file) = try fixture()
        capture.open()
        capture.updateText("打字")
        capture.press(.began)
        await waitUntil { capture.phase == .recording }
        speech.emit(.transcript(.init(text: "口述")))
        XCTAssertEqual(try file.load()?.text, "打字口述")
        capture.press(.drag(upward: 90))
        capture.press(.ended)
        XCTAssertEqual(capture.draft.source, .typed)
        XCTAssertEqual(capture.draft.text, "打字")
        XCTAssertEqual(try file.load()?.text, "打字")
        XCTAssertEqual(try file.load()?.source, .typed)
    }

    func testMinorMotionSlideBackOrSystemInterruptionKeepsSpeech() async throws {
        for interrupted in [false, true] {
            let (capture, speech, file) = try fixture()
            capture.open()
            capture.press(.began)
            await waitUntil { capture.phase == .recording }
            capture.press(.drag(upward: 65))
            XCTAssertFalse(capture.cancelArmed)
            speech.emit(.transcript(.init(text: "不要丢掉")))
            capture.press(.drag(upward: 110))
            XCTAssertTrue(capture.cancelArmed)
            if interrupted {
                capture.press(.cancelled)
            } else {
                capture.press(.drag(upward: 40))
                XCTAssertFalse(capture.cancelArmed)
                capture.press(.ended)
                speech.emit(.finished)
            }
            XCTAssertFalse(capture.cancelArmed)
            XCTAssertEqual(capture.draft.text, "不要丢掉")
            XCTAssertEqual(try file.load()?.text, "不要丢掉")
        }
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
        let (capture, speech, file) = try fixture(timeout: .milliseconds(40))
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

    func testTypingFlushesBeforeBackgroundAndSendRemovesDraft() throws {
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
        capture.sceneInactive(background: true)
        let reopened = VoiceCaptureState(projectID: nil, service: FakeSpeechCapture(), file: file)
        reopened.open()
        XCTAssertEqual(reopened.draft.text, "纯文字")
        XCTAssertEqual(reopened.draft.source, .typed)
        capture.sceneActive()
        XCTAssertTrue(capture.confirmSave())
        XCTAssertNil(try file.load())
        XCTAssertEqual(saved?.source, .typed)
        XCTAssertEqual(saved?.text, "纯文字")
    }

    /// 系统路由只接受明确约定的键盘与语音入口，并且一次请求只消费一回。
    func testQuickCaptureRouteRequiresExplicitVoiceMode() throws {
        func mode(_ input: String) throws -> QuickCaptureMode? {
            QuickCaptureMode(url: try XCTUnwrap(URL(string: input)))
        }
        XCTAssertEqual(try mode("thoughtboard://capture"), .keyboard)
        XCTAssertEqual(try mode("thoughtboard://capture?mode=voice"), .voice)
        for url in ["thoughtboard://capture?mode=other", "thoughtboard://capture/voice",
                    "thoughtboard://capture?mode=voice&mode=keyboard",
                    "thoughtboard://capture?other=voice", "https://capture?mode=voice"] {
            XCTAssertNil(try mode(url))
        }
        let entry = QuickCaptureEntry()
        XCTAssertNil(entry.take())
        entry.submit(.voice)
        XCTAssertEqual(entry.take(), .voice)
        XCTAssertNil(entry.take())
    }

    /// 收到转写后的有声采样会重置三秒计时，按住说话只报告短停顿。
    func testQuickCaptureSilenceResetsOnSoundAndDoesNotChangeHoldMode() {
        var quick = SpeechSilenceDetector(autoStopAfter: VoiceCaptureState.QuickCaptureTiming.pauseAfterTranscript)
        XCTAssertNil(quick.sample(voiced: false, at: 10))
        XCTAssertNil(quick.sample(voiced: true, at: 11))
        guard case .speechPause? = quick.sample(voiced: false, at: 11.8) else {
            return XCTFail("短停顿应保留原转写分段")
        }
        XCTAssertNil(quick.sample(voiced: false, at: 13.9))
        XCTAssertNil(quick.sample(voiced: false, at: 14))
        quick.noteTranscript(at: 14.5)
        XCTAssertNil(quick.sample(voiced: true, at: 15))
        guard case .speechPause? = quick.sample(voiced: false, at: 17.9) else {
            return XCTFail("说话应重新开始计时")
        }
        guard case .silenceLimit? = quick.sample(voiced: false, at: 18) else {
            return XCTFail("连续三秒无声应结束快记")
        }
        XCTAssertNil(quick.sample(voiced: false, at: 20))

        var hold = SpeechSilenceDetector(autoStopAfter: nil)
        XCTAssertNil(hold.sample(voiced: true, at: 19))
        guard case .speechPause? = hold.sample(voiced: false, at: 20) else {
            return XCTFail("按住说话应只报告短停顿")
        }
        XCTAssertNil(hold.sample(voiced: false, at: 23))
    }

    func testLongPauseStartsAtFirstTranscriptEvenWhenAudioWasAlreadyQuiet() {
        for speechDetected in [false, true] {
            var detector = SpeechSilenceDetector(autoStopAfter: 3)
            if speechDetected {
                XCTAssertNil(detector.sample(voiced: true, at: 1))
                _ = detector.sample(voiced: false, at: 2)
            }
            XCTAssertEqual(detector.hasDetectedSpeech, speechDetected)
            XCTAssertNil(detector.sample(voiced: false, at: 6))

            detector.noteTranscript(at: 6)
            detector.noteTranscript(at: 8)
            XCTAssertNil(detector.sample(voiced: false, at: 8.9))
            guard case .silenceLimit? = detector.sample(voiced: false, at: 9) else {
                return XCTFail("首段转写后应给足三秒，后续转写校正不推迟结束")
            }
        }
    }

    func testSilentQuickCaptureWarnsThenStopsWithOriginalDraft() async throws {
        XCTAssertEqual(VoiceCaptureState.QuickCaptureTiming.noTranscriptTimeout, .seconds(30))
        let scenarios = [(pauseAutoStop: false, hasOriginalDraft: true), (false, false), (true, true), (true, false)]
        for (pauseAutoStop, hasOriginalDraft) in scenarios {
            var writes = 0
            let (capture, speech, file) = try fixture(noticeDelay: .milliseconds(200), noTranscriptTimeout: .milliseconds(1_400)) {
                _, _, _ in writes += 1
            }
            let original = VoiceCaptureDraft(id: UUID(), projectID: nil, text: "原有草稿", containsSpeech: true)
            if hasOriginalDraft { try file.save(original) }
            capture.beginQuickCapture(pauseAutoStop: pauseAutoStop)
            await waitUntil { capture.phase == .recording }
            let callback = try XCTUnwrap(speech.sink)
            speech.emit(.transcript(.init(text: "  ")))
            let notice = pauseAutoStop ? "没听清，可以再说一次。" : "还在听，想好了再说。"
            await waitUntil { capture.notice == notice }
            XCTAssertEqual(capture.phase, .recording)
            XCTAssertNotNil(speech.sink)
            await waitUntil { !capture.isQuickCapture }

            callback(.timedOut)
            callback(.transcript(.init(text: "停麦后的回调")))
            XCTAssertEqual(speech.automaticStops, 1)
            XCTAssertEqual(capture.phase, hasOriginalDraft ? .editing : .idle)
            XCTAssertEqual(capture.draft.text, hasOriginalDraft ? original.text : "")
            XCTAssertEqual(try file.load()?.id, hasOriginalDraft ? original.id : nil)
            XCTAssertEqual(try file.load()?.text, hasOriginalDraft ? original.text : nil)
            XCTAssertNil(speech.sink)
            XCTAssertEqual(speech.starts, 1)
            XCTAssertEqual(writes, 0)
        }
    }

    func testNoTranscriptTimeoutStopsQuickCaptureDuringNoiseAndLeavesHoldRunning() async throws {
        for quickCapture in [true, false] {
            let (capture, speech, _) = try fixture(noticeDelay: .milliseconds(120), noTranscriptTimeout: .milliseconds(720))
            if quickCapture { capture.beginQuickCapture(pauseAutoStop: true) }
            else { capture.press(.began) }
            await waitUntil { capture.phase == .recording }
            await waitUntil { capture.notice == "没听清，可以再说一次。" }
            var detector = SpeechSilenceDetector(autoStopAfter: speech.autoStopAfter)
            for second in 1...15 {
                if let event = detector.sample(voiced: true, at: TimeInterval(second)) { speech.emit(event) }
                speech.emit(.transcript(.init(text: "  ")))
            }
            XCTAssertTrue(detector.hasDetectedSpeech)
            if quickCapture {
                await waitUntil { capture.phase == .idle }
                XCTAssertNil(speech.sink)
                XCTAssertEqual(speech.automaticStops, 1)
                XCTAssertTrue(capture.draft.text.isEmpty)
            } else {
                try await Task.sleep(for: .milliseconds(880))
                XCTAssertEqual(capture.phase, .recording)
                XCTAssertNotNil(speech.sink)
                XCTAssertEqual(speech.automaticStops, 0)
                capture.press(.cancelled)
            }
        }
    }

    /// 默认允许思考停顿，用户点结束后才落定转写草稿。
    func testDefaultQuickCaptureKeepsListeningThroughTenSecondPauseUntilUserEnds() async throws {
        var writes = 0
        let (capture, speech, file) = try fixture { _, _, _ in writes += 1 }
        capture.beginQuickCapture()
        await waitUntil { capture.phase == .recording }
        XCTAssertTrue(speech.startedQuickCapture)
        XCTAssertNil(speech.autoStopAfter)
        speech.emit(.transcript(.init(text: "先记这一句")))
        try await Task.sleep(for: .seconds(10))
        XCTAssertEqual(capture.phase, .recording)
        XCTAssertEqual(speech.finishes, 0)

        capture.endQuickCapture()
        XCTAssertEqual(capture.phase, .finalizing)
        speech.emit(.finished)
        XCTAssertEqual(capture.phase, .editing)
        XCTAssertEqual(speech.finishes, 1)
        XCTAssertEqual(speech.automaticStops, 0)
        XCTAssertEqual(try file.load()?.text, "先记这一句")
        XCTAssertEqual(writes, 0)
    }

    /// 思考提示在第一段非空转写出现时消失，录音仍继续。
    func testManualQuickCaptureClearsListeningHintOnFirstTranscript() async throws {
        let (capture, speech, _) = try fixture(noticeDelay: .milliseconds(150))
        capture.beginQuickCapture()
        await waitUntil { capture.phase == .recording }
        await waitUntil { capture.notice == "还在听，想好了再说。" }
        speech.emit(.transcript(.init(text: "  ")))
        XCTAssertEqual(capture.notice, "还在听，想好了再说。")
        speech.emit(.transcript(.init(text: "想到了")))
        XCTAssertNil(capture.notice)
        XCTAssertEqual(capture.phase, .recording)
        capture.cancelQuickCapture()
    }

    /// 有声采样一直存在时，文字停滞仍会结束并留下可编辑草稿。
    func testUnchangedTranscriptAutomaticallyStopsInContinuousNoise() async throws {
        let (capture, speech, file) = try fixture(timeout: .seconds(8), unchangedTranscriptTimeout: .milliseconds(600))
        capture.beginQuickCapture(pauseAutoStop: true)
        await waitUntil { capture.phase == .recording }
        speech.emit(.transcript(.init(text: "留下一句话")))

        var detector = SpeechSilenceDetector(autoStopAfter: speech.autoStopAfter)
        detector.noteTranscript(at: 0)
        for second in 1...5 {
            if let event = detector.sample(voiced: true, at: TimeInterval(second)) { speech.emit(event) }
        }
        await waitUntil { capture.phase == .finalizing }
        XCTAssertEqual(speech.automaticStops, 1)
        speech.emit(.finished)
        XCTAssertEqual(capture.phase, .editing)
        XCTAssertEqual(try file.load()?.text, "留下一句话")
        XCTAssertEqual(speech.automaticStops, 1)
    }

    /// 真实改写会延长录入，重复回传同一段文字不会长期开麦。
    func testDuplicateTranscriptDoesNotResetDeadlineButTextChangeDoes() async throws {
        let (capture, speech, _) = try fixture(timeout: .seconds(8), unchangedTranscriptTimeout: .milliseconds(1_200))
        capture.beginQuickCapture(pauseAutoStop: true)
        await waitUntil { capture.phase == .recording }
        speech.emit(.transcript(.init(text: "补充")))
        try await Task.sleep(for: .milliseconds(700))
        speech.emit(.transcript(.init(text: "补充一行")))
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(capture.phase, .recording)

        for _ in 0..<15 where capture.phase == .recording {
            speech.emit(.transcript(.init(text: "补充一行")))
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(capture.phase, .finalizing)
        XCTAssertEqual(speech.automaticStops, 1)
        speech.emit(.finished)
        XCTAssertEqual(capture.draft.text, "补充一行")
        XCTAssertEqual(speech.automaticStops, 1)
    }

    /// 不断收到新文字也会达到绝对时限，落下最终转写并显示专用提示。
    func testHardLimitStopsOngoingTranscriptsAndKeepsLimitNotice() async throws {
        XCTAssertEqual(VoiceCaptureState.QuickCaptureTiming.hardCaptureTimeout, .seconds(50))
        for pauseAutoStop in [false, true] {
            let (capture, speech, file) = try fixture(timeout: .seconds(8), unchangedTranscriptTimeout: .milliseconds(720),
                                                     hardCaptureTimeout: .milliseconds(1_320))
            capture.beginQuickCapture(pauseAutoStop: pauseAutoStop)
            await waitUntil { capture.phase == .recording }
            await waitUntil { capture.secondsLeft != nil }
            for index in 1...6 where capture.phase == .recording {
                speech.emit(.transcript(.init(text: String(repeating: "字", count: index))))
                try await Task.sleep(for: .milliseconds(260))
            }
            await waitUntil { capture.phase == .finalizing }
            XCTAssertEqual(speech.automaticStops, 1)
            let callback = try XCTUnwrap(speech.sink)
            speech.emit(.transcript(.init(text: "到时收到的最后文字")))
            speech.emit(.timedOut)
            callback(.timedOut)
            XCTAssertEqual(speech.automaticStops, 1)
            XCTAssertEqual(try file.load()?.text, "到时收到的最后文字")
            XCTAssertNil(capture.secondsLeft)
            XCTAssertEqual(capture.notice, "已到单次录音上限，草稿已保留，可再次开麦。")
        }
    }

    /// 手动结束及打断后，迟到的自动结束或超时回调也不会触发触感。
    func testManualStopCancelAndInterruptionsNeverRequestStopFeedback() async throws {
        enum StopAction: CaseIterable { case finish, cancel, interruption, background }
        for action in StopAction.allCases {
            let (capture, speech, _) = try fixture()
            capture.beginQuickCapture()
            await waitUntil { capture.phase == .recording }
            let callback = try XCTUnwrap(speech.sink)
            speech.emit(.transcript(.init(text: "已听到")))
            switch action {
            case .finish:
                capture.endQuickCapture()
                speech.emit(.timedOut)
            case .cancel:
                capture.cancelQuickCapture()
            case .interruption:
                capture.interrupted()
            case .background:
                capture.sceneInactive(background: true)
            }
            callback(.silenceLimit)
            callback(.timedOut)
            XCTAssertFalse(capture.isQuickCapture)
            XCTAssertEqual(speech.automaticStops, 0, "\(action)")
        }
    }

    /// 系统任务到期时，即使没有转写，也只反馈一次并保留开麦前的草稿。
    func testSystemTimeoutWithoutTranscriptRequestsOneFeedbackAndKeepsDraft() async throws {
        let (capture, speech, file) = try fixture()
        let original = VoiceCaptureDraft(id: UUID(), projectID: nil, text: "原有草稿", containsSpeech: true)
        try file.save(original)
        capture.beginQuickCapture()
        await waitUntil { capture.phase == .recording }
        let callback = try XCTUnwrap(speech.sink)

        speech.emit(.timedOut)
        callback(.timedOut)
        XCTAssertEqual(capture.phase, .editing)
        XCTAssertEqual(capture.draft.id, original.id)
        XCTAssertEqual(try file.load()?.text, original.text)
        XCTAssertEqual(speech.automaticStops, 1)
        XCTAssertEqual(capture.notice, "本次语音识别已到时限，可再次开麦。")
    }

    func testSystemEndingRetainsLatestDraftWithoutRestarting() async throws {
        let cases: [(SpeechCaptureEvent, Int, String)] = [
            (.finished, 1, "草稿已保留，可再次开麦。"),
            (.timedOut, 1, "本次语音识别已到时限，可再次开麦。"),
            (.failure, 0, "草稿已保留，可再次开麦。")
        ]
        for (event, expectedFeedback, expectedNotice) in cases {
            var writes = 0
            let (capture, speech, file) = try fixture { _, _, _ in writes += 1 }
            capture.updateText("已有草稿")
            capture.beginQuickCapture()
            await waitUntil { capture.phase == .recording }
            let callback = try XCTUnwrap(speech.sink)
            speech.emit(.transcript(.init(text: "补充")))
            speech.emit(.transcript(.init(text: "补充最后几个字")))
            speech.emit(event)
            callback(event)
            capture.sceneActive()
            XCTAssertEqual(speech.automaticStops, expectedFeedback)

            XCTAssertEqual(capture.phase, .editing)
            XCTAssertFalse(capture.isQuickCapture)
            XCTAssertNil(speech.sink)
            XCTAssertEqual(speech.starts, 1)
            XCTAssertEqual(capture.notice, expectedNotice)
            XCTAssertEqual(try file.load()?.text, "已有草稿补充最后几个字")
            XCTAssertEqual(writes, 0)
        }
    }

    /// 语音快记只把转写留在草稿，收到长停顿后正常完成转写。
    func testQuickCaptureFinishesOnSilenceWithoutSavingIdea() async throws {
        var writes = 0
        let (capture, speech, file) = try fixture { _, _, _ in writes += 1 }
        capture.open()
        XCTAssertEqual(speech.starts, 0)
        capture.beginQuickCapture(pauseAutoStop: true)
        await waitUntil { capture.phase == .recording }
        XCTAssertTrue(capture.isQuickCapture)
        XCTAssertEqual(speech.autoStopAfter, 3)
        speech.emit(.transcript(.init(text: "先记这一句")))
        speech.emit(.speechPause)
        XCTAssertEqual(speech.finishes, 0)
        var detector = SpeechSilenceDetector(autoStopAfter: speech.autoStopAfter)
        detector.noteTranscript(at: 0)
        XCTAssertNil(detector.sample(voiced: false, at: 2.9))
        speech.emit(try XCTUnwrap(detector.sample(voiced: false, at: 3)))
        XCTAssertEqual(capture.phase, .finalizing)
        XCTAssertEqual(speech.finishes, 1)
        XCTAssertEqual(speech.automaticStops, 1)
        speech.emit(.silenceLimit)
        speech.emit(.timedOut)
        XCTAssertEqual(speech.automaticStops, 1)
        XCTAssertFalse(capture.isQuickCapture)
        XCTAssertEqual(try file.load()?.text, "先记这一句")
        XCTAssertEqual(writes, 0)
        XCTAssertTrue(capture.confirmSave())
        XCTAssertEqual(writes, 1)
    }

    func testSystemEndingKeepsVisibleDraftWhenDiskWriteFails() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let draftURL = folder.appending(path: "draft.json")
        let file = VoiceCaptureDraftFile(url: draftURL)
        let speech = FakeSpeechCapture()
        let capture = VoiceCaptureState(projectID: nil, service: speech, file: file)
        capture.updateText("原来的内容")
        capture.beginQuickCapture()
        await waitUntil { capture.phase == .recording }
        XCTAssertEqual(try file.load()?.source, .typed)
        try file.remove() // 只在隔离目录中模拟草稿路径不可写
        try FileManager.default.createDirectory(at: draftURL, withIntermediateDirectories: true)

        speech.emit(.transcript(.init(text: "本次补充")))
        speech.emit(.finished)

        XCTAssertEqual(capture.phase, .editing)
        XCTAssertTrue(capture.draftWriteFailed)
        XCTAssertNil(capture.notice)
        XCTAssertEqual(capture.draft.text, "原来的内容本次补充")
        XCTAssertEqual(speech.starts, 1)
        XCTAssertNil(speech.sink)

        try FileManager.default.removeItem(at: draftURL)
        capture.sceneActive()
        XCTAssertFalse(capture.draftWriteFailed)
        XCTAssertEqual(try file.load()?.text, "原来的内容本次补充")
        XCTAssertEqual(speech.starts, 1)
    }

    func testQuickCaptureRecognitionFailureWithTranscriptRequestsKeyboardAndKeepsDraft() async throws {
        for blocksDraftWrite in [false, true] {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
            let draftURL = folder.appending(path: "draft.json")
            let file = VoiceCaptureDraftFile(url: draftURL)
            let speech = FakeSpeechCapture()
            var savedIdeas = 0
            let capture = VoiceCaptureState(projectID: nil, service: speech, file: file) { _ in savedIdeas += 1 }

            capture.updateText("已有草稿")
            capture.beginQuickCapture()
            await waitUntil { capture.phase == .recording }
            let draftID = capture.draft.id
            if blocksDraftWrite {
                XCTAssertEqual(try file.load()?.source, .typed)
                try file.remove() // 只在隔离目录中模拟草稿路径不可写
                try FileManager.default.createDirectory(at: draftURL, withIntermediateDirectories: true)
            }
            speech.emit(.transcript(.init(text: "本次转写")))
            XCTAssertFalse(capture.takeKeyboardRequest())
            speech.emit(.failure)

            XCTAssertEqual(capture.phase, .editing)
            XCTAssertFalse(capture.isQuickCapture)
            XCTAssertEqual(capture.draft.id, draftID)
            XCTAssertEqual(capture.draft.text, "已有草稿本次转写")
            XCTAssertTrue(capture.takeKeyboardRequest())
            XCTAssertFalse(capture.takeKeyboardRequest())
            XCTAssertNil(speech.sink)
            XCTAssertEqual(capture.draftWriteFailed, blocksDraftWrite)

            if blocksDraftWrite {
                XCTAssertNil(capture.notice)
                try FileManager.default.removeItem(at: draftURL)
                capture.sceneActive()
                XCTAssertFalse(capture.draftWriteFailed)
                XCTAssertFalse(capture.takeKeyboardRequest())
            } else {
                XCTAssertEqual(capture.notice, "草稿已保留，可再次开麦。")
            }
            let persisted = try XCTUnwrap(file.load())
            XCTAssertEqual(persisted.id, draftID)
            XCTAssertEqual(persisted.text, "已有草稿本次转写")
            XCTAssertEqual(speech.starts, 1)
            XCTAssertEqual(savedIdeas, 0)
        }
    }

    /// 点结束进入最终转写后仍可取消，原来的语音草稿原样保留。
    func testQuickCaptureCancelRestoresExistingSpeechDraftAndIgnoresLateCallback() async throws {
        let (capture, speech, file) = try fixture()
        let original = VoiceCaptureDraft(id: UUID(), projectID: nil, text: "原有草稿", containsSpeech: true)
        try file.save(original)
        capture.beginQuickCapture()
        await waitUntil { capture.phase == .recording }
        speech.emit(.transcript(.init(text: "这次要撤掉")))
        XCTAssertEqual(try file.load()?.text, "原有草稿这次要撤掉")
        let callback = try XCTUnwrap(speech.sink)
        capture.endQuickCapture()
        XCTAssertEqual(capture.phase, .finalizing)
        capture.cancelQuickCapture()
        callback(.transcript(.init(text: "取消后迟到的转写")))
        XCTAssertEqual(capture.draft.text, original.text)
        XCTAssertEqual(try file.load()?.id, original.id)
        XCTAssertEqual(try file.load()?.text, original.text)
        XCTAssertEqual(capture.draft.source, .speech)
    }

    /// 取消从文字继续的一次录音，保留本来的文字和记录来源。
    func testQuickCaptureCancelKeepsTypedDraftAndRemovesThisSessionsSpeechFile() async throws {
        let (capture, speech, file) = try fixture()
        capture.updateText("已经打过的字")
        capture.beginQuickCapture()
        await waitUntil { capture.phase == .recording }
        speech.emit(.transcript(.init(text: "不该保留")))
        capture.cancelQuickCapture()
        XCTAssertEqual(capture.draft.text, "已经打过的字")
        XCTAssertEqual(capture.draft.source, .typed)
        XCTAssertEqual(try file.load()?.text, "已经打过的字")
        XCTAssertEqual(try file.load()?.source, .typed)
    }

    /// 来电和切到后台共用停止路径，重建状态仍能读回转写且不会续录。
    func testInterruptedQuickCaptureRestoresFromSameDraftFile() async throws {
        for background in [false, true] {
            let (capture, speech, file) = try fixture()
            capture.beginQuickCapture()
            await waitUntil { capture.phase == .recording }
            speech.emit(.transcript(.init(text: "被打断之前的文字")))
            let callback = try XCTUnwrap(speech.sink)
            if background { capture.sceneInactive(background: true) }
            else { capture.interrupted() }
            callback(.transcript(.init(text: "迟到的回调")))
            capture.sceneActive()
            XCTAssertFalse(capture.isQuickCapture)
            XCTAssertEqual(speech.starts, 1)
            let reopened = VoiceCaptureState(projectID: nil, service: speech, file: file)
            reopened.open()
            XCTAssertEqual(reopened.draft.text, "被打断之前的文字")
            XCTAssertEqual(reopened.draft.id, capture.draft.id)
        }
    }

    /// 快捷语音第一次只提示授权；主动授权后仍等下一次明确开麦。
    func testQuickCaptureNeverPromptsOnEntryAndFallsBackWhenChineseIsUnavailable() async throws {
        let (capture, speech, _) = try fixture()
        capture.updateText("已有文字")
        speech.needsPermission = true
        capture.beginQuickCapture()
        XCTAssertTrue(capture.takeKeyboardRequest())
        XCTAssertFalse(capture.takeKeyboardRequest())
        XCTAssertEqual(speech.accessRequests, 0)
        XCTAssertEqual(speech.starts, 0)

        await capture.authorizeQuickCapture()
        XCTAssertEqual(speech.accessRequests, 1)
        XCTAssertEqual(speech.starts, 0)
        speech.needsPermission = false
        speech.startError = .unavailable
        capture.beginQuickCapture()
        await waitUntil { capture.phase == .unavailable }
        XCTAssertTrue(capture.takeKeyboardRequest())
        XCTAssertEqual(capture.draft.text, "已有文字")
        XCTAssertTrue(capture.notice?.contains("本机中文转写") == true)
    }

    /// 草稿和录音服务都在进程内隔离，测试无需麦克风及系统权限。
    func testUndoDictationPreservesTypedDraftAndExpiresAfterEdit() async throws {
        let (capture, speech, file) = try fixture()
        capture.open()
        capture.updateText("原稿")
        for n in 0...1 {
            capture.beginQuickCapture()
            await waitUntil { capture.phase == .recording }
            speech.emit(.transcript(.init(text: "语音")))
            capture.endQuickCapture()
            speech.emit(.finished)
            XCTAssertNotNil(capture.undoSpeech)
            if n == 1 { capture.updateText("补充") }
            capture.undoLastSpeech()
            XCTAssertEqual(try file.load()?.text, n == 0 ? "原稿" : "补充")
            XCTAssertNil(capture.undoSpeech)
        }
    }

    private func fixture(projectID: UUID? = nil, timeout: Duration = .seconds(2),
                         noticeDelay: Duration = VoiceCaptureState.QuickCaptureTiming.noTranscriptNoticeDelay,
                         noTranscriptTimeout: Duration = VoiceCaptureState.QuickCaptureTiming.noTranscriptTimeout,
                         unchangedTranscriptTimeout: Duration = VoiceCaptureState.QuickCaptureTiming.unchangedTranscriptTimeout,
                         hardCaptureTimeout: Duration = VoiceCaptureState.QuickCaptureTiming.hardCaptureTimeout,
                         write: @escaping (String, UUID, UUID?) throws -> Void = { _, _, _ in })
        throws -> (VoiceCaptureState, FakeSpeechCapture, VoiceCaptureDraftFile) {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let file = VoiceCaptureDraftFile(url: folder.appending(path: "draft.json"))
        let speech = FakeSpeechCapture()
        return (VoiceCaptureState(projectID: projectID, service: speech, file: file, finalizationTimeout: timeout,
                                  noTranscriptNoticeDelay: noticeDelay, noTranscriptTimeout: noTranscriptTimeout,
                                  unchangedTranscriptTimeout: unchangedTranscriptTimeout, hardCaptureTimeout: hardCaptureTimeout,
                                  write: { try write($0.text, $0.id, $0.projectID) }),
                speech, file)
    }

    /// 等待异步权限或结束回调对应的状态变化。
    private func waitUntil(_ predicate: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = ContinuousClock.now + .seconds(4)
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
    var automaticStops = 0
    var accessRequests = 0
    var autoStopAfter: TimeInterval?
    var startedQuickCapture = false
    var startError: SpeechCaptureError?
    var sink: (@MainActor @Sendable (SpeechCaptureEvent) -> Void)?

    func requestAccess() async -> SpeechCaptureAccess {
        accessRequests += 1
        guard delaysAccess else { return .granted }
        return await withCheckedContinuation { pendingAccess = $0 }
    }

    func completeAccess(_ access: SpeechCaptureAccess) {
        pendingAccess?.resume(returning: access)
        pendingAccess = nil
    }

    func start(autoStopAfter: TimeInterval?, isQuickCapture: Bool,
               receive: @escaping @MainActor @Sendable (SpeechCaptureEvent) -> Void) throws {
        starts += 1
        self.autoStopAfter = autoStopAfter
        startedQuickCapture = isQuickCapture
        if let startError { throw startError }
        sink = receive
    }

    func finishInput(automaticStop: Bool) {
        finishes += 1
        if automaticStop { automaticStops += 1 }
    }
    func cancel() { sink = nil }
    func emit(_ event: SpeechCaptureEvent) { sink?(event) }
}

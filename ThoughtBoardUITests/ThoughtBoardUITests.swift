import XCTest

final class ThoughtBoardUITests: XCTestCase {
    /// 在隔离存储里验证从快记到归类、软删除、恢复和进程重开的完整链路。
    func testTypeDragDeleteRestoreAndReopen() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
        app.launchArguments += ["-driftEnabled", "NO"]
        app.launch()
        XCTAssertTrue(app.staticTexts["念头来了，就留住它。"].waitForExistence(timeout: 8))
        let input = app.descendants(matching: .any)["idea-input"].firstMatch
        input.tap()
        input.typeText("Measure the desk")
        capture("首页文字快记", in: app)
        app.descendants(matching: .any)["save-text"].firstMatch.tap()
        let idea = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Measure the desk")).firstMatch
        XCTAssertTrue(idea.waitForExistence(timeout: 4))
        app.buttons["home-menu"].tap()
        XCTAssertTrue(app.buttons["new-project"].waitForExistence(timeout: 3))
        capture("本机菜单", in: app)
        app.buttons["new-project"].tap()
        let projectName = app.textFields["project-name"]
        XCTAssertTrue(projectName.waitForExistence(timeout: 4))
        capture("新建项目", in: app)
        projectName.tap()
        projectName.typeText("Study")
        app.buttons["save-project"].tap()
        let project = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "项目，Study")).firstMatch
        XCTAssertTrue(project.waitForExistence(timeout: 5))
        XCTAssertTrue(project.label.contains("0 个念头"))
        capture("首页项目和念头", in: app)
        idea.tap()
        XCTAssertTrue(app.textViews["idea-editor"].waitForExistence(timeout: 4))
        app.buttons["copy-idea"].tap()
        XCTAssertEqual(app.buttons["copy-idea"].label, "已复制念头")
        capture("念头编辑", in: app)
        app.buttons["完成"].tap()
        XCTAssertTrue(idea.waitForExistence(timeout: 4))
        idea.press(forDuration: 0.01, thenDragTo: project, withVelocity: .slow, thenHoldForDuration: 0.23)
        let assigned = app.buttons.matching(NSPredicate(format: "label == %@", "项目，Study，1 个念头")).firstMatch
        XCTAssertTrue(assigned.waitForExistence(timeout: 4))
        XCTAssertFalse(idea.exists)
        capture("首页拖入后的项目", in: app)
        assigned.tap()
        XCTAssertTrue(app.staticTexts["1 个念头"].waitForExistence(timeout: 4))
        app.buttons["copy-project"].tap()
        XCTAssertTrue(app.buttons["copy-project-active"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["copy-project-all"].exists && app.buttons["copy-project-ideas"].exists)
        capture("项目三种复制选项", in: app)
        app.buttons["copy-project-active"].tap()
        XCTAssertTrue(app.staticTexts["已复制 1 条念头"].waitForExistence(timeout: 3))
        let activeCard = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Measure the desk")).firstMatch
        activeCard.swipeLeft()
        XCTAssertTrue(app.buttons["project-swipe-delete"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["1 个念头"].exists)
        capture("项目卡片滑开删除", in: app)
        app.buttons["project-swipe-delete"].tap()
        XCTAssertTrue(app.staticTexts["0 个念头"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["已删除 1"].waitForExistence(timeout: 4))
        capture("项目软删除", in: app)
        app.buttons["已删除 1"].tap()
        app.buttons["恢复"].tap()
        XCTAssertTrue(app.staticTexts["1 个念头"].waitForExistence(timeout: 4))
        app.terminate()
        app.launch()
        XCTAssertTrue(assigned.waitForExistence(timeout: 6))
        assigned.tap()
        XCTAssertTrue(activeCard.waitForExistence(timeout: 4))
        capture("重开后项目详情", in: app)
        activeCard.swipeRight()
        XCTAssertTrue(app.buttons["project-swipe-move"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["1 个念头"].exists)
        app.buttons["project-swipe-move"].tap()
        XCTAssertTrue(app.staticTexts["0 个念头"].waitForExistence(timeout: 4))
        app.buttons["返回"].tap()
        XCTAssertTrue(idea.waitForExistence(timeout: 4))
    }

    /// 用项目库里的真实念头、归属和回收状态截图，核对首屏结构。
    func testLockedScreensForReview() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_SAMPLE"] = "locked-review"
        app.launchArguments += ["-driftEnabled", "NO"]
        let labels = ["未归类念头，留一点空白", "未归类念头，下楼买一束花", "未归类念头，给朋友回一封信",
                      "未归类念头，找个下午去看海", "未归类念头，记下今天那家好喝的咖啡店",
                      "项目，书房，3 个念头", "项目，周末，1 个念头", "项目，日常，1 个念头"]
        var fitted = false
        for _ in 0..<6 {
            app.launch()
            if visibleFrames(of: labels, in: app) != nil {
                fitted = true
                break
            }
            app.terminate()
        }
        XCTAssertTrue(fitted, "用于走查的三项目与五念头须完整位于同一屏")
        XCTAssertTrue(app.staticTexts["选择"].exists)
        XCTAssertFalse(app.scrollViews["idea-canvas"].exists)
        capture("锁定稿首页", in: app)

        app.buttons[labels[5]].tap()
        XCTAssertTrue(app.staticTexts["3 个念头"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["copy-project"].label, "复制")
        XCTAssertTrue(app.buttons["已删除 1"].exists)
        XCTAssertFalse(app.buttons["恢复"].exists)
        let shortCard = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "比较几家装修报价。")).firstMatch
        let longCard = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "量一下书桌尺寸，")).firstMatch
        XCTAssertTrue(shortCard.isHittable && longCard.isHittable)
        XCTAssertGreaterThan(longCard.frame.height - shortCard.frame.height, 14, "短正文不应占用第二行的高度")
        capture("锁定稿项目页", in: app)

        app.descendants(matching: .any)["project-header"].firstMatch.tap()
        XCTAssertTrue(app.textFields["project-name"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["删除项目"].exists)
    }

    /// 用已有项目验证三种复制和先滑开、后点击的动作。
    func testProjectCopyAndSwipeWithExistingData() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_SAMPLE"] = "locked-review"
        app.launchArguments += ["-driftEnabled", "NO"]
        app.launch()
        app.buttons["home-menu"].tap()
        let project = app.buttons["书房，3 个念头"]
        XCTAssertTrue(project.waitForExistence(timeout: 5))
        project.tap()
        XCTAssertTrue(app.staticTexts["3 个念头"].waitForExistence(timeout: 5))
        app.buttons["copy-project"].tap()
        let all = app.buttons["copy-project-all"]
        XCTAssertTrue(all.waitForExistence(timeout: 4))
        XCTAssertEqual(all.value as? String, "3 条有效，1 条已删除")
        XCTAssertEqual(app.buttons["copy-project-active"].value as? String, "3 个念头，不含已删除")
        XCTAssertEqual(app.buttons["copy-project-ideas"].value as? String, "仅复制 3 条有效念头")
        capture("项目三种复制选项", in: app)
        all.tap()
        XCTAssertTrue(app.staticTexts["已复制 4 条念头"].waitForExistence(timeout: 3))

        let note = "比较几家装修报价。"
        let active = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", note)).firstMatch
        XCTAssertTrue(active.waitForExistence(timeout: 4))
        active.swipeLeft()
        XCTAssertTrue(app.buttons["project-swipe-delete"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["3 个念头"].exists)
        capture("项目滑开删除", in: app)
        app.buttons["project-swipe-delete"].tap()
        XCTAssertTrue(app.staticTexts["2 个念头"].waitForExistence(timeout: 4))
        app.buttons["已删除 2"].tap()
        let deleted = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", note)).firstMatch
        XCTAssertTrue(deleted.waitForExistence(timeout: 4))
        deleted.swipeRight()
        XCTAssertTrue(app.buttons["project-swipe-restore"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["2 个念头"].exists)
        app.buttons["project-swipe-restore"].tap()
        XCTAssertTrue(app.staticTexts["3 个念头"].waitForExistence(timeout: 4))

        active.swipeRight()
        XCTAssertTrue(app.buttons["project-swipe-move"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["3 个念头"].exists)
        capture("项目滑开移回画布", in: app)
        app.buttons["project-swipe-move"].tap()
        XCTAssertTrue(app.staticTexts["2 个念头"].waitForExistence(timeout: 4))
    }

    /// 定稿的批量模式独立验收，待定的项目页入口不改变。
    func testProjectBatchSelectionAndRecoverableDeletion() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_SAMPLE"] = "locked-review"
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_BATCH"] = "1"
        app.launchArguments += ["-driftEnabled", "NO"]
        app.launch()
        app.buttons["home-menu"].tap()
        let project = app.buttons["书房，3 个念头"]
        XCTAssertTrue(project.waitForExistence(timeout: 5))
        project.tap()
        XCTAssertTrue(app.buttons["project-batch-cancel"].waitForExistence(timeout: 5))
        let delete = app.buttons["project-batch-delete"]
        XCTAssertFalse(delete.isEnabled)

        let note = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "比较几家装修报价。")).firstMatch
        note.tap()
        XCTAssertTrue(app.staticTexts["已选 1"].exists)
        note.tap()
        XCTAssertTrue(app.staticTexts["已选 0"].exists)
        app.buttons["全选"].tap()
        XCTAssertTrue(app.staticTexts["已选 3"].exists)
        XCTAssertTrue(delete.isEnabled)
        capture("项目批量全选", in: app)

        delete.tap()
        XCTAssertTrue(app.buttons["copy-project"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["0 个念头"].exists)
        app.buttons["已删除 4"].tap()
        let restore = app.buttons["恢复"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        restore.tap()
        XCTAssertTrue(app.staticTexts["1 个念头"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["已删除 3"].exists)
    }

    /// 用同一批数据库记录重开两次，验证散落位置改变并留存两张首页图。
    func testColdStartScreenshots() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_SAMPLE"] = "1"
        app.launchArguments += ["-driftEnabled", "YES"]
        let labels = ["未归类念头，留一点空白", "未归类念头，下楼买一束花", "未归类念头，给朋友回一封信",
                      "未归类念头，找个下午去看海", "未归类念头，记下今天那家好喝的咖啡店",
                      "项目，书房，3 个念头", "项目，周末，1 个念头"]

        var screenshots: [[CGRect]] = []
        // 走查图取完整显示同一批示例节点的两次冷启动。
        for _ in 0..<6 {
            app.launch()
            if let frames = visibleFrames(of: labels, in: app) {
                let different = screenshots.first.map { first in
                    zip(first, frames).filter { before, after in
                        hypot(before.midX - after.midX, before.midY - after.midY) > 28
                    }.count >= 3
                } ?? true
                if different {
                    capture(screenshots.isEmpty ? "冷启动首页一" : "冷启动首页二", in: app)
                    screenshots.append(frames)
                    if screenshots.count == 2 { break }
                }
            }
            app.terminate()
            XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))
        }
        XCTAssertEqual(screenshots.count, 2)
    }

    /// 稀疏画布同时出现游走和独立呼吸。
    func testSparseCanvasBreathesAndDrifts() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_SAMPLE"] = "sparse-motion"
        app.launchArguments += ["-driftEnabled", "YES"]
        app.launch()
        let idea = app.buttons["未归类念头，留一点空白"]
        let project = app.buttons["项目，书房，0 个念头"]
        XCTAssertTrue(idea.waitForExistence(timeout: 7))
        XCTAssertTrue(project.exists)
        let initialIdea = idea.frame
        let initialProject = project.frame
        let moving = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let i = idea.frame
            let p = project.frame
            return hypot(i.midX - initialIdea.midX, i.midY - initialIdea.midY) > 2
                && hypot(p.midX - initialProject.midX, p.midY - initialProject.midY) > 2
                && abs(i.width - initialIdea.width) > 1
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [moving], timeout: 12), .completed, "念头和项目都应游走，念头同时独立呼吸")
        capture("稀疏画布呼吸与游走", in: app)
        idea.tap()
        XCTAssertTrue(app.textViews["idea-editor"].waitForExistence(timeout: 5))
    }

    /// 已有数据也能轻点跟手归类，松手后计数只增加一次。
    func testTouchAndDragAssignsExistingIdeaOnce() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_SAMPLE"] = "sparse-motion"
        app.launchArguments += ["-driftEnabled", "NO"]
        app.launch()
        let idea = app.buttons["未归类念头，留一点空白"]
        let project = app.buttons["项目，书房，0 个念头"]
        XCTAssertTrue(idea.waitForExistence(timeout: 6))
        XCTAssertTrue(project.isHittable)
        idea.press(forDuration: 0.01, thenDragTo: project, withVelocity: .slow, thenHoldForDuration: 0.28)
        let updated = app.buttons["项目，书房，1 个念头"]
        XCTAssertTrue(updated.waitForExistence(timeout: 5))
        XCTAssertFalse(idea.exists)
        updated.tap()
        XCTAssertTrue(app.staticTexts["1 个念头"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["第01条，留一点空白"].exists)
        capture("跟手归类后的项目计数", in: app)
    }

    /// 一屏放不下时仍可从菜单打开未在画布上显示的原始记录。
    func testOverflowIsAccessibleFromMenuWithoutScrollingHome() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_SAMPLE"] = "overflow"
        app.launchArguments += ["-driftEnabled", "NO"]
        app.launch()
        let canvas = app.descendants(matching: .any)["idea-canvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 7))
        let notes = (1...52).map { String(format: "容量测试 %02d", $0) }
        let visible = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "未归类念头，容量测试"))
        XCTAssertTrue(visible.firstMatch.waitForExistence(timeout: 7))
        XCTAssertLessThan(visible.count, notes.count)
        XCTAssertFalse(app.scrollViews["idea-canvas"].exists)
        capture("首页过满固定画布", in: app)
        let omitted = try XCTUnwrap(notes.reversed().first { !app.buttons["未归类念头，\($0)"].exists })

        app.buttons["home-menu"].tap()
        let unassigned = app.buttons["open-unassigned"]
        XCTAssertTrue(unassigned.waitForExistence(timeout: 5))
        unassigned.tap()
        let entry = app.buttons["未归类念头，\(omitted)"]
        for _ in 0..<14 where !entry.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(entry.isHittable)
        entry.tap()
        let editor = app.textViews["idea-editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, omitted)
    }

    /// 一次按住说出两句，正常松手后自动保存为同一条念头。
    func testHoldVoiceSavesOnceOnRelease() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_VOICE"] = "1"
        app.launchArguments += ["-driftEnabled", "NO"]
        app.launch()
        let mic = app.buttons["capture-voice"]
        XCTAssertTrue(mic.waitForExistence(timeout: 6))
        mic.press(forDuration: 1.1)
        let ideas = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "未归类念头，今天去超市"))
        XCTAssertTrue(ideas.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(ideas.count, 1)
        app.buttons["home-menu"].tap()
        app.buttons["open-unassigned"].tap()
        let entry = app.descendants(matching: .any)["unassigned-ideas"].buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "未归类念头，今天去超市")
        ).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 4))
        entry.tap()
        let editor = app.textViews["idea-editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 4))
        XCTAssertEqual(editor.value as? String, "今天去超市\n回来买杯咖啡")
    }

    /// 只有一个念头时，辅助功能的命中框仍应贴合实际气泡。
    func testSingleCanvasNoteHasItsOwnHitFrame() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_SAMPLE"] = "single-note"
        app.launchArguments += ["-driftEnabled", "NO"]
        app.launch()
        let idea = app.buttons["未归类念头，留一点空白"]
        XCTAssertTrue(idea.waitForExistence(timeout: 6))
        XCTAssertLessThan(idea.frame.width, 170)
        XCTAssertLessThan(idea.frame.height, 180)
        idea.tap()
        XCTAssertTrue(app.textViews["idea-editor"].waitForExistence(timeout: 4))
    }

    /// 写满后仍停在第一页，手动滑到下一页时键盘和完整草稿都在。
    func testLongDraftTurnsPageOnlyOnSwipe() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
        app.launchArguments += ["-driftEnabled", "NO"]
        app.launch()
        let input = app.textViews["idea-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 6))
        input.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        let draft = (1...34).map { "Line \($0)" }.joined(separator: "\n")
        input.typeText(draft)
        let page = app.descendants(matching: .any)["idea-input-page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        XCTAssertEqual(page.label, "第1页")
        XCTAssertEqual(input.value as? String, draft, "翻页前的共享草稿应完整保留所有输入")
        input.swipeUp()
        let nextPage = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in page.label == "第2页" }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [nextPage], timeout: 4), .completed)
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        capture("长文手动翻到第二页", in: app)
        app.descendants(matching: .any)["save-text"].firstMatch.tap()
        let idea = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Line 34")).firstMatch
        XCTAssertTrue(idea.waitForExistence(timeout: 6))
        idea.tap()
        let editor = app.textViews["idea-editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 4))
        XCTAssertEqual(editor.value as? String, draft)
    }

    /// 获取首屏上的真实控件位置，便于区分慢漂移和冷启动重排。
    private func visibleFrames(of labels: [String], in app: XCUIApplication) -> [CGRect]? {
        let nodes = app.buttons.matching(NSPredicate(format: "label IN %@", labels))
        XCTAssertTrue(nodes.firstMatch.waitForExistence(timeout: 7))
        let canvas = app.descendants(matching: .any)["idea-canvas"].firstMatch
        guard canvas.exists else { return nil }
        let viewport = canvas.frame
        var frames: [CGRect] = []
        for label in labels {
            let node = app.buttons[label]
            guard node.exists, node.isHittable else { return nil }
            let frame = node.frame
            let minHeight: CGFloat = 38
            guard frame.height >= minHeight, viewport.insetBy(dx: 0, dy: 2).contains(frame) else { return nil }
            frames.append(frame)
        }
        return frames
    }

    private func capture(_ name: String, in app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

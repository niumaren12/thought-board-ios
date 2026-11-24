import XCTest

final class ThoughtBoardUITests: XCTestCase {
    /// 在隔离存储里验证从快记到归类、软删除、恢复和进程重开的完整链路。
    func testTypeDragDeleteRestoreAndReopen() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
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
        XCTAssertTrue(app.staticTexts["已复制项目"].waitForExistence(timeout: 3))
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Measure the desk")).firstMatch.tap()
        app.buttons["删除念头"].tap()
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
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Measure the desk")).firstMatch.waitForExistence(timeout: 4))
        capture("重开后项目详情", in: app)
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
        // 画布可按需要加高。走查图取完整显示所有示例节点的两次冷启动。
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

        let idea = app.buttons[labels[0]]
        let project = app.buttons[labels[5]]
        let initialIdea = idea.frame
        let initialProject = project.frame
        let moving = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let i = idea.frame
            let p = project.frame
            return hypot(i.midX - initialIdea.midX, i.midY - initialIdea.midY) > 0.5
                && hypot(p.midX - initialProject.midX, p.midY - initialProject.midY) > 0.5
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [moving], timeout: 14), .completed, "念头和项目都应持续缓慢漂移")
    }

    /// 真实触摸松开后保留两句草稿，用户确认才生成念头。
    func testHoldVoiceAndReviewBeforeSaving() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_VOICE"] = "1"
        app.launch()
        let mic = app.buttons["capture-voice"]
        XCTAssertTrue(mic.waitForExistence(timeout: 6))
        mic.press(forDuration: 1.1)

        let editor = app.textViews["voice-edit-text"]
        XCTAssertTrue(editor.waitForExistence(timeout: 6))
        XCTAssertEqual(editor.value as? String, "今天去超市\n回来买杯咖啡")
        let idea = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "未归类念头，今天去超市")).firstMatch
        XCTAssertFalse(idea.exists)
        app.buttons["voice-save"].tap()
        XCTAssertTrue(idea.waitForExistence(timeout: 5))
        XCTAssertTrue(idea.label.contains("回来买杯咖啡"))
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

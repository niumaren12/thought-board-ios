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
        capture("念头编辑", in: app)
        app.buttons["完成"].tap()
        XCTAssertTrue(idea.waitForExistence(timeout: 4))
        idea.press(forDuration: 0.28, thenDragTo: project, withVelocity: .slow, thenHoldForDuration: 0.23)
        let assigned = app.buttons.matching(NSPredicate(format: "label == %@", "项目，Study，1 个念头")).firstMatch
        XCTAssertTrue(assigned.waitForExistence(timeout: 4))
        XCTAssertFalse(idea.exists)
        capture("首页拖入后的项目", in: app)
        assigned.tap()
        XCTAssertTrue(app.staticTexts["1 个念头"].waitForExistence(timeout: 4))
        app.buttons["第01条的操作"].tap()
        app.buttons["删除"].tap()
        XCTAssertTrue(app.staticTexts["0 个念头 · 已删除 1"].waitForExistence(timeout: 4))
        capture("项目软删除", in: app)
        app.buttons["恢复"].tap()
        XCTAssertTrue(app.staticTexts["1 个念头"].waitForExistence(timeout: 4))
        app.terminate()
        app.launch()
        XCTAssertTrue(assigned.waitForExistence(timeout: 6))
        assigned.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Measure the desk")).firstMatch.waitForExistence(timeout: 4))
        capture("重开后项目详情", in: app)
    }

    private func capture(_ name: String, in app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

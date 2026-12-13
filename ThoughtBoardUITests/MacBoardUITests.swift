import XCTest

final class MacBoardUITests: XCTestCase {
    /// 从实际 Mac 三栏入口新增念头并重开，确认窗口里的保存动作落到了隔离的本机库。
    func testMacNewIdeaSurvivesRelaunch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let directory = FileManager.default.temporaryDirectory.appending(path: "mac-ui-" + UUID().uuidString)
        app.launchEnvironment["THOUGHT_BOARD_MAC_TEST_STORE"] = directory.appending(path: "board.store").path
        addTeardownBlock {
            app.terminate()
            try? FileManager.default.removeItem(at: directory)
        }
        app.launch()

        let new = app.buttons["mac-new-idea"]
        XCTAssertTrue(new.waitForExistence(timeout: 15))
        new.click()
        let title = app.textFields["mac-idea-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        title.click()
        title.typeText("Mac sample idea")
        let save = app.buttons["mac-save-idea"]
        XCTAssertTrue(save.isEnabled)
        save.click()
        XCTAssertTrue(app.staticTexts["已保存"].waitForExistence(timeout: 8))

        app.terminate()
        app.launch()
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        XCTAssertEqual(title.value as? String, "Mac sample idea")
        XCTAssertTrue(app.buttons["mac-copy-idea"].isEnabled)
    }

    /// 点选四个桌面复制入口，读取专用样本输出，避免替换系统剪贴板。
    @MainActor
    func testMacCopyNoteAndProjectScopes() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let id = UUID()
        let directory = FileManager.default.temporaryDirectory.appending(path: "mac-ui-" + id.uuidString)
        let proof = directory.appending(path: "copy-proof.txt")
        app.launchEnvironment["THOUGHT_BOARD_MAC_TEST_STORE"] = directory.appending(path: "board.store").path
        app.launchEnvironment["THOUGHT_BOARD_MAC_TEST_COPY"] = "1"
        app.launchEnvironment["THOUGHT_BOARD_MAC_SAMPLE"] = "1"
        addTeardownBlock {
            app.terminate()
            try? FileManager.default.removeItem(at: directory)
        }
        app.launch()
        let study = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "书房改造")).firstMatch
        XCTAssertTrue(study.waitForExistence(timeout: 12))
        study.click()
        XCTAssertEqual(app.textFields["mac-idea-title"].value as? String, "窗边留一块写字的地方")
        let copyNote = app.buttons["mac-copy-idea"]
        XCTAssertTrue(copyNote.waitForExistence(timeout: 6))
        copyNote.click()
        XCTAssertTrue((try? String(contentsOf: proof, encoding: .utf8))?.hasPrefix("窗边留一块写字的地方") == true)

        let menu = app.descendants(matching: .any).matching(identifier: "mac-copy-project").firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        for (label, includesProject, includesDeleted) in [
            ("全部，包括已删除", true, true), ("项目名和有效念头", true, false)
        ] {
            menu.click()
            let option = app.menuItems[label]
            XCTAssertTrue(option.waitForExistence(timeout: 6))
            XCTAssertFalse(app.menuItems["只复制有效念头"].exists)
            option.click()
            let text = (try? String(contentsOf: proof, encoding: .utf8)) ?? ""
            XCTAssertTrue(text.contains("窗边留一块写字的地方"))
            XCTAssertEqual(text.hasPrefix("书房改造"), includesProject)
            XCTAssertEqual(text.contains("旧椅子先收起来"), includesDeleted)
        }
    }
}

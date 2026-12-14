import XCTest

final class ThoughtBoardUITests: XCTestCase {
    func testFixedTodoPauseCompleteDeleteAndCheckHistory() {
        continueAfterFailure = false
        let app = launchList(sample: "home-notes")
        func tap(_ id: String) {
            let control = app.buttons[id]
            XCTAssertTrue(control.wait(for: \.isHittable, toEqual: true, timeout: 8), id)
            control.tap()
        }
        tap("tab-todos")
        tap("fixed-open")
        tap("fixed-add")
        let name = app.textFields["fixed-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 6))
        name.tap()
        name.typeText("Walk")
        tap("fixed-save")
        let toggle = app.switches["fixed-enabled"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        capture("D-固定待办", in: app)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).tap()
        tap("fixed-close")
        XCTAssertTrue(app.buttons["fixed-open"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["todo-toggle"].exists)
        tap("fixed-open")
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).tap()
        tap("fixed-close")
        XCTAssertTrue(app.buttons["todo-toggle"].waitForExistence(timeout: 8))
        capture("D-今日安排", in: app)
        tap("todo-toggle")
        XCTAssertTrue(app.buttons["todo-done"].waitForExistence(timeout: 6))
        app.terminate()
        app.launch()
        tap("tab-todos")
        tap("fixed-open")
        tap("fixed-row")
        XCTAssertTrue(app.buttons["fixed-delete"].waitForExistence(timeout: 6))
        capture("D-编辑", in: app)
        tap("fixed-delete")
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        capture("D-删除确认", in: app)
        alert.buttons["取消"].tap()
        tap("fixed-delete")
        alert.buttons["删除"].tap()
        tap("fixed-close")
        tap("todo-done")
        let history = app.buttons["todo-row"]
        XCTAssertTrue(history.waitForExistence(timeout: 6))
        XCTAssertTrue(history.label.contains("Walk"))
        XCTAssertFalse(history.isEnabled)
    }

    func testDeleteAllKeepsWaitingEvenWhenFolded() {
        continueAfterFailure = false
        let app = launchProjectSample()
        let target = app.buttons["project-waiting"]
        let note = app.buttons["第01条，想要一盏暖一点的落地灯。"]
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        capture("P52-选择入口", in: app)
        note.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            .press(forDuration: 0.8, thenDragTo: target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
                   withVelocity: .slow, thenHoldForDuration: 0.45)
        let waiting = app.buttons["等等，想要一盏暖一点的落地灯。"]
        XCTAssertTrue(waiting.waitForExistence(timeout: 6))
        target.tap()
        XCTAssertTrue(waiting.waitForNonExistence(timeout: 4))
        let remove = app.buttons["delete-project-ideas"]
        remove.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        let message = alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "「等等」里的 1 条会保留")).firstMatch
        XCTAssertTrue(message.exists)
        capture("P52-保护等等", in: app)
        alert.buttons["删除 2 条"].tap()
        XCTAssertTrue(remove.wait(for: \.isEnabled, toEqual: false, timeout: 5))
        target.tap()
        XCTAssertTrue(waiting.waitForExistence(timeout: 5))
    }

    func testSelectionProtectsWaitingAndCountsOnlyDeletableRows() {
        continueAfterFailure = false
        let app = launchProjectSample()
        let source = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "第01条，")).firstMatch
        let target = app.buttons["project-waiting"]
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        source.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            .press(forDuration: 0.8, thenDragTo: target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
                   withVelocity: .slow, thenHoldForDuration: 0.45)
        let waiting = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "等等，")).firstMatch
        XCTAssertTrue(waiting.waitForExistence(timeout: 5))
        openProjectSelection(in: app)
        XCTAssertFalse(waiting.isEnabled)
        app.buttons["project-batch-toggle-all"].tap()
        XCTAssertTrue(app.staticTexts["已选 2"].exists)
        app.buttons["project-batch-delete"].tap()
        let confirmation = app.alerts["删除这 2 个念头？"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        XCTAssertTrue(confirmation.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "1 条会保留")).firstMatch.exists)
        capture("P53-多选保护等等", in: app)
        confirmation.buttons["删除"].tap()
        XCTAssertTrue(app.buttons["project-actions"].waitForExistence(timeout: 5))
        XCTAssertTrue(waiting.exists)
    }

    func testWaitingDropCopyFoldAndReturn() {
        continueAfterFailure = false
        let app = launchProjectSample()
        let target = app.buttons["project-waiting"]
        XCTAssertTrue(target.waitForExistence(timeout: 6))
        let handles = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@", "第", "等等，"))
        func drag(_ index: Int, to item: XCUIElement) {
            handles.element(boundBy: index).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.8, thenDragTo: item.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
                       withVelocity: .slow, thenHoldForDuration: 0.45)
        }
        drag(0, to: target)
        let waiting = app.buttons["等等，想要一盏暖一点的落地灯。"]
        XCTAssertTrue(waiting.waitForExistence(timeout: 6))
        capture("C-等等", in: app)
        app.buttons["copy-project-active"].tap()
        XCTAssertTrue(app.staticTexts["已复制 2 条，跳过「等等」1 条"].waitForExistence(timeout: 6))
        target.tap()
        XCTAssertTrue(waiting.waitForNonExistence(timeout: 6))
        target.tap()
        XCTAssertTrue(waiting.waitForExistence(timeout: 6))
        drag(2, to: app.buttons["第01条，比较几家装修报价。"])
        XCTAssertTrue(app.buttons["第01条，想要一盏暖一点的落地灯。"].waitForExistence(timeout: 6))
    }

    /// 卡片短滑显示操作，长滑才切换页面，不能碰到已经露出的按钮。
    private func shortSwipe(_ card: XCUIElement, right: Bool) {
        let point = card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        point.press(forDuration: 0.08, thenDragTo: point.withOffset(CGVector(dx: right ? 80 : -80, dy: 0)))
    }

    func testHomeSwipeScopesRestoreDraftAndOpenMenuOnlyAtAll() {
        continueAfterFailure = false
        let app = launchList(sample: "home-notes")
        let all = app.buttons["home-all"]
        let inbox = app.buttons["home-unassigned-heading"]
        XCTAssertTrue(all.waitForExistence(timeout: 8))
        let input = app.textViews["idea-input"]
        input.tap()
        input.typeText("held draft")
        let header = app.descendants(matching: .any)["home-greeting"].firstMatch
        func slide(right: Bool) {
            let start = header.coordinate(withNormalizedOffset: CGVector(dx: right ? 0.12 : 0.88, dy: 0.5))
            start.press(forDuration: 0.08, thenDragTo: start.withOffset(CGVector(dx: right ? 204 : -204, dy: 0)))
        }
        slide(right: false)
        XCTAssertTrue(inbox.wait(for: \.isSelected, toEqual: true, timeout: 6))
        XCTAssertFalse(app.buttons["menu-close"].exists)
        slide(right: false)
        let first = homeProjects(app).firstMatch
        XCTAssertTrue(first.wait(for: \.isSelected, toEqual: true, timeout: 6))
        let projectInput = app.textViews["project-idea-input"]
        XCTAssertTrue(projectInput.waitForExistence(timeout: 5))
        XCTAssertNotEqual(projectInput.value as? String, "held draft")
        capture("B-滑动浏览项目", in: app)
        slide(right: true)
        XCTAssertTrue(inbox.wait(for: \.isSelected, toEqual: true, timeout: 6))
        XCTAssertEqual(input.value as? String, "held draft")
        slide(right: true)
        XCTAssertTrue(all.wait(for: \.isSelected, toEqual: true, timeout: 6))
        XCTAssertFalse(app.buttons["menu-close"].exists)
        slide(right: true)
        XCTAssertTrue(app.buttons["menu-manage-projects"].waitForExistence(timeout: 6))
    }

    /// 两种新增批量操作都要对当前筛选生效，取消不清空原选择。
    func testOrganizeBatchScheduleAndUndo() {
        continueAfterFailure = false
        let app = launchList(sample: "organize")
        let tab = app.buttons["tab-organize"]
        XCTAssertTrue(tab.waitForExistence(timeout: 8))
        tab.tap()
        let count = app.descendants(matching: .any)["organize-count"].firstMatch
        XCTAssertTrue(count.wait(for: \.label, toEqual: "8 条待整理", timeout: 6))
        app.buttons["organize-batch"].tap()
        app.buttons["今天 · 2"].tap()
        app.buttons["organize-all"].tap()
        XCTAssertEqual(app.staticTexts["organize-selected"].label, "已选 2 条")
        capture("P5-多选", in: app)
        app.buttons["organize-todos"].tap()
        XCTAssertTrue(app.staticTexts["转为待办 · 2 条"].waitForExistence(timeout: 6))
        app.buttons["上午"].tap()
        capture("P5-批量转待办", in: app)
        app.buttons["todo-save"].tap()
        XCTAssertTrue(count.wait(for: \.label, toEqual: "6 条待整理", timeout: 6))
        app.buttons["撤销"].tap()
        XCTAssertTrue(count.wait(for: \.label, toEqual: "8 条待整理", timeout: 6))
        app.buttons["tab-todos"].tap()
        XCTAssertTrue(app.staticTexts["上午 · 0"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["todo-row"].exists)
    }

    func testOrganizeBatchPreviewCancelAndUndoMerge() {
        continueAfterFailure = false
        let app = launchList(sample: "organize")
        let tab = app.buttons["tab-organize"]
        XCTAssertTrue(tab.waitForExistence(timeout: 8))
        tab.tap()
        let count = app.descendants(matching: .any)["organize-count"].firstMatch
        XCTAssertTrue(count.wait(for: \.label, toEqual: "8 条待整理", timeout: 6))
        app.buttons["organize-batch"].tap()
        app.buttons["放了很久 · 3"].tap()
        app.buttons.matching(identifier: "organize-row").firstMatch.tap()
        let merge = app.buttons["organize-merge"]
        XCTAssertFalse(merge.isEnabled)
        app.buttons["organize-all"].tap()
        merge.tap()
        let body = app.staticTexts["merge-preview"]
        XCTAssertTrue(body.waitForExistence(timeout: 6))
        XCTAssertEqual(body.label, "试试早起半小时\n周五和老陈约咖啡\n把旧手机里的照片备份")
        app.buttons["merge-cancel"].tap()
        XCTAssertTrue(merge.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertEqual(app.staticTexts["organize-selected"].label, "已选 3 条")
        merge.tap()
        let title = app.textFields["merge-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 6))
        title.tap()
        title.typeText("Plans")
        capture("P5-合并预览", in: app)
        app.buttons["merge-confirm"].tap()
        XCTAssertTrue(count.wait(for: \.label, toEqual: "5 条待整理", timeout: 6))
        app.buttons["撤销"].tap()
        XCTAssertTrue(count.wait(for: \.label, toEqual: "8 条待整理", timeout: 6))
        app.buttons["tab-memos"].tap()
        XCTAssertTrue(app.staticTexts["还没有备忘录"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["memo-card"].exists)
    }


    /// 标题和正文独立保存。用户从搜索结果回到编辑器后可继续写，再从待办查看副本。
    func testMemoEditSearchAndTaskKeepsOriginal() {
        continueAfterFailure = false
        let app = launchList(sample: "home-notes")
        let tab = app.buttons["tab-memos"]
        XCTAssertTrue(tab.waitForExistence(timeout: 8))
        tab.tap()
        app.buttons["memo-new"].tap()
        let title = app.descendants(matching: .any)["memo-title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 6))
        title.tap()
        title.typeText("Garden")
        let body = app.textViews["memo-text"]
        body.tap()
        body.typeText("Water flowers")
        XCTAssertTrue(app.staticTexts["memo-details"].waitForExistence(timeout: 8))
        capture("P4-编辑", in: app)
        app.buttons["memo-done"].tap()
        let card = app.buttons["memo-card"]
        XCTAssertTrue(card.waitForExistence(timeout: 6))
        capture("P4-列表", in: app)
        app.terminate()
        app.launch()
        XCTAssertTrue(tab.waitForExistence(timeout: 8))
        tab.tap()
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        app.buttons["memo-search"].tap()
        let query = app.textFields["search-query"]
        XCTAssertTrue(query.waitForExistence(timeout: 6))
        query.tap()
        query.typeText("garden")
        let result = app.buttons["search-result"]
        XCTAssertTrue(result.waitForExistence(timeout: 6))
        result.tap()
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        XCTAssertEqual(body.value as? String, "Water flowers")
        XCTAssertEqual(title.value as? String, "Garden")
        app.buttons["memo-to-todo"].tap()
        let save = app.buttons["todo-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 6))
        save.tap()
        XCTAssertTrue(app.buttons["search-back"].wait(for: \.isHittable, toEqual: true, timeout: 8))
        app.buttons["search-back"].tap()
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        app.buttons["tab-todos"].tap()
        let task = app.buttons["todo-row"]
        XCTAssertTrue(task.waitForExistence(timeout: 6))
        XCTAssertTrue(task.label.contains("Garden"))
    }


    /// 连续两周向前翻、反向翻、回到今天并核对周和月的数字。
    func testSwipeTodoToTomorrowAndUndo() {
        continueAfterFailure = false
        let app = launchList(sample: "calendar")
        let tab = app.buttons["tab-todos"]
        XCTAssertTrue(tab.waitForExistence(timeout: 8))
        tab.tap()
        let row = app.buttons.matching(identifier: "todo-row").matching(
            NSPredicate(format: "label CONTAINS %@", "量一下书房的窗户")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        let from = row.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        from.press(forDuration: 0.08, thenDragTo: from.withOffset(CGVector(dx: -95, dy: 0)))
        let tomorrow = app.buttons["todo-tomorrow"]
        XCTAssertTrue(tomorrow.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertFalse(app.textViews["idea-editor"].exists)
        capture("顺延待办", in: app)
        tomorrow.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 4))
        app.buttons["撤销"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 4))
    }

    func testContinuousWeeksMonthCountsAndReturnToToday() throws {
        continueAfterFailure = false
        let app = launchList(sample: "calendar")
        let tab = app.buttons["tab-todos"]
        XCTAssertTrue(tab.waitForExistence(timeout: 8))
        tab.tap()
        let start = app.buttons["todo-week-0"]
        XCTAssertTrue(start.waitForExistence(timeout: 6))
        let today = try XCTUnwrap((0..<7).map { app.buttons["todo-week-\($0)"] }.first { $0.label.hasPrefix("今天") })
        let initial = start.label
        func drag(_ direction: CGFloat) {
            let x = direction < 0 ? 0.8 : 0.2
            let point = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: app.frame.width * x, dy: start.frame.midY))
            point.press(forDuration: 0.08, thenDragTo: point.withOffset(CGVector(dx: direction * 205, dy: 0)))
        }
        drag(-1)
        XCTAssertTrue(app.buttons["todo-today"].waitForExistence(timeout: 4))
        let next = start.label
        XCTAssertNotEqual(initial, next)
        drag(-1)
        XCTAssertNotEqual(start.label, next)
        drag(1)
        XCTAssertTrue(start.wait(for: \.label, toEqual: next, timeout: 4))
        app.buttons["todo-today"].tap()
        XCTAssertTrue(start.wait(for: \.label, toEqual: initial, timeout: 4))
        XCTAssertEqual(today.value as? String, "3 项未完成")
        capture("P53-周视图", in: app)
        app.buttons["todo-month"].tap()
        let selected = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "calendar-day-", "今天")).firstMatch
        XCTAssertTrue(selected.waitForExistence(timeout: 5))
        XCTAssertTrue(selected.isSelected)
        XCTAssertEqual(selected.value as? String, "3 项未完成")
        capture("P53-日期数量", in: app)
        app.buttons["下一月"].tap()
        XCTAssertFalse(selected.exists)
        app.buttons["上一月"].tap()
        selected.tap()
        app.buttons["todo-toggle"].firstMatch.tap()
        wait(for: [expectation(for: NSPredicate(format: "value == %@", "2 项未完成"), evaluatedWith: today)], timeout: 5)
    }

    func testSlotAddUsesSelectedDayAndWorksWhenPopulated() {
        continueAfterFailure = false
        let app = launchList(sample: "home-notes")
        let tab = app.buttons["tab-todos"]
        XCTAssertTrue(tab.waitForExistence(timeout: 8))
        tab.tap()
        let start = app.buttons["todo-week-0"]
        XCTAssertTrue(start.waitForExistence(timeout: 6))
        let other = start.label.hasPrefix("今天") ? app.buttons["todo-week-1"] : start
        other.tap()
        for slot in ["anytime", "morning", "afternoon", "evening"] {
            let button = app.buttons["todo-add-" + slot]
            XCTAssertTrue(button.waitForExistence(timeout: 4))
            if !button.isHittable { app.swipeUp() }
            button.tap()
            let selected = app.buttons["todo-slot-" + slot]
            XCTAssertTrue(selected.waitForExistence(timeout: 5))
            XCTAssertTrue(selected.isSelected)
            if slot != "evening" {
                app.buttons["取消"].tap()
            } else {
                let input = app.textFields["todo-text"]
                input.tap()
                input.typeText("Night")
                // 等待输入法提交和键盘引起的弹层布局变化完成。
                let committed = expectation(for: NSPredicate(format: "value == %@", "Night"), evaluatedWith: input)
                wait(for: [committed], timeout: 5)
                let save = app.buttons["todo-save"]
                if !save.isHittable { app.swipeUp() }
                XCTAssertTrue(save.wait(for: \.isHittable, toEqual: true, timeout: 5))
                save.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                XCTAssertTrue(save.waitForNonExistence(timeout: 6))
            }
        }
        let row = app.buttons["todo-row"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        XCTAssertTrue(row.label.contains("Night"))
        capture("P52-时段加号", in: app)
        app.buttons["todo-add-evening"].tap()
        let selected = app.buttons["todo-slot-evening"]
        XCTAssertTrue(selected.waitForExistence(timeout: 5))
        XCTAssertTrue(selected.isSelected)
        app.buttons["取消"].tap()
        if !app.buttons["todo-today"].isHittable { app.swipeDown() }
        app.buttons["todo-today"].tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 6))
    }

    func testConvertToFollowUpRepeatsTomorrowUntilCheckedOnce() {
        continueAfterFailure = false
        let app = launchList(sample: "home-notes")
        let card = app.buttons.matching(identifier: "home-idea-card").firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        card.tap()
        let convert = app.buttons["idea-to-todo"]
        XCTAssertTrue(convert.waitForExistence(timeout: 6))
        convert.tap()
        let repeatToggle = app.switches["todo-until-done"].firstMatch
        XCTAssertTrue(repeatToggle.waitForExistence(timeout: 6))
        repeatToggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["todo-repeat-frequency"].waitForExistence(timeout: 6))
        capture("P52-重复直到完成", in: app)
        let save = app.buttons["todo-save"]
        if !save.isHittable { app.swipeUp() }
        save.tap()
        let tab = app.buttons["tab-todos"]
        XCTAssertTrue(tab.wait(for: \.isHittable, toEqual: true, timeout: 8))
        tab.tap()
        let check = app.buttons["todo-toggle"]
        XCTAssertTrue(check.waitForExistence(timeout: 6))
        let today = (0..<7).first { app.buttons["todo-week-\($0)"].label.hasPrefix("今天") }
        guard let today else { return XCTFail("今天未标记") }
        if today < 6 {
            app.buttons["todo-week-\(today + 1)"].tap()
            XCTAssertTrue(check.waitForExistence(timeout: 5))
            app.buttons["todo-today"].tap()
        }
        check.tap()
        XCTAssertTrue(app.buttons["todo-done"].waitForExistence(timeout: 5))
        if today < 6 {
            app.buttons["todo-week-\(today + 1)"].tap()
            XCTAssertTrue(check.waitForNonExistence(timeout: 5))
            XCTAssertFalse(app.buttons["todo-done"].exists)
        }
    }

    func testTodoFromIdeaCompletesAndReopens() {
        continueAfterFailure = false
        let app = launchList(sample: "home-notes")
        let card = app.buttons.matching(identifier: "home-idea-card").firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        card.tap()
        let convert = app.buttons["idea-to-todo"]
        XCTAssertTrue(convert.waitForExistence(timeout: 6))
        convert.tap()
        let save = app.buttons["todo-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 6))
        capture("P3-转为待办", in: app)
        save.tap()
        let tab = app.buttons["tab-todos"]
        XCTAssertTrue(tab.wait(for: \.isHittable, toEqual: true, timeout: 8))
        tab.tap()
        let check = app.buttons["todo-toggle"]
        XCTAssertTrue(check.waitForExistence(timeout: 6))
        let heading = app.staticTexts["todo-heading"]
        XCTAssertTrue(heading.label.hasPrefix("今天"))
        let firstDay = app.buttons["todo-week-0"]
        (firstDay.label.hasPrefix("今天") ? app.buttons["todo-week-1"] : firstDay).tap()
        let backToday = app.buttons["todo-today"]
        XCTAssertTrue(backToday.waitForExistence(timeout: 6))
        backToday.tap()
        XCTAssertTrue(check.waitForExistence(timeout: 6))
        capture("P3-今天", in: app)
        check.tap()
        XCTAssertTrue(check.waitForNonExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(tab.waitForExistence(timeout: 8))
        tab.tap()
        let group = app.descendants(matching: .any)["todo-done"].firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 5))
        if !group.isHittable { app.swipeUp() }
        group.tap()
        app.swipeUp()
        XCTAssertTrue(check.waitForExistence(timeout: 5))
        XCTAssertEqual(check.label, "取消完成")
    }


    /// 长按旧念头进入多选，切换范围后只操作当前组，批量归类和删除均能整批撤销。
    func testOrganizeFiltersMoveDeleteAndUndo() {
        continueAfterFailure = false
        let app = launchList(sample: "organize")
        let tab = app.buttons["tab-organize"]
        XCTAssertTrue(tab.waitForExistence(timeout: 8))
        tab.tap()
        let count = app.descendants(matching: .any)["organize-count"]
        XCTAssertTrue(count.wait(for: \.label, toEqual: "8 条待整理", timeout: 6))
        XCTAssertTrue(app.buttons.matching(identifier: "organize-old").firstMatch.label.contains("放了 12 天"))
        capture("P2-整理首页", in: app)
        app.buttons.matching(identifier: "organize-old").firstMatch.press(forDuration: 0.8)
        let selected = app.staticTexts["organize-selected"]
        XCTAssertTrue(selected.wait(for: \.label, toEqual: "已选 1 条", timeout: 6))
        app.buttons["今天 · 2"].tap()
        XCTAssertFalse(app.buttons["organize-trash"].isEnabled)
        app.buttons["organize-all"].tap()
        XCTAssertEqual(selected.label, "已选 2 条")
        app.buttons["organize-move"].tap()
        let project = app.buttons.matching(identifier: "classify-project").firstMatch
        XCTAssertTrue(project.waitForExistence(timeout: 5))
        project.tap()
        XCTAssertTrue(count.wait(for: \.label, toEqual: "6 条待整理", timeout: 6))
        app.buttons["撤销"].tap()
        XCTAssertTrue(count.wait(for: \.label, toEqual: "8 条待整理", timeout: 6))
        app.buttons["organize-batch"].tap()
        app.buttons["放了很久 · 3"].tap()
        app.buttons["organize-all"].tap()
        XCTAssertEqual(selected.label, "已选 3 条")
        capture("P2-多选", in: app)
        app.buttons["organize-trash"].tap()
        XCTAssertTrue(count.wait(for: \.label, toEqual: "5 条待整理", timeout: 5))
        app.buttons["撤销"].tap()
        XCTAssertTrue(count.wait(for: \.label, toEqual: "8 条待整理", timeout: 5))
    }

    /// 撤销提示不跨启动，但移入回收站的念头可以在原库逐条恢复。
    func testOrganizeTrashRestoresUnassignedAfterRelaunch() {
        continueAfterFailure = false
        let app = launchList(sample: "home-notes")
        let tab = app.buttons["tab-organize"]
        XCTAssertTrue(tab.waitForExistence(timeout: 8))
        tab.tap()
        app.buttons["organize-batch"].tap()
        app.buttons["organize-all"].tap()
        app.buttons["organize-trash"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["organize-count"].wait(for: \.label, toEqual: "0 条待整理", timeout: 6))
        app.terminate()
        app.launch()
        let menu = app.buttons["home-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 8))
        menu.tap()
        app.buttons["menu-trash"].tap()
        let rows = app.buttons.matching(identifier: "trash-restore-idea")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 6))
        XCTAssertEqual(rows.count, 4)
        XCTAssertFalse(app.buttons["trash-actions"].exists)
        capture("P2-回收站恢复", in: app)
        rows.firstMatch.tap()
        XCTAssertEqual(rows.count, 3)
        app.buttons["trash-back"].tap()
        tab.tap()
        XCTAssertTrue(app.descendants(matching: .any)["organize-count"].wait(for: \.label, toEqual: "1 条待整理", timeout: 6))
    }

    /// 注入一次真实的保存失败，选中的念头仍可重试，取消后所有内容都在。
    func testOrganizeFailedSavePreservesSelectionAndRows() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_SAMPLE"] = "home-notes"
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_BATCH_SAVE_FAILURE"] = "1"
        app.launch()
        let tab = app.buttons["tab-organize"]
        XCTAssertTrue(tab.waitForExistence(timeout: 8))
        tab.tap()
        app.buttons["organize-batch"].tap()
        app.buttons["organize-all"].tap()
        app.buttons["organize-trash"].tap()
        XCTAssertTrue(app.staticTexts["没能保存，请再试一次。"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["organize-selected"].label, "已选 4 条")
        XCTAssertEqual(app.buttons.matching(identifier: "organize-row").count, 4)
        app.buttons["organize-cancel"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["organize-count"].wait(for: \.label, toEqual: "4 条待整理", timeout: 5))
    }

    /// 普通切换不录音。键盘草稿只驻留本进程，返回首页后应完整可见。
    func testOrganizeTabsPreserveTypedDraft() {
        continueAfterFailure = false
        let app = launchList(sample: "home-notes", voice: true)
        let input = app.textViews["idea-input"]
        let tab = app.buttons["tab-organize"]
        let listening = app.staticTexts["voice-quick-status"]
        XCTAssertTrue(tab.waitForExistence(timeout: 8))
        capture("P2-念头首页", in: app)
        tab.tap()
        app.buttons["tab-ideas"].tap()
        XCTAssertFalse(listening.exists)
        input.tap()
        input.typeText("keep my draft")
        // typeText 切换输入法时会短暂收起键盘。等软件键盘实际进入屏幕后，再把它拖到底部。
        let keyboard = app.keyboards.firstMatch
        let raised = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard keyboard.exists else { return false }
            let top = keyboard.frame.minY
            return top < app.frame.maxY - 100 && input.frame.maxY <= top
        }, object: nil)
        if XCTWaiter.wait(for: [raised], timeout: 6) == .completed {
            let start = app.scrollViews["home-ideas"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.94))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        XCTAssertTrue(tab.waitForExistence(timeout: 6))
        tab.tap()
        app.buttons["organize-batch"].tap()
        app.buttons.matching(identifier: "organize-row").firstMatch.tap()
        app.buttons["organize-cancel"].tap()
        app.buttons["tab-ideas"].tap()
        XCTAssertTrue(waitForQuickText("keep my draft", in: input))
        XCTAssertFalse(listening.exists)
    }

    /// XCUIApplication.open 可能重启进程。先用明确的语音入口生成可跨进程恢复的草稿。
    func testOrganizeQuickCaptureRestoresPreviousVoiceDraft() throws {
        continueAfterFailure = false
        let app = launchList(sample: "home-notes", voice: true)
        let url = try XCTUnwrap(URL(string: "thoughtboard://capture?mode=voice"))
        let text = "今天去超市回来买杯咖啡"
        let transcript = app.staticTexts["voice-transcript"]
        let listening = app.staticTexts["voice-quick-status"]
        let input = app.textViews["idea-input"]
        let tab = app.buttons["tab-organize"]
        XCTAssertTrue(tab.waitForExistence(timeout: 8))
        app.open(url)
        XCTAssertTrue(transcript.wait(for: \.label, toEqual: text, timeout: 8))
        app.buttons["voice-quick-stop"].tap()
        XCTAssertTrue(waitForQuickText(text, in: input))
        XCTAssertTrue(tab.waitForExistence(timeout: 6))
        tab.tap()
        app.buttons["organize-batch"].tap()
        app.buttons.matching(identifier: "organize-row").firstMatch.tap()
        app.open(url)
        XCTAssertTrue(listening.waitForExistence(timeout: 6))
        XCTAssertTrue(transcript.wait(for: \.label, toEqual: text + text, timeout: 8))
        app.buttons["voice-quick-cancel"].tap()
        XCTAssertTrue(waitForQuickText(text, in: input))
        XCTAssertFalse(listening.exists)
    }


    /// 从长列表第二屏发送两条念头，当前页自动显示新念头，第二条在第一条上面。
    func testNewIdeasAppearAtTopWithoutScrollingAfterSave() {
        continueAfterFailure = false
        let app = launchList(sample: "home-long")
        selectUnassigned(app)
        let homeScroll = app.scrollViews["home-ideas"]
        let previousFirst = app.buttons["第01条，未归类念头 01"]
        XCTAssertTrue(previousFirst.waitForExistence(timeout: 6))
        homeScroll.swipeUp()
        XCTAssertFalse(previousFirst.isHittable)

        func checkTwoSaves(input: XCUIElement, prefix: String) {
            let send = app.buttons["save-text"]
            for suffix in [" first", " second"] {
                XCTAssertTrue(input.waitForExistence(timeout: 5))
                XCTAssertTrue(input.wait(for: \.isHittable, toEqual: true, timeout: 6))
                input.tap()
                XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 8))
                input.typeText(prefix + suffix)
                send.tap()
                let top = app.buttons["第01条，" + prefix + suffix]
                let visible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: top)
                XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 5), .completed)
            }
            let earlier = app.buttons["第02条，" + prefix + " first"]
            let latest = app.buttons["第01条，" + prefix + " second"]
            XCTAssertTrue(earlier.isHittable)
            XCTAssertLessThan(latest.frame.midY, earlier.frame.midY)
        }
        checkTwoSaves(input: app.textViews["idea-input"], prefix: "new inbox note")
        capture("新增置顶-首页", in: app)

        relaunch(app, sample: "long-project")
        openHomeDrawer(app)
        named(drawerProjects(app), "书房").tap()
        let oldProjectFirst = app.buttons["第01条，位置测试 01"]
        XCTAssertTrue(oldProjectFirst.waitForExistence(timeout: 6))
        app.scrollViews["project-list"].swipeUp()
        XCTAssertFalse(oldProjectFirst.isHittable)
        checkTwoSaves(input: app.textViews["project-idea-input"], prefix: "new project note")
        capture("新增置顶-项目", in: app)
    }

    /// 新建项目后直接切换，不压入新页面。搜索命中项目名时复用相同标签。
    func testHomeProjectTabAndGlobalSearchShareInlineProject() {
        continueAfterFailure = false
        let app = launchList()
        let menu = app.buttons["tab-ideas"]
        XCTAssertTrue(menu.waitForExistence(timeout: 7))
        XCTAssertLessThan(app.textViews["idea-input"].frame.maxY, menu.frame.minY)
        capture("P53-首页", in: app)
        app.buttons["home-new-project"].tap()
        let field = app.textFields["project-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Desk")
        wait(for: [expectation(for: NSPredicate(format: "value == %@", "Desk"), evaluatedWith: field)], timeout: 5)
        field.typeText("\n")
        let save = app.buttons["save-project"]
        XCTAssertTrue(save.wait(for: \.isHittable, toEqual: true, timeout: 6))
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 6))
        let project = named(homeProjects(app), "Desk")
        XCTAssertTrue(project.waitForExistence(timeout: 7))
        project.tap()
        XCTAssertTrue(project.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertTrue(app.buttons["home-all"].exists)
        XCTAssertTrue(menu.isHittable)
        XCTAssertLessThan(app.textViews["project-idea-input"].frame.maxY, menu.frame.minY)
        capture("P53-项目", in: app)
        returnToAll(app)
        app.buttons["home-search"].tap()
        let query = app.textFields["search-query"]
        XCTAssertTrue(query.waitForExistence(timeout: 5))
        query.typeText("desk")
        let result = app.buttons["search-project"]
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        capture("P53-全局搜索", in: app)
        result.tap()
        XCTAssertTrue(project.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertTrue(app.buttons["project-actions"].exists)
    }

    /// 搜索初次聚焦，显示两类空状态，打开并返回现有编辑页后保留结果。
    /// 冷启动时输入框可能已显示，但系统仍在加载键盘。确认实际焦点后才发按键。
    private func focusHomeInput(_ app: XCUIApplication) -> XCUIElement {
        let input = app.textViews["idea-input"]
        XCTAssertTrue(input.wait(for: \.isHittable, toEqual: true, timeout: 10))
        let focused = app.textViews.matching(identifier: "idea-input")
            .matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch
        if !focused.exists { input.tap() }
        if !focused.waitForExistence(timeout: 6) { input.tap() }
        XCTAssertTrue(focused.waitForExistence(timeout: 8))
        return input
    }

    func testKeyboardDraftRestoresWithoutSendingOnRelaunch() {
        continueAfterFailure = false
        let app = launchList()
        let input = focusHomeInput(app)
        input.typeText("pending draft")
        XCUIDevice.shared.press(.home)
        app.terminate()
        app.launch()
        XCTAssertTrue(input.waitForExistence(timeout: 8))
        XCTAssertEqual(input.value as? String, "pending draft")
        XCTAssertEqual(homeIdeas(app).count, 0)
    }

    func testFilterSearchCopyAndClearRecentTerms() {
        continueAfterFailure = false
        let app = launchList()
        let input = focusHomeInput(app)
        input.typeText("coffee and milk")
        app.buttons["save-text"].tap()
        app.buttons["home-search"].tap()
        let query = app.textFields["search-query"]
        XCTAssertTrue(query.waitForExistence(timeout: 6))
        query.tap()
        query.typeText("milk coffee")
        let filters = app.segmentedControls["search-filter"]
        filters.buttons["待办"].tap()
        XCTAssertTrue(app.staticTexts["没有找到相关内容"].waitForExistence(timeout: 4))
        filters.buttons["念头"].tap()
        let copy = app.buttons["search-copy"]
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        copy.tap()
        XCTAssertTrue(app.staticTexts["已复制"].waitForExistence(timeout: 4))
        app.buttons["清空搜索"].tap()
        XCTAssertTrue(app.buttons["milk coffee"].waitForExistence(timeout: 4))
        app.buttons["清除最近搜索"].tap()
        XCTAssertTrue(app.staticTexts["搜项目、念头、待办和备忘录"].waitForExistence(timeout: 4))
    }

    func testSearchIdeasOpensExistingEditorAndKeepsQuery() {
        continueAfterFailure = false
        let app = launchList()
        let input = focusHomeInput(app)
        input.typeText("coffee note")
        app.buttons["save-text"].tap()

        let search = app.buttons["home-search"]
        XCTAssertEqual(search.label, "搜索")
        search.tap()
        let query = app.textFields["search-query"]
        XCTAssertTrue(query.waitForExistence(timeout: 5))
        XCTAssertEqual(query.label, "搜索关键词")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["搜项目、念头、待办和备忘录"].waitForExistence(timeout: 5))

        query.typeText("missing")
        XCTAssertTrue(app.staticTexts["没有找到相关内容"].waitForExistence(timeout: 5))
        query.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "missing".count) + "coffee")
        let result = app.buttons["search-result"]
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        XCTAssertTrue(result.label.contains("coffee note，未归类，"))
        XCTAssertEqual(app.staticTexts["search-count"].label, "结果 · 1")
        capture("P1C-搜索结果", in: app)
        result.tap()
        let editor = app.textViews["idea-editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, "coffee note")
        app.buttons["完成"].tap()
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        XCTAssertEqual(query.value as? String, "coffee")
        XCTAssertTrue(result.label.contains("coffee note，未归类，"))
    }

    /// 两种首页焦点状态均按原样恢复，只有明确语音深链可以开麦。
    func testSearchBackRestoresHomeKeyboardWithoutRecording() throws {
        continueAfterFailure = false
        let app = launchList(voice: true)
        let input = app.textViews["idea-input"]
        let search = app.buttons["home-search"]
        let back = app.buttons["search-back"]
        let keyboard = app.keyboards.firstMatch
        let listening = app.staticTexts["voice-quick-status"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        XCTAssertFalse(keyboard.exists)
        capture("P4-首页搜索入口", in: app)

        search.tap()
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertEqual(back.label, "返回首页")
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        back.tap()
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        let keyboardHidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: keyboard)
        XCTAssertEqual(XCTWaiter.wait(for: [keyboardHidden], timeout: 5), .completed)
        XCTAssertFalse(listening.exists)

        input.tap()
        input.typeText("draft")
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        search.tap()
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        XCTAssertFalse(listening.exists)
        input.typeText(" kept")
        XCTAssertEqual(input.value as? String, "draft kept")

        let voiceURL = try XCTUnwrap(URL(string: "thoughtboard://capture?mode=voice"))
        app.open(voiceURL)
        XCTAssertTrue(listening.waitForExistence(timeout: 5))
        XCTAssertEqual(listening.label, "正在听")
        app.buttons["voice-quick-cancel"].tap()
    }

    private func openSettings(_ app: XCUIApplication) {
        let menu = app.buttons["home-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        menu.tap()
        let settings = app.buttons["menu-settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        XCTAssertTrue(app.switches["settings-daily"].waitForExistence(timeout: 6))
    }

    /// 真实点击两个外观开关、固定主题并重开，最后恢复默认。
    func testSettingsThemeAndPhrasesPersistAcrossLaunch() {
        continueAfterFailure = false
        let app = launchList()
        let daily = app.switches["settings-daily"]
        let playful = app.switches["settings-playful"]
        let mint = app.buttons["settings-palette-mint"]
        func toggle(_ element: XCUIElement, to value: String) {
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
            let matched = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: element)
            XCTAssertEqual(XCTWaiter.wait(for: [matched], timeout: 6), .completed)
        }
        openSettings(app)
        XCTAssertEqual(daily.value as? String, "1")
        XCTAssertEqual(playful.value as? String, "1")
        XCTAssertFalse(mint.exists)
        XCTAssertTrue(app.buttons["settings-export"].exists)
        XCTAssertTrue(app.buttons["settings-version"].exists)
        XCTAssertTrue(app.buttons["settings-sync"].exists)
        XCTAssertFalse(app.buttons["导入数据"].exists)
        capture("P1C-设置", in: app)
        toggle(daily, to: "0")
        XCTAssertTrue(mint.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "settings-palette-")).count, 6)
        mint.tap()
        XCTAssertTrue(mint.isSelected)
        toggle(playful, to: "0")
        app.buttons["settings-back"].tap()
        XCTAssertTrue(app.staticTexts["home-greeting"].wait(for: \.label, toEqual: "有什么想法，可以记下来。", timeout: 5))
        app.terminate()
        app.launch()
        openSettings(app)
        XCTAssertEqual(daily.value as? String, "0")
        XCTAssertEqual(playful.value as? String, "0")
        XCTAssertTrue(mint.isSelected)
        capture("P1C-固定配色", in: app)
        app.buttons["settings-palette-lavender"].tap()
        toggle(daily, to: "1")
        toggle(playful, to: "1")
        XCTAssertFalse(mint.exists)
    }

    /// 从底部菜单直接进回收站，恢复后项目内有效和已删除计数不变。
    func testBottomMenuRestoresProjectAndRetainsCounts() {
        continueAfterFailure = false
        let app = launchList(sample: "home-notes")
        revealTab(app, "书房")
        named(homeProjects(app), "书房").tap()
        openProjectDeletion(in: app)
        app.alerts["删除「书房」？"].buttons["移入回收站"].tap()
        app.buttons["home-menu"].tap()
        let trash = app.buttons["menu-trash"]
        XCTAssertTrue(trash.waitForExistence(timeout: 6))
        XCTAssertEqual(trash.value as? String, "1 个项目")
        XCTAssertTrue(app.buttons["menu-sync"].exists)
        XCTAssertTrue(app.buttons["menu-settings"].isHittable)
        capture("P1C-底部菜单", in: app)
        trash.tap()
        let direct = app.buttons["trash-restore-direct"]
        XCTAssertTrue(direct.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(direct.frame.height, 44)
        capture("P1C-回收站", in: app)
        direct.tap()
        XCTAssertTrue(app.staticTexts["trash-empty"].waitForExistence(timeout: 5))
        app.buttons["trash-back"].tap()
        revealTab(app, "书房")
        named(homeProjects(app), "书房").tap()
        XCTAssertTrue(app.staticTexts["project-count"].wait(for: \.label, toEqual: "3 个念头 · 已删除 1", timeout: 5))
        capture("P1C-项目", in: app)
    }

    /// 设置页开关默认关闭，重新启动后保留用户选择。
    func testPauseAutoStopPreferencePersistsAcrossLaunch() {
        continueAfterFailure = false
        let app = launchList()
        openSettings(app)
        let setting = app.switches["menu-voice-pause-auto-stop"]
        XCTAssertTrue(setting.waitForExistence(timeout: 5))
        XCTAssertEqual(setting.label, "停顿自动结束")
        XCTAssertEqual(setting.value as? String, "0")
        // 原生开关在整行辅助功能元素的右侧。点按实际控件。
        setting.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1"), object: setting)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 5), .completed)

        app.terminate()
        app.launch()
        openSettings(app)
        XCTAssertTrue(setting.waitForExistence(timeout: 5))
        XCTAssertEqual(setting.value as? String, "1")
        setting.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        let disabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "0"), object: setting)
        XCTAssertEqual(XCTWaiter.wait(for: [disabled], timeout: 5), .completed)
    }

    /// 普通打开停在首页，明确语音深链才开麦。结束留下草稿，取消只撤回第二次语音。
    func testQuickVoiceEntryCanFinishAndCancelWithoutSaving() throws {
        continueAfterFailure = false
        let app = launchList(voice: true)
        let voiceURL = try XCTUnwrap(URL(string: "thoughtboard://capture?mode=voice"))
        let listening = app.staticTexts["voice-quick-status"]
        let input = app.textViews["idea-input"]
        XCTAssertTrue(app.buttons["capture-voice"].waitForExistence(timeout: 5))
        XCTAssertFalse(listening.exists)

        app.open(voiceURL)
        XCTAssertTrue(listening.waitForExistence(timeout: 5))
        XCTAssertEqual(listening.label, "正在听")
        XCTAssertTrue(app.staticTexts["voice-transcript"].wait(for: \.label, toEqual: "今天去超市回来买杯咖啡", timeout: 6))
        XCTAssertFalse(app.buttons["save-text"].exists)
        capture("P2-语音快记录音中", in: app)
        let stop = app.buttons["voice-quick-stop"]
        XCTAssertTrue(stop.isHittable)
        stop.tap()
        XCTAssertTrue(app.buttons["save-text"].wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertEqual(homeIdeas(app).count, 0)

        app.open(voiceURL)
        XCTAssertTrue(listening.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["voice-transcript"].wait(for: \.label, toEqual: "今天去超市回来买杯咖啡今天去超市回来买杯咖啡", timeout: 6))
        app.buttons["voice-quick-cancel"].tap()
        XCTAssertTrue(waitForQuickText("今天去超市回来买杯咖啡", in: input))
        XCTAssertEqual(homeIdeas(app).count, 0)
    }

    /// 模拟后台中断并重开 App，仍从原首页草稿恢复，且不会自动续录。
    func testQuickVoiceBackgroundRestoresSameDraftWithoutResuming() throws {
        continueAfterFailure = false
        let app = launchList(voice: true)
        let voiceURL = try XCTUnwrap(URL(string: "thoughtboard://capture?mode=voice"))
        let input = app.textViews["idea-input"]
        app.open(voiceURL)
        XCTAssertTrue(app.staticTexts["voice-quick-status"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["voice-transcript"].wait(for: \.label, toEqual: "今天去超市回来买杯咖啡", timeout: 6))
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["capture-voice"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["voice-quick-status"].exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(waitForQuickText("今天去超市回来买杯咖啡", in: input))
        XCTAssertFalse(app.staticTexts["voice-quick-status"].exists)
        XCTAssertEqual(homeIdeas(app).count, 0)
    }

    /// XCTest 打开深链会冷启动，使用已落盘的语音草稿检查回退仍能保留文字。
    func testQuickVoiceSetupAndUnavailablePreserveKeyboardText() throws {
        continueAfterFailure = false
        let app = launchList(voice: true)
        let keyboardURL = try XCTUnwrap(URL(string: "thoughtboard://capture"))
        let voiceURL = try XCTUnwrap(URL(string: "thoughtboard://capture?mode=voice"))
        let input = app.textViews["idea-input"]
        let status = app.staticTexts["voice-status"]
        let existing = "今天去超市回来买杯咖啡"

        app.open(voiceURL)
        XCTAssertTrue(app.staticTexts["voice-transcript"].wait(for: \.label, toEqual: existing, timeout: 6))
        app.buttons["voice-quick-stop"].tap()
        XCTAssertTrue(app.buttons["save-text"].wait(for: \.isEnabled, toEqual: true, timeout: 5))
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_VOICE"] = "setup-unavailable"
        app.open(keyboardURL)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["voice-quick-status"].exists)

        app.open(voiceURL)
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertTrue(status.label.contains("启用语音快记"))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(input.value as? String, existing)

        openSettings(app)
        app.buttons["menu-authorize-voice"].tap()
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertTrue(status.label.contains("已授权"))
        // 下一个进程模拟系统已经记住授权，但设备端中文识别不可用。
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_VOICE"] = "unavailable"
        app.open(voiceURL)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertTrue(status.label.contains("本机中文转写"))
        XCTAssertEqual(input.value as? String, existing)
        capture("P2-中文转写不可用回到键盘", in: app)
        input.typeText("!")
        XCTAssertTrue(waitForQuickText(existing + "!", in: input))
    }

    private func waitForQuickText(_ text: String, in input: XCUIElement) -> Bool {
        let matches = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in input.value as? String == text }, object: nil)
        return XCTWaiter.wait(for: [matches], timeout: 5) == .completed
    }

    /// 核对首页空态、卡片样式、两侧轻字动作和末卡避让。
    func testHomeListScreensAndSingleSwipe() {
        continueAfterFailure = false
        let app = launchList()
        let greeting = app.staticTexts["home-greeting"]
        let mic = app.buttons["capture-voice"]
        let send = app.buttons["save-text"]
        XCTAssertTrue(greeting.waitForExistence(timeout: 6))
        XCTAssertTrue(mic.waitForExistence(timeout: 4))
        XCTAssertFalse(greeting.label.isEmpty)
        XCTAssertGreaterThanOrEqual(mic.frame.width, 44)
        XCTAssertGreaterThanOrEqual(mic.frame.height, 44)
        XCTAssertFalse(send.exists)
        XCTAssertTrue(app.textViews["idea-input"].exists)
        XCTAssertTrue(app.buttons["home-new-project"].isHittable)
        XCTAssertFalse(app.buttons["new-project"].exists)
        XCTAssertFalse(app.buttons["选择"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["idea-canvas"].exists)
        XCTAssertEqual(homeProjects(app).count, 0)
        XCTAssertEqual(homeIdeas(app).count, 0)
        XCTAssertFalse(app.buttons["home-toggle-projects"].exists)
        capture("01-首页空态", in: app)

        relaunch(app, sample: "home-notes")
        let first = homeIdeas(app).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["home-all"].isSelected)
        XCTAssertEqual(homeIdeas(app).count, 9)
        XCTAssertEqual(first.label, "第01条，给家里买束花")
        let projects = homeProjects(app)
        XCTAssertEqual(projects.allElementsBoundByIndex.map(\.label), ["周日计划", "旅行准备", "书房", "日常", "周末"])
        XCTAssertEqual(first.frame.minX, 22, accuracy: 1)
        XCTAssertEqual(first.frame.maxX, app.frame.maxX - 22, accuracy: 1)
        XCTAssertEqual(homeIdeas(app).element(boundBy: 1).frame.minY - first.frame.maxY, 10, accuracy: 1)
        capture("02-首页正常态", in: app)
        selectUnassigned(app)
        XCTAssertEqual(homeIdeas(app).count, 4)
        let second = homeIdeas(app).element(boundBy: 1)
        let secondLabel = second.label
        shortSwipe(first, right: false)
        let delete = app.buttons["home-swipe-delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 4))
        XCTAssertEqual(delete.frame.width, 54, accuracy: 1)
        XCTAssertFalse(app.textViews["idea-editor"].exists)
        XCTAssertEqual(homeIdeas(app).count, 4)
        capture("03-首页左滑轻字", in: app)
        shortSwipe(second, right: false)
        XCTAssertEqual(app.buttons.matching(identifier: "home-swipe-delete").count, 1)
        XCTAssertEqual(delete.frame.midY, second.frame.midY, accuracy: 1)
        delete.tap()
        XCTAssertFalse(app.buttons[secondLabel].exists)
        XCTAssertEqual(homeIdeas(app).count, 3)
        app.buttons["撤销"].tap()
        XCTAssertTrue(app.buttons[secondLabel].waitForExistence(timeout: 4))

        shortSwipe(first, right: true)
        XCTAssertFalse(app.buttons["menu-close"].exists)
        let classify = app.buttons["home-swipe-classify"]
        XCTAssertTrue(classify.waitForExistence(timeout: 4))
        capture("04-首页右滑轻字", in: app)
        classify.tap()
        XCTAssertTrue(app.staticTexts["归类到项目"].waitForExistence(timeout: 4))
        named(app.buttons.matching(identifier: "classify-project"), "书房").tap()
        XCTAssertEqual(homeIdeas(app).count, 3)
        XCTAssertTrue(homeIdeas(app).firstMatch.label.contains("周末去旧书店"))
        homeIdeas(app).firstMatch.tap()
        XCTAssertTrue(app.textViews["idea-editor"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["完成"].exists)
        XCTAssertFalse(app.buttons["删除念头"].exists)
        app.buttons["完成"].tap()
        XCTAssertEqual(homeIdeas(app).count, 3)

        relaunch(app, sample: "home-long")
        selectUnassigned(app)
        revealTab(app, "书房")
        let list = app.scrollViews["home-ideas"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        let fixedProject = named(homeProjects(app), "书房")
        let projectFrame = fixedProject.frame
        let last = app.buttons["第18条，未归类念头 18"]
        for _ in 0..<6 where !last.isHittable || last.frame.maxY >= mic.frame.minY { list.swipeUp() }
        XCTAssertTrue(last.isHittable)
        XCTAssertTrue(fixedProject.isHittable)
        XCTAssertEqual(fixedProject.frame, projectFrame)
        XCTAssertLessThan(last.frame.maxY, mic.frame.minY)
        XCTAssertLessThanOrEqual(last.frame.maxY, list.frame.maxY)
        capture("05-首页长列表末卡", in: app)
    }

    /// 横滑到末尾的项目和新建入口，输入栏始终可用。
    func testHomeProjectsExpandAndScrollWithInputDock() {
        continueAfterFailure = false
        let app = launchList(sample: "home-notes")
        let input = app.textViews["idea-input"]
        let mic = app.buttons["capture-voice"]
        revealTab(app, "周末")
        named(homeProjects(app), "周末").tap()
        XCTAssertTrue(app.staticTexts["project-count"].waitForExistence(timeout: 5))
        relaunch(app, sample: "home-many-projects")
        XCTAssertTrue(mic.waitForExistence(timeout: 6))
        let micFrame = mic.frame
        XCTAssertEqual(homeProjects(app).count, 24)
        let create = app.buttons["home-new-project"]
        revealTab(app, element: create)
        XCTAssertTrue(create.isHittable)
        XCTAssertGreaterThanOrEqual(create.frame.width, 44)
        XCTAssertTrue(named(homeProjects(app), "晚间阅读").isHittable)
        XCTAssertEqual(mic.frame, micFrame)
        XCTAssertTrue(input.isHittable)
        capture("09-横向项目标签末尾", in: app)
        input.tap()
        input.typeText("draft while expanded")
        app.buttons["save-text"].tap()
        XCTAssertTrue(app.buttons["第01条，draft while expanded"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["第01条，draft while expanded"].isHittable)
    }

    private func selectUnassigned(_ app: XCUIApplication) {
        let button = app.buttons["home-unassigned-heading"]
        XCTAssertTrue(button.waitForExistence(timeout: 6))
        button.tap()
        XCTAssertTrue(button.isSelected)
    }

    private func revealTab(_ app: XCUIApplication, _ title: String) {
        revealTab(app, element: named(homeProjects(app), title))
    }

    /// XCUITest 查询屏幕外按钮的可点性会抛错。先按可见范围滚动，再实际验证点击。
    private func revealTab(_ app: XCUIApplication, element: XCUIElement) {
        let tabs = app.scrollViews["home-all-projects"]
        XCTAssertTrue(tabs.waitForExistence(timeout: 6))
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        let visible = tabs.frame.insetBy(dx: 12, dy: 0)
        for _ in 0..<18 {
            let center = element.frame.midX
            if center >= visible.minX && center <= visible.maxX { break }
            if center < visible.minX { tabs.swipeRight(velocity: .slow) }
            else { tabs.swipeLeft(velocity: .slow) }
        }
        XCTAssertTrue(visible.contains(CGPoint(x: element.frame.midX, y: element.frame.midY)))
        XCTAssertTrue(element.isHittable)
    }

    /// 长按切换手动置顶，首项和钉图标在同一份隔离数据库重开后保持。
    func testDragProjectTabPersistsAcrossLaunch() {
        continueAfterFailure = false
        let app = launchList(sample: "1")
        let projects = homeProjects(app)
        let first = projects.element(boundBy: 0)
        let second = projects.element(boundBy: 1)
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        revealTab(app, element: second)
        let expected = second.label
        second.press(forDuration: 0.7, thenDragTo: first)
        XCTAssertEqual(first.label, expected)
        app.terminate()
        app.launch()
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertEqual(first.label, expected)
    }

    func testHomeProjectPinAndUnpin() {
        continueAfterFailure = false
        let app = launchList(sample: "home-notes")
        revealTab(app, "周末")
        let weekend = named(homeProjects(app), "周末")
        XCTAssertTrue(weekend.isHittable)
        weekend.press(forDuration: 0.9)
        let pin = app.buttons["home-project-pin"]
        XCTAssertTrue(pin.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["home-project-delete"].exists)
        XCTAssertGreaterThanOrEqual(pin.frame.width, 44)
        XCTAssertGreaterThanOrEqual(pin.frame.height, 44)
        capture("11a-标签长按菜单", in: app)
        pin.tap()
        XCTAssertEqual(homeProjects(app).firstMatch.label, "周末")
        capture("11-项目标签手动置顶", in: app)
        app.terminate()
        app.launch()
        XCTAssertTrue(homeProjects(app).firstMatch.waitForExistence(timeout: 6))
        XCTAssertEqual(homeProjects(app).firstMatch.label, "周末")
        weekend.press(forDuration: 0.9)
        let unpin = app.buttons["home-project-pin"]
        XCTAssertTrue(unpin.waitForExistence(timeout: 4))
        XCTAssertEqual(unpin.label, "取消置顶")
        unpin.tap()
        XCTAssertEqual(homeProjects(app).firstMatch.label, "周日计划")
        XCTAssertTrue(weekend.exists)
        revealTab(app, "旅行准备")

        let travel = named(homeProjects(app), "旅行准备")
        travel.press(forDuration: 0.8)
        XCTAssertTrue(pin.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["home-project-delete"].exists)
        capture("11b-长按只保留置顶", in: app)
    }

    /// 真实长按拖放后核对列表和项目计数，再用右滑归类到首页以外的项目。
    func testHomeDragAndSwipeClassify() {
        continueAfterFailure = false
        let app = launchList(sample: "home-notes")
        selectUnassigned(app)
        revealTab(app, "书房")
        let projects = homeProjects(app)
        let study = named(projects, "书房")
        let first = homeIdeas(app).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 6))
        XCTAssertEqual(study.value as? String, "3 个念头")
        XCTAssertEqual(homeIdeas(app).count, 4)
        let order = projects.allElementsBoundByIndex.map(\.label)
        capture("拖放01-横向标签及未归类", in: app)

        let sourceLabel = first.label
        first.coordinate(withNormalizedOffset: CGVector(dx: 0.40, dy: 0.5))
            .press(forDuration: 0.8, thenDragTo: study.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
                   withVelocity: .slow, thenHoldForDuration: 1.25)
        let sorted = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            projects.allElementsBoundByIndex.map(\.label) == order && study.value as? String == "4 个念头"
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [sorted], timeout: 6), .completed)
        XCTAssertFalse(app.buttons[sourceLabel].exists)
        XCTAssertFalse(app.textViews["idea-editor"].exists)
        XCTAssertEqual(homeIdeas(app).count, 3)
        capture("拖放02-书房计数增加且标签位置不变", in: app)

        XCTAssertTrue(named(projects, "周末").exists)
        shortSwipe(homeIdeas(app).firstMatch, right: true)
        let classify = app.buttons["home-swipe-classify"]
        XCTAssertTrue(classify.waitForExistence(timeout: 4))
        classify.tap()
        let weekend = named(app.buttons.matching(identifier: "classify-project"), "周末")
        XCTAssertTrue(weekend.waitForExistence(timeout: 4))
        capture("拖放03-右滑打开全部项目", in: app)
        weekend.tap()
        XCTAssertEqual(projects.allElementsBoundByIndex.map(\.label), order)
        XCTAssertEqual(named(projects, "周末").value as? String, "2 个念头")
        XCTAssertEqual(homeIdeas(app).count, 2)
        capture("拖放04-归类后保留标签顺序", in: app)
    }

    func testProjectPanelBackAndCloseNeverRevealSwipeDelete() {
        continueAfterFailure = false
        let app = launchList(sample: "home-notes")
        openHomeDrawer(app)
        let study = named(drawerProjects(app), "书房")
        XCTAssertTrue(study.waitForExistence(timeout: 5))
        study.swipeLeft()
        XCTAssertFalse(app.buttons["menu-swipe-delete"].exists)
        XCTAssertTrue(study.exists)
        let create = app.buttons["new-project"]
        let rows = app.scrollViews["drawer-projects"]
        XCTAssertGreaterThanOrEqual(create.frame.minY, rows.frame.maxY)
        XCTAssertGreaterThan(create.frame.midY, app.frame.midY)
        capture("P21-底部项目管理", in: app)
        app.buttons["menu-back"].tap()
        XCTAssertTrue(app.buttons["menu-trash"].waitForExistence(timeout: 4))
        app.buttons["menu-manage-projects"].tap()
        app.buttons["menu-close"].tap()
        XCTAssertTrue(app.staticTexts["home-greeting"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["menu-close"].exists)
    }

    func testHomeDragClassificationCanBeUndoneAndSurvivesRelaunch() {
        continueAfterFailure = false
        let app = launchList(sample: "home-notes")
        selectUnassigned(app)
        revealTab(app, "书房")
        let projects = homeProjects(app)
        let study = named(projects, "书房")
        let first = homeIdeas(app).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 6))
        let sourceLabel = first.label
        let firstProject = projects.firstMatch.label
        first.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
            .press(forDuration: 0.8, thenDragTo: study.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
                   withVelocity: .slow, thenHoldForDuration: 1.25)
        let undo = app.buttons["撤销"]
        XCTAssertTrue(undo.waitForExistence(timeout: 4))
        XCTAssertEqual(projects.firstMatch.label, firstProject)
        XCTAssertEqual(study.value as? String, "4 个念头")
        capture("归类01-拖放后提示可撤销", in: app)
        undo.tap()
        XCTAssertTrue(app.buttons[sourceLabel].waitForExistence(timeout: 4))
        XCTAssertEqual(study.value as? String, "3 个念头")
        XCTAssertEqual(projects.firstMatch.label, firstProject)
        app.terminate()
        app.launch()
        selectUnassigned(app)
        XCTAssertTrue(app.buttons[sourceLabel].waitForExistence(timeout: 6))
        XCTAssertEqual(study.value as? String, "3 个念头")
        XCTAssertEqual(projects.firstMatch.label, firstProject)
        capture("归类02-撤销并重开后念头回到未归类", in: app)
    }

    /// 首页念头先选再取消保持原状，取消已有项目归属保存后回到首页。
    func testEditingProjectTogglesUnassignedOnDone() {
        continueAfterFailure = false
        let app = launchList(sample: "home-notes")
        selectUnassigned(app)
        revealTab(app, "书房")
        let study = named(homeProjects(app), "书房")
        let option = named(app.buttons.matching(identifier: "idea-project-option"), "书房")
        let first = homeIdeas(app).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 6))
        let firstLabel = first.label
        XCTAssertEqual(study.value as? String, "3 个念头")
        first.tap()
        XCTAssertTrue(option.waitForExistence(timeout: 5))
        XCTAssertFalse(option.isSelected)
        option.tap()
        XCTAssertTrue(option.isSelected)
        capture("编辑归属01-项目选中", in: app)
        Thread.sleep(forTimeInterval: 1.3)
        option.tap()
        XCTAssertFalse(option.isSelected)
        XCTAssertTrue(app.staticTexts["未归类"].exists)
        capture("编辑归属02-再点选中项目取消", in: app)
        Thread.sleep(forTimeInterval: 1.3)
        app.buttons["完成"].tap()
        XCTAssertTrue(app.buttons[firstLabel].waitForExistence(timeout: 4))
        XCTAssertEqual(study.value as? String, "3 个念头")
        capture("编辑归属03-原未归类念头保存后留在首页", in: app)

        study.tap()
        let count = app.staticTexts["project-count"]
        XCTAssertTrue(count.waitForExistence(timeout: 4))
        XCTAssertEqual(count.label, "3 个念头 · 已删除 1")
        let text = "想要一盏暖一点的落地灯。"
        app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", text)).firstMatch.tap()
        XCTAssertTrue(option.waitForExistence(timeout: 4))
        XCTAssertTrue(option.isSelected)
        capture("编辑归属04-原所在项目已选中", in: app)
        Thread.sleep(forTimeInterval: 1.3)
        option.tap()
        XCTAssertFalse(option.isSelected)
        capture("编辑归属05-取消原项目等待完成", in: app)
        Thread.sleep(forTimeInterval: 1.3)
        app.buttons["完成"].tap()
        XCTAssertTrue(app.staticTexts["2 个念头 · 已删除 1"].waitForExistence(timeout: 4))
        capture("编辑归属06-项目有效计数减一", in: app)
        app.buttons["home-unassigned-heading"].tap()
        let returned = homeIdeas(app).matching(NSPredicate(format: "label ENDSWITH %@", text)).firstMatch
        app.scrollViews["home-ideas"].swipeUp()
        XCTAssertTrue(returned.isHittable)
        XCTAssertLessThan(returned.frame.maxY, app.buttons["capture-voice"].frame.minY)
        XCTAssertEqual(study.value as? String, "2 个念头")
        capture("编辑归属07-念头回到未归类", in: app)
        Thread.sleep(forTimeInterval: 1.3)
    }

    /// 项目很多时单独滚动胶囊区域，选中后通过完成提交归属。
    func testEditingManyProjectsScrollInsideFixedPicker() {
        continueAfterFailure = false
        let app = launchList(sample: "home-many-projects")
        let note = homeIdeas(app).firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 6))
        note.tap()
        let editor = app.textViews["idea-editor"]
        let more = app.buttons["更多项目"]
        let picker = app.scrollViews["idea-project-viewport"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        let originalHeight = picker.frame.height
        let bodyFrame = editor.frame
        more.tap()
        XCTAssertTrue(app.buttons["收起项目"].waitForExistence(timeout: 4))
        XCTAssertEqual(picker.frame.height, originalHeight, accuracy: 1)
        let last = named(app.buttons.matching(identifier: "idea-project-option"), "晚间阅读")
        func visible() -> Bool {
            last.exists && last.isHittable && last.frame.maxY <= picker.frame.maxY + 1
        }
        for _ in 0..<12 where !visible() { picker.swipeUp() }
        XCTAssertTrue(visible())
        XCTAssertEqual(picker.frame.height, originalHeight, accuracy: 1)
        XCTAssertEqual(editor.frame, bodyFrame)
        capture("19a-更多项目固定区域滚到末行", in: app)
        last.tap()
        XCTAssertTrue(last.isSelected)
        app.buttons["完成"].tap()
        XCTAssertTrue(app.buttons["home-menu"].waitForExistence(timeout: 4))
        XCTAssertTrue(note.exists)
        selectUnassigned(app)
        XCTAssertFalse(note.exists)
    }

    /// 真实按压经过模拟转写，多次松手保留同一份草稿，显式发送后置顶。
    func testUnassignedVoiceAppendsOnlyAfterSend() {
        continueAfterFailure = false
        let app = launchList(sample: "home-notes", voice: true)
        selectUnassigned(app)
        let input = app.textViews["idea-input"]
        let mic = app.buttons["capture-voice"]
        let send = app.buttons["save-text"]
        XCTAssertTrue(mic.waitForExistence(timeout: 6))
        XCTAssertFalse(send.exists && send.isEnabled)
        XCTAssertEqual(homeIdeas(app).count, 4)
        capture("06-语音-按住前", in: app)
        let sentence = "今天去超市回来买杯咖啡"
        for index in 1...2 {
            mic.press(forDuration: 0.9)
            XCTAssertEqual(homeIdeas(app).count, 4)
            XCTAssertEqual(input.value as? String, String(repeating: sentence, count: index))
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in send.isEnabled }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 4), .completed)
        }
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        capture("07-语音-松手保留草稿", in: app)
        send.tap()
        let label = "第01条，" + String(repeating: sentence, count: 2)
        XCTAssertTrue(app.buttons[label].waitForExistence(timeout: 5))
        XCTAssertEqual(homeIdeas(app).count, 5)
        XCTAssertEqual(homeIdeas(app).firstMatch.label, label)
        XCTAssertFalse(send.exists && send.isEnabled)
        capture("08-语音-显式发送后置顶", in: app)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons[label].waitForExistence(timeout: 5))
        XCTAssertFalse(send.exists && send.isEnabled)
    }

    /// 首页长稿撑到菜单行下方，回看后继续编辑仍保存完整正文。
    func testUnassignedLongDraftFillsAndScrolls() {
        continueAfterFailure = false
        let app = launchList(sample: "home-notes")
        let input = app.textViews["idea-input"]
        let send = app.buttons["save-text"]
        let mic = app.buttons["capture-voice"]
        let menu = app.buttons["home-menu"]
        let keyboard = app.keyboards.firstMatch
        let page = app.staticTexts["idea-input-page"]
        XCTAssertTrue(input.waitForExistence(timeout: 6))
        input.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        let dockAboveKeyboard = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            keyboard.frame.minY < app.frame.maxY && mic.frame.maxY <= keyboard.frame.minY
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [dockAboveKeyboard], timeout: 5), .completed)
        input.typeText("Draft")
        let short = input.frame
        let sendFrame = send.frame
        let micFrame = mic.frame

        var draft = "Draft"
        for range in [1...8, 9...32, 33...52] {
            let text = range.map { String(format: "\nLine %02d", $0) }.joined()
            input.typeText(text)
            draft += text
            XCTAssertEqual(input.value as? String, draft)
        }
        XCTAssertTrue(page.waitForExistence(timeout: 4))
        XCTAssertGreaterThan(input.frame.height, max(350, short.height))
        XCTAssertGreaterThanOrEqual(input.frame.minY, menu.frame.maxY)
        XCTAssertLessThan(input.frame.minY - menu.frame.maxY, 40)
        XCTAssertTrue(menu.isHittable)
        XCTAssertFalse(app.staticTexts["home-greeting"].exists)
        XCTAssertEqual(input.frame.width, short.width, accuracy: 1)
        XCTAssertEqual(send.frame, sendFrame)
        XCTAssertEqual(mic.frame, micFrame)
        XCTAssertLessThanOrEqual(mic.frame.maxY, keyboard.frame.minY)
        XCTAssertTrue(send.isHittable && mic.isHittable)
        let latest = dockVisibleLine(page)
        XCTAssertGreaterThan(latest, 25)
        print("HOME_DRAFT input=\(input.frame) send=\(send.frame) mic=\(mic.frame) line=\(latest)")
        capture("10-首页长输入撑满", in: app)
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: app.frame.midX, dy: menu.frame.maxY + 6)).tap()
        XCTAssertFalse(app.textViews["idea-editor"].exists)
        XCTAssertEqual(input.value as? String, draft)

        let start = input.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.38))
        start.press(forDuration: 0.01, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 180)),
                    withVelocity: .slow, thenHoldForDuration: 0.35)
        XCTAssertLessThan(dockVisibleLine(page), latest)
        XCTAssertEqual(input.value as? String, draft)
        print("HOME_DRAFT afterSwipe=\(dockVisibleLine(page))")
        capture("11-首页长输入回看", in: app)

        input.typeText("!")
        XCTAssertEqual(input.value as? String, draft + "!")
        send.tap()
        XCTAssertTrue(app.staticTexts["home-greeting"].waitForExistence(timeout: 4))
        let savedRow = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Line 52")).firstMatch
        let list = app.scrollViews["home-ideas"]
        for _ in 0..<5 where !savedRow.isHittable { list.swipeUp() }
        XCTAssertTrue(savedRow.isHittable)
        savedRow.tap()
        let saved = app.textViews["idea-editor"]
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        XCTAssertEqual(saved.value as? String, draft + "!")
    }

    /// 项目内和底部管理面板都必须先进入编辑页，再次确认后才移入回收站。
    func testHomeActivityOrderAndMoveToProjectTrash() {
        continueAfterFailure = false
        let app = launchList(sample: "home-notes")
        XCTAssertTrue(app.buttons["home-menu"].waitForExistence(timeout: 6))
        swipeOpenHomeDrawer(app, fromLeftEdge: true)
        let book = named(drawerProjects(app), "书房")
        XCTAssertTrue(book.waitForExistence(timeout: 6))
        XCTAssertNotEqual(drawerProjects(app).firstMatch.label, "书房")
        capture("05-排序-新增之前", in: app)
        book.tap()
        let input = app.textViews["project-idea-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("New thought")
        app.buttons["save-text"].tap()
        XCTAssertEqual(app.staticTexts["project-count"].label, "4 个念头 · 已删除 1")
        returnToAll(app)
        openHomeDrawer(app)
        XCTAssertTrue(book.waitForExistence(timeout: 5))
        XCTAssertEqual(drawerProjects(app).firstMatch.label, "书房")
        capture("06-排序-新增后排第一", in: app)

        let warning = "项目里的 5 条念头也会一起移入回收站。你可以在回收站恢复整个项目。"
        let alert = app.alerts["删除「书房」？"]
        book.tap()
        openProjectDeletion(in: app)
        XCTAssertTrue(alert.staticTexts[warning].waitForExistence(timeout: 5))
        capture("07-详情入口-回收站确认", in: app)
        alert.buttons["取消"].tap()
        app.buttons["project-edit-cancel"].tap()
        XCTAssertEqual(app.staticTexts["project-count"].label, "4 个念头 · 已删除 1")
        openProjectDeletion(in: app)
        alert.buttons["移入回收站"].tap()
        openHomeDrawer(app)
        XCTAssertFalse(book.exists)
        capture("08-详情入口-确认后回首页", in: app)

        let trip = named(drawerProjects(app), "旅行准备")
        XCTAssertEqual(trip.value as? String, "0 个念头")
        trip.tap()
        openProjectDeletion(in: app)
        let tripAlert = app.alerts["删除「旅行准备」？"]
        let tripWarning = "项目里的 1 条念头也会一起移入回收站。你可以在回收站恢复整个项目。"
        XCTAssertTrue(tripAlert.staticTexts[tripWarning].waitForExistence(timeout: 5))
        tripAlert.buttons["取消"].tap()
        app.buttons["project-edit-cancel"].tap()
        returnToAll(app)
        openHomeDrawer(app)
        trip.swipeLeft()
        XCTAssertFalse(app.buttons["menu-swipe-delete"].exists)
        XCTAssertFalse(app.buttons["project-actions"].exists)
        editFromPanel("旅行准备", in: app)
        app.buttons["delete-project"].tap()
        XCTAssertTrue(tripAlert.staticTexts[tripWarning].waitForExistence(timeout: 5))
        capture("09-仅有已删除念头的项目", in: app)
        tripAlert.buttons["取消"].tap()
        app.buttons["delete-project"].tap()
        tripAlert.buttons["移入回收站"].tap()
        openHomeDrawer(app)
        XCTAssertFalse(trip.exists)
        XCTAssertTrue(named(drawerProjects(app), "周末").exists)

        let empty = named(drawerProjects(app), "周日计划")
        editFromPanel("周日计划", in: app)
        app.buttons["delete-project"].tap()
        let emptyAlert = app.alerts["删除「周日计划」？"]
        XCTAssertTrue(emptyAlert.staticTexts["这是一个空项目。移入回收站后仍可恢复。"].exists)
        XCTAssertFalse(emptyAlert.staticTexts[warning].exists)
        capture("10-空项目-常规确认", in: app)
        emptyAlert.buttons["取消"].tap()
        app.buttons["project-edit-cancel"].tap()
        openHomeDrawer(app)
        XCTAssertTrue(empty.exists)

        app.terminate()
        app.launch()
        openHomeDrawer(app)
        XCTAssertTrue(empty.waitForExistence(timeout: 6))
        XCTAssertFalse(book.exists)
        XCTAssertFalse(trip.exists)
        capture("11-重开后删除结果保持", in: app)
    }

    /// 在界面注入一次保存故障，项目和原有有效、已删除计数保持一致。
    func testProjectTrashMoveSaveFailureAndRetry() {
        continueAfterFailure = false
        let app = launchProjectSample(failNextSave: true)
        let alert = app.alerts["删除「书房」？"]
        openProjectDeletion(in: app)
        alert.buttons["移入回收站"].tap()
        XCTAssertTrue(app.staticTexts["没能保存，请再试一次。"].waitForExistence(timeout: 6))
        app.buttons["project-edit-cancel"].tap()
        XCTAssertEqual(app.staticTexts["project-count"].label, "3 个念头 · 已删除 1")
        capture("12-移入回收站保存故障与回滚", in: app)
        openProjectDeletion(in: app)
        alert.buttons["移入回收站"].tap()
        XCTAssertTrue(app.buttons["home-menu"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["书房"].exists)
    }

    /// 从编辑页移入回收站，核对两种选择器、重开和恢复原有念头状态。
    func testProjectTrashFromHomeRestoresAfterRelaunch() {
        continueAfterFailure = false
        let app = launchList(sample: "home-notes")
        let entry = app.buttons["menu-trash"]
        let back = app.buttons["trash-back"]
        let empty = app.staticTexts["trash-empty"]
        app.buttons["home-menu"].tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        XCTAssertEqual(entry.label, "回收站")
        XCTAssertEqual(entry.value as? String, "0 个项目")
        capture("01-底部菜单回收站零计数", in: app)
        entry.tap()
        XCTAssertTrue(empty.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["trash-title"].label, "项目回收站")
        XCTAssertFalse(app.buttons["trash-actions"].exists)
        capture("02-回收站空态", in: app)
        back.tap()

        selectUnassigned(app)
        revealTab(app, "书房")
        let book = named(homeProjects(app), "书房")
        XCTAssertTrue(book.waitForExistence(timeout: 5))
        book.tap()
        openProjectDeletion(in: app)
        let alert = app.alerts["删除「书房」？"]
        XCTAssertTrue(alert.waitForExistence(timeout: 4))
        XCTAssertTrue(alert.staticTexts["项目里的 4 条念头也会一起移入回收站。你可以在回收站恢复整个项目。"].exists)
        capture("03-编辑页移入回收站确认", in: app)
        alert.buttons["移入回收站"].tap()
        XCTAssertTrue(app.buttons["home-menu"].waitForExistence(timeout: 6))
        XCTAssertFalse(book.exists)

        let note = homeIdeas(app).firstMatch
        note.tap()
        XCTAssertTrue(app.textViews["idea-editor"].waitForExistence(timeout: 5))
        XCTAssertFalse(named(app.buttons.matching(identifier: "idea-project-option"), "书房").exists)
        capture("04-编辑念头过滤回收站项目", in: app)
        app.buttons["完成"].tap()
        shortSwipe(note, right: true)
        app.buttons["home-swipe-classify"].tap()
        XCTAssertTrue(app.staticTexts["归类到项目"].waitForExistence(timeout: 4))
        XCTAssertFalse(named(app.buttons.matching(identifier: "classify-project"), "书房").exists)
        capture("05-归类过滤回收站项目", in: app)
        app.buttons["关闭"].tap()

        app.terminate()
        app.launch()
        openHomeDrawer(app)
        XCTAssertFalse(named(drawerProjects(app), "书房").exists)
        app.buttons["menu-back"].tap()
        XCTAssertEqual(entry.value as? String, "1 个项目")
        entry.tap()
        let row = named(trashRows(app), "书房")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let date = Date().formatted(.dateTime.month().day().locale(Locale(identifier: "zh_CN")))
        XCTAssertEqual(row.value as? String, "4 个念头 · 删除于 \(date)")
        let direct = app.buttons["trash-restore-direct"]
        XCTAssertTrue(direct.isHittable)
        XCTAssertGreaterThanOrEqual(row.frame.height, 44)
        XCTAssertEqual(row.frame.minX, app.frame.minX + 22 + 14, accuracy: 1)
        XCTAssertLessThan(row.frame.maxX, direct.frame.minX)
        XCTAssertEqual(direct.frame.maxX, app.frame.maxX - 22 - 14, accuracy: 1)
        capture("06-回收站列表计数和日期", in: app)
        row.tap()
        let preview = app.buttons.matching(identifier: "trash-preview").firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 6))
        capture("A-回收站展开", in: app)
        preview.tap()
        XCTAssertTrue(app.staticTexts["trash-readonly"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.textViews["idea-editor"].exists)
        app.buttons["trash-preview-close"].tap()
        XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 6))
        row.tap()
        XCTAssertTrue(preview.waitForNonExistence(timeout: 6))
        XCTAssertFalse(app.buttons["project-actions"].exists)
        row.swipeRight()
        let restore = app.buttons["trash-restore"]
        XCTAssertTrue(restore.waitForExistence(timeout: 4))
        XCTAssertEqual(restore.frame.width, 54, accuracy: 1)
        XCTAssertTrue(row.exists)
        capture("07-回收站右滑待恢复", in: app)
        restore.tap()
        XCTAssertTrue(empty.waitForExistence(timeout: 4))

        app.terminate()
        app.launch()
        app.buttons["home-menu"].tap()
        XCTAssertEqual(entry.value as? String, "0 个项目")
        app.buttons["menu-manage-projects"].tap()
        let restoredBook = named(drawerProjects(app), "书房")
        XCTAssertTrue(restoredBook.isHittable)
        restoredBook.tap()
        XCTAssertTrue(app.staticTexts["project-count"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["project-count"].label, "3 个念头 · 已删除 1")
        app.buttons["project-deleted-toggle"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "已删除，第")).firstMatch.exists)
        capture("08-恢复重开后双计数及已删除区", in: app)
    }

    /// 永久删除和清空都需要明确确认；取消保留数据，重开后不再出现。
    func testProjectTrashPurgeAndClearRequireConfirmation() {
        continueAfterFailure = false
        let app = launchList(sample: "home-notes")
        openHomeDrawer(app)
        for name in ["周日计划", "书房", "旅行准备"] {
            let project = named(drawerProjects(app), name)
            editFromPanel(name, in: app)
            app.buttons["delete-project"].tap()
            let alert = app.alerts["删除「\(name)」？"]
            XCTAssertTrue(alert.waitForExistence(timeout: 4))
            if name == "周日计划" {
                XCTAssertTrue(alert.staticTexts["这是一个空项目。移入回收站后仍可恢复。"].exists)
            }
            alert.buttons["移入回收站"].tap()
            openHomeDrawer(app)
            XCTAssertFalse(project.exists)
        }
        app.buttons["menu-back"].tap()
        let entry = app.buttons["menu-trash"]
        XCTAssertEqual(entry.value as? String, "3 个项目")
        capture("09-底部菜单回收站计数", in: app)
        entry.tap()
        let rows = trashRows(app)
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(rows.allElementsBoundByIndex.map(\.label), ["旅行准备", "书房", "周日计划"])
        let trip = named(rows, "旅行准备")
        XCTAssertTrue((trip.value as? String)?.hasPrefix("1 个念头 · 删除于") == true)
        trip.swipeLeft()
        let purge = app.buttons["trash-purge"]
        XCTAssertTrue(purge.waitForExistence(timeout: 4))
        XCTAssertEqual(purge.frame.width, 68, accuracy: 1)
        XCTAssertFalse(app.alerts["彻底删除项目？"].exists)
        capture("10-回收站左滑待彻底删除", in: app)
        purge.tap()
        let single = app.alerts["彻底删除项目？"]
        XCTAssertTrue(single.waitForExistence(timeout: 4))
        XCTAssertTrue(single.staticTexts["将永久删除「旅行准备」及其中所有念头，且无法恢复。"].exists)
        capture("11-彻底删除确认", in: app)
        single.buttons["取消"].tap()
        XCTAssertTrue(trip.exists)
        trip.swipeLeft()
        purge.tap()
        single.buttons["彻底删除"].tap()
        XCTAssertFalse(trip.exists)
        XCTAssertEqual(rows.count, 2)

        let menu = app.buttons["trash-actions"]
        let clear = app.buttons["清空回收站"]
        menu.tap()
        XCTAssertTrue(clear.waitForExistence(timeout: 4))
        capture("12-回收站菜单仅清空", in: app)
        clear.tap()
        let all = app.alerts["清空回收站？"]
        XCTAssertTrue(all.waitForExistence(timeout: 4))
        XCTAssertTrue(all.staticTexts["将永久删除回收站内的全部项目及其念头，且无法恢复。"].exists)
        capture("13-清空确认", in: app)
        all.buttons["取消"].tap()
        XCTAssertEqual(rows.count, 2)
        menu.tap()
        clear.tap()
        all.buttons["清空回收站"].tap()
        XCTAssertTrue(app.staticTexts["trash-empty"].waitForExistence(timeout: 4))
        XCTAssertFalse(menu.exists)

        app.terminate()
        app.launch()
        openHomeDrawer(app)
        XCTAssertFalse(named(drawerProjects(app), "旅行准备").exists)
        XCTAssertFalse(named(drawerProjects(app), "书房").exists)
        XCTAssertTrue(named(drawerProjects(app), "日常").exists)
        app.buttons["menu-back"].tap()
        XCTAssertEqual(entry.value as? String, "0 个项目")
        entry.tap()
        XCTAssertTrue(app.staticTexts["trash-empty"].waitForExistence(timeout: 4))
        capture("14-清空后重开仍为空", in: app)
    }

    /// 使用键盘输入和模拟转写核对输入框的增高、封顶和显式保存。
    @MainActor
    func testIdeaEditorKeepsOperationsAtMaximumHeight() {
        continueAfterFailure = false
        let app = launchList(sample: "editor-layout", voice: true)
        openHomeDrawer(app)
        let book = named(drawerProjects(app), "书房")
        XCTAssertTrue(book.waitForExistence(timeout: 6))
        book.tap()
        let short = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "量一下书桌尺寸。")).firstMatch
        let editor = app.textViews["idea-editor"]
        let mic = app.buttons["idea-edit-voice"]
        let done = app.buttons["完成"]
        let copy = app.buttons["copy-idea"]
        let more = app.buttons["更多项目"]
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(short.waitForExistence(timeout: 5))
        short.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        let oneLine = editor.frame
        XCTAssertLessThan(oneLine.height, 70)
        XCTAssertTrue(copy.isHittable && done.isHittable && more.isHittable)
        capture("13-编辑单行", in: app)

        editor.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        let focusedWidth = editor.frame.width
        editor.typeText("\nSecond line.\nThird line.")
        let grown = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in editor.frame.height > oneLine.height + 30 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [grown], timeout: 5), .completed,
                       "正文从 \(oneLine.height)pt 变化到 \(editor.frame.height)pt，键盘 \(keyboard.frame)")
        XCTAssertEqual(editor.frame.width, focusedWidth, accuracy: 1)
        XCTAssertTrue(copy.isHittable && mic.isHittable && done.isHittable && more.isHittable)
        capture("14-编辑多行键盘打开", in: app)
        done.tap()

        let medium = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Second line.")).firstMatch
        XCTAssertTrue(medium.waitForExistence(timeout: 5))
        medium.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(editor.frame.height, oneLine.height + 30)
        capture("15-编辑多行键盘收起", in: app)
        done.tap()

        let long = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "长文第1行")).firstMatch
        XCTAssertTrue(long.waitForExistence(timeout: 5))
        long.tap()
        let filled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in editor.exists && editor.frame.height > 320 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [filled], timeout: 5), .completed)
        let hiddenHeight = editor.frame.height
        assertEditControls(app, editor: editor, mic: mic, done: done, copy: copy)
        XCTAssertTrue(more.isHittable)
        capture("16-编辑最大高度键盘收起", in: app)
        editor.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        // 键盘进入无障碍树早于安全区变化，等正文和麦克风到达键盘上方再测量。
        let fitsAboveKeyboard = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            keyboard.frame.minY < app.frame.maxY && editor.frame.height < hiddenHeight
                && mic.frame.maxY < keyboard.frame.minY + 1
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [fitsAboveKeyboard], timeout: 5), .completed)
        assertEditControls(app, editor: editor, mic: mic, done: done, copy: copy)
        let capped = editor.frame.height
        XCTAssertLessThan(capped, hiddenHeight)
        XCTAssertGreaterThan(capped, 52)
        XCTAssertLessThan(mic.frame.maxY, keyboard.frame.minY + 1)
        XCTAssertTrue(more.isHittable)
        capture("17-编辑最大高度键盘弹出", in: app)
        let picker = app.scrollViews["idea-project-viewport"]
        XCTAssertTrue(picker.exists)
        let collapsedPicker = picker.frame
        more.tap()
        let collapse = app.buttons["收起项目"]
        XCTAssertTrue(collapse.waitForExistence(timeout: 4))
        XCTAssertEqual(picker.frame.height, collapsedPicker.height, accuracy: 1)
        XCTAssertEqual(editor.frame.height, capped, accuracy: 2)
        assertEditControls(app, editor: editor, mic: mic, done: done, copy: copy)
        capture("17b-编辑键盘打开项目换行等高", in: app)
        app.descendants(matching: .any)["idea-editor-title"].firstMatch.tap()
        let regrown = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            !keyboard.exists && editor.frame.height > capped + 100
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [regrown], timeout: 5), .completed)
        XCTAssertGreaterThanOrEqual(picker.frame.height, collapsedPicker.height - 1)
        let chips = app.buttons.matching(identifier: "idea-project-option").allElementsBoundByIndex
        let firstChipY = chips.first?.frame.midY ?? 0
        XCTAssertTrue(chips.contains { $0.isHittable && $0.frame.midY > firstChipY + 20 })
        assertEditControls(app, editor: editor, mic: mic, done: done, copy: copy)
        capture("17c-编辑键盘收起正文自动扩大", in: app)
        collapse.tap()
        editor.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))

        let payload = (1...24).map { "\nEditor line \($0)" }.joined()
        editor.typeText(payload)
        XCTAssertTrue((editor.value as? String ?? "").contains(payload))
        mic.press(forDuration: 0.8)
        let dictated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            done.isEnabled && (editor.value as? String ?? "").contains("今天去超市回来买杯咖啡")
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [dictated], timeout: 5), .completed)
        XCTAssertTrue(editor.exists)
        let edited = editor.value as? String
        XCTAssertEqual(editor.frame.height, capped, accuracy: 2)
        XCTAssertTrue(app.buttons["关闭编辑"].isHittable)
        assertEditControls(app, editor: editor, mic: mic, done: done, copy: copy)
        capture("18-编辑长文转写仍可操作", in: app)
        done.tap()
        XCTAssertTrue(long.waitForExistence(timeout: 5))
        long.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, edited)
        capture("18b-编辑保存后重开", in: app)
        let fullText = editor.value as? String
        let bodyFrame = editor.frame
        let copyFrame = copy.frame
        let start = editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.70))
        start.press(forDuration: 0.01, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -150)))
        XCTAssertEqual(editor.value as? String, fullText)
        XCTAssertEqual(editor.frame, bodyFrame)
        XCTAssertEqual(copy.frame, copyFrame)
        capture("16b-编辑正文框内滚动", in: app)
    }

    private func launchList(sample: String? = nil, voice: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_SAMPLE"] = sample
        if voice { app.launchEnvironment["THOUGHT_BOARD_UI_TEST_VOICE"] = "1" }
        app.launch()
        return app
    }

    private func relaunch(_ app: XCUIApplication, sample: String) {
        app.terminate()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_SAMPLE"] = sample
        app.launch()
    }

    private func homeIdeas(_ app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(identifier: "home-idea-card")
    }

    private func homeProjects(_ app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(identifier: "home-project-card")
    }

    private func drawerProjects(_ app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(identifier: "menu-project-row")
    }

    private func trashRows(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: "trash-project-row")
    }

    private func named(_ query: XCUIElementQuery, _ label: String) -> XCUIElement {
        query.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    /// 项目作为首页标签展示。横向滚动到开头再点全部。
    private func returnToAll(_ app: XCUIApplication) {
        let all = app.buttons["home-all"]
        revealTab(app, element: all)
        all.tap()
        XCTAssertTrue(all.wait(for: \.isSelected, toEqual: true, timeout: 5))
    }

    private func openHomeDrawer(_ app: XCUIApplication) {
        let menu = app.buttons["home-menu"]
        // 从项目编辑弹层回来时，首页按钮会先出现在层级中，再恢复可点击。
        XCTAssertTrue(menu.wait(for: \.isHittable, toEqual: true, timeout: 8))
        menu.tap()
        let manage = app.buttons["menu-manage-projects"]
        XCTAssertTrue(manage.waitForExistence(timeout: 5))
        manage.tap()
        XCTAssertTrue(app.buttons["menu-close"].waitForExistence(timeout: 5))
    }

    private func swipeOpenHomeDrawer(_ app: XCUIApplication, fromLeftEdge: Bool = false) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: fromLeftEdge ? 0.025 : 0.15, dy: 0.64))
        start.press(forDuration: 0.01,
                    thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.68, dy: 0.64)))
        let manage = app.buttons["menu-manage-projects"]
        XCTAssertTrue(manage.waitForExistence(timeout: 5))
        manage.tap()
        XCTAssertTrue(app.buttons["menu-close"].waitForExistence(timeout: 5))
    }

    private func openProjectDeletion(in app: XCUIApplication) {
        let menu = app.buttons["project-actions"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        XCTAssertFalse(app.buttons["删除项目"].exists)
        app.buttons["project-edit"].tap()
        XCTAssertTrue(app.buttons["delete-project"].waitForExistence(timeout: 4))
        app.buttons["delete-project"].tap()
    }

    private func editFromPanel(_ name: String, in app: XCUIApplication) {
        let button = named(app.buttons.matching(identifier: "menu-edit-project"), "编辑" + name)
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
        XCTAssertTrue(app.buttons["delete-project"].waitForExistence(timeout: 5))
    }

    private func assertEditControls(_ app: XCUIApplication, editor: XCUIElement, mic: XCUIElement,
                                    done: XCUIElement, copy: XCUIElement) {
        let projects = app.staticTexts["放进一个项目"]
        XCTAssertTrue(editor.isHittable && done.isHittable && copy.isHittable && mic.isHittable)
        XCTAssertTrue(projects.isHittable)
        XCTAssertLessThan(done.frame.maxY, editor.frame.minY)
        XCTAssertLessThan(editor.frame.maxY, projects.frame.minY)
        XCTAssertLessThan(copy.frame.maxY, mic.frame.minY)
        assertIdeaMicGeometry(app, mic: mic, keyboardVisible: app.keyboards.firstMatch.exists)
        print("EDITOR_BOUNDS body=\(editor.frame) projects=\(projects.frame) copy=\(copy.frame) mic=\(mic.frame)")
    }

    /// 项目页实际点系统拼音候选与 emoji，并验证中文和表情完整保存。
    func testChineseCompositionAndEmojiOnProjectDock() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_SAMPLE"] = "locked-review"
        app.launch()
        openHomeDrawer(app)
        named(drawerProjects(app), "书房").tap()
        let input = app.textViews["project-idea-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        if app.buttons["letters"].exists { app.buttons["letters"].tap() }
        for letter in ["n", "i", "h", "a", "o"] { app.keys[letter].tap() }
        capture("增量04项目页拼音组合中", in: app)
        let candidate = app.cells["你好"]
        XCTAssertTrue(candidate.waitForExistence(timeout: 4))
        candidate.tap()
        XCTAssertEqual(input.value as? String, "你好")
        app.buttons["emoji"].tap()
        let emoji = app.keyboards.firstMatch.keys["😀"].firstMatch
        XCTAssertTrue(emoji.waitForExistence(timeout: 4))
        emoji.tap()
        XCTAssertEqual(input.value as? String, "你好😀")
        XCTAssertTrue(app.buttons["save-text"].isHittable)
        capture("增量04项目页中文与emoji", in: app)
        app.buttons["save-text"].tap()
        XCTAssertTrue(app.staticTexts["4 个念头 · 已删除 1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "你好😀")).firstMatch.exists)
    }

    /// 项目页发送与麦克风分别在键盘上方和安全区固定，正文折行时只上移输入框上沿。
    func testProjectInputWrapsWithinKeyboardDock() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_SAMPLE"] = "locked-review"
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_VOICE"] = "1"
        app.launch()
        openHomeDrawer(app)
        named(drawerProjects(app), "书房").tap()
        let input = app.textViews["project-idea-input"]
        let send = app.buttons["save-text"]
        let mic = app.buttons["capture-voice"]
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        XCTAssertTrue(mic.isHittable)
        XCTAssertFalse(keyboard.exists)
        let idleMic = mic.frame
        let tabs = app.buttons["tab-ideas"]
        XCTAssertTrue(tabs.isHittable)
        XCTAssertLessThanOrEqual(idleMic.maxY, tabs.frame.minY)
        XCTAssertFalse(send.exists)
        capture("贴底-项目页-键盘收起单行", in: app)

        // 模拟输入每段文字后，软件键盘可能短暂退到屏幕外。
        // 每个取样点都要求键盘和输入栏实际可见，不能仅依赖 exists。
        func waitForRaisedDock() {
            let raised = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                guard keyboard.exists, send.isEnabled else { return false }
                let top = keyboard.frame.minY
                return top < idleMic.minY && mic.frame.maxY <= top && send.frame.maxY <= top
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [raised], timeout: 10), .completed)
        }

        input.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        input.typeText("Short")
        waitForRaisedDock()
        XCTAssertTrue(send.isHittable)
        let singleInput = input.frame
        let singleSend = send.frame
        let singleMic = mic.frame
        XCTAssertEqual(singleInput.midY, singleSend.midY, accuracy: 2, "单行文字和光标应在框内垂直居中")
        XCTAssertEqual(singleSend.midY, singleMic.midY, accuracy: 1)
        capture("贴底-项目页-键盘弹出单行", in: app)

        let suffix = String(repeating: "abcdefghij", count: 8)
        input.typeText(suffix)
        waitForRaisedDock()
        XCTAssertEqual(input.frame.width, singleInput.width, accuracy: 1)
        XCTAssertGreaterThan(input.frame.height, singleInput.height)
        XCTAssertLessThan(input.frame.minY, singleInput.minY)
        XCTAssertEqual(send.frame, singleSend)
        XCTAssertEqual(mic.frame, singleMic)
        XCTAssertTrue(send.isHittable)
        XCTAssertTrue(mic.isHittable)
        XCTAssertGreaterThanOrEqual(send.frame.width, 44)
        XCTAssertGreaterThanOrEqual(send.frame.height, 44)
        XCTAssertLessThan(input.frame.maxX, send.frame.minX)
        XCTAssertLessThanOrEqual(mic.frame.maxY, keyboard.frame.minY)
        XCTAssertLessThanOrEqual(keyboard.frame.minY - mic.frame.maxY, 52)
        XCTAssertEqual(input.value as? String, "Short" + suffix)
        print("DOCK_BOTTOM_VISIBLE 项目页 input=\(input.frame) send=\(send.frame) mic=\(mic.frame) keyboard=\(keyboard.frame)")
        capture("贴底-项目页-键盘弹出多行", in: app)

        mic.press(forDuration: 0.8)
        waitForRaisedDock()
        XCTAssertGreaterThan(input.frame.height, singleInput.height)
        XCTAssertEqual(send.frame, singleSend)
        XCTAssertEqual(mic.frame, singleMic)
        let afterSpeech = "Short" + suffix + "今天去超市回来买杯咖啡"
        XCTAssertEqual(input.value as? String, afterSpeech)
        input.typeText("!")
        XCTAssertEqual(input.value as? String, afterSpeech + "!")
        XCTAssertTrue(keyboard.exists)
        capture("续说-项目页-长文键盘持续显示", in: app)
        send.tap()

        XCTAssertTrue(app.staticTexts["4 个念头 · 已删除 1"].waitForExistence(timeout: 5))
    }

    /// 在选择前后留出外部 simctl 读取真实剪贴板的核对窗口。
    func testDeltaClipboardRequiresExplicitSelection() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_SAMPLE"] = "locked-review"
        app.launch()
        openHomeDrawer(app)
        named(drawerProjects(app), "书房").tap()
        openProjectCopy(in: app)
        XCTAssertTrue(app.buttons["copy-project-all"].waitForExistence(timeout: 4))
        print("DELTA_CLIPBOARD_BEFORE_SELECTION")
        fflush(stdout)
        Thread.sleep(forTimeInterval: 5)
        app.buttons["copy-project-all"].tap()
        app.sheets.buttons.matching(identifier: "confirm-copy-all").firstMatch.tap()
        XCTAssertTrue(app.staticTexts["已复制 4 条念头"].waitForExistence(timeout: 3))
        print("DELTA_CLIPBOARD_AFTER_SELECTION")
        fflush(stdout)
        Thread.sleep(forTimeInterval: 5)
        XCTAssertFalse(app.staticTexts["已复制 4 条念头"].exists)
    }

    /// 大字号下长项目名、三个复制选项和取消均能完整访问。
    func testDeltaCopyWithLargeTextAndLongProjectName() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        openHomeDrawer(app)
        let create = app.buttons["new-project"]
        XCTAssertTrue(create.waitForExistence(timeout: 6))
        create.tap()
        let name = app.textFields["project-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 4))
        name.tap()
        name.typeText("Reading plan")
        let save = app.buttons["save-project"]
        if !save.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(save.isEnabled)
        save.tap()
        openHomeDrawer(app)
        let entry = named(drawerProjects(app), "Reading plan")
        XCTAssertTrue(entry.waitForExistence(timeout: 4))
        entry.tap()
        openProjectCopy(in: app)
        XCTAssertTrue(app.buttons["copy-project-all"].waitForExistence(timeout: 4))
        for identifier in ["copy-project-all", "project-edit"] {
            let option = app.buttons[identifier]
            for _ in 0..<4 {
                if option.isHittable { break }
                app.scrollViews.element(boundBy: app.scrollViews.count - 1).swipeUp()
            }
            XCTAssertTrue(option.isHittable)
        }
        capture("增量05大字号长项目名", in: app)
        XCTAssertTrue(app.buttons["project-actions"].waitForExistence(timeout: 4))
    }

    /// 空白区域右滑打开菜单，新建后回到首页可重新进入项目管理。
    func testDeltaHomeMenuAndNewProject() {
        continueAfterFailure = false
        let app = launchList()
        XCTAssertTrue(app.buttons["home-menu"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["new-project"].exists)
        app.buttons["home-new-project"].tap()
        XCTAssertTrue(app.textFields["project-name"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts["取个短名，让它轻轻停住。"].exists)
        capture("01-新建项目无圆预览", in: app)
        XCTAssertFalse(app.buttons["delete-project"].exists)
        app.buttons["project-edit-cancel"].tap()
        swipeOpenHomeDrawer(app)
        XCTAssertTrue(app.buttons["menu-back"].exists)
        XCTAssertFalse(app.staticTexts["轻柔漂浮"].exists)
        XCTAssertFalse(app.buttons["未归类念头"].exists)
        capture("09-空白处右滑打开项目菜单", in: app)
        app.buttons["menu-close"].tap()
        XCTAssertFalse(app.buttons["menu-close"].exists)
        openHomeDrawer(app)
        app.buttons["new-project"].tap()
        let name = app.textFields["project-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 4))
        name.tap()
        name.typeText("Delta")
        app.buttons["save-project"].tap()
        openHomeDrawer(app)
        XCTAssertTrue(named(drawerProjects(app), "Delta").waitForExistence(timeout: 4))
        XCTAssertEqual(drawerProjects(app).count, 1)
    }

    /// 四方向只展开轻文字，再点才执行，取消彻底删除保持数据。
    func testDeltaProjectActionsAndCounts() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_SAMPLE"] = "locked-review"
        app.launch()
        openHomeDrawer(app)
        named(drawerProjects(app), "书房").tap()
        let count = app.staticTexts["project-count"]
        XCTAssertTrue(count.waitForExistence(timeout: 4))
        XCTAssertEqual(count.label, "3 个念头 · 已删除 1")
        capture("增量06和08创建顺序与双计数", in: app)
        openProjectCopy(in: app)
        capture("增量05复制选项内容适配", in: app)
        // 先点击浮层外收起菜单，再操作下方的念头行。
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.6)).tap()
        XCTAssertTrue(app.buttons["copy-project-all"].wait(for: \.exists, toEqual: false, timeout: 4))
        let active = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "比较几家装修报价。")).firstMatch
        shortSwipe(active, right: false)
        XCTAssertTrue(app.buttons["project-swipe-delete"].waitForExistence(timeout: 4))
        XCTAssertEqual(count.label, "3 个念头 · 已删除 1")
        capture("增量07有效行左滑删除", in: app)
        app.buttons["project-swipe-delete"].tap()
        XCTAssertTrue(app.buttons["已删除 2"].waitForExistence(timeout: 4))
        XCTAssertEqual(count.label, "2 个念头 · 已删除 2")
        app.buttons["已删除 2"].tap()
        let deleted = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", "比较几家装修报价。")).firstMatch
        XCTAssertTrue(deleted.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["恢复"].exists)
        XCTAssertFalse(app.buttons["彻底删除"].exists)
        deleted.swipeLeft()
        XCTAssertTrue(app.buttons["project-swipe-purge"].waitForExistence(timeout: 4))
        capture("增量07已删除行左滑彻底删除", in: app)
        app.buttons["project-swipe-purge"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 4))
        app.alerts.buttons["取消"].tap()
        XCTAssertTrue(deleted.exists)
        deleted.swipeRight()
        XCTAssertTrue(app.buttons["project-swipe-restore"].waitForExistence(timeout: 4))
        capture("增量07已删除行右滑恢复", in: app)
        app.buttons["project-swipe-restore"].tap()
        XCTAssertTrue(active.waitForExistence(timeout: 4))
        XCTAssertEqual(count.label, "3 个念头 · 已删除 1")
        shortSwipe(active, right: true)
        XCTAssertTrue(app.buttons["project-swipe-move"].waitForExistence(timeout: 4))
        capture("增量07有效行右滑移到未分类", in: app)
        app.buttons["project-swipe-move"].tap()
        XCTAssertEqual(count.label, "2 个念头 · 已删除 1")
        XCTAssertFalse(app.textViews["idea-editor"].exists)
    }

    /// 用已有项目验证三种复制和先滑开、后点击的动作。
    func testProjectCopyAndSwipeWithExistingData() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_SAMPLE"] = "locked-review"
        app.launch()
        openHomeDrawer(app)
        let project = named(drawerProjects(app), "书房")
        XCTAssertTrue(project.waitForExistence(timeout: 5))
        project.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "3 个念头 · 已删除")).firstMatch.waitForExistence(timeout: 5))
        openProjectCopy(in: app)
        let all = app.buttons["copy-project-all"]
        XCTAssertTrue(all.waitForExistence(timeout: 4))
        capture("项目更多操作与复制全部", in: app)
        all.tap()
        app.sheets.buttons.matching(identifier: "confirm-copy-all").firstMatch.tap()
        XCTAssertTrue(app.staticTexts["已复制 4 条念头"].waitForExistence(timeout: 3))

        let note = "比较几家装修报价。"
        let active = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", note)).firstMatch
        XCTAssertTrue(active.waitForExistence(timeout: 4))
        shortSwipe(active, right: false)
        XCTAssertTrue(app.buttons["project-swipe-delete"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "3 个念头 · 已删除")).firstMatch.exists)
        capture("项目滑开删除", in: app)
        app.buttons["project-swipe-delete"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "2 个念头 · 已删除")).firstMatch.waitForExistence(timeout: 4))
        app.buttons["已删除 2"].tap()
        let deleted = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", note)).firstMatch
        XCTAssertTrue(deleted.waitForExistence(timeout: 4))
        deleted.swipeRight()
        XCTAssertTrue(app.buttons["project-swipe-restore"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "2 个念头 · 已删除")).firstMatch.exists)
        app.buttons["project-swipe-restore"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "3 个念头 · 已删除")).firstMatch.waitForExistence(timeout: 4))

        shortSwipe(active, right: true)
        XCTAssertTrue(app.buttons["project-swipe-move"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "3 个念头 · 已删除")).firstMatch.exists)
        capture("项目滑开移到未分类", in: app)
        app.buttons["project-swipe-move"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "2 个念头 · 已删除")).firstMatch.waitForExistence(timeout: 4))
    }

    /// 空稿栏只清当前项目的有效念头，取消不改数据，确认后重开仍可恢复。
    func testDeleteAllProjectIdeasConfirmsAndCanRestoreAfterRelaunch() {
        continueAfterFailure = false
        let app = launchProjectSample()
        let remove = app.buttons["delete-project-ideas"]
        let copy = app.buttons["copy-project-active"]
        let count = app.staticTexts["project-count"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        XCTAssertEqual(remove.label, "删除所有念头")
        XCTAssertLessThan(remove.frame.maxX, copy.frame.minX)
        XCTAssertGreaterThanOrEqual(remove.frame.height, 44)
        capture("项目操作-左删右复制", in: app)
        remove.tap()
        let alert = app.alerts["删除「书房」的 3 条念头？"]
        XCTAssertTrue(alert.waitForExistence(timeout: 4))
        XCTAssertTrue(alert.staticTexts["删除的念头可以在「已删除」中恢复。"].exists)
        capture("项目操作-删除全部确认", in: app)
        alert.buttons["取消"].tap()
        XCTAssertEqual(count.label, "3 个念头 · 已删除 1")
        remove.tap()
        alert.buttons["删除 3 条"].tap()
        XCTAssertTrue(count.wait(for: \.label, toEqual: "0 个念头 · 已删除 4", timeout: 5))
        XCTAssertFalse(remove.isEnabled)
        app.terminate()
        app.launch()
        openHomeDrawer(app)
        XCTAssertEqual(named(drawerProjects(app), "周末").value as? String, "1 个念头")
        named(drawerProjects(app), "书房").tap()
        XCTAssertTrue(count.wait(for: \.label, toEqual: "0 个念头 · 已删除 4", timeout: 5))
        app.buttons["project-deleted-toggle"].tap()
        let note = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", "比较几家装修报价。")).firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        note.swipeRight()
        app.buttons["project-swipe-restore"].firstMatch.tap()
        XCTAssertTrue(count.wait(for: \.label, toEqual: "1 个念头 · 已删除 3", timeout: 4))
        XCTAssertTrue(remove.isEnabled)
        XCTAssertTrue(app.buttons["第01条，比较几家装修报价。"].exists)
    }

    /// 失败时保留原计数和正文，允许再次操作。
    func testDeleteAllProjectIdeasRollsBackOnFailure() {
        continueAfterFailure = false
        let app = launchProjectSample(failNextSave: true)
        let remove = app.buttons["delete-project-ideas"]
        remove.tap()
        app.alerts["删除「书房」的 3 条念头？"].buttons["删除 3 条"].tap()
        XCTAssertTrue(app.staticTexts["没能保存，念头还在这里。"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["project-count"].label, "3 个念头 · 已删除 1")
        XCTAssertTrue(remove.isEnabled)
        XCTAssertTrue(app.buttons["第01条，想要一盏暖一点的落地灯。"].exists)
    }

    /// 复制和删除入口跟随真实草稿内容，弹出键盘本身不改变显隐。
    func testProjectCopyControlsFollowDraft() {
        continueAfterFailure = false
        let app = launchProjectSample()
        let all = app.buttons["copy-project-all"]
        let active = app.buttons["copy-project-active"]
        let ideas = app.buttons["copy-project-ideas"]
        let input = app.textViews["project-idea-input"]
        openProjectCopy(in: app)
        XCTAssertGreaterThanOrEqual(all.frame.height, 44)
        XCTAssertFalse(ideas.exists)
        XCTAssertEqual(all.label, "复制全部")
        capture("20-更多复制选项", in: app)
        all.tap()
        app.sheets.buttons.matching(identifier: "confirm-copy-all").firstMatch.tap()
        XCTAssertTrue(app.staticTexts["已复制 4 条念头"].waitForExistence(timeout: 3))
        XCTAssertTrue(active.waitForExistence(timeout: 4))
        XCTAssertGreaterThanOrEqual(active.frame.height, 44)
        capture("P21-项目轻量复制", in: app)
        active.tap()
        XCTAssertTrue(app.staticTexts["已复制 3 条念头"].waitForExistence(timeout: 3))
        let toast = app.staticTexts["已复制 3 条念头"]
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !toast.exists }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 5), .completed)
        input.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(active.isHittable)
        capture("21-键盘打开空稿仍显示复制", in: app)
        input.typeText("x")
        XCTAssertFalse(all.exists)
        XCTAssertFalse(active.exists)
        XCTAssertFalse(ideas.exists)
        XCTAssertFalse(app.buttons["delete-project-ideas"].exists)
        capture("22-键盘打开有稿隐藏复制", in: app)
        input.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertTrue(active.waitForExistence(timeout: 4))
        XCTAssertTrue(app.keyboards.firstMatch.exists)
    }

    /// 使用实际拖放手势，核对显示顺序、失败提示和重新启动后的保存结果。
    func testProjectDragOrderPersistsAndFailedSaveRollsBack() {
        continueAfterFailure = false
        let app = launchProjectSample(failNextSave: true)
        let third = "量一下书桌尺寸，\n看看窗边能不能放下小书架。"
        let oldFirst = app.buttons["第01条，想要一盏暖一点的落地灯。"]
        let newFirst = app.buttons["第01条，\(third)"]
        let handles = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@", "第", "等等，"))
        XCTAssertTrue(oldFirst.waitForExistence(timeout: 5))
        XCTAssertEqual(handles.count, 3)
        func dragThirdToFirst() {
            let source = handles.element(boundBy: 2)
            XCTAssertTrue(source.isHittable)
            let destination = oldFirst.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.55))
            source.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.75, thenDragTo: destination, withVelocity: .slow, thenHoldForDuration: 0.35)
        }
        dragThirdToFirst()
        XCTAssertTrue(app.staticTexts["没能保存排序，已保留原顺序。"].waitForExistence(timeout: 5))
        XCTAssertTrue(oldFirst.exists)
        capture("23-排序失败原顺序保留", in: app)
        dragThirdToFirst()
        XCTAssertTrue(newFirst.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["project-batch-cancel"].exists)
        capture("24-拖动后顺序", in: app)
        app.terminate()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_BATCH_SAVE_FAILURE"] = nil
        app.launch()
        openHomeDrawer(app)
        named(drawerProjects(app), "书房").tap()
        XCTAssertTrue(newFirst.waitForExistence(timeout: 5))
        capture("25-重启后保留排序", in: app)
    }

    func testProjectDragOrderCanBeUndoneAndSurvivesRelaunch() {
        continueAfterFailure = false
        let app = launchProjectSample()
        let oldFirst = app.buttons["第01条，想要一盏暖一点的落地灯。"]
        let newFirst = app.buttons["第01条，量一下书桌尺寸，\n看看窗边能不能放下小书架。"]
        let handles = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@", "第", "等等，"))
        XCTAssertTrue(oldFirst.waitForExistence(timeout: 5))
        handles.element(boundBy: 2).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.75, thenDragTo: oldFirst.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.55)),
                   withVelocity: .slow, thenHoldForDuration: 0.35)
        let undo = app.buttons["撤销"]
        XCTAssertTrue(undo.waitForExistence(timeout: 4))
        XCTAssertTrue(newFirst.exists)
        capture("排序01-拖动后提示可撤销", in: app)
        undo.tap()
        XCTAssertTrue(oldFirst.waitForExistence(timeout: 4))
        app.terminate()
        app.launch()
        openHomeDrawer(app)
        named(drawerProjects(app), "书房").tap()
        XCTAssertTrue(oldFirst.waitForExistence(timeout: 5))
        XCTAssertFalse(newFirst.exists)
        capture("排序02-重开后仍为拖动前的顺序", in: app)
    }

    /// 用正式菜单走查零选、复选框、全选、取消确认与成功后的双计数。
    func testProjectBatchSelectionAndRecoverableDeletion() {
        continueAfterFailure = false
        let app = launchProjectSample()
        let count = app.staticTexts["project-count"]
        app.buttons["project-deleted-toggle"].tap()
        let deletedText = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "已删除，第")).firstMatch
        XCTAssertTrue(deletedText.waitForExistence(timeout: 4))

        let actionMenu = app.buttons["project-actions"]
        XCTAssertGreaterThanOrEqual(actionMenu.frame.width, 44)
        XCTAssertGreaterThanOrEqual(actionMenu.frame.height, 44)
        actionMenu.tap()
        XCTAssertTrue(app.buttons["project-edit"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["删除项目"].exists)
        XCTAssertFalse(app.buttons["选择"].exists)
        XCTAssertFalse(app.buttons["复制"].exists)
        capture("01-更多菜单有编辑和复制", in: app)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5)).tap()

        let delete = app.buttons["project-batch-delete"]
        let all = app.buttons["project-batch-toggle-all"]
        let cancel = app.buttons["project-batch-cancel"]
        let note = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "比较几家装修报价。")).firstMatch
        openProjectSelection(in: app)
        note.tap()
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        XCTAssertTrue(note.isSelected)
        XCTAssertTrue(app.staticTexts["已选 1"].exists)
        XCTAssertFalse(app.buttons["copy-project-all"].exists)
        XCTAssertFalse(app.buttons["delete-project-ideas"].exists)
        XCTAssertFalse(app.buttons["copy-project-active"].exists)
        XCTAssertGreaterThanOrEqual(delete.frame.height, 44)
        XCTAssertGreaterThan(delete.frame.minX, all.frame.maxX)
        capture("01b-进入选择后勾选", in: app)
        note.tap()
        XCTAssertFalse(delete.isEnabled)
        XCTAssertFalse(deletedText.exists)
        let deletedToggle = app.buttons["project-deleted-toggle"]
        XCTAssertTrue(deletedToggle.exists)
        XCTAssertFalse(deletedToggle.isEnabled)
        XCTAssertEqual(deletedToggle.value as? String, "已收起")
        XCTAssertFalse(app.textViews["project-idea-input"].exists)
        XCTAssertEqual(count.label, "3 个念头 · 已删除 1")
        capture("02-项目零选", in: app)

        note.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 28, dy: 24)).tap()
        XCTAssertTrue(note.isSelected)
        XCTAssertTrue(app.staticTexts["已选 1"].exists)
        XCTAssertFalse(app.textViews["idea-editor"].exists)
        note.swipeLeft()
        note.swipeRight()
        XCTAssertTrue(app.staticTexts["已选 1"].exists)
        XCTAssertFalse(app.buttons["project-swipe-delete"].exists)
        XCTAssertFalse(app.buttons["project-swipe-move"].exists)
        XCTAssertFalse(app.textViews["idea-editor"].exists)
        capture("03-项目部分选中", in: app)
        cancel.tap()
        XCTAssertTrue(deletedText.waitForExistence(timeout: 4))
        XCTAssertEqual(count.label, "3 个念头 · 已删除 1")
        capture("04-取消多选零删除并恢复原展开", in: app)

        openProjectSelection(in: app)
        all.tap()
        XCTAssertEqual(all.label, "取消全选")
        XCTAssertTrue(app.staticTexts["已选 3"].exists)
        XCTAssertFalse(deletedText.exists)
        capture("05-项目全选", in: app)
        all.tap()
        XCTAssertTrue(app.staticTexts["已选 0"].exists)
        XCTAssertFalse(delete.isEnabled)
        all.tap()
        delete.tap()
        let alert = app.alerts["删除这 3 个念头？"]
        XCTAssertTrue(alert.waitForExistence(timeout: 4))
        XCTAssertTrue(alert.staticTexts["删除的念头可以在「已删除」中恢复。"].exists)
        capture("06-批量删除确认", in: app)
        alert.buttons["取消"].tap()
        XCTAssertTrue(app.staticTexts["已选 3"].exists)
        XCTAssertEqual(count.label, "3 个念头 · 已删除 1")

        delete.tap()
        alert.buttons["删除"].tap()
        XCTAssertTrue(actionMenu.waitForExistence(timeout: 5))
        XCTAssertEqual(count.label, "0 个念头 · 已删除 4")
        XCTAssertTrue(app.textViews["project-idea-input"].exists)
        XCTAssertTrue(deletedText.waitForExistence(timeout: 4))
        capture("07-批量删除后恢复原列表", in: app)
        deletedText.swipeRight()
        let restore = app.buttons["project-swipe-restore"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        restore.tap()
        XCTAssertEqual(count.label, "1 个念头 · 已删除 3")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "第01条，")).firstMatch.exists)
    }

    /// 在第二屏打开及取消多选，检查同一张卡片继续停在原来的位置。
    func testProjectBatchKeepsScrollPosition() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_SAMPLE"] = "long-project"
        app.launch()
        XCTAssertTrue(app.buttons["home-menu"].waitForExistence(timeout: 5))
        openHomeDrawer(app)
        named(drawerProjects(app), "书房").tap()
        let menu = app.buttons["project-actions"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        app.scrollViews["project-list"].swipeUp()
        let visibleRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "第"))
            .allElementsBoundByIndex.first { $0.isHittable && (240...540).contains($0.frame.midY) }
        guard let visibleRow else { XCTFail("未找到第二屏可见卡片"); return }
        let originalY = visibleRow.frame.midY
        let label = visibleRow.label
        openProjectSelection(in: app)
        XCTAssertTrue(app.buttons["project-batch-cancel"].waitForExistence(timeout: 4))
        let sameRow = app.buttons[label]
        XCTAssertTrue(sameRow.isHittable)
        XCTAssertEqual(sameRow.frame.midY, originalY, accuracy: 2)
        capture("16-多选保留滚动位置", in: app)
        app.buttons["project-batch-cancel"].tap()
        XCTAssertEqual(sameRow.frame.midY, originalY, accuracy: 2)
    }

    /// 使用隔离存储中的一次保存失败，验证旧快照、选择集和后续重试。
    func testProjectBatchSaveFailureKeepsSelection() {
        continueAfterFailure = false
        let app = launchProjectSample(failNextSave: true)
        openProjectSelection(in: app)
        app.buttons["project-batch-toggle-all"].tap()
        let delete = app.buttons["project-batch-delete"]
        delete.tap()
        app.alerts["删除这 3 个念头？"].buttons["删除"].tap()
        XCTAssertTrue(app.staticTexts["没能保存，念头还在这里。"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["已选 3"].exists)
        XCTAssertEqual(app.staticTexts["project-count"].label, "3 个念头 · 已删除 1")
        capture("08-批量保存失败保留选择与计数", in: app)
        delete.tap()
        app.alerts["删除这 3 个念头？"].buttons["删除"].tap()
        XCTAssertTrue(app.buttons["project-actions"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["project-count"].label, "0 个念头 · 已删除 4")
    }

    /// 左缘滑动先退出多选，下一次再回到上一个首页标签。
    func testProjectEdgeBackDefersRowAndExitsSelectionFirst() {
        continueAfterFailure = false
        let app = launchProjectSample()
        let actionMenu = app.buttons["project-actions"]
        let note = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "第01条，")).firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        openProjectSelection(in: app)
        note.tap()
        app.buttons["project-batch-cancel"].tap()
        XCTAssertTrue(actionMenu.waitForExistence(timeout: 4))
        XCTAssertEqual(app.staticTexts["project-count"].label, "3 个念头 · 已删除 1")
        openProjectSelection(in: app)
        note.tap()
        // 标签次序取决于最近活动，上一项也可能是另一个项目。
        let tabs = [app.buttons["home-unassigned-heading"]] + homeProjects(app).allElementsBoundByIndex
        guard let index = tabs.firstIndex(where: { $0.isSelected }), index > 0 else {
            return XCTFail("找不到当前项目标签")
        }
        let previous = tabs[index - 1]
        capture("09-左缘返回前的选择状态", in: app)
        let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 2, dy: note.frame.midY))
        let end = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 260, dy: note.frame.midY))
        start.press(forDuration: 0.01, thenDragTo: end)
        XCTAssertTrue(actionMenu.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["project-swipe-move"].exists)
        XCTAssertEqual(app.staticTexts["project-count"].label, "3 个念头 · 已删除 1")
        capture("10-左缘首次退出选择", in: app)
        start.press(forDuration: 0.01, thenDragTo: end)
        XCTAssertTrue(previous.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertFalse(app.buttons["project-swipe-move"].exists)
        capture("11-第二次左缘回到上一标签", in: app)
    }

    /// 走查实际系统弹层，干净内容可以下拉，语音草稿需经现有关闭入口放弃。
    func testIdeaSheetSwipeDismissKeepsDirtyDraft() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_SAMPLE"] = "single-note"
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_VOICE"] = "1"
        app.launch()
        openHomeDrawer(app)
        named(drawerProjects(app), "书房").tap()
        let node = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "留一点空白")).firstMatch
        let editor = app.textViews["idea-editor"]
        let done = app.buttons["完成"]
        XCTAssertTrue(node.waitForExistence(timeout: 5))
        node.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        swipeDownFromIdeaSheet(app, done: done)
        XCTAssertTrue(node.waitForExistence(timeout: 5))
        XCTAssertFalse(editor.exists)
        capture("12-无修改弹层可下拉关闭", in: app)
        node.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        app.buttons["idea-edit-voice"].press(forDuration: 0.8)
        XCTAssertEqual(editor.value as? String, "留一点空白今天去超市回来买杯咖啡")
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        swipeDownFromIdeaSheet(app, done: done)
        XCTAssertTrue(editor.exists)
        XCTAssertEqual(editor.value as? String, "留一点空白今天去超市回来买杯咖啡")
        capture("13-下拉保留未提交编辑草稿", in: app)
        let close = app.buttons["关闭编辑"]
        if !close.isHittable { app.swipeUp() }
        close.tap()
        app.buttons["放弃修改"].tap()
        XCTAssertTrue(node.waitForExistence(timeout: 5))
        XCTAssertFalse(editor.exists)
    }

    private func swipeDownFromIdeaSheet(_ app: XCUIApplication, done: XCUIElement) {
        let start = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: app.frame.midX, dy: done.frame.minY - 17))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.87))
        start.press(forDuration: 0.01, thenDragTo: end)
    }

    private func launchProjectSample(failNextSave: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_SAMPLE"] = "locked-review"
        if failNextSave { app.launchEnvironment["THOUGHT_BOARD_UI_TEST_BATCH_SAVE_FAILURE"] = "1" }
        app.launch()
        XCTAssertTrue(app.buttons["home-menu"].waitForExistence(timeout: 6))
        openHomeDrawer(app)
        named(drawerProjects(app), "书房").tap()
        XCTAssertTrue(app.buttons["project-actions"].waitForExistence(timeout: 5))
        return app
    }

    private func openProjectSelection(in app: XCUIApplication) {
        let select = app.buttons["project-select"]
        XCTAssertTrue(select.waitForExistence(timeout: 5))
        select.tap()
        XCTAssertTrue(app.buttons["project-batch-cancel"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["已选 0"].exists)
    }

    private func openProjectCopy(in app: XCUIApplication) {
        let active = app.buttons["copy-project-active"]
        XCTAssertTrue(active.waitForExistence(timeout: 5))
        XCTAssertTrue(active.isHittable)
        XCTAssertFalse(app.buttons["copy-project-all"].exists)
        app.buttons["project-actions"].tap()
        XCTAssertTrue(app.buttons["copy-project-all"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["copy-project-ideas"].exists)
    }

    func testHoldVoiceSwipeUpCancelsOnlyCurrentPress() {
        continueAfterFailure = false
        let app = launchList(voice: true)
        let mic = app.buttons["capture-voice"]
        let input = app.textViews["idea-input"]
        XCTAssertTrue(mic.waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts["voice-status"].exists)
        mic.press(forDuration: 0.8)
        let saved = "今天去超市回来买杯咖啡"
        XCTAssertTrue(waitForQuickText(saved, in: input))
        XCTAssertTrue(app.buttons["save-text"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        let start = mic.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.8, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -135)),
                    withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertEqual(input.value as? String, saved)
        XCTAssertFalse(app.staticTexts["voice-status"].exists)
        XCTAssertTrue(app.buttons["save-text"].isEnabled)
        mic.press(forDuration: 0.8)
        XCTAssertTrue(waitForQuickText(saved + saved, in: input))
    }

    /// 入口只打开页面，三次松手仍是草稿，勾选后仅保存一次。
    func testHoldVoiceKeepsDraftUntilExplicitSave() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_SAMPLE"] = "locked-review"
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_VOICE"] = "1"
        app.launch()
        let menu = app.buttons["home-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        openHomeDrawer(app)
        named(drawerProjects(app), "书房").tap()
        let mic = app.buttons["capture-voice"]
        let send = app.buttons["save-text"]
        let input = app.textViews["project-idea-input"]
        let originalCount = app.staticTexts["3 个念头 · 已删除 1"]
        XCTAssertTrue(mic.waitForExistence(timeout: 6))
        XCTAssertFalse(send.isEnabled)
        for index in 1...3 {
            mic.press(forDuration: 0.7)
            XCTAssertTrue(originalCount.exists)
            XCTAssertEqual(input.value as? String, String(repeating: "今天去超市回来买杯咖啡", count: index))
            XCTAssertFalse(app.keyboards.firstMatch.exists)
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in send.isEnabled }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 4), .completed)
        }
        capture("01-项目三次松手同一草稿且仍为3条", in: app)
        send.tap()
        XCTAssertTrue(app.staticTexts["4 个念头 · 已删除 1"].waitForExistence(timeout: 5))
        XCTAssertFalse(send.isEnabled)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label ENDSWITH %@",
            String(repeating: "今天去超市回来买杯咖啡", count: 3))).count, 1)
        capture("01-明确发送后只新增一条", in: app)
    }

    func testEditingVoiceReplacesSelectedWordAndDoneCommits() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_VOICE"] = "1"
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_SAMPLE"] = "single-note"
        app.launch()
        openHomeDrawer(app)
        named(drawerProjects(app), "书房").tap()
        let input = app.textViews["project-idea-input"]
        let original = "start middle end"
        XCTAssertTrue(input.waitForExistence(timeout: 6))
        input.tap()
        input.typeText(original)
        app.buttons["save-text"].tap()
        let saved = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", original)).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        saved.tap()
        let editor = app.textViews["idea-editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["删除念头"].exists)
        let mic = app.buttons["idea-edit-voice"]
        XCTAssertTrue(mic.isHittable)
        capture("14-编辑页键盘收起72点麦克风", in: app)
        assertIdeaMicGeometry(app, mic: mic, keyboardVisible: false)
        XCTAssertGreaterThan(mic.frame.maxY, app.frame.maxY - 100)
        editor.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        XCTAssertTrue(mic.isHittable)
        capture("15-编辑页键盘弹出72点麦克风", in: app)
        assertIdeaMicGeometry(app, mic: mic, keyboardVisible: true)
        XCTAssertLessThanOrEqual(mic.frame.maxY, keyboard.frame.minY)
        XCTAssertLessThan(editor.frame.maxY, mic.frame.minY)
        // 等键盘与半幅编辑页完成重新布局，再计算本行选区的触点。
        let middleWord = editor.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
            .withOffset(CGVector(dx: 62, dy: 20))
        middleWord.doubleTap()
        capture("03-编辑选中原有单词", in: app)
        app.buttons["idea-edit-voice"].press(forDuration: 0.8)
        let dictated = "start 今天去超市回来买杯咖啡 end"
        XCTAssertEqual(editor.value as? String, dictated)
        XCTAssertTrue(keyboard.exists)
        capture("续说-念头编辑-松手键盘保留", in: app)
        let done = app.buttons["完成"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in done.isEnabled }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 4), .completed)
        XCTAssertTrue(keyboard.exists)
        editor.typeText("!")
        let expected = "start 今天去超市回来买杯咖啡! end"
        XCTAssertEqual(editor.value as? String, expected)
        capture("续说-念头编辑-转写后继续输入", in: app)
        done.tap()
        let replaced = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", expected)).firstMatch
        XCTAssertTrue(replaced.waitForExistence(timeout: 5))
        replaced.tap()
        XCTAssertEqual(editor.value as? String, expected)
    }

    /// 半幅弹层会整体缩放，允许系统过渡产生的少量尺寸差。
    private func assertIdeaMicGeometry(_ app: XCUIApplication, mic: XCUIElement, keyboardVisible: Bool) {
        let viewport = app.frame
        let button = mic.frame
        print("IDEA_MIC_GEOMETRY keyboard=\(keyboardVisible) viewport=\(viewport) mic=\(button)")
        XCTAssertGreaterThan(button.width, 68)
        XCTAssertEqual(button.width, button.height, accuracy: 1)
        XCTAssertLessThanOrEqual(button.width, 72.5)
        XCTAssertEqual(button.midX, viewport.midX, accuracy: 1)
    }

    func testProjectPaletteMatchesPreviewHomeAndRelaunch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
        app.launch()
        openHomeDrawer(app)
        app.buttons["new-project"].tap()
        let name = app.textFields["project-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Palette")
        name.typeText("\n")
        let node = named(drawerProjects(app), "Palette")
        let heading = app.buttons["project-actions"]
        let sequence = ["石板蓝", "陶土", "浅陶土", "黏土", "灰褐", "鼠尾草", "丁香", "石板蓝"]
        for (index, color) in sequence.enumerated() {
            let swatch = app.buttons[color]
            XCTAssertTrue(swatch.waitForExistence(timeout: 5))
            let strip = app.scrollViews["project-colors"]
            // 色板每次打开都会打乱。按目标所在方向拖动半屏，松手前停稳，避免惯性跳过中间的颜色。
            for _ in 0..<8 {
                let target = swatch.frame
                let viewport = strip.frame
                if viewport.contains(CGPoint(x: target.midX, y: target.midY)) && swatch.isHittable { break }
                let from: CGFloat = target.isEmpty || target.midX > viewport.midX ? 0.75 : 0.25
                let start = strip.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.5))
                let end = strip.coordinate(withNormalizedOffset: CGVector(dx: 1 - from, dy: 0.5))
                start.press(forDuration: 0.01, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.32)
            }
            XCTAssertTrue(strip.frame.contains(CGPoint(x: swatch.frame.midX, y: swatch.frame.midY)), color)
            XCTAssertTrue(swatch.isHittable, color)
            swatch.tap()
            capture("04-预览-" + color, in: app)
            app.buttons["save-project"].tap()
            if index > 0 {
                XCTAssertTrue(heading.waitForExistence(timeout: 5))
                returnToAll(app)
            }
            openHomeDrawer(app)
            XCTAssertTrue(node.waitForExistence(timeout: 6))
            if index == 0 { capture("04-新建首页-石板蓝", in: app) }
            capture("04-首页-" + color, in: app)
            node.tap()
            XCTAssertTrue(heading.waitForExistence(timeout: 5))
            capture("04-详情-" + color, in: app)
            heading.tap()
            app.buttons["project-edit"].tap()
            XCTAssertTrue(swatch.waitForExistence(timeout: 5))
            XCTAssertTrue(swatch.isSelected)
        }
        app.terminate()
        app.launch()
        openHomeDrawer(app)
        XCTAssertTrue(node.waitForExistence(timeout: 5))
        capture("04-重启-首页-石板蓝", in: app)
        node.tap()
        heading.tap()
        app.buttons["project-edit"].tap()
        let slate = app.buttons["石板蓝"]
        XCTAssertTrue(slate.waitForExistence(timeout: 5))
        XCTAssertTrue(slate.isSelected)
        capture("04-重启-编辑-石板蓝", in: app)
    }

    func testProjectDeletionFromEditSheet() {
        continueAfterFailure = false
        let app = launchProjectSample()
        let heading = app.buttons["project-actions"]
        heading.tap()
        app.buttons["project-edit"].tap()
        XCTAssertTrue(app.textFields["project-name"].waitForExistence(timeout: 5))
        let remove = app.buttons["delete-project"]
        XCTAssertGreaterThan(remove.frame.midX, app.frame.midX)
        XCTAssertLessThan(remove.frame.midY, app.textFields["project-name"].frame.minY)
        capture("P21-编辑项目右上角删除", in: app)
        remove.tap()
        let alert = app.alerts["删除「书房」？"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts["项目里的 4 条念头也会一起移入回收站。你可以在回收站恢复整个项目。"].exists)
        alert.buttons["取消"].tap()
        XCTAssertTrue(app.buttons["delete-project"].isHittable)
        app.buttons["delete-project"].tap()
        capture("15-编辑项目移入回收站确认", in: app)
        alert.buttons["移入回收站"].tap()
        openHomeDrawer(app)
        XCTAssertFalse(named(drawerProjects(app), "书房").exists)
        app.buttons["menu-back"].tap()
        XCTAssertEqual(app.buttons["menu-trash"].value as? String, "1 个项目")
    }

    /// 滚过至少三屏后，键盘、逐行回看、连续转写与最终保存沿用同一份草稿。
    func testLongDraftFillsWritingAreaAndFollowsNewInput() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_VOICE"] = "1"
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_SAMPLE"] = "single-note"
        app.launch()
        openHomeDrawer(app)
        named(drawerProjects(app), "书房").tap()
        let input = app.textViews["project-idea-input"]
        let keyboard = app.keyboards.firstMatch
        let menu = app.buttons["project-actions"]
        let send = app.buttons["save-text"]
        let mic = app.buttons["capture-voice"]
        let page = app.staticTexts["idea-input-page"]
        XCTAssertTrue(input.waitForExistence(timeout: 6))
        input.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        input.typeText("Line 01")
        let initial = input.frame
        let sendFrame = send.frame
        let micFrame = mic.frame
        capture("长文-01-短输入", in: app)

        var draft = "Line 01"
        for chunk in [2...8, 9...17, 18...34, 35...57] {
            let added = chunk.map { String(format: "\nLine %02d", $0) }.joined()
            input.typeText(added)
            draft += added
            XCTAssertEqual(input.value as? String, draft)
            XCTAssertEqual(input.frame.width, initial.width, accuracy: 1)
            XCTAssertEqual(send.frame, sendFrame)
            XCTAssertEqual(mic.frame, micFrame)
            XCTAssertTrue(send.isHittable && mic.isHittable && menu.isHittable && keyboard.exists)
            if chunk.upperBound == 8 {
                XCTAssertGreaterThan(input.frame.height, 140)
                XCTAssertFalse(page.exists)
            }
            capture("长文-02-输入至第\(chunk.upperBound)行", in: app)
            print("DRAFT_LAYOUT lines=\(chunk.upperBound) input=\(input.frame) menu=\(menu.frame) send=\(send.frame) mic=\(mic.frame)")
        }
        XCTAssertGreaterThan(input.frame.height, 340)
        XCTAssertGreaterThanOrEqual(input.frame.minY, menu.frame.maxY)
        XCTAssertLessThan(input.frame.minY - menu.frame.maxY, 48)
        XCTAssertTrue(page.exists)
        XCTAssertNotEqual(page.label, "第1页")
        let latestLine = dockVisibleLine(page)
        XCTAssertGreaterThan(latestLine, 33)

        let start = input.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.49))
        let end = start.withOffset(CGVector(dx: 0, dy: 44))
        start.press(forDuration: 0.01, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.32)
        let previousLine = dockVisibleLine(page)
        print("DRAFT_LAYOUT small swipe latest=\(latestLine) previous=\(previousLine)")
        XCTAssertGreaterThan(previousLine, latestLine - 4)
        XCTAssertLessThan(previousLine, latestLine)
        capture("长文-03-逐行回看", in: app)
        end.press(forDuration: 0.01, thenDragTo: start, withVelocity: .slow, thenHoldForDuration: 0.32)
        print("DRAFT_LAYOUT reverse swipe line=\(dockVisibleLine(page))")
        XCTAssertGreaterThan(dockVisibleLine(page), previousLine)
        capture("长文-04-逐行回到末尾", in: app)
        input.swipeDown()
        let afterSwipe = dockVisibleLine(page)
        XCTAssertLessThan(afterSwipe, latestLine)

        input.typeText("\nContinue at the end")
        draft += "\nContinue at the end"
        XCTAssertEqual(input.value as? String, draft)
        XCTAssertGreaterThan(dockVisibleLine(page), afterSwipe)
        capture("长文-05-回看后继续输入自动跟随", in: app)

        input.swipeDown()
        let beforeVoice = dockVisibleLine(page)
        for number in 1...3 {
            mic.press(forDuration: 1.3)
            draft += "今天去超市回来买杯咖啡"
            let target = draft
            let complete = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                send.isEnabled && input.value as? String == target
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [complete], timeout: 6), .completed)
            XCTAssertEqual(send.frame, sendFrame)
            XCTAssertTrue(send.isHittable && mic.isHittable && keyboard.exists)
            capture("长文-06-转写第\(number)次", in: app)
        }
        XCTAssertGreaterThan(dockVisibleLine(page), beforeVoice)
        XCTAssertNotEqual(page.label, "第1页")
        send.tap()
        let idea = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Continue at the end")).firstMatch
        XCTAssertTrue(idea.waitForExistence(timeout: 6))
        idea.tap()
        let saved = app.textViews["idea-editor"]
        XCTAssertTrue(saved.waitForExistence(timeout: 4))
        XCTAssertEqual(saved.value as? String, draft)
        print("DRAFT_LAYOUT savedMatches=true characters=\(draft.count) lines=\(draft.split(separator: "\n").count)")
        capture("长文-07-保存后重开核对全文", in: app)
    }

    /// 原生粘贴一次传入长正文，尾部与编辑表单中的保存结果都按全文核对。
    @MainActor
    func testPastingLongDraftIntoProjectKeepsAllText() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["THOUGHT_BOARD_UI_TEST_SAMPLE"] = "locked-review"
        app.launch()
        let menu = app.buttons["home-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        openHomeDrawer(app)
        let project = named(drawerProjects(app), "书房")
        XCTAssertTrue(project.waitForExistence(timeout: 5))
        project.tap()
        let input = app.textViews["project-idea-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        let send = app.buttons["save-text"]
        let mic = app.buttons["capture-voice"]
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        let sendFrame = send.frame
        let width = input.frame.width
        let draft = (1...58).map { "粘贴测试第\($0)行 ☀️" }.joined(separator: "\n")
        let pasteboard = UIPasteboard.general
        let prior = pasteboard.items
        pasteboard.string = draft
        defer { pasteboard.items = prior }
        input.press(forDuration: 0.85)
        let paste = app.descendants(matching: .any).matching(NSPredicate(format: "label IN %@", ["Paste", "粘贴"])).firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 5))
        paste.tap()
        let permission = app.buttons.matching(NSPredicate(format: "label IN %@", ["Allow Paste", "允许粘贴"])).firstMatch
        if permission.exists { permission.tap() }
        let pasted = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in input.value as? String == draft }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [pasted], timeout: 6), .completed)
        let page = app.staticTexts["idea-input-page"]
        XCTAssertTrue(page.exists)
        XCTAssertGreaterThan(dockVisibleLine(page), 30)
        XCTAssertGreaterThan(input.frame.height, 320)
        XCTAssertEqual(input.frame.width, width, accuracy: 1)
        XCTAssertEqual(send.frame, sendFrame)
        XCTAssertTrue(send.isHittable && mic.isHittable && keyboard.exists)
        print("DRAFT_LAYOUT project input=\(input.frame) send=\(send.frame) mic=\(mic.frame)")
        capture("长文-项目页粘贴后", in: app)
        send.tap()
        let idea = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "粘贴测试第1行")).firstMatch
        for _ in 0..<5 where !idea.isHittable { app.swipeUp() }
        XCTAssertTrue(idea.waitForExistence(timeout: 5))
        idea.tap()
        let saved = app.textViews["idea-editor"]
        XCTAssertTrue(saved.waitForExistence(timeout: 4))
        XCTAssertEqual(saved.value as? String, draft)
    }

    /// 系统辅助功能公开当前可见行，验证轻滑只移动少量正文。
    private func dockVisibleLine(_ counter: XCUIElement) -> Int {
        Int((counter.value as? String ?? "").filter(\.isNumber)) ?? 0
    }

    private func capture(_ name: String, in app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

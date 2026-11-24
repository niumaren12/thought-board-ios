import CoreGraphics
import Foundation
import XCTest
@testable import ThoughtBoard

final class CanvasLayoutTests: XCTestCase {
    /// 验证不同随机种子下的画布边界、可见文字间隔及对象完整性。
    func testOneHundredLayoutsRemainReadable() {
        let geometry = CanvasGeometry(size: CGSize(width: 393, height: 540))
        for seed in 1...100 {
            let population = seed.isMultiple(of: 10) ? (50, 12) : (6, 3)
            let items = fixture(ideas: population.0, projects: population.1)
            let placements = CanvasLayoutEngine.scatter(items, geometry: geometry, seed: UInt64(seed))
            check(placements, items: items, geometry: geometry)
            if population.0 < 10 {
                let viewport = CGRect(origin: .zero, size: geometry.size)
                let visible = items.filter { placements.frames[$0.id].map(viewport.contains) == true }
                XCTAssertTrue(visible.contains { $0.size.width != $0.size.height })
                XCTAssertTrue(visible.contains { $0.size.width == $0.size.height })
            }
        }
    }

    func testColdStartChangesPositionsWithoutLosingItems() {
        let geometry = CanvasGeometry(size: CGSize(width: 393, height: 540))
        let items = fixture(ideas: 6, projects: 3)
        let first = CanvasLayoutEngine.scatter(items, geometry: geometry, seed: 41)
        let second = CanvasLayoutEngine.scatter(items, geometry: geometry, seed: 42)
        XCTAssertNotEqual(first.frames, second.frames)
        XCTAssertEqual(first, CanvasLayoutEngine.scatter(items, geometry: geometry, seed: 41))
        XCTAssertEqual(Set(first.frames.keys), Set(second.frames.keys))
    }

    /// 会话内保留同一外形与字档，并覆盖共享的八种外形及三个档位。
    func testHomeAppearanceUsesSharedShapesAndThreeStableGrades() {
        let ids = fixture(ideas: 48, projects: 0).map(\.id)
        let first = ids.map { CanvasAppearance(id: $0, seed: 41) }
        XCTAssertEqual(Set(first.map(\.kind)), Set(CanvasShapeKind.allCases))
        XCTAssertEqual(Set(first.map(\.grade)), Set(CanvasSizeGrade.allCases))
        XCTAssertEqual(first, ids.map { CanvasAppearance(id: $0, seed: 41) })
        XCTAssertNotEqual(first, ids.map { CanvasAppearance(id: $0, seed: 42) })
        let text = "今天下班以后记得买面包然后回家做饭"
        for (size, capacity) in zip(CanvasSizeGrade.allCases, [5, 8, 12]) {
            XCTAssertTrue(CanvasShapeKind.allCases.allSatisfy { (44...156).contains($0.bounds(for: size).width) })
            let drop = CanvasShapeKind.drop.bounds(for: size)
            XCTAssertGreaterThan(drop.height, drop.width * 1.2)
            XCTAssertEqual(size.preview(text), String(text.prefix(capacity)) + "…")
            XCTAssertEqual(size.preview("  买\n面包  "), "买 面包")
        }
    }

    /// 新记录寻找随机空位，已有记录仍留在本次会话原来的位置。
    func testNewNodesUseSeededVacanciesAndKeepExistingFrames() {
        let geometry = CanvasGeometry(size: CGSize(width: 393, height: 660))
        let initial = fixture(ideas: 2, projects: 1)
        let new = fixture(ideas: 4, projects: 0).last!
        var previous = CanvasLayoutEngine.scatter(initial, geometry: geometry, seed: 41)
        let project = initial[2]
        let original = previous.frames[project.id]!
        let moved = CanvasLayoutEngine.move(project.id, to: CGPoint(x: original.midX + 15, y: original.midY + 15),
                                            geometry: geometry, placement: previous)
        XCTAssertNotNil(moved)
        XCTAssertNotEqual(moved, original)
        previous.frames[project.id] = moved
        let next = CanvasLayoutEngine.reflow(initial + [new], geometry: geometry, previous: previous, seed: 41)
        check(next, items: initial + [new], geometry: geometry)
        for item in initial { XCTAssertEqual(next.frames[item.id], previous.frames[item.id]) }
        XCTAssertEqual(next, CanvasLayoutEngine.reflow(initial + [new], geometry: geometry, previous: next, seed: 41))
        XCTAssertNotEqual(next.frames[new.id], CanvasLayoutEngine.reflow(initial + [new], geometry: geometry,
                              previous: previous, seed: 42).frames[new.id])
    }

    /// 连续 ID 的念头和项目也有独立的相位，漂移始终在包络内。
    func testMotionUsesIndependentPhasesAndStaysInsideEnvelope() {
        let ids = fixture(ideas: 3, projects: 3).map(\.id)
        let motions = ids.map { CanvasMotion(id: $0, seed: 39) }
        for (id, motion) in zip(ids, motions) {
            XCTAssertEqual(motion.offset(at: 12), CanvasMotion(id: id, seed: 39).offset(at: 12))
            XCTAssertNotEqual(motion.offset(at: 2), motion.offset(at: 12))
            for second in 0...200 {
                let point = motion.offset(at: Double(second))
                XCTAssertLessThanOrEqual(abs(point.x), 5)
                XCTAssertLessThanOrEqual(abs(point.y), CanvasLayoutEngine.drift)
            }
        }
        XCTAssertEqual(Set(motions.map { $0.offset(at: 0).x }).count, ids.count)
    }

    func testResizeAndActiveDivisionKeepLegalNodesAndStableIDs() {
        let start = CanvasGeometry(size: CGSize(width: 393, height: 540))
        let items = fixture(ideas: 6, projects: 3)
        let previous = CanvasLayoutEngine.scatter(items, geometry: start, seed: 7)
        let unobstructed = CanvasLayoutEngine.reflow(items, geometry: start, previous: previous)
        XCTAssertEqual(unobstructed, previous)
        let leadingIsland = CGRect(x: 0, y: 40, width: 74, height: 65)
        let fold = CGRect(x: 28, y: 215, width: 332, height: 22)
        let next = CanvasGeometry(size: CGSize(width: 360, height: 465),
                                  exclusions: [leadingIsland, fold], top: 16, bottom: 12, leading: 33, trailing: 18)
        let moved = CanvasLayoutEngine.reflow(items, geometry: next, previous: previous)
        check(moved, items: items, geometry: next)
        XCTAssertEqual(moved, CanvasLayoutEngine.reflow(items, geometry: next, previous: moved))
        XCTAssertGreaterThan(moved.frames.keys.filter { moved.frames[$0] == previous.frames[$0] }.count, 0)
        let scrolled = next.translatedIntoContent(scrollY: 150)
        XCTAssertEqual(scrolled.exclusions[1].minY, fold.minY + 150)
        check(CanvasLayoutEngine.reflow(items, geometry: scrolled, previous: moved), items: items, geometry: scrolled)
    }

    func testEmptyAndSingleKindLayouts() {
        let geometry = CanvasGeometry(size: CGSize(width: 320, height: 380))
        for counts in [(0, 0), (0, 3), (6, 0)] {
            let items = fixture(ideas: counts.0, projects: counts.1)
            check(CanvasLayoutEngine.scatter(items, geometry: geometry, seed: 7), items: items, geometry: geometry)
        }
    }

    /// 移除一批节点后，带有旧滚动位置的布局重新回到单屏。
    func testOverflowReturnsToSingleScreenAfterRemoval() {
        let geometry = CanvasGeometry(size: CGSize(width: 393, height: 435))
        let items = fixture(ideas: 14, projects: 5)
        let previous = CanvasLayoutEngine.scatter(items, geometry: geometry, seed: 14)
        XCTAssertGreaterThan(previous.height, geometry.size.height)

        let viewport = geometry.usableBounds(height: geometry.size.height)
        let alreadyVisible = items.filter {
            previous.frames[$0.id].map {
                viewport.contains($0.insetBy(dx: -CanvasLayoutEngine.drift, dy: -CanvasLayoutEngine.drift))
            } == true
        }
        let offscreen = items.filter { !alreadyVisible.contains($0) }
        XCTAssertGreaterThanOrEqual(alreadyVisible.count, 2)
        XCTAssertGreaterThanOrEqual(offscreen.count, 2)

        let remaining = Array(alreadyVisible.prefix(2)) + Array(offscreen.prefix(2))
        let compacted = CanvasLayoutEngine.reflow(remaining, geometry: geometry, previous: previous,
                                                  preferredY: 180, scrollOffsetForExclusions: 180, seed: 14)
        XCTAssertEqual(compacted.height, geometry.size.height)
        check(compacted, items: remaining, geometry: geometry)
        for item in alreadyVisible.prefix(2) {
            XCTAssertEqual(compacted.frames[item.id], previous.frames[item.id])
        }
    }

    func testDropTargetAndHysteresis() {
        let id = UUID()
        let frames = [id: CGRect(x: 50, y: 50, width: 100, height: 100)]
        XCTAssertEqual(CanvasLayoutEngine.target(at: CGPoint(x: 150, y: 100), projects: [id], frames: frames), id)
        XCTAssertNil(CanvasLayoutEngine.target(at: CGPoint(x: 168, y: 100), projects: [id], frames: frames))
        XCTAssertEqual(CanvasLayoutEngine.target(at: CGPoint(x: 168, y: 100), projects: [id], frames: frames, current: id), id)
        XCTAssertNil(CanvasLayoutEngine.target(at: CGPoint(x: 180, y: 100), projects: [id], frames: frames, current: id))
    }

    private func fixture(ideas: Int, projects: Int) -> [CanvasItem] {
        (0..<(ideas + projects)).map { index in
            let id = UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", index))!
            let styles = CanvasShapeKind.allCases
            let grades = CanvasSizeGrade.allCases
            let style = index < ideas ? styles[index % styles.count] : .circle
            let size = style.bounds(for: grades[index % grades.count])
            return CanvasItem(id: id, size: size)
        }
    }

    private func check(_ placement: CanvasPlacement, items: [CanvasItem], geometry: CanvasGeometry,
                       file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(Set(placement.frames.keys), Set(items.map(\.id)), file: file, line: line)
        let bounds = geometry.usableBounds(height: placement.height)
        let frames = Array(placement.frames.values)
        for (index, frame) in frames.enumerated() {
            let envelope = frame.insetBy(dx: -CanvasLayoutEngine.drift, dy: -CanvasLayoutEngine.drift)
            XCTAssertTrue(bounds.contains(envelope), file: file, line: line)
            XCTAssertFalse(geometry.exclusions.contains(where: envelope.intersects), file: file, line: line)
            let spacing = frame.insetBy(dx: -CanvasLayoutEngine.clearance, dy: -CanvasLayoutEngine.clearance)
            for other in frames.dropFirst(index + 1) {
                XCTAssertFalse(spacing.intersects(other.insetBy(dx: -CanvasLayoutEngine.clearance, dy: -CanvasLayoutEngine.clearance)),
                               file: file, line: line)
            }
        }
    }
}

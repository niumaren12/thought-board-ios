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
            let size = index < ideas
                ? CGSize(width: 106 + CGFloat(index % 5) * 15, height: 55 + CGFloat(index % 3) * 6)
                : CGSize(width: 102, height: 102)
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

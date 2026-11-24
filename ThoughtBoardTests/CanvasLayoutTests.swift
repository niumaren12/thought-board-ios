import CoreGraphics
import Foundation
import XCTest
@testable import ThoughtBoard

final class CanvasLayoutTests: XCTestCase {
    /// 固定视口内验证随机排布、呼吸留白和极端容量下的记录可追溯性。
    func testOneHundredLayoutsRemainReadable() {
        let geometry = CanvasGeometry(size: CGSize(width: 393, height: 540))
        for seed in 1...100 {
            let population = seed.isMultiple(of: 10) ? (50, 12) : (5, 2)
            let items = fixture(ideas: population.0, projects: population.1)
            let placement = CanvasLayoutEngine.scatter(items, geometry: geometry, seed: UInt64(seed))
            check(placement, items: items, geometry: geometry)
            XCTAssertTrue(items.contains { $0.isProject && placement.frames[$0.id] != nil })
            if population.0 < 10 {
                XCTAssertEqual(placement.frames.count, items.count)
            } else {
                XCTAssertEqual(placement.density, .packed)
                XCTAssertGreaterThan(placement.omittedCount, 0)
            }
        }
    }

    /// 同一批记录的冷启动结果随会话种子改变。
    func testColdStartChangesPositionsWithoutLosingItems() {
        let geometry = CanvasGeometry(size: CGSize(width: 393, height: 540))
        let items = fixture(ideas: 5, projects: 2)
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
        for size in CanvasSizeGrade.allCases {
            XCTAssertTrue(CanvasShapeKind.allCases.allSatisfy { (44...156).contains($0.bounds(for: size).width) })
            let drop = CanvasShapeKind.drop.bounds(for: size)
            XCTAssertGreaterThan(drop.height, drop.width * 1.2)
        }
    }

    /// 新记录寻找空位，手动挪过的节点和其它合法节点保留当前锚点。
    func testNewNodesUseSeededVacanciesAndKeepExistingFrames() throws {
        let geometry = CanvasGeometry(size: CGSize(width: 393, height: 660))
        let initial = fixture(ideas: 2, projects: 1)
        let new = fixture(ideas: 4, projects: 0).last!
        let previous = CanvasLayoutEngine.scatter(initial, geometry: geometry, seed: 41)
        let project = initial[2]
        let original = try XCTUnwrap(previous.frames[project.id])
        let moved = try XCTUnwrap(CanvasLayoutEngine.move(project.id,
            to: CGPoint(x: original.midX + 15, y: original.midY + 15), geometry: geometry, placement: previous))
        XCTAssertNotEqual(moved.frames[project.id], original)
        let next = CanvasLayoutEngine.reflow(initial + [new], geometry: geometry, previous: moved, seed: 41)
        check(next, items: initial + [new], geometry: geometry)
        XCTAssertEqual(next.frames.count, initial.count + 1)
        for item in initial { XCTAssertEqual(next.frames[item.id], moved.frames[item.id]) }
        XCTAssertEqual(next, CanvasLayoutEngine.reflow(initial + [new], geometry: geometry, previous: next, seed: 41))
        XCTAssertNotEqual(next.frames[new.id], CanvasLayoutEngine.reflow(initial + [new], geometry: geometry,
                              previous: moved, seed: 42).frames[new.id])
    }

    /// 独立相位下 8 秒呼吸复位，振幅保持在已锁档位内。
    func testMotionUsesIndependentBreathingAndBoundedLocalTravel() {
        let ids = fixture(ideas: 3, projects: 3).map(\.id)
        let motions = ids.map { CanvasMotion(id: $0, seed: 39) }
        for motion in motions {
            XCTAssertEqual(motion.scale(at: 0.4), motion.scale(at: 8.4), accuracy: 0.00001)
            XCTAssertNotEqual(motion.scale(at: 3), motion.scale(at: 0))
            let pulse = (0...80).map { motion.scale(at: Double($0) / 10) }
            XCTAssertLessThanOrEqual(pulse.max()!, 1.14)
            XCTAssertGreaterThanOrEqual(pulse.min()!, 0.86)
            XCTAssertGreaterThan(pulse.max()! - pulse.min()!, 0.19)
            XCTAssertEqual(motion.offset(at: 0, radius: 18), .zero)
            for second in 0...200 {
                let point = motion.offset(at: Double(second), radius: 18)
                XCTAssertLessThanOrEqual(hypot(point.x, point.y), 18)
            }
        }
        XCTAssertEqual(Set(motions.map { $0.scale(at: 0) }).count, ids.count)
    }

    /// 稀疏三件走同一条大环，每条路径相差八秒并保持整圈内的最大呼吸包络。
    func testSparseOrbitMakesAFullLoopWithoutOverlaps() throws {
        let geometry = CanvasGeometry(size: CGSize(width: 393, height: 575), top: 6, bottom: 6, leading: 10, trailing: 10)
        let items = fixture(ideas: 2, projects: 1)
        let placement = CanvasLayoutEngine.scatter(items, geometry: geometry, seed: 41)
        let orbit = try XCTUnwrap(placement.orbit)
        let id = items[0].id
        let path = try (0...240).map { try XCTUnwrap(orbit.center(of: id, at: Double($0) / 10)) }
        XCTAssertEqual(path.first, path.last)
        let bounds = geometry.usableBounds
        XCTAssertGreaterThan(path.map(\.x).max()! - path.map(\.x).min()!, bounds.width * 0.45)
        XCTAssertGreaterThan(path.map(\.y).max()! - path.map(\.y).min()!, bounds.height * 0.60)
        for tick in 0..<240 {
            let time = Double(tick) / 10
            let envelopes = try items.map { item in
                CanvasLayoutEngine.breathingFrame(CanvasLayoutEngine.centered(item.size,
                    at: try XCTUnwrap(orbit.center(of: item.id, at: time))))
            }
            for (index, frame) in envelopes.enumerated() {
                XCTAssertTrue(bounds.contains(frame))
                XCTAssertFalse(envelopes.dropFirst(index + 1).contains(where: frame.intersects))
            }
        }
    }

    /// 窗口和遮挡变化只纠正需要移动的节点。
    func testResizeAndActiveDivisionKeepLegalNodesAndStableIDs() {
        let start = CanvasGeometry(size: CGSize(width: 393, height: 540))
        let items = fixture(ideas: 5, projects: 2)
        let previous = CanvasLayoutEngine.scatter(items, geometry: start, seed: 7)
        XCTAssertEqual(CanvasLayoutEngine.reflow(items, geometry: start, previous: previous), previous)
        let leadingIsland = CGRect(x: 0, y: 40, width: 74, height: 65)
        let fold = CGRect(x: 28, y: 215, width: 332, height: 22)
        let next = CanvasGeometry(size: CGSize(width: 360, height: 465),
                                  exclusions: [leadingIsland, fold], top: 16, bottom: 12, leading: 33, trailing: 18)
        let moved = CanvasLayoutEngine.reflow(items, geometry: next, previous: previous)
        check(moved, items: items, geometry: next)
        XCTAssertEqual(moved, CanvasLayoutEngine.reflow(items, geometry: next, previous: moved))
        XCTAssertGreaterThan(moved.frames.keys.filter { moved.frames[$0] == previous.frames[$0] }.count, 0)
    }

    /// 空画布及同类记录依旧使用相同的单屏约束。
    func testEmptyAndSingleKindLayouts() {
        let geometry = CanvasGeometry(size: CGSize(width: 320, height: 380))
        for counts in [(0, 0), (0, 3), (5, 0)] {
            let items = fixture(ideas: counts.0, projects: counts.1)
            let placement = CanvasLayoutEngine.scatter(items, geometry: geometry, seed: 7)
            check(placement, items: items, geometry: geometry)
            XCTAssertEqual(placement.frames.count, items.count)
        }
    }

    /// 继续加入物件触发紧排，旧外框大小和数据集合保持完整。
    func testDensityTransitionsAndOverpackedVacancies() {
        let geometry = CanvasGeometry(size: CGSize(width: 393, height: 575), top: 6, bottom: 6, leading: 10, trailing: 10)
        let items = fixture(ideas: 19, projects: 0)
        var previous = CanvasPlacement(frames: [:])
        var states: [CanvasDensity] = []
        for count in 1...items.count {
            let visible = Array(items.prefix(count))
            let next = CanvasLayoutEngine.reflow(visible, geometry: geometry, previous: previous, seed: 1)
            check(next, items: visible, geometry: geometry)
            if next.density == .crowded, previous.density == .almostFull {
                for (id, frame) in previous.frames { XCTAssertEqual(next.frames[id], frame) }
            }
            states.append(next.density)
            previous = next
        }
        XCTAssertTrue(states.contains(.almostFull))
        XCTAssertTrue(states.contains(.crowded))
        XCTAssertEqual(states.last, .packed)
        XCTAssertGreaterThan(previous.omittedCount, 0)
        let omitted = items.first { previous.frames[$0.id] == nil }!
        let remaining = Array(items.filter { previous.frames[$0.id] != nil }.prefix(2)) + [omitted]
        let compacted = CanvasLayoutEngine.reflow(remaining, geometry: geometry, previous: previous, seed: 1)
        check(compacted, items: remaining, geometry: geometry)
        XCTAssertEqual(compacted.frames.count, remaining.count)
        XCTAssertNotNil(compacted.frames[omitted.id])
    }

    /// 捕获只选通过外形细查的候选，当前目标的退出边距较宽。
    func testDropTargetAndHysteresis() {
        let id = UUID()
        let frames = [id: CGRect(x: 50, y: 50, width: 100, height: 100)]
        XCTAssertEqual(CanvasLayoutEngine.target(at: CGPoint(x: 150, y: 100), projects: [id], frames: frames), id)
        XCTAssertNil(CanvasLayoutEngine.target(at: CGPoint(x: 168, y: 100), projects: [id], frames: frames))
        XCTAssertEqual(CanvasLayoutEngine.target(at: CGPoint(x: 168, y: 100), projects: [id], frames: frames, current: id), id)
        XCTAssertNil(CanvasLayoutEngine.target(at: CGPoint(x: 180, y: 100), projects: [id], frames: frames, current: id))
        XCTAssertNil(CanvasLayoutEngine.target(at: CGPoint(x: 53, y: 52), projects: [id], frames: frames) { _, _, _ in false })
    }

    /// 手指靠近时邻件可让位，但目标仍固定，邻件也不被推入禁区。
    func testDragYieldsLocallyAndRespectsProjectAndObstacles() {
        let items = fixture(ideas: 2, projects: 1)
        let dragged = items[0].id
        let neighbor = items[1].id
        let project = items[2].id
        let geometry = CanvasGeometry(size: CGSize(width: 350, height: 300), exclusions: [CGRect(x: 150, y: 185, width: 60, height: 20)])
        let frames = [dragged: CGRect(x: 50, y: 60, width: 50, height: 50),
                      neighbor: CGRect(x: 130, y: 60, width: 50, height: 50),
                      project: CGRect(x: 200, y: 60, width: 50, height: 50)]
        let yielded = CanvasLayoutEngine.yieldFrames(frames, dragged: dragged, at: CGPoint(x: 118, y: 85),
            scale: 1.03, target: project, order: items.map(\.id), geometry: geometry)
        XCTAssertGreaterThan(yielded[neighbor]!.midX, frames[neighbor]!.midX)
        XCTAssertEqual(yielded[project], frames[project])
        XCTAssertFalse(yielded[neighbor]!.intersects(yielded[project]!))
    }

    /// 使用可复现的尺寸和 ID 覆盖所有外形。
    private func fixture(ideas: Int, projects: Int) -> [CanvasItem] {
        (0..<(ideas + projects)).map { index in
            let id = UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", index))!
            let styles = CanvasShapeKind.allCases
            let grades = CanvasSizeGrade.allCases
            let style = index < ideas ? styles[index % styles.count] : .circle
            let size = style.bounds(for: grades[index % grades.count])
            return CanvasItem(id: id, size: size, isProject: index >= ideas)
        }
    }

    /// 全量输入仍可由 ID 追溯，屏内框保留原尺寸、漂移和呼吸的空间。
    private func check(_ placement: CanvasPlacement, items: [CanvasItem], geometry: CanvasGeometry,
                       file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(placement.itemCount, items.count, file: file, line: line)
        let sizes = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.size) })
        var envelopes: [CGRect] = []
        for (id, frame) in placement.frames {
            XCTAssertEqual(frame.size, sizes[id], file: file, line: line)
            let radius = placement.driftRadii[id, default: 0]
            let envelope = CanvasLayoutEngine.breathingFrame(frame, spacing: radius)
            XCTAssertTrue(geometry.usableBounds.contains(envelope), file: file, line: line)
            XCTAssertFalse(geometry.exclusions.contains(where: envelope.intersects), file: file, line: line)
            XCTAssertFalse(envelopes.contains(where: envelope.intersects), file: file, line: line)
            envelopes.append(envelope)
        }
    }
}

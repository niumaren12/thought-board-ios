import CoreGraphics
import Foundation

struct CanvasItem: Equatable, Sendable {
    let id: UUID
    let size: CGSize
    var isProject = false
}

struct CanvasGeometry: Equatable, Sendable {
    let size: CGSize
    var exclusions: [CGRect] = []
    var top: CGFloat = 16
    var bottom: CGFloat = 16
    var leading: CGFloat = 22
    var trailing: CGFloat = 22

    /// 将当前画布的四边安全区域换算成同一坐标系。
    var usableBounds: CGRect {
        CGRect(x: leading, y: top, width: max(0, size.width - leading - trailing),
               height: max(0, size.height - top - bottom))
    }
}

enum CanvasDensity: Equatable, Sendable {
    case sparse, almostFull, crowded, packed
}

struct CanvasPlacement: Equatable, Sendable {
    var frames: [UUID: CGRect]
    var density: CanvasDensity = .sparse
    var itemCount = 0
    var orbit: CanvasOrbit?
    var driftRadii: [UUID: CGFloat] = [:]

    var omittedCount: Int { itemCount - frames.count }

    /// 只在当前已求解的路径或安全的局部位移范围内移动。
    func center(of id: UUID, frame: CGRect, motion: CanvasMotion?, at seconds: TimeInterval) -> CGPoint {
        if let point = orbit?.center(of: id, at: seconds) { return point }
        let offset = motion?.offset(at: seconds, radius: driftRadii[id, default: 0]) ?? .zero
        return CGPoint(x: frame.midX + offset.x, y: frame.midY + offset.y)
    }
}

enum CanvasSizeGrade: Int, CaseIterable, Sendable {
    case small, medium, large
}

enum CanvasShapeKind: CaseIterable, Sendable {
    case oval, roundedRectangle, roundedTriangle, capsule, circle, roundedSquare, roundedHexagon, drop

    /// 各外形的三个基础尺寸，文字在外形内部排版。
    func bounds(for grade: CanvasSizeGrade) -> CGSize {
        let dimensions: [(CGFloat, CGFloat)] = switch self {
        case .oval: [(94, 58), (126, 68), (156, 74)]
        case .roundedRectangle: [(102, 54), (128, 68), (150, 84)]
        case .roundedTriangle: [(94, 87), (109, 99), (126, 115)]
        case .capsule: [(114, 50), (132, 58), (151, 66)]
        case .circle: [(88, 88), (100, 100), (113, 113)]
        case .roundedSquare: [(88, 88), (104, 104), (116, 116)]
        case .roundedHexagon: [(92, 80), (106, 94), (124, 106)]
        case .drop: [(78, 104), (108, 136), (116, 147)]
        }
        let (width, height) = dimensions[grade.rawValue]
        return CGSize(width: width, height: height)
    }
}

struct CanvasAppearance: Equatable, Sendable {
    let kind: CanvasShapeKind
    let grade: CanvasSizeGrade

    /// 念头和项目按同一规则抽取外形和尺寸，正文、名称与计数均不参与。
    init(id: UUID, seed: UInt64) {
        var random = LayoutRandom(id: id, seed: seed)
        let kinds = CanvasShapeKind.allCases
        let grades = CanvasSizeGrade.allCases
        kind = kinds[Int(random.next() % UInt64(kinds.count))]
        grade = grades[Int(random.next() % UInt64(grades.count))]
    }
}

struct CanvasMotion {
    private let breathPhase: Double
    private let axisPhase: Double
    private let direction: Double
    private let amplitude: CGFloat

    /// 稳定的节点种子给每件物品独立分配相位与呼吸振幅。
    init(id: UUID, seed: UInt64) {
        var random = LayoutRandom(id: id, seed: seed ^ 0xD134_2543_DE82_EF95)
        breathPhase = Double(random.fraction()) * 2 * .pi
        axisPhase = Double(random.fraction()) * 2 * .pi
        direction = Double(random.fraction()) * 2 * .pi
        amplitude = [0.10, 0.12, 0.14][Int(random.next() % 3)]
    }

    /// 正弦在最大和最小处平缓换向，每 8 秒起伏一次。
    func scale(at seconds: TimeInterval) -> CGFloat { 1 + amplitude * sin(seconds * .pi / 4 + breathPhase) }

    /// 局部行程从锚点出发，使用同一 24 秒时间尺度。
    func offset(at seconds: TimeInterval, radius: CGFloat) -> CGPoint {
        let travel = radius * (sin(seconds * .pi / 12 + axisPhase) - sin(axisPhase)) / 2
        return CGPoint(x: travel * cos(direction), y: travel * sin(direction))
    }
}

struct CanvasOrbit: Equatable, Sendable {
    let bounds: CGRect
    let phases: [UUID: TimeInterval]
    let flipX: Bool
    let flipY: Bool
    var referenceCurve = true

    /// 平移环上相位，使后续布局从画面最后显示的位置起步。
    func advanced(by seconds: TimeInterval) -> Self {
        CanvasOrbit(bounds: bounds, phases: phases.mapValues { $0 + seconds }, flipX: flipX, flipY: flipY,
                    referenceCurve: referenceCurve)
    }

    /// 参照半速预览的三段贝塞尔路径，将归一化中心映射到当前可用区域。
    func center(of id: UUID, at seconds: TimeInterval) -> CGPoint? {
        guard let phase = phases[id] else { return nil }
        let leg = ((seconds + phase).truncatingRemainder(dividingBy: 24) + 24)
            .truncatingRemainder(dividingBy: 24) / 8
        let p: CGPoint
        if referenceCurve {
            let t = leg - floor(leg)
            let eased = t * 0.85 + t * t * (3 - 2 * t) * 0.15
            let segment = Self.legs[Int(leg)]
            p = CGPoint(x: Self.cubic(segment.0.x, segment.1.x, segment.2.x, segment.3.x, eased),
                        y: Self.cubic(segment.0.y, segment.1.y, segment.2.y, segment.3.y, eased))
        } else {
            // 较宽物件改走四周，为两个相邻阶段让出更多横向间距。
            let seconds = leg * 8
            let before = Self.perimeter(at: seconds - 0.12)
            let after = Self.perimeter(at: seconds + 0.12)
            p = CGPoint(x: (before.x + after.x) / 2, y: (before.y + after.y) / 2)
        }
        return CGPoint(x: bounds.minX + (flipX ? 1 - p.x : p.x) * bounds.width,
                       y: bounds.minY + (flipY ? 1 - p.y : p.y) * bounds.height)
    }

    private static let legs: [(CGPoint, CGPoint, CGPoint, CGPoint)] = [
        (.init(x: 0.04, y: 0.03), .init(x: 0.94, y: 0.02), .init(x: 0.99, y: 0.34), .init(x: 0.96, y: 0.97)),
        (.init(x: 0.96, y: 0.97), .init(x: 0.69, y: 1.00), .init(x: 0.26, y: 1.00), .init(x: 0.09, y: 0.65)),
        (.init(x: 0.09, y: 0.65), .init(x: 0, y: 0.42), .init(x: 0, y: 0.19), .init(x: 0.04, y: 0.03))
    ]

    /// 宽物件的安全环沿两长边和两短边走，边本身也略微弯曲。
    private static func perimeter(at seconds: TimeInterval) -> CGPoint {
        let time = (seconds + 24).truncatingRemainder(dividingBy: 24)
        switch time {
        case ..<4:
            let t = time / 4
            return CGPoint(x: t, y: 0.035 * sin(t * .pi))
        case ..<12:
            let t = (time - 4) / 8
            return CGPoint(x: 1 - 0.02 * sin(t * .pi), y: t)
        case ..<16:
            let t = (time - 12) / 4
            return CGPoint(x: 1 - t, y: 1 - 0.015 * sin(t * .pi))
        default:
            let t = (time - 16) / 8
            return CGPoint(x: 0.02 * sin(t * .pi), y: 1 - t)
        }
    }

    /// 计算贝塞尔曲线的单个坐标分量。
    private static func cubic(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat, _ t: CGFloat) -> CGFloat {
        let u = 1 - t
        return a * u * u * u + 3 * b * u * u * t + 3 * c * u * t * t + d * t * t * t
    }
}

enum CanvasLayoutEngine {
    static let maximumScale: CGFloat = 1.14
    static let maximumDrift: CGFloat = 18
    private static let comfortableSpacing: CGFloat = 4
    private static let packedSpacing: CGFloat = 1.5

    /// 冷启动只在实际视口内散落。超出容量的记录仍可从菜单查看。
    static func scatter(_ items: [CanvasItem], geometry: CanvasGeometry, seed: UInt64) -> CanvasPlacement {
        let bounds = geometry.usableBounds
        if let path = orbit(for: items, geometry: geometry, seed: seed) {
            let frames = Dictionary(uniqueKeysWithValues: items.compactMap { item in
                path.center(of: item.id, at: 0).map { (item.id, centered(item.size, at: $0)) }
            })
            return CanvasPlacement(frames: frames, itemCount: items.count, orbit: path)
        }
        var best: [UUID: CGRect] = [:]
        for packed in [false, true] {
            let spacing = packed ? packedSpacing : comfortableSpacing
            let requiredArea = items.reduce(CGFloat.zero) { area, item in
                let envelope = breathingFrame(centered(item.size, at: .zero), spacing: spacing)
                return area + envelope.width * envelope.height
            }
            guard requiredArea <= bounds.width * bounds.height else { continue }
            for attempt in 0..<6 where !Task.isCancelled {
                var random = LayoutRandom(state: seed &+ (UInt64(attempt) &* 0xD134_2543_DE82_EF95))
                let order = items.map { ($0, random.next()) }.sorted { lhs, rhs in
                    let left = lhs.0.size.width * lhs.0.size.height
                    let right = rhs.0.size.width * rhs.0.size.height
                    return left == right ? lhs.1 < rhs.1 : left > right
                }.map(\.0)
                let frames = place(order, geometry: geometry, spacing: spacing, seed: random.next(), stopOnFailure: true)
                if frames.count == items.count {
                    return finish(frames, items: items, geometry: geometry, packed: packed)
                }
                if frames.count > best.count { best = frames }
            }
        }
        let priority = items.first(where: \.isProject).map { first in
            [first] + items.filter { $0.id != first.id }
        } ?? items
        let filled = place(priority, geometry: geometry, spacing: packedSpacing, preserving: best, seed: seed)
        let prioritized = place(priority, geometry: geometry, spacing: packedSpacing, seed: seed)
        // 超量时优先保证项目入口仍能参与归类，再比较装入的对象数量。
        let includesProject = items.contains { $0.isProject && filled[$0.id] != nil }
        let usePrioritized = prioritized.count > filled.count
            || (!includesProject && items.contains { $0.isProject && prioritized[$0.id] != nil })
        return finish(usePrioritized ? prioritized : filled, items: items, geometry: geometry, packed: true)
    }

    /// 保留旧节点的合法坐标，仅为新增、越界或遇到遮挡的节点补找空位。
    static func reflow(_ items: [CanvasItem], geometry: CanvasGeometry, previous: CanvasPlacement,
                       seed: UInt64 = 0) -> CanvasPlacement {
        if previous.frames.isEmpty, (1...3).contains(items.count) {
            return scatter(items, geometry: geometry, seed: seed)
        }
        if let previousOrbit = previous.orbit, let path = orbit(for: items, geometry: geometry, preserving: previousOrbit) {
            return CanvasPlacement(frames: Dictionary(uniqueKeysWithValues: items.compactMap { item in
                path.center(of: item.id, at: 0).map { (item.id, centered(item.size, at: $0)) }
            }), itemCount: items.count, orbit: path)
        }
        let grew = items.count > previous.itemCount
        let remainsPacked = previous.density == .packed && items.count >= previous.itemCount
        let shouldPack = remainsPacked || (previous.density == .crowded && grew)
        if !shouldPack {
            let comfortable = place(items, geometry: geometry, spacing: comfortableSpacing,
                                    preserving: previous.frames, seed: seed)
            if comfortable.count == items.count {
                return finish(comfortable, items: items, geometry: geometry, packed: false)
            }
        }
        var packed = place(items, geometry: geometry, spacing: packedSpacing, preserving: previous.frames, seed: seed)
        if grew, packed.count < items.count {
            let priority = items.filter(\.isProject) + items.filter { !$0.isProject }
            let byArea = priority.sorted { $0.size.width * $0.size.height > $1.size.width * $1.size.height }
            let layouts = [priority, byArea, items.filter { previous.frames[$0.id] == nil } + priority.filter {
                previous.frames[$0.id] != nil
            }]
            let placedProject = items.contains { $0.isProject && packed[$0.id] != nil }
            var bestDistance: CGFloat = .infinity
            let preservedCount = packed.count
            for order in layouts where !Task.isCancelled {
                let candidate = place(order, geometry: geometry, spacing: packedSpacing, seed: seed)
                guard candidate.count > preservedCount,
                      !placedProject || items.contains(where: { $0.isProject && candidate[$0.id] != nil }) else { continue }
                let distance = candidate.reduce(CGFloat.zero) { total, entry in
                    guard let old = previous.frames[entry.key] else { return total }
                    return total + hypot(entry.value.midX - old.midX, entry.value.midY - old.midY)
                }
                if candidate.count > packed.count || candidate.count == packed.count && distance < bestDistance {
                    packed = candidate
                    bestDistance = distance
                }
            }
        }
        return finish(packed, items: items, geometry: geometry, packed: true)
    }

    /// 优先保留旧框，再为需要放置的节点找最近处或种子决定的空位。
    private static func place(_ items: [CanvasItem], geometry: CanvasGeometry, spacing: CGFloat,
                              preserving old: [UUID: CGRect] = [:], seed: UInt64,
                              stopOnFailure: Bool = false) -> [UUID: CGRect] {
        var frames: [UUID: CGRect] = [:]
        for item in items {
            guard let frame = old[item.id], item.size == frame.size,
                  canPlace(frame, geometry: geometry, around: frames.values, spacing: spacing) else { continue }
            frames[item.id] = frame
        }
        var exhaustedSizes: [CGSize] = []
        for item in items where frames[item.id] == nil {
            if Task.isCancelled { break }
            guard !exhaustedSizes.contains(item.size) else { continue }
            var random = LayoutRandom(id: item.id, seed: seed)
            if let point = old[item.id].map(center),
               let near = closestFrame(for: item.size, near: point, geometry: geometry, frames: frames, spacing: spacing) {
                frames[item.id] = near
            } else if let frame = sampleFrame(size: item.size, geometry: geometry, around: frames.values,
                                             spacing: spacing, random: &random)
                ?? edgeFrame(size: item.size, geometry: geometry, around: frames.values, spacing: spacing) {
                frames[item.id] = frame
            } else {
                if stopOnFailure { break }
                exhaustedSizes.append(item.size)
            }
        }
        return frames
    }

    /// 用真实占地与小档物件的空位区分普通问候、已挤和紧排。
    private static func finish(_ frames: [UUID: CGRect], items: [CanvasItem], geometry: CanvasGeometry,
                               packed: Bool) -> CanvasPlacement {
        let bounds = geometry.usableBounds
        let area = bounds.width * bounds.height
        let used = frames.values.reduce(CGFloat.zero) { $0 + $1.width * $1.height }
        let largestGrades = [CanvasShapeKind.oval.bounds(for: .large), CanvasShapeKind.drop.bounds(for: .large)]
        let hasRoomForLargeGrade = largestGrades.allSatisfy { size in
            edgeFrame(size: size, geometry: geometry, around: frames.values, spacing: comfortableSpacing) != nil
        }
        let crowded = used > area * 0.54 || !hasRoomForLargeGrade
        let density: CanvasDensity = packed ? .packed : (items.count <= 3 ? .sparse : (crowded ? .crowded : .almostFull))
        let radii = density == .sparse || density == .almostFull ? driftRadii(frames, geometry: geometry) : [:]
        return CanvasPlacement(frames: frames, density: density, itemCount: items.count, driftRadii: radii)
    }

    /// 给稀疏画布生成共用环，并用带安全余量的时间采样验证整圈。
    private static func orbit(for items: [CanvasItem], geometry: CanvasGeometry, seed: UInt64) -> CanvasOrbit? {
        guard (1...3).contains(items.count), geometry.exclusions.isEmpty else { return nil }
        let bounds = geometry.usableBounds
        let marginX = (items.map(\.size.width).max() ?? 0) * maximumScale / 2 + 3
        let marginY = (items.map(\.size.height).max() ?? 0) * maximumScale / 2 + 3
        guard bounds.width > marginX * 2, bounds.height > marginY * 2 else { return nil }
        var random = LayoutRandom(state: seed)
        let order = items.map { ($0.id, random.next()) }.sorted { $0.1 < $1.1 }
        let start = Double(random.fraction()) * 24
        let phases = Dictionary(uniqueKeysWithValues: order.enumerated().map { index, item in
            (item.0, start + Double(index) * 8)
        })
        var orbit = CanvasOrbit(bounds: bounds.insetBy(dx: marginX, dy: marginY), phases: phases,
                                flipX: random.next().isMultiple(of: 2), flipY: random.next().isMultiple(of: 2))
        if validate(orbit, items: items, geometry: geometry) { return orbit }
        orbit.referenceCurve = false
        return validate(orbit, items: items, geometry: geometry) ? orbit : nil
    }

    /// 增减物件时尝试沿用原环及同一时刻的相位，剩余物件无需跳位。
    private static func orbit(for items: [CanvasItem], geometry: CanvasGeometry, preserving old: CanvasOrbit) -> CanvasOrbit? {
        guard (1...3).contains(items.count), geometry.exclusions.isEmpty,
              let start = old.phases.values.min() else { return nil }
        var phases = old.phases.filter { id, _ in items.contains { $0.id == id } }
        var vacancies = (0..<3).map { start + Double($0) * 8 }.filter { candidate in
            !phases.values.contains { abs(($0 - candidate).truncatingRemainder(dividingBy: 24)) < 0.01 }
        }
        for item in items where phases[item.id] == nil {
            guard !vacancies.isEmpty else { return nil }
            phases[item.id] = vacancies.removeFirst()
        }
        let orbit = CanvasOrbit(bounds: old.bounds, phases: phases, flipX: old.flipX, flipY: old.flipY,
                                referenceCurve: old.referenceCurve)
        return validate(orbit, items: items, geometry: geometry) ? orbit : nil
    }

    /// 最大呼吸包围盒与采样间的速度上界共同约束路径，覆盖整个运动周期。
    private static func validate(_ orbit: CanvasOrbit, items: [CanvasItem], geometry: CanvasGeometry) -> Bool {
        let step = 1.0 / 60
        let travel = max(orbit.bounds.width, orbit.bounds.height) * 3.3 / 8 * step / 2
        for tick in 0..<1440 {
            if Task.isCancelled { return false }
            var envelopes: [CGRect] = []
            for item in items {
                guard let point = orbit.center(of: item.id, at: Double(tick) * step) else { return false }
                let envelope = breathingFrame(centered(item.size, at: point), spacing: travel + 0.5)
                guard geometry.usableBounds.contains(envelope),
                      !envelopes.contains(where: envelope.intersects) else { return false }
                envelopes.append(envelope)
            }
        }
        return true
    }

    /// 分给两件邻物各不足一半的轴向空隙，保证局部漂移时仍留缝。
    private static func driftRadii(_ frames: [UUID: CGRect], geometry: CanvasGeometry) -> [UUID: CGFloat] {
        let bounds = geometry.usableBounds
        return frames.mapValues { frame in
            let envelope = breathingFrame(frame)
            let edge = min(envelope.minX - bounds.minX, bounds.maxX - envelope.maxX,
                           envelope.minY - bounds.minY, bounds.maxY - envelope.maxY)
            let neighbors = frames.values.lazy.filter { $0 != frame }.map { separation(envelope, breathingFrame($0)) / 2 }
            let obstacles = geometry.exclusions.lazy.map { separation(envelope, $0) }
            return max(0, min(maximumDrift, edge - 1, (neighbors.min() ?? .infinity) - 1,
                              (obstacles.min() ?? .infinity) - 1))
        }
    }

    /// 分离两框的水平或竖直间隙，取足以保持分离的较大值。
    private static func separation(_ first: CGRect, _ second: CGRect) -> CGFloat {
        max(first.minX - second.maxX, second.minX - first.maxX,
            first.minY - second.maxY, second.minY - first.maxY)
    }

    /// 松手后最近的合法位置继续保留当前外框尺寸。
    static func move(_ id: UUID, to point: CGPoint, geometry: CanvasGeometry,
                     placement: CanvasPlacement) -> CanvasPlacement? {
        guard let existing = placement.frames[id] else { return nil }
        var result = placement
        result.frames.removeValue(forKey: id)
        let spacing = result.density == .packed ? packedSpacing : comfortableSpacing
        guard let frame = closestFrame(for: existing.size, near: point, geometry: geometry,
                                       frames: result.frames, spacing: spacing, radius: 56) else { return nil }
        result.frames[id] = frame
        result.orbit = nil
        result.driftRadii = result.density == .almostFull || result.density == .sparse
            ? driftRadii(result.frames, geometry: geometry) : [:]
        return result
    }

    /// 使用实际的显示框筛选候选，轮廓细查由画布调用同一条绘图路径。
    static func target(at point: CGPoint, projects: [UUID], frames: [UUID: CGRect], current: UUID? = nil,
                       contains: (UUID, CGRect, CGFloat) -> Bool = { _, _, _ in true }) -> UUID? {
        projects.compactMap { id -> (UUID, CGFloat)? in
            guard let frame = frames[id] else { return nil }
            let margin: CGFloat = id == current ? 22 : 10
            guard frame.insetBy(dx: -margin, dy: -margin).contains(point), contains(id, frame, margin) else { return nil }
            let distance = hypot((frame.midX - point.x) / (frame.width / 2 + margin),
                                 (frame.midY - point.y) / (frame.height / 2 + margin))
            return (id, distance)
        }.min { $0.1 < $1.1 }?.0
    }

    /// 只把邻件推开一小段，并拒绝任何与其他物件或边界冲突的让位。
    static func yieldFrames(_ frozen: [UUID: CGRect], dragged: UUID, at point: CGPoint, scale: CGFloat,
                            target: UUID?, order: [UUID], geometry: CanvasGeometry) -> [UUID: CGRect] {
        guard let frame = frozen[dragged] else { return frozen }
        let carried = centered(CGSize(width: frame.width * scale, height: frame.height * scale), at: point)
        var frames = frozen
        for id in order where id != dragged && id != target {
            guard let neighbor = frozen[id], carried.insetBy(dx: -12, dy: -12).intersects(neighbor) else { continue }
            let dx = neighbor.midX - point.x
            let dy = neighbor.midY - point.y
            let distance = hypot(dx, dy)
            guard distance > 0 else { continue }
            let range = max(carried.width, carried.height) / 2 + max(neighbor.width, neighbor.height) / 2 + 12
            let shift = min(16, max(0, (range - distance) * 0.45))
            let others = frames.filter { $0.key != id && $0.key != dragged }.values
            for fraction: CGFloat in [1, 0.5] {
                let displaced = neighbor.offsetBy(dx: dx / distance * shift * fraction, dy: dy / distance * shift * fraction)
                guard geometry.usableBounds.contains(displaced), !geometry.exclusions.contains(where: displaced.intersects),
                      !others.contains(where: displaced.intersects) else { continue }
                frames[id] = displaced
                break
            }
        }
        return frames
    }

    /// 同一档物件最多尝试四百个随机位置。
    private static func sampleFrame(size: CGSize, geometry: CanvasGeometry, around others: Dictionary<UUID, CGRect>.Values,
                                    spacing: CGFloat, random: inout LayoutRandom) -> CGRect? {
        let envelope = breathingFrame(centered(size, at: .zero))
        let centers = geometry.usableBounds.insetBy(dx: envelope.width / 2, dy: envelope.height / 2)
        guard !centers.isNull, centers.width >= 0, centers.height >= 0 else { return nil }
        for _ in 0..<400 {
            let center = CGPoint(x: centers.minX + centers.width * random.fraction(),
                                 y: centers.minY + centers.height * random.fraction())
            let frame = centered(size, at: center)
            if canPlace(frame, geometry: geometry, around: others, spacing: spacing) { return frame }
        }
        return nil
    }

    /// 密集时用障碍的边界交点查找随机采样容易错过的窄空位。
    private static func edgeFrame(size: CGSize, geometry: CanvasGeometry, around others: Dictionary<UUID, CGRect>.Values,
                                  spacing: CGFloat) -> CGRect? {
        let envelope = breathingFrame(centered(size, at: .zero))
        let bounds = geometry.usableBounds.insetBy(dx: envelope.width / 2, dy: envelope.height / 2)
        guard !bounds.isNull, bounds.width >= 0, bounds.height >= 0 else { return nil }
        let blocked = geometry.exclusions.map { $0.insetBy(dx: -envelope.width / 2, dy: -envelope.height / 2) }
            + others.map { breathingFrame($0, spacing: spacing * 2)
                .insetBy(dx: -envelope.width / 2, dy: -envelope.height / 2) }
        let xs = [bounds.midX, bounds.minX + 0.01, bounds.maxX - 0.01]
            + blocked.flatMap { [$0.minX - 0.01, $0.maxX + 0.01] }
        let ys = [bounds.midY, bounds.minY + 0.01, bounds.maxY - 0.01]
            + blocked.flatMap { [$0.minY - 0.01, $0.maxY + 0.01] }
        for x in xs.sorted() where x >= bounds.minX && x <= bounds.maxX {
            for y in ys.sorted() where y >= bounds.minY && y <= bounds.maxY {
                let frame = centered(size, at: CGPoint(x: x, y: y))
                if canPlace(frame, geometry: geometry, around: others, spacing: spacing) { return frame }
            }
        }
        return nil
    }

    /// 先尝试夹入可用范围后的原位置，再向外逐圈寻找空位。
    private static func closestFrame(for size: CGSize, near point: CGPoint, geometry: CanvasGeometry,
                                     frames: [UUID: CGRect], spacing: CGFloat, radius: CGFloat = 144) -> CGRect? {
        let envelope = breathingFrame(centered(size, at: .zero))
        let range = geometry.usableBounds.insetBy(dx: envelope.width / 2, dy: envelope.height / 2)
        guard !range.isNull, range.width >= 0, range.height >= 0 else { return nil }
        let point = CGPoint(x: min(max(point.x, range.minX), range.maxX), y: min(max(point.y, range.minY), range.maxY))
        let original = centered(size, at: point)
        if canPlace(original, geometry: geometry, around: frames.values, spacing: spacing) { return original }
        for step in stride(from: CGFloat(8), through: radius, by: 8) {
            for direction in 0..<12 {
                let angle = CGFloat(direction) * .pi / 6
                let nearby = CGPoint(x: point.x + step * cos(angle), y: point.y + step * sin(angle))
                let trial = centered(size, at: nearby)
                if canPlace(trial, geometry: geometry, around: frames.values, spacing: spacing) { return trial }
            }
        }
        return nil
    }

    /// 任何密度均为最大呼吸尺寸、描边及邻件间距留足空间。
    private static func canPlace(_ frame: CGRect, geometry: CanvasGeometry, around others: Dictionary<UUID, CGRect>.Values,
                                 spacing: CGFloat) -> Bool {
        let envelope = breathingFrame(frame)
        guard geometry.usableBounds.contains(envelope), !geometry.exclusions.contains(where: envelope.intersects) else { return false }
        let padded = envelope.insetBy(dx: -spacing, dy: -spacing)
        return !others.contains { padded.intersects(breathingFrame($0, spacing: spacing)) }
    }

    /// 返回呼吸峰值的包围盒，同时计入 1pt 描边。
    static func breathingFrame(_ frame: CGRect, spacing: CGFloat = 0) -> CGRect {
        frame.insetBy(dx: -(frame.width * (maximumScale - 1) / 2 + 0.6 + spacing),
                      dy: -(frame.height * (maximumScale - 1) / 2 + 0.6 + spacing))
    }

    /// 读取框的中心点，便于复用原位置。
    private static func center(_ frame: CGRect) -> CGPoint { CGPoint(x: frame.midX, y: frame.midY) }

    /// 按指定中心和外框尺寸构造布局矩形。
    static func centered(_ size: CGSize, at point: CGPoint) -> CGRect {
        CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height)
    }
}

private struct LayoutRandom {
    var state: UInt64

    /// 可直接用会话种子初始化整轮排布。
    init(state: UInt64) { self.state = state }

    /// 用 UUID 的全部字节稳定派生单个节点的随机序列。
    init(id: UUID, seed: UInt64) {
        var bytes = id.uuid
        state = withUnsafeBytes(of: &bytes) { bytes in
            bytes.reduce(seed) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 }
        }
    }

    /// 分布可重现，测试无需依赖平台随机数源。
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }

    mutating func fraction() -> CGFloat { CGFloat(Double(next() >> 11) / 9_007_199_254_740_992) }
}

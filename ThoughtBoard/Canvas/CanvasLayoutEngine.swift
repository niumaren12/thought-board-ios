import Foundation

struct CanvasItem: Equatable, Sendable {
    let id: UUID
    let size: CGSize
}

struct CanvasGeometry: Equatable, Sendable {
    let size: CGSize
    var exclusions: [CGRect] = []
    var top: CGFloat = 12
    var bottom: CGFloat = 12
    var leading: CGFloat = 22
    var trailing: CGFloat = 22

    /// 滚动后将视口提供的遮挡矩形换算成内容坐标。
    func translatedIntoContent(scrollY: CGFloat) -> Self {
        guard !exclusions.isEmpty, scrollY != 0 else { return self }
        var geometry = self
        geometry.exclusions = exclusions.map { $0.offsetBy(dx: 0, dy: scrollY) }
        return geometry
    }

    /// 在同一画布坐标系内收拢有效安全区，并给漂移留出边界。
    func usableBounds(height: CGFloat) -> CGRect {
        CGRect(x: leading, y: top, width: max(1, size.width - leading - trailing),
               height: max(1, height - top - bottom))
    }
}

struct CanvasPlacement: Equatable, Sendable {
    var frames: [UUID: CGRect]
    var height: CGFloat
}

enum CanvasLayoutEngine {
    // 半边间距 6pt 加最大漂移 6pt。
    static let clearance: CGFloat = 12
    static let drift: CGFloat = 6

    /// 仅在冷启动或手动散落时生成对整组节点的新布局。
    static func scatter(_ items: [CanvasItem], geometry: CanvasGeometry, seed: UInt64) -> CanvasPlacement {
        let bounds = geometry.usableBounds(height: geometry.size.height)
        let floorHeight = items.reduce(CGFloat.zero) { total, item in
            let size = sizeFitting(item.size, bounds: bounds)
            return total + (size.width + clearance * 2) * (size.height + clearance * 2)
        } / bounds.width
        var height = max(geometry.size.height, floorHeight * 1.12 + geometry.top + geometry.bottom)
        for expansion in 0..<4 {
            for attempt in 0..<12 {
                if Task.isCancelled { return CanvasPlacement(frames: [:], height: height) }
                let attemptSeed = seed &+ (UInt64(expansion * 12 + attempt) &* 0xD134_2543_DE82_EF95)
                if let placed = sample(items, geometry: geometry, height: height, seed: attemptSeed) {
                    return placed
                }
            }
            height *= 1.25
        }
        // 密集场景继续扩展画布，确保每条记录都可见、可操作。
        return reflow(items, geometry: geometry, previous: .init(frames: [:], height: height))
    }

    /// 尺寸变化时优先保留合法节点，再就近挪动遮挡或越界的节点。
    static func reflow(_ items: [CanvasItem], geometry: CanvasGeometry, previous: CanvasPlacement,
                       preferredY: CGFloat = 0) -> CanvasPlacement {
        let viewportHeight = max(geometry.size.height, geometry.top + geometry.bottom + 24)
        var height = max(viewportHeight, previous.height)
        let bounds = geometry.usableBounds(height: height)
        var frames: [UUID: CGRect] = [:]
        var remaining: [CanvasItem] = []
        for item in items {
            let size = sizeFitting(item.size, bounds: bounds)
            if let old = previous.frames[item.id] {
                let candidate = size == old.size ? old : centered(size, at: center(old))
                if canPlace(candidate, within: bounds, excluding: geometry.exclusions, around: frames.values) {
                    frames[item.id] = candidate
                    continue
                }
            }
            remaining.append(.init(id: item.id, size: size))
        }

        for item in remaining {
            if Task.isCancelled { return previous }
            let previousCenter = previous.frames[item.id].map(center)
            let start = previousCenter ?? CGPoint(x: bounds.midX, y: max(bounds.minY + 48, preferredY + 48))
            if let candidate = closestFrame(for: item.size, near: start, geometry: geometry, height: height, frames: frames) {
                frames[item.id] = candidate
                continue
            }
            // 找不到近处空位时，在所有对象与禁止区之后留出一段可滚动空间。
            let lastFrame = frames.values.map(\.maxY).max() ?? geometry.top
            let lastExclusion = geometry.exclusions.map(\.maxY).max() ?? geometry.top
            let top = max(lastFrame + clearance * 2, lastExclusion + drift, geometry.top + drift)
            let candidate = CGRect(x: bounds.midX - item.size.width / 2, y: top,
                                   width: item.size.width, height: item.size.height)
            frames[item.id] = candidate
            height = max(height, candidate.maxY + geometry.bottom + drift)
        }
        // 删除节点后保持本次会话中的滚动锚点。
        return CanvasPlacement(frames: frames, height: height)
    }

    /// 松手时允许留在最近的合法位置。无法避让时交给调用方回到原位。
    static func move(_ id: UUID, to center: CGPoint, geometry: CanvasGeometry,
                     placement: CanvasPlacement) -> CGRect? {
        guard let existing = placement.frames[id] else { return nil }
        var otherFrames = placement.frames
        otherFrames.removeValue(forKey: id)
        return closestFrame(for: existing.size, near: center, geometry: geometry,
                            height: placement.height, frames: otherFrames, radius: 56)
    }

    /// 输入与项目圆同在画布坐标系里，按归一化中心距离选择唯一下落目标。
    static func target(at point: CGPoint, projects: [UUID], frames: [UUID: CGRect],
                       current: UUID? = nil) -> UUID? {
        projects.compactMap { id -> (UUID, CGFloat)? in
            guard let frame = frames[id] else { return nil }
            let radius = min(frame.width, frame.height) / 2 + 10
            let distance = hypot(frame.midX - point.x, frame.midY - point.y)
            return distance <= radius + (id == current ? 12 : 0) ? (id, distance / radius) : nil
        }.min { $0.1 < $1.1 }?.0
    }

    private static func sample(_ items: [CanvasItem], geometry: CanvasGeometry, height: CGFloat,
                               seed: UInt64) -> CanvasPlacement? {
        var random = LayoutRandom(state: seed)
        let bounds = geometry.usableBounds(height: height)
        let order = items.map { item in (item, random.next()) }.sorted { lhs, rhs in
            let left = lhs.0.size.width * lhs.0.size.height
            let right = rhs.0.size.width * rhs.0.size.height
            return left == right ? lhs.1 < rhs.1 : left > right
        }
        var frames: [UUID: CGRect] = [:]
        for (item, _) in order {
            let size = sizeFitting(item.size, bounds: bounds)
            let xRange = bounds.width - size.width - drift * 2
            let yRange = bounds.height - size.height - drift * 2
            guard xRange >= 0, yRange >= 0 else { return nil }
            var found: CGRect?
            for _ in 0..<400 {
                let trial = CGRect(x: bounds.minX + drift + xRange * random.fraction(),
                                   y: bounds.minY + drift + yRange * random.fraction(),
                                   width: size.width, height: size.height)
                if canPlace(trial, within: bounds, excluding: geometry.exclusions, around: frames.values) {
                    found = trial
                    break
                }
            }
            guard let found else { return nil }
            frames[item.id] = found
        }
        return CanvasPlacement(frames: frames, height: height)
    }

    private static func closestFrame(for size: CGSize, near point: CGPoint, geometry: CanvasGeometry,
                                     height: CGFloat, frames: [UUID: CGRect], radius: CGFloat = 200) -> CGRect? {
        let bounds = geometry.usableBounds(height: height)
        let point = CGPoint(
            x: min(max(point.x, bounds.minX + size.width / 2 + drift), bounds.maxX - size.width / 2 - drift),
            y: min(max(point.y, bounds.minY + size.height / 2 + drift), bounds.maxY - size.height / 2 - drift)
        )
        let original = centered(size, at: point)
        if canPlace(original, within: bounds, excluding: geometry.exclusions, around: frames.values) {
            return original
        }
        for step in stride(from: CGFloat(8), through: radius, by: 8) {
            for direction in 0..<12 {
                let angle = CGFloat(direction) * .pi / 6
                let nearby = CGPoint(x: point.x + step * cos(angle), y: point.y + step * sin(angle))
                let trial = centered(size, at: nearby)
                if canPlace(trial, within: bounds, excluding: geometry.exclusions, around: frames.values) {
                    return trial
                }
            }
        }
        return nil
    }

    private static func canPlace(_ frame: CGRect, within bounds: CGRect, excluding obstacles: [CGRect],
                                 around others: Dictionary<UUID, CGRect>.Values) -> Bool {
        let motionFrame = frame.insetBy(dx: -drift, dy: -drift)
        guard bounds.contains(motionFrame), !obstacles.contains(where: motionFrame.intersects) else { return false }
        let padded = frame.insetBy(dx: -clearance, dy: -clearance)
        return !others.contains { padded.intersects($0.insetBy(dx: -clearance, dy: -clearance)) }
    }

    private static func sizeFitting(_ size: CGSize, bounds: CGRect) -> CGSize {
        CGSize(width: min(size.width, max(1, bounds.width - drift * 2)), height: size.height)
    }

    private static func center(_ frame: CGRect) -> CGPoint { CGPoint(x: frame.midX, y: frame.midY) }

    private static func centered(_ size: CGSize, at point: CGPoint) -> CGRect {
        CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height)
    }
}

private struct LayoutRandom {
    var state: UInt64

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

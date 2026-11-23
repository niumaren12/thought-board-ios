import CoreGraphics
import Foundation

struct CanvasItem: Equatable, Sendable {
    let id: UUID
    let size: CGSize
}

struct CanvasGeometry: Equatable, Sendable {
    let size: CGSize
    var exclusions: [CGRect] = []
    var top: CGFloat = 16
    var bottom: CGFloat = 16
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

enum IdeaBubbleSize: Int, CaseIterable, Sendable {
    case five = 5, eight = 8, ten = 10, fifteen = 15

    /// 由会话种子和节点 ID 选形状，编辑文字时沿用原来的尺寸和字数。
    init(id: UUID, seed: UInt64) {
        var random = LayoutRandom(id: id, seed: seed)
        self = Self.allCases[Int(random.next() % UInt64(Self.allCases.count))]
    }

    /// 普通字号下为汉字及尾部省略号保留空间。
    var bounds: CGSize {
        switch self {
        case .five: CGSize(width: 122, height: 48)
        case .eight: CGSize(width: 168, height: 54)
        case .ten: CGSize(width: 134, height: 66)
        case .fifteen: CGSize(width: 178, height: 72)
        }
    }

    /// 普通字号下的小容量气泡用一行，较大的气泡允许折成两行。
    var lines: Int { self == .five || self == .eight ? 1 : 2 }

    /// 画布预览折叠空白。汉字与组合字符均按完整字符截取。
    func preview(_ text: String) -> String {
        var result = ""
        var remaining = rawValue
        var pendingSpace = false
        for character in text {
            if character.isWhitespace {
                pendingSpace = !result.isEmpty
                continue
            }
            guard remaining > 0 else { return result + "…" }
            if pendingSpace { result.append(" ") }
            result.append(character)
            remaining -= 1
            pendingSpace = false
        }
        return result
    }
}

struct CanvasMotion {
    private let phaseX: Double, phaseY: Double
    private let periodX: Double, periodY: Double
    private let amplitudeX: CGFloat, amplitudeY: CGFloat

    /// 从完整节点 ID 派生相位，连续 UUID 也会有各自的运动方向和速度。
    init(id: UUID, seed: UInt64) {
        var random = LayoutRandom(id: id, seed: seed ^ 0xD134_2543_DE82_EF95)
        phaseX = Double(random.fraction()) * 2 * .pi
        phaseY = Double(random.fraction()) * 2 * .pi
        periodX = 52 + Double(random.fraction()) * 34
        periodY = 60 + Double(random.fraction()) * 40
        amplitudeX = 3 + random.fraction() * 2
        amplitudeY = 4 + random.fraction() * 2
    }

    /// 用前台活跃时间求位移，两个方向各有自己的周期。
    func offset(at seconds: TimeInterval) -> CGPoint {
        CGPoint(x: amplitudeX * sin(seconds * 2 * .pi / periodX + phaseX),
                y: amplitudeY * sin(seconds * 2 * .pi / periodY + phaseY))
    }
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
        return reflow(items, geometry: geometry, previous: .init(frames: [:], height: height), seed: seed)
    }

    /// 尺寸变化时优先保留合法节点，再就近挪动遮挡或越界的节点。
    static func reflow(_ items: [CanvasItem], geometry: CanvasGeometry, previous: CanvasPlacement,
                       preferredY: CGFloat = 0, seed: UInt64 = 0) -> CanvasPlacement {
        let viewportHeight = max(geometry.size.height, geometry.top + geometry.bottom + 24)
        var height = max(viewportHeight, previous.height)
        let bounds = geometry.usableBounds(height: height)
        var frames: [UUID: CGRect] = [:]
        var remaining: [CanvasItem] = []
        for item in items {
            let size = sizeFitting(item.size, bounds: bounds)
            if let old = previous.frames[item.id], size == old.size,
               canPlace(old, within: bounds, excluding: geometry.exclusions, around: frames.values) {
                frames[item.id] = old
            } else {
                remaining.append(.init(id: item.id, size: size))
            }
        }

        for item in remaining {
            if Task.isCancelled { return previous }
            if let old = previous.frames[item.id],
               let candidate = closestFrame(for: item.size, near: center(old), geometry: geometry,
                                            height: height, frames: frames) {
                frames[item.id] = candidate
                continue
            }
            var random = LayoutRandom(id: item.id, seed: seed)
            let currentBounds = geometry.usableBounds(height: height)
            let visible = currentBounds.intersection(geometry.usableBounds(height: viewportHeight)
                .offsetBy(dx: 0, dy: preferredY))
            if let candidate = sampleFrame(size: item.size, in: visible, excluding: geometry.exclusions,
                                           around: frames.values, random: &random)
                ?? (visible == currentBounds ? nil : sampleFrame(size: item.size, in: currentBounds,
                    excluding: geometry.exclusions, around: frames.values, random: &random)) {
                frames[item.id] = candidate
                continue
            }
            // 从最后一个障碍向下加一段空间，横向位置依旧由种子决定。
            let lastFrame = frames.values.map(\.maxY).max() ?? geometry.top
            let lastExclusion = geometry.exclusions.map(\.maxY).max() ?? geometry.top
            let top = max(lastFrame + clearance * 2 + 1, lastExclusion + drift + 1, geometry.top + drift)
            let freeWidth = max(0, currentBounds.width - item.size.width - drift * 2)
            let candidate = CGRect(x: currentBounds.minX + drift + freeWidth * random.fraction(),
                                   y: top + 24 * random.fraction(), width: item.size.width, height: item.size.height)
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

    /// 同一片区域内，按占地从大到小随机安排念头和项目。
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
            guard !Task.isCancelled,
                  let found = sampleFrame(size: size, in: bounds, excluding: geometry.exclusions,
                                          around: frames.values, random: &random) else { return nil }
            frames[item.id] = found
        }
        return CanvasPlacement(frames: frames, height: height)
    }

    /// 每个节点最多尝试四百次，再由上层尝试新一轮或扩展画布。
    private static func sampleFrame(size: CGSize, in bounds: CGRect, excluding obstacles: [CGRect],
                                    around others: Dictionary<UUID, CGRect>.Values,
                                    random: inout LayoutRandom) -> CGRect? {
        guard !bounds.isNull else { return nil }
        let xRange = bounds.width - size.width - drift * 2
        let yRange = bounds.height - size.height - drift * 2
        guard xRange >= 0, yRange >= 0 else { return nil }
        for _ in 0..<400 {
            let trial = CGRect(x: bounds.minX + drift + xRange * random.fraction(),
                               y: bounds.minY + drift + yRange * random.fraction(),
                               width: size.width, height: size.height)
            if canPlace(trial, within: bounds, excluding: obstacles, around: others) { return trial }
        }
        return nil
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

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
    var clearance: CGFloat = CanvasLayoutEngine.clearance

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

enum CanvasSizeGrade: Int, CaseIterable, Sendable {
    case small, medium, large

    /// 折叠预览空白，按完整字符截取。编辑入口继续使用原文。
    func preview(_ text: String) -> String {
        var result = ""
        var remaining = switch self {
        case .small: 5
        case .medium: 8
        case .large: 12
        }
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
            return total + (size.width + geometry.clearance * 2) * (size.height + geometry.clearance * 2)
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
                       preferredY: CGFloat = 0, scrollOffsetForExclusions: CGFloat = 0,
                       seed: UInt64 = 0) -> CanvasPlacement {
        let viewportHeight = max(geometry.size.height, geometry.top + geometry.bottom + 24)
        if previous.height > viewportHeight,
           let singleScreen = relocate(items, geometry: geometry, previous: previous, height: viewportHeight,
                                       preferredY: 0, seed: seed, allowsOverflow: false) {
            return singleScreen
        }
        let overflowGeometry = previous.height > viewportHeight
            ? geometry.translatedIntoContent(scrollY: scrollOffsetForExclusions)
            : geometry
        return relocate(items, geometry: overflowGeometry, previous: previous,
                        height: max(viewportHeight, previous.height), preferredY: preferredY,
                        seed: seed, allowsOverflow: true) ?? previous
    }

    /// 在同一个种子下保留合法位置，只为余下节点寻找同一视口内的空位。
    private static func relocate(_ items: [CanvasItem], geometry: CanvasGeometry, previous: CanvasPlacement,
                                 height initialHeight: CGFloat, preferredY: CGFloat, seed: UInt64,
                                 allowsOverflow: Bool) -> CanvasPlacement? {
        let viewportHeight = max(geometry.size.height, geometry.top + geometry.bottom + 24)
        var height = initialHeight
        let bounds = geometry.usableBounds(height: height)
        var frames: [UUID: CGRect] = [:]
        var remaining: [CanvasItem] = []
        for item in items {
            let size = sizeFitting(item.size, bounds: bounds)
            if let old = previous.frames[item.id], size == old.size,
               canPlace(old, within: bounds, excluding: geometry.exclusions,
                        around: frames.values, clearance: geometry.clearance) {
                frames[item.id] = old
            } else {
                remaining.append(.init(id: item.id, size: size))
            }
        }

        for item in remaining {
            if Task.isCancelled { return nil }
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
                                           around: frames.values, clearance: geometry.clearance, random: &random)
                ?? (visible == currentBounds ? nil : sampleFrame(size: item.size, in: currentBounds,
                    excluding: geometry.exclusions, around: frames.values,
                    clearance: geometry.clearance, random: &random)) {
                frames[item.id] = candidate
                continue
            }
            guard allowsOverflow else { return nil }
            // 从最后一个障碍向下加一段空间，横向位置依旧由种子决定。
            let lastFrame = frames.values.map(\.maxY).max() ?? geometry.top
            let lastExclusion = geometry.exclusions.map(\.maxY).max() ?? geometry.top
            let top = max(lastFrame + geometry.clearance * 2 + 1, lastExclusion + drift + 1, geometry.top + drift)
            let freeWidth = max(0, currentBounds.width - item.size.width - drift * 2)
            let candidate = CGRect(x: currentBounds.minX + drift + freeWidth * random.fraction(),
                                   y: top + 24 * random.fraction(), width: item.size.width, height: item.size.height)
            frames[item.id] = candidate
            height = max(height, candidate.maxY + geometry.bottom + drift)
        }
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

    /// 输入与项目同在画布坐标系里，按两个方向的归一化距离选择下落目标。
    static func target(at point: CGPoint, projects: [UUID], frames: [UUID: CGRect],
                       current: UUID? = nil) -> UUID? {
        projects.compactMap { id -> (UUID, CGFloat)? in
            guard let frame = frames[id] else { return nil }
            let margin: CGFloat = id == current ? 22 : 10
            let distance = hypot((frame.midX - point.x) / (frame.width / 2 + margin),
                                 (frame.midY - point.y) / (frame.height / 2 + margin))
            return distance <= 1 ? (id, distance) : nil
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
                                          around: frames.values, clearance: geometry.clearance,
                                          random: &random) else { return nil }
            frames[item.id] = found
        }
        return CanvasPlacement(frames: frames, height: height)
    }

    /// 每个节点最多尝试四百次，再由上层尝试新一轮或扩展画布。
    private static func sampleFrame(size: CGSize, in bounds: CGRect, excluding obstacles: [CGRect],
                                    around others: Dictionary<UUID, CGRect>.Values,
                                    clearance: CGFloat, random: inout LayoutRandom) -> CGRect? {
        guard !bounds.isNull else { return nil }
        let xRange = bounds.width - size.width - drift * 2
        let yRange = bounds.height - size.height - drift * 2
        guard xRange >= 0, yRange >= 0 else { return nil }
        for _ in 0..<400 {
            let trial = CGRect(x: bounds.minX + drift + xRange * random.fraction(),
                               y: bounds.minY + drift + yRange * random.fraction(),
                               width: size.width, height: size.height)
            if canPlace(trial, within: bounds, excluding: obstacles, around: others, clearance: clearance) {
                return trial
            }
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
        if canPlace(original, within: bounds, excluding: geometry.exclusions,
                    around: frames.values, clearance: geometry.clearance) {
            return original
        }
        for step in stride(from: CGFloat(8), through: radius, by: 8) {
            for direction in 0..<12 {
                let angle = CGFloat(direction) * .pi / 6
                let nearby = CGPoint(x: point.x + step * cos(angle), y: point.y + step * sin(angle))
                let trial = centered(size, at: nearby)
                if canPlace(trial, within: bounds, excluding: geometry.exclusions,
                            around: frames.values, clearance: geometry.clearance) {
                    return trial
                }
            }
        }
        return nil
    }

    private static func canPlace(_ frame: CGRect, within bounds: CGRect, excluding obstacles: [CGRect],
                                 around others: Dictionary<UUID, CGRect>.Values, clearance: CGFloat) -> Bool {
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

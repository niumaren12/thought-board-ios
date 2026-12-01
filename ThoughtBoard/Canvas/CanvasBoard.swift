import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

struct CanvasNode: Identifiable, Equatable, Sendable {
    let id: UUID
    let text: String
    let previewText: String
    let color: String?
    let count: Int

    /// 在进入画布前折叠正文空白，预览截断交给实际的两行排版。
    init(id: UUID, text: String, color: String? = nil, count: Int = 0) {
        self.id = id
        self.text = text
        self.previewText = color == nil ? text.split(whereSeparator: \.isWhitespace).joined(separator: " ") : text
        self.color = color
        self.count = count
    }

    var isProject: Bool { color != nil }
}

struct CanvasBoard: View {
    let nodes: [CanvasNode]
    let seed: UInt64
    var suspended: Bool
    var driftEnabled: Bool
    var onOpen: (CanvasNode) -> Void
    var onChooseProject: (CanvasNode) -> Void
    var onDrop: (UUID, UUID) -> Bool
    var headerInset: CGFloat = 0
    var viewportObscured = false
    var onDensityChange: (CanvasDensity) -> Void = { _ in }
    var onOpenMenu: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var placement = CanvasPlacement(frames: [:])
    @State private var appliedRequest: LayoutRequest?
    @State private var drag: ActiveDrag?
    @State private var feedback: DropFeedback?
    @State private var feedbackQueue: [UUID] = []
    @State private var bouncing = false
    @State private var flight: DropFlight?
    @State private var flightArrived = false
    @State private var focusedProject: UUID?
    @State private var hoverDelay: Task<Void, Never>?
    @State private var activeOffset: TimeInterval = 0
    @State private var resumedAt: TimeInterval?
    @State private var layoutTime: TimeInterval = 0
    @ScaledMetric(relativeTo: .body) private var measuredPointSize: CGFloat = 14

    private var textScale: CGFloat { max(1, measuredPointSize / 14) }

    private var motionEnabled: Bool { driftEnabled && !reduceMotion && !voiceOver }

    private var paused: Bool {
        suspended || viewportObscured || drag != nil || !motionEnabled || nodes.isEmpty
    }

    var body: some View {
        GeometryReader { proxy in
            let viewport = Self.geometry(for: proxy, headerInset: headerInset)
            let styledNodes = nodes.map { ($0, CanvasAppearance(id: $0.id, seed: seed)) }
            let appearances = Dictionary(uniqueKeysWithValues: styledNodes.map { ($0.0.id, $0.1) })
            let visibleNodes = nodes.filter { placement.frames[$0.id] != nil }
            let motions = Dictionary(uniqueKeysWithValues: visibleNodes.map { ($0.id, CanvasMotion(id: $0.id, seed: seed)) })
            let request = LayoutRequest(
                items: styledNodes.map { item(for: $0.0, appearance: $0.1, geometry: viewport) },
                geometry: viewport, seed: seed
            )
            Group {
                if nodes.isEmpty {
                    emptyCanvas(height: proxy.size.height)
                } else {
                    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: paused)) { _ in
                        layer(visibleNodes, geometry: viewport, appearances: appearances, motions: motions)
                    }
                }
            }
            .frame(width: viewport.size.width, height: viewport.size.height, alignment: .topLeading)
            .background { CanvasBackgroundSwipe(openMenu: onOpenMenu).allowsHitTesting(!suspended) }
            .contentShape(Rectangle())
            .clipped()
            .task(id: viewportObscured ? nil : request) {
                if !viewportObscured { await arrange(request, motions: motions) }
            }
            .task(id: feedback?.id) { await animateFeedback() }
            .onChange(of: request) { _, _ in cancelDrag() }
            .onAppear { updateClock(pausing: paused) }
            .onChange(of: suspended) { _, suspended in
                if suspended { cancelDrag() }
            }
            .onChange(of: viewportObscured) { _, obscured in
                if obscured { cancelDrag() }
            }
            .onChange(of: paused, initial: true) { _, value in updateClock(pausing: value) }
            .onChange(of: placement.density, initial: true) { _, value in onDensityChange(value) }
            .onDisappear {
                cancelDrag()
                updateClock(pausing: true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("idea-canvas")
    }

    /// 从当前容器读取边界，避让系统提供的遮挡和折叠区域。
    private static func geometry(for proxy: GeometryProxy, headerInset: CGFloat) -> CanvasGeometry {
        let insets = proxy.safeAreaInsets
        var exclusions: [CGRect] = []
        if #available(iOS 27.1, *) {
            let divisions = proxy.reservedRegions(kind: .division, layoutDirectionBehavior: .fixed)
            let occlusions = proxy.reservedRegions(kind: .occlusion, layoutDirectionBehavior: .fixed)
            let bounds = CGRect(origin: .zero, size: proxy.size)
            exclusions = divisions.map(\.frame) + occlusions.map(\.frame)
            exclusions = exclusions.map { $0.intersection(bounds) }.filter { !$0.isEmpty && !$0.isNull }
        }
        return CanvasGeometry(size: proxy.size, exclusions: exclusions,
                              top: insets.top + headerInset + 6, bottom: insets.bottom + 6,
                              leading: insets.leading + 10, trailing: insets.trailing + 10)
    }

    private func emptyCanvas(height: CGFloat) -> some View {
        VStack(spacing: 25) {
            Text("念头来了，就留住它。")
                .font(CosmosType.font(15))
                .padding(.horizontal, 24)
                .frame(minHeight: 100)
                .background(Cosmos.surface, in: Ellipse())
            Text("写下第一个念头\n或按住右下角说话")
                .font(CosmosType.font(13))
                .foregroundStyle(contrast == .increased ? Cosmos.accessibleInk : Cosmos.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(5)
        }
        .foregroundStyle(Cosmos.ink)
        .frame(maxWidth: .infinity, minHeight: height)
        .padding(.horizontal, 22)
    }

    /// 档位独立于正文，仅为窄窗口及动态字体调整基准尺寸。
    private func item(for node: CanvasNode, appearance: CanvasAppearance, geometry: CanvasGeometry) -> CanvasItem {
        let availableWidth = geometry.usableBounds.width
        let widthScale = min(1, availableWidth / 340)
        let basis = appearance.kind.bounds(for: appearance.grade)
        let width = max(44, min(basis.width * textScale, 156) * widthScale)
        let height = max(44, basis.height * width / basis.width)
        return CanvasItem(id: node.id, size: CGSize(width: width, height: height), isProject: node.isProject)
    }

    /// 时间轴只绘制求解后留在屏内的物件，命中与显示使用同一中心和缩放。
    private func layer(_ visibleNodes: [CanvasNode], geometry: CanvasGeometry, appearances: [UUID: CanvasAppearance],
                       motions: [UUID: CanvasMotion]) -> some View {
        let seconds = activeTime
        return ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            ForEach(visibleNodes) { node in
                if let frame = placement.frames[node.id], let appearance = appearances[node.id] {
                    let pose = pose(for: node.id, frame: frame, motion: motions[node.id], at: seconds)
                    let dragged = drag?.id == node.id
                    let scale = dragged && !reduceMotion ? pose.scale * 1.03 : pose.scale
                    let position = dragged ? drag?.position ?? pose.position : pose.position
                    nodeView(node, frame: frame, appearance: appearance, dragging: dragged)
                        .accessibilityHidden(true)
                        .overlay {
                            CanvasTouchTarget(shape: CanvasNodeShape(kind: appearance.kind), node: node,
                                              open: { onOpen(node) }, chooseProject: { onChooseProject(node) }) { event in
                                handleTouch(event, on: node, geometry: geometry, appearances: appearances, motions: motions)
                            }
                        }
                        .scaleEffect(scale)
                        .position(position)
                        .zIndex(dragged ? 3 : (focusedProject == node.id ? 1 : 0))
                }
            }
            if let flight {
                nodeView(flight.node, frame: flight.frame, appearance: flight.appearance)
                    .scaleEffect(flightArrived && !reduceMotion ? 0.7 : flight.scale)
                    .position(flightArrived && !reduceMotion ? flight.destination : flight.origin)
                    .opacity(flightArrived ? 0 : 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .zIndex(4)
                    .task(id: flight.id) {
                        flightArrived = false
                        await Task.yield()
                        let duration: TimeInterval = reduceMotion ? 0.10 : 0.18
                        withAnimation(.easeOut(duration: duration)) { flightArrived = true }
                        try? await Task.sleep(for: .seconds(duration))
                        if !Task.isCancelled, self.flight?.id == flight.id { self.flight = nil }
                    }
            }
        }
    }

    /// 画布只显示预览，打开编辑和辅助功能时仍使用完整正文。
    private func nodeView(_ node: CanvasNode, frame: CGRect, appearance: CanvasAppearance,
                          dragging: Bool = false) -> some View {
        let shape = CanvasNodeShape(kind: appearance.kind)
        let triangleProject = node.isProject && appearance.kind == .roundedTriangle
        let textWidth = frame.width * (triangleProject ? 0.46 : shape.textWidthRatio)
        let textOffset = frame.height * (triangleProject ? 0.20 : shape.textOffsetRatio)
        return ZStack(alignment: .topTrailing) {
            Group {
                if node.isProject {
                    VStack(spacing: 2) {
                        Text(node.text)
                            .font(CosmosType.font(15))
                            .lineLimit(triangleProject ? 1 : 2)
                        Text(node.count.formatted())
                            .font(CosmosType.font(12))
                            .monospacedDigit()
                            .layoutPriority(1)
                    }
                    .foregroundStyle(Cosmos.planetInk(node.color ?? "clay"))
                } else {
                    Text(node.previewText)
                        .font(CosmosType.font(14))
                        .foregroundStyle(Cosmos.ink)
                        .lineLimit(2)
                        .lineSpacing(1)
                        .truncationMode(.tail)
                }
            }
            .multilineTextAlignment(.center)
            .frame(width: textWidth)
            .offset(y: textOffset)
            .frame(width: frame.width, height: frame.height)
            .background {
                if let color = node.color {
                    shape.fill(Cosmos.planet(color, increased: contrast == .increased))
                } else {
                    shape.fill(Cosmos.surface)
                    shape.stroke(Cosmos.thoughtStroke, lineWidth: 1)
                }
            }
            .shadow(color: dragging && !reduceMotion ? Cosmos.ink.opacity(0.14) : .clear,
                    radius: 8, x: 0, y: 4)
            .contentShape(shape)
            .overlay {
                if focusedProject == node.id {
                    shape.stroke(Cosmos.accent.opacity(0.23), lineWidth: 1).padding(-11)
                    shape.stroke(Cosmos.accent.opacity(0.07), lineWidth: 1).padding(-20)
                }
            }
            .scaleEffect(!reduceMotion && (focusedProject == node.id || feedback?.projectID == node.id && bouncing)
                         ? 1.025 : 1)
            if let feedback, feedback.projectID == node.id, feedback.remaining > 0 {
                PlusOne(reduceMotion: reduceMotion)
                    .id(feedback.id)
                    .offset(x: 6, y: -8)
                    .accessibilityHidden(true)
            }
        }
    }

    /// 以系统单调时钟累计前台时长，暂停期间保留同一相位。
    private var activeTime: TimeInterval {
        activeOffset + (resumedAt.map { max(0, ProcessInfo.processInfo.systemUptime - $0) } ?? 0)
    }

    /// 暂停时用接触瞬间保存的姿态，让位只改变周围物件的中心。
    private func pose(for id: UUID, frame: CGRect, motion: CanvasMotion?, at seconds: TimeInterval) -> CanvasPose {
        if let drag, let frozen = drag.frozen[id] {
            let visible = drag.yielded[id] ?? frozen
            return CanvasPose(position: CGPoint(x: visible.midX, y: visible.midY), scale: frozen.width / frame.width)
        }
        guard motionEnabled else { return CanvasPose(position: CGPoint(x: frame.midX, y: frame.midY), scale: 1) }
        return CanvasPose(position: placement.center(of: id, frame: frame, motion: motion, at: seconds - layoutTime),
                          scale: motion?.scale(at: seconds) ?? 1)
    }

    /// 保留活跃时间，恢复时从冻结位置继续播放。
    private func updateClock(pausing: Bool) {
        if pausing {
            activeOffset = activeTime
            resumedAt = nil
        } else if resumedAt == nil {
            resumedAt = ProcessInfo.processInfo.systemUptime
        }
    }

    /// 让局部排布从看得见的位置开始，保留既有节点的基础宽高。
    private func settling(_ previous: CanvasPlacement, at seconds: TimeInterval,
                          motions: [UUID: CanvasMotion], frozen: [UUID: CGRect]? = nil) -> CanvasPlacement {
        var result = previous
        for (id, frame) in previous.frames {
            let position = frozen?[id].map { CGPoint(x: $0.midX, y: $0.midY) }
                ?? pose(for: id, frame: frame, motion: motions[id], at: seconds).position
            result.frames[id] = CanvasLayoutEngine.centered(frame.size, at: position)
        }
        result.orbit = motionEnabled && frozen == nil ? previous.orbit?.advanced(by: seconds - layoutTime) : nil
        result.driftRadii = [:]
        return result
    }

    /// 纯布局放到独立计算任务，丢弃已经过时的容器请求。
    private func arrange(_ request: LayoutRequest, motions: [UUID: CanvasMotion]) async {
        guard appliedRequest != request, request.geometry.size.width > 0,
              request.geometry.size.height > 0 else { return }
        while !Task.isCancelled {
            let current = placement
            let firstLayout = appliedRequest?.seed != request.seed
            let previous = settling(current, at: activeTime, motions: motions, frozen: drag?.frozen)
            let calculation = Task.detached(priority: .userInitiated) {
                if firstLayout {
                    return CanvasLayoutEngine.scatter(request.items, geometry: request.geometry, seed: request.seed)
                }
                return CanvasLayoutEngine.reflow(request.items, geometry: request.geometry, previous: previous,
                                                 seed: request.seed)
            }
            let result = await withTaskCancellationHandler {
                await calculation.value
            } onCancel: {
                calculation.cancel()
            }
            guard !Task.isCancelled else { return }
            // 手势结束更新位置后，以新的锚点补放异步算出的新记录。
            if current != placement { continue }
            cancelDrag()
            placement = result
            appliedRequest = request
            layoutTime = activeTime
            return
        }
    }

    /// 每次成功归类只显示一次反馈，紧接的操作按顺序显示。
    private func animateFeedback() async {
        guard let current = feedback else { return }
        bouncing = !reduceMotion
        if bouncing {
            try? await Task.sleep(for: .milliseconds(35))
            guard !Task.isCancelled, feedback?.id == current.id else { return }
            withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) { bouncing = false }
        }
        try? await Task.sleep(for: .seconds(current.remaining))
        guard !Task.isCancelled, feedback?.id == current.id else { return }
        feedback = feedbackQueue.isEmpty ? nil : DropFeedback(projectID: feedbackQueue.removeFirst())
    }

    /// 当前节点接触即冻结并抬起，短距离抬手打开对应详情。
    private func handleTouch(_ event: CanvasTouchEvent, on node: CanvasNode, geometry: CanvasGeometry,
                             appearances: [UUID: CanvasAppearance], motions: [UUID: CanvasMotion]) {
        switch event {
        case .began:
            guard !viewportObscured, drag == nil, let frame = placement.frames[node.id] else { return }
            updateClock(pausing: true)
            let seconds = activeTime
            let frozen = Dictionary(uniqueKeysWithValues: placement.frames.map { id, frame in
                let pose = pose(for: id, frame: frame, motion: motions[id], at: seconds)
                let size = CGSize(width: frame.width * pose.scale, height: frame.height * pose.scale)
                return (id, CanvasLayoutEngine.centered(size, at: pose.position))
            })
            let source = frozen[node.id] ?? frame
            let origin = CGPoint(x: source.midX, y: source.midY)
            drag = ActiveDrag(id: node.id, origin: origin, position: origin, frozen: frozen)
        case .moved(let translation):
            moveDrag(node, by: translation, geometry: geometry, appearances: appearances)
        case .ended(let translation):
            moveDrag(node, by: translation, geometry: geometry, appearances: appearances)
            guard let active = drag, active.id == node.id else { return }
            defer { cancelDrag() }
            guard active.didMove else { onOpen(node); return }
            if !node.isProject, let projectID = active.candidate, focusedProject == projectID,
               target(at: active.position, drag: active, appearances: appearances) == projectID,
               let destination = active.frozen[projectID], let frame = placement.frames[node.id],
               let appearance = appearances[node.id] {
                // 持久化检查仍由数据层完成，成功后才播放计数反馈。
                if onDrop(node.id, projectID) {
                    if feedback == nil { feedback = DropFeedback(projectID: projectID) }
                    else { feedbackQueue.append(projectID) }
                    let scale = reduceMotion ? 1 : (active.frozen[node.id]?.width ?? frame.width) / frame.width * 1.03
                    flight = DropFlight(node: node, frame: frame, origin: active.position,
                                        destination: CGPoint(x: destination.midX, y: destination.midY),
                                        appearance: appearance, scale: scale)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
                return
            }
            let anchored = settling(placement, at: activeTime, motions: motions, frozen: active.frozen)
            if let moved = CanvasLayoutEngine.move(node.id, to: active.position, geometry: geometry, placement: anchored) {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                    placement = moved
                    layoutTime = activeTime
                    cancelDrag()
                }
            }
        case .cancelled:
            if drag?.id == node.id { cancelDrag() }
        }
    }

    /// 平移量用稳定的窗口坐标取得，叠加到原点后即为当前画布坐标。
    private func moveDrag(_ node: CanvasNode, by translation: CGPoint, geometry: CanvasGeometry,
                          appearances: [UUID: CanvasAppearance]) {
        guard var active = drag, active.id == node.id else { return }
        active.position = CGPoint(x: active.origin.x + translation.x, y: active.origin.y + translation.y)
        active.didMove = active.didMove || hypot(translation.x, translation.y) >= 5
        if !node.isProject && active.didMove {
            let next = target(at: active.position, drag: active, appearances: appearances)
            if next != active.candidate {
                active.candidate = next
                updateHover(next, dragging: node.id)
            }
        }
        active.yielded = CanvasLayoutEngine.yieldFrames(active.frozen, dragged: node.id, at: active.position,
            scale: reduceMotion ? 1 : 1.03, target: active.candidate, order: nodes.map(\.id), geometry: geometry)
        drag = active
    }

    /// 捕获区由项目实际轮廓外扩，多个候选仍按归一化中心距离排序。
    private func target(at point: CGPoint, drag: ActiveDrag, appearances: [UUID: CanvasAppearance]) -> UUID? {
        CanvasLayoutEngine.target(at: point, projects: nodes.filter(\.isProject).map(\.id),
            frames: drag.yielded.isEmpty ? drag.frozen : drag.yielded, current: drag.candidate) { id, frame, margin in
                guard let appearance = appearances[id] else { return false }
                let shape = CanvasNodeShape(kind: appearance.kind).path(in: frame).cgPath
                return shape.contains(point) || shape.copy(strokingWithWidth: margin * 2, lineCap: .round,
                    lineJoin: .round, miterLimit: 1).contains(point)
            }
    }

    /// 连续停留满 80ms 后才高亮，离开或取消时释放延迟任务。
    private func updateHover(_ candidate: UUID?, dragging id: UUID) {
        hoverDelay?.cancel()
        focusedProject = nil
        guard let candidate else { return }
        hoverDelay = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled, drag?.id == id, drag?.candidate == candidate else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) { focusedProject = candidate }
        }
    }

    /// 系统取消或布局变更时释放当前手势，不提交归类。
    private func cancelDrag() {
        hoverDelay?.cancel()
        drag = nil
        focusedProject = nil
    }
}

/// 仅背景视图接收起手触点，节点原生控件和顶部、底部操作各自持有触摸。
private struct CanvasBackgroundSwipe: UIViewRepresentable {
    let openMenu: () -> Void

    func makeUIView(context: Context) -> BackgroundView { BackgroundView() }

    func updateUIView(_ view: BackgroundView, context: Context) { view.openMenu = openMenu }

    final class BackgroundView: UIView {
        var openMenu: (() -> Void)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(pan(_:))))
            isAccessibilityElement = false
        }

        required init?(coder: NSCoder) { nil }

        /// 方向与距离属于本轮工程建议值，由误触回归核对。
        @objc private func pan(_ recognizer: UIPanGestureRecognizer) {
            guard recognizer.state == .ended else { return }
            let distance = recognizer.translation(in: self)
            if distance.x > 44, distance.x > abs(distance.y) * 1.5 { openMenu?() }
        }
    }
}

private struct CanvasNodeShape: Shape {
    let kind: CanvasShapeKind

    /// 以轮廓中部的实际宽度摆放文字，避开尖角和弧线。
    var textWidthRatio: CGFloat {
        switch kind {
        case .roundedTriangle: 0.62
        case .roundedHexagon: 0.74
        case .circle, .drop: 0.80
        case .oval, .capsule, .roundedRectangle, .roundedSquare: 0.84
        }
    }

    /// 重心偏下的轮廓把标签下移到宽阔处。
    var textOffsetRatio: CGFloat {
        switch kind {
        case .roundedTriangle: 0.24
        case .drop: 0.09
        default: 0
        }
    }

    /// 在实际布局框内绘出外形。触摸命中复用同一条路径。
    func path(in rect: CGRect) -> Path {
        switch kind {
        case .oval: Ellipse().path(in: rect)
        case .circle: Circle().path(in: rect)
        case .capsule: Capsule().path(in: rect)
        case .roundedRectangle, .roundedSquare:
            RoundedRectangle(cornerRadius: min(rect.width, rect.height) * 0.24, style: .continuous)
                .path(in: rect)
        case .roundedTriangle:
            roundedPolygon([CGPoint(x: 0.5, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)],
                           rounding: 0.13, in: rect)
        case .roundedHexagon:
            roundedPolygon([
                CGPoint(x: 0.25, y: 0), CGPoint(x: 0.75, y: 0), CGPoint(x: 1, y: 0.5),
                CGPoint(x: 0.75, y: 1), CGPoint(x: 0.25, y: 1), CGPoint(x: 0, y: 0.5)
            ], rounding: 0.13, in: rect)
        case .drop: drop(in: rect)
        }
    }

    /// 在每条边上留出同样比例的转角，再用二次曲线接起两条边。
    private func roundedPolygon(_ vertices: [CGPoint], rounding: CGFloat, in rect: CGRect) -> Path {
        func corner(_ vertex: CGPoint, toward neighbor: CGPoint) -> CGPoint {
            let x = vertex.x + (neighbor.x - vertex.x) * rounding
            let y = vertex.y + (neighbor.y - vertex.y) * rounding
            return CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        return Path { path in
            for index in vertices.indices {
                let vertex = vertices[index]
                let previous = vertices[(index + vertices.count - 1) % vertices.count]
                let next = vertices[(index + 1) % vertices.count]
                let start = corner(vertex, toward: previous)
                let end = corner(vertex, toward: next)
                if index == 0 { path.move(to: start) } else { path.addLine(to: start) }
                path.addQuadCurve(to: end, control: corner(vertex, toward: vertex))
            }
            path.closeSubpath()
        }
    }

    /// 水滴始终朝上，圆润的腹部比顶部尖端更低。
    private func drop(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        return Path { path in
            path.move(to: point(0.47, 0.02))
            path.addQuadCurve(to: point(0.53, 0.02), control: point(0.5, 0))
            path.addCurve(to: point(1, 0.58), control1: point(0.82, 0.16), control2: point(1, 0.32))
            path.addCurve(to: point(0.5, 1), control1: point(1, 0.82), control2: point(0.77, 1))
            path.addCurve(to: point(0, 0.58), control1: point(0.23, 1), control2: point(0, 0.82))
            path.addCurve(to: point(0.47, 0.02), control1: point(0, 0.32), control2: point(0.18, 0.16))
            path.closeSubpath()
        }
    }
}

private struct LayoutRequest: Equatable, Sendable {
    let items: [CanvasItem]
    let geometry: CanvasGeometry
    let seed: UInt64
}

private struct CanvasPose {
    let position: CGPoint
    let scale: CGFloat
}

private struct ActiveDrag {
    let id: UUID
    let origin: CGPoint
    var position: CGPoint
    let frozen: [UUID: CGRect]
    var yielded: [UUID: CGRect] = [:]
    var candidate: UUID?
    var didMove = false
}

private struct DropFeedback {
    let id = UUID()
    let projectID: UUID
    private let expiresAt = ProcessInfo.processInfo.systemUptime + 0.65

    /// 即使切到详情导致视图卸载，回来后也沿用原有的到期时间。
    var remaining: TimeInterval { max(0, expiresAt - ProcessInfo.processInfo.systemUptime) }
}

private struct DropFlight {
    let id = UUID()
    let node: CanvasNode
    let frame: CGRect
    let origin: CGPoint
    let destination: CGPoint
    let appearance: CanvasAppearance
    let scale: CGFloat
}

private enum CanvasTouchEvent {
    case began, moved(CGPoint), ended(CGPoint), cancelled
}

private struct CanvasTouchTarget: UIViewRepresentable {
    let shape: CanvasNodeShape
    let node: CanvasNode
    let open: () -> Void
    let chooseProject: () -> Void
    let action: (CanvasTouchEvent) -> Void

    /// 触摸和辅助功能使用同一个跟随气泡位置的原生控件。
    func makeUIView(context: Context) -> HitView { HitView(isProject: node.isProject) }

    /// 同步最新标签、归属计数和动作，保留原有手势识别器。
    func updateUIView(_ view: HitView, context: Context) {
        view.shape = shape
        view.accessibilityLabel = node.isProject ? "项目，\(node.text)，\(node.count) 个念头" : "未归类念头，\(node.text)"
        view.open = open
        view.chooseProject = chooseProject
        view.recognizer.action = action
    }

    final class HitView: UIView {
        let recognizer = NodeRecognizer()
        var shape = CanvasNodeShape(kind: .oval)
        var open: (() -> Void)?
        var chooseProject: (() -> Void)?

        /// 为念头保留朗读后的编辑和归类入口，项目用默认动作打开详情。
        init(isProject: Bool) {
            super.init(frame: .zero)
            isAccessibilityElement = true
            accessibilityTraits = .button
            addGestureRecognizer(recognizer)
            if !isProject {
                accessibilityCustomActions = [
                    UIAccessibilityCustomAction(name: "编辑念头") { [weak self] _ in
                        self?.accessibilityActivate() ?? false
                    },
                    UIAccessibilityCustomAction(name: "移入项目") { [weak self] _ in
                        guard let chooseProject = self?.chooseProject else { return false }
                        chooseProject()
                        return true
                    }
                ]
            }
        }

        required init?(coder: NSCoder) { nil }

        /// 每次查询都从触摸层自身的实时几何获取屏幕命中框。
        override var accessibilityFrame: CGRect {
            get { UIAccessibility.convertToScreenCoordinates(bounds, in: self) }
            set { super.accessibilityFrame = newValue }
        }

        /// VoiceOver 默认激活与普通点按打开同一个详情入口。
        override func accessibilityActivate() -> Bool {
            guard let open else { return false }
            open()
            return true
        }

        /// 只有轮廓内部可以打开或带走节点。
        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            bounds.contains(point) && shape.path(in: bounds).contains(point)
        }
    }

    final class NodeRecognizer: UIGestureRecognizer {
        var action: ((CanvasTouchEvent) -> Void)?
        private var origin: CGPoint?

        /// 接触轮廓即取得所有权，窗口位移不受节点随后跟随影响。
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            guard origin == nil, touches.count == 1, let touch = touches.first else {
                cancelTouch()
                return
            }
            origin = touch.location(in: view?.window)
            state = .began
            if state == .began { action?(.began) }
        }

        /// 不等长按，每次移动都交给画布。
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            guard state == .began || state == .changed, let translation = translation(of: touches) else { return }
            state = .changed
            action?(.moved(translation))
        }

        /// 同一触摸只能结算一次，由画布区分抬手打开与挪动。
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            guard state == .began || state == .changed, let translation = translation(of: touches) else {
                cancelTouch()
                return
            }
            state = .ended
            if state == .ended { action?(.ended(translation)) }
        }

        /// 系统中断时清理拖动，避免打开详情或保存归类。
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { cancelTouch() }

        /// 下次触控重新记录起点。
        override func reset() {
            super.reset()
            origin = nil
        }

        /// 将触点换算成相对初始触点的位移。
        private func translation(of touches: Set<UITouch>) -> CGPoint? {
            guard let origin, let touch = touches.first else { return nil }
            let point = touch.location(in: view?.window)
            return CGPoint(x: point.x - origin.x, y: point.y - origin.y)
        }

        /// 已拥有的拖拽应通知画布释放，未就绪的手势直接失败。
        private func cancelTouch() {
            if state == .began || state == .changed {
                state = .cancelled
                action?(.cancelled)
            } else {
                state = .failed
            }
        }
    }
}

private struct PlusOne: View {
    let reduceMotion: Bool
    @State private var rising = false
    @State private var fading = false

    var body: some View {
        Text("+1")
            .font(CosmosType.font(12)).monospacedDigit()
            .foregroundStyle(Cosmos.accent)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Cosmos.surface, in: Capsule())
            .offset(y: rising && !reduceMotion ? -14 : 0)
            .opacity(fading ? 0 : 1)
            .allowsHitTesting(false)
            .task {
                if reduceMotion {
                    withAnimation(.easeOut(duration: 0.10)) { fading = true }
                } else {
                    withAnimation(.easeOut(duration: 0.65)) { rising = true }
                    try? await Task.sleep(for: .milliseconds(180))
                    if !Task.isCancelled {
                        withAnimation(.easeOut(duration: 0.47)) { fading = true }
                    }
                }
            }
    }
}

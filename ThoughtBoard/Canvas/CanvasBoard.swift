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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var placement = CanvasPlacement(frames: [:], height: 0)
    @State private var previousSeed: UInt64?
    @State private var jump: CanvasJump?
    @State private var drag: ActiveDrag?
    @State private var feedback: DropFeedback?
    @State private var flight: DropFlight?
    @State private var flightArrived = false
    @State private var focusedProject: UUID?
    @State private var scrollY: CGFloat = 0
    @State private var rawScrollY: CGFloat = 0
    @State private var settledScrollY: CGFloat = 0
    @State private var scrolling = false
    @State private var scrollPause: Task<Void, Never>?
    @State private var hoverDelay: Task<Void, Never>?
    @State private var activeOffset: TimeInterval = 0
    @State private var resumedAt: TimeInterval?
    @ScaledMetric(relativeTo: .body) private var measuredPointSize: CGFloat = 14

    private var textScale: CGFloat { max(1, measuredPointSize / 14) }

    private var motionEnabled: Bool { driftEnabled && !reduceMotion && !voiceOver }

    private var paused: Bool {
        suspended || scrolling || drag != nil || !motionEnabled || nodes.isEmpty
    }

    var body: some View {
        GeometryReader { proxy in
            let viewport = Self.geometry(for: proxy)
            let styledNodes = nodes.map {
                ($0.id, CanvasAppearance(id: $0.id, seed: seed))
            }
            let appearances = Dictionary(uniqueKeysWithValues: styledNodes)
            let motions = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, CanvasMotion(id: $0.id, seed: seed)) })
            let request = LayoutRequest(
                items: styledNodes.map { item(for: $0.0, appearance: $0.1, geometry: viewport) },
                geometry: viewport, scrollOffsetForExclusions: settledScrollY, seed: seed
            )
            Group {
                if nodes.isEmpty {
                    emptyCanvas(height: proxy.size.height)
                } else if placement.height > viewport.size.height + 0.5 {
                    overflowCanvas(geometry: viewport, appearances: appearances, motions: motions)
                } else {
                    movingLayer(geometry: viewport, appearances: appearances, motions: motions)
                        .frame(width: viewport.size.width, height: viewport.size.height, alignment: .topLeading)
                        .clipped()
                }
            }
            .task(id: request) { await arrange(request) }
            .task(id: feedback?.id) { await expireFeedback() }
            .onChange(of: viewport) { _, _ in cancelDrag() }
            .onAppear { updateClock(pausing: paused) }
            .onChange(of: suspended) { _, suspended in
                if suspended { cancelDrag() }
            }
            .onChange(of: seed) { _, _ in cancelDrag() }
            .onChange(of: paused, initial: true) { _, value in updateClock(pausing: value) }
            .onPreferenceChange(CanvasScrollOffset.self, perform: observeScroll)
            .onDisappear {
                scrollPause?.cancel()
                scrolling = false
                cancelDrag()
                updateClock(pausing: true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("idea-canvas")
    }

    /// 单屏放不下时暂用现有滚动方案。新版容量规则待静态走查后接入。
    private func overflowCanvas(geometry: CanvasGeometry, appearances: [UUID: CanvasAppearance],
                                motions: [UUID: CanvasMotion]) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                ZStack(alignment: .topLeading) {
                    GeometryReader { proxy in
                        Color.clear.preference(key: CanvasScrollOffset.self,
                                               value: -proxy.frame(in: .named("cosmos-scroll")).minY)
                    }.allowsHitTesting(false)
                    if let jump {
                        VStack(spacing: 0) {
                            Color.clear.frame(height: max(0, jump.y))
                            Color.clear.frame(height: 1).id(jump.id)
                        }
                        .allowsHitTesting(false).accessibilityHidden(true)
                    }
                    movingLayer(geometry: geometry, appearances: appearances, motions: motions)
                }
                .frame(width: geometry.size.width, height: placement.height, alignment: .topLeading)
            }
            .task(id: jump?.id) {
                guard let jump else { return }
                await Task.yield()
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.30)) {
                    reader.scrollTo(jump.id, anchor: .center)
                }
            }
        }
        .coordinateSpace(name: "cosmos-scroll")
        .scrollIndicators(.hidden)
    }

    /// 容量不同的容器复用同一画布渲染与拖拽时间轴。
    private func movingLayer(geometry: CanvasGeometry, appearances: [UUID: CanvasAppearance],
                             motions: [UUID: CanvasMotion]) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: paused)) { _ in
            layer(geometry: geometry, appearances: appearances, motions: motions)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// 从当前容器读取边界，避让系统提供的遮挡和折叠区域。
    private static func geometry(for proxy: GeometryProxy) -> CanvasGeometry {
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
                              top: insets.top + 6, bottom: insets.bottom + 6,
                              leading: insets.leading + 10, trailing: insets.trailing + 10,
                              clearance: 8)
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

    /// 尺寸只由档位、容器和动态字体决定，正文编辑不会触发布局计算。
    private func item(for id: UUID, appearance: CanvasAppearance, geometry: CanvasGeometry) -> CanvasItem {
        let availableWidth = max(1, geometry.usableBounds(height: geometry.size.height).width - CanvasLayoutEngine.drift * 2)
        let widthScale = min(1, availableWidth / 340)
        let basis = appearance.kind.bounds(for: appearance.grade)
        let scaledWidth = min(basis.width * textScale, 156) * widthScale
        let width = min(availableWidth, max(44, scaledWidth))
        let height = max(44, basis.height * width / basis.width)
        return CanvasItem(id: id, size: CGSize(width: width, height: height))
    }

    /// 时间轴只更新当前视口附近的节点，并保留屏幕阅读器的完整顺序。
    private func layer(geometry: CanvasGeometry, appearances: [UUID: CanvasAppearance],
                       motions: [UUID: CanvasMotion]) -> some View {
        let seconds = activeTime
        return ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            ForEach(nodes) { node in
                if let frame = placement.frames[node.id], let appearance = appearances[node.id],
                   voiceOver || drag?.id == node.id || frame.maxY >= scrollY - 100 &&
                    frame.minY <= scrollY + geometry.size.height + 100 {
                    let point = driftPoint(frame: frame, motion: motions[node.id], seconds: seconds)
                    let dragged = drag?.id == node.id
                    nodeView(node, frame: frame, appearance: appearance)
                        .overlay {
                            CanvasTouchTarget(shape: CanvasNodeShape(kind: appearance.kind)) { event in
                                handleTouch(event, on: node, geometry: geometry, motions: motions)
                            }
                            .accessibilityHidden(true)
                        }
                        .scaleEffect(dragged && !reduceMotion ? 1.025 : 1)
                        .position(dragged ? drag?.position ?? point : point)
                        .zIndex(dragged ? 3 : (focusedProject == node.id ? 1 : 0))
                        .opacity(dragged ? 0.92 : 1)
                        .accessibilityElement(children: .ignore)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityLabel(node.isProject ? "项目，\(node.text)，\(node.count) 个念头" : "未归类念头，\(node.text)")
                        .accessibilityAction { onOpen(node) }
                        .ifIdea(!node.isProject) { onChooseProject(node) }
                }
            }
            if let flight {
                nodeView(flight.node, frame: flight.frame, appearance: flight.appearance)
                    .scaleEffect(flightArrived && !reduceMotion ? 0.7 : 1)
                    .position(flightArrived && !reduceMotion ? flight.destination : flight.origin)
                    .opacity(flightArrived ? 0 : 0.95)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .zIndex(4)
                    .task(id: flight.id) {
                        flightArrived = false
                        await Task.yield()
                        withAnimation(.easeOut(duration: reduceMotion ? 0.1 : 0.18)) { flightArrived = true }
                        try? await Task.sleep(for: .milliseconds(210))
                        if !Task.isCancelled { self.flight = nil }
                    }
            }
        }
    }

    /// 画布只显示预览，打开编辑和辅助功能时仍使用完整正文。
    private func nodeView(_ node: CanvasNode, frame: CGRect, appearance: CanvasAppearance) -> some View {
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
                    .foregroundStyle(Cosmos.surface)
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
                    shape.fill(Cosmos.homeProjectFill(color, increased: contrast == .increased))
                } else {
                    shape.fill(Cosmos.surface)
                    shape.stroke(Cosmos.thoughtStroke, lineWidth: 1)
                }
            }
            .contentShape(shape)
            .overlay {
                if focusedProject == node.id {
                    shape.stroke(Cosmos.accent.opacity(0.23), lineWidth: 1).padding(-11)
                    shape.stroke(Cosmos.accent.opacity(0.12), lineWidth: 1).padding(-19)
                }
            }
            .scaleEffect(focusedProject == node.id && !reduceMotion ? 1.025 : 1)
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

    /// 按同一活跃时间计算显示位置和命中位置。
    private func driftPoint(frame: CGRect, motion: CanvasMotion?, seconds: TimeInterval) -> CGPoint {
        let offset = motionEnabled ? motion?.offset(at: seconds) ?? .zero : .zero
        return CGPoint(x: frame.midX + offset.x, y: frame.midY + offset.y)
    }

    private func updateClock(pausing: Bool) {
        if pausing {
            activeOffset = activeTime
            resumedAt = nil
        } else if resumedAt == nil {
            resumedAt = ProcessInfo.processInfo.systemUptime
        }
    }

    /// 从独立计算任务回收新布局，丢弃窗口再次变化后的过期结果。
    private func arrange(_ request: LayoutRequest) async {
        guard request.geometry.size.width > 70, request.geometry.size.height > 0 else { return }
        let firstLayout = previousSeed != request.seed
        while !Task.isCancelled {
            let previous = placement
            let startY = scrollY
            let calculation = Task.detached(priority: .userInitiated) {
                if firstLayout {
                    return CanvasLayoutEngine.scatter(request.items, geometry: request.geometry, seed: request.seed)
                }
                return CanvasLayoutEngine.reflow(request.items, geometry: request.geometry, previous: previous,
                                                 preferredY: startY,
                                                 scrollOffsetForExclusions: request.scrollOffsetForExclusions,
                                                 seed: request.seed)
            }
            let result = await withTaskCancellationHandler {
                await calculation.value
            } onCancel: {
                calculation.cancel()
            }
            guard !Task.isCancelled else { return }
            // 计算期间若完成了一次手动移动，新节点仍需按更新后的布局寻找空位。
            if !firstLayout, placement != previous { continue }
            placement = result
            previousSeed = request.seed
            if result.height <= request.geometry.size.height + 0.5 {
                scrollPause?.cancel()
                scrolling = false
                rawScrollY = 0
                scrollY = 0
                settledScrollY = 0
                jump = nil
            }
            if !firstLayout, !previous.frames.isEmpty,
               let added = request.items.first(where: { previous.frames[$0.id] == nil }),
               let frame = result.frames[added.id], frame.maxY > startY + request.geometry.size.height {
                jump = CanvasJump(y: frame.midY)
            }
            return
        }
    }

    /// 动画结束后释放这次反馈，节点滚出视口再出现时不重播。
    private func expireFeedback() async {
        guard let current = feedback else { return }
        try? await Task.sleep(for: .seconds(current.remaining))
        if !Task.isCancelled, feedback?.id == current.id { feedback = nil }
    }

    /// 顶部回弹也属于滚动活动，记录原始位移，避免界面在回弹时继续漂浮。
    private func observeScroll(_ offset: CGFloat) {
        guard abs(offset - rawScrollY) > 0.5 else { return }
        rawScrollY = offset
        scrollY = max(0, offset)
        if !scrolling { updateClock(pausing: true) }
        scrolling = true
        scrollPause?.cancel()
        scrollPause = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(170))
            if !Task.isCancelled {
                settledScrollY = scrollY
                scrolling = false
            }
        }
    }

    /// 节点接触后的轻微位移开始拖动，原地抬手打开详情。
    private func handleTouch(_ event: CanvasTouchEvent, on node: CanvasNode, geometry: CanvasGeometry,
                             motions: [UUID: CanvasMotion]) {
        switch event {
        case .tap:
            if drag == nil { onOpen(node) }
        case .began(let translation):
            guard drag == nil, let frame = placement.frames[node.id] else { return }
            updateClock(pausing: true)
            let origin = driftPoint(frame: frame, motion: motions[node.id], seconds: activeTime)
            drag = ActiveDrag(id: node.id, origin: origin, scrollY: rawScrollY, position: origin)
            moveDrag(node, by: translation, motions: motions)
        case .moved(let translation):
            moveDrag(node, by: translation, motions: motions)
        case .ended(let translation):
            guard let active = drag, active.id == node.id else { return }
            defer { cancelDrag() }
            let finalPoint = active.translated(by: translation, scrollY: rawScrollY)
            let frames = projectFrames(motions: motions)
            let actualTarget = CanvasLayoutEngine.target(at: finalPoint,
                projects: nodes.filter(\.isProject).map(\.id), frames: frames, current: active.candidate)
            if !node.isProject, let projectID = active.candidate, actualTarget == projectID,
               ProcessInfo.processInfo.systemUptime - active.entered >= 0.08,
               let target = frames[projectID], let frame = placement.frames[node.id] {
                if onDrop(node.id, projectID) {
                    feedback = DropFeedback(projectID: projectID)
                    flight = DropFlight(node: node, frame: frame, origin: finalPoint,
                                        destination: CGPoint(x: target.midX, y: target.midY),
                                        appearance: CanvasAppearance(id: node.id, seed: seed))
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
                return
            }
            let offset = motionEnabled ? motions[node.id]?.offset(at: activeTime) ?? .zero : .zero
            let anchor = CGPoint(x: finalPoint.x - offset.x, y: finalPoint.y - offset.y)
            if let moved = CanvasLayoutEngine.move(node.id, to: anchor,
                geometry: geometry.translatedIntoContent(scrollY: scrollY), placement: placement) {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                    placement.frames[node.id] = moved
                }
            }
        case .cancelled:
            if drag?.id == node.id { cancelDrag() }
        }
    }

    /// 只更新当前手势拥有的节点，用画布内容坐标统一计算下落目标。
    private func moveDrag(_ node: CanvasNode, by translation: CGPoint, motions: [UUID: CanvasMotion]) {
        guard var active = drag, active.id == node.id else { return }
        active.position = active.translated(by: translation, scrollY: rawScrollY)
        if !node.isProject {
            let frames = projectFrames(motions: motions)
            let candidate = CanvasLayoutEngine.target(at: active.position,
                projects: nodes.filter(\.isProject).map(\.id), frames: frames, current: active.candidate)
            if candidate != active.candidate {
                active.candidate = candidate
                active.entered = ProcessInfo.processInfo.systemUptime
                updateHover(candidate, dragging: node.id)
            }
        }
        drag = active
    }

    /// 项目命中范围跟随当前显示的外形和位置。
    private func projectFrames(motions: [UUID: CanvasMotion]) -> [UUID: CGRect] {
        var frames: [UUID: CGRect] = [:]
        let seconds = activeTime
        for node in nodes where node.isProject {
            guard let frame = placement.frames[node.id] else { continue }
            let point = driftPoint(frame: frame, motion: motions[node.id], seconds: seconds)
            frames[node.id] = frame.offsetBy(dx: point.x - frame.midX, dy: point.y - frame.midY)
        }
        return frames
    }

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

    private func cancelDrag() {
        hoverDelay?.cancel()
        drag = nil
        focusedProject = nil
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
    let scrollOffsetForExclusions: CGFloat
    let seed: UInt64
}

private struct CanvasJump {
    let id = UUID()
    let y: CGFloat
}

private struct ActiveDrag {
    let id: UUID
    let origin: CGPoint
    let scrollY: CGFloat
    var position: CGPoint
    var candidate: UUID?
    var entered: TimeInterval = 0

    /// 位移在窗口内获得，补上滚动的差值后还原为画布内容坐标。
    func translated(by translation: CGPoint, scrollY: CGFloat) -> CGPoint {
        CGPoint(x: origin.x + translation.x, y: origin.y + translation.y + scrollY - self.scrollY)
    }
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
}

private enum CanvasTouchEvent {
    case tap, began(CGPoint), moved(CGPoint), ended(CGPoint), cancelled
}

private struct CanvasTouchTarget: UIViewRepresentable {
    let shape: CanvasNodeShape
    var action: (CanvasTouchEvent) -> Void

    /// 节点自己的 UIKit 命中区域兼容 iOS 17，并先于外层滚动画布识别。
    func makeUIView(context: Context) -> HitView { HitView() }

    /// 布局或动画改变节点后，手势使用本次渲染提供的最新状态。
    func updateUIView(_ view: HitView, context: Context) {
        view.shape = shape
        view.recognizer.action = action
    }

    final class HitView: UIView {
        let recognizer = NodeRecognizer()
        var shape = CanvasNodeShape(kind: .oval)

        /// 只安装节点手势，辅助功能由 SwiftUI 节点提供。
        init() {
            super.init(frame: .zero)
            isAccessibilityElement = false
            addGestureRecognizer(recognizer)
        }

        required init?(coder: NSCoder) { nil }

        /// 外形外的空白继续交给画布，临时滚动容器仍可从空白处拖动。
        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            bounds.contains(point) && shape.path(in: bounds).contains(point)
        }
    }

    final class NodeRecognizer: UIGestureRecognizer {
        var action: ((CanvasTouchEvent) -> Void)?
        private var origin: CGPoint?

        /// 仅当触点落在节点内，父滚动手势才等待本节点放行。
        override func shouldBeRequiredToFail(by otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let scroll = otherGestureRecognizer.view as? UIScrollView, scroll.panGestureRecognizer === otherGestureRecognizer,
                  view?.isDescendant(of: scroll) == true else { return false }
            return true
        }

        /// 记录稳定的窗口坐标，节点跟着手指移动时坐标原点不会随之改变。
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            guard origin == nil, touches.count == 1, let touch = touches.first else {
                cancelTouch()
                return
            }
            origin = touch.location(in: view?.window)
        }

        /// 三点位移足以取得拖拽所有权，无需等待长按。
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            guard let translation = translation(of: touches) else { return }
            if state == .possible, hypot(translation.x, translation.y) >= 3 {
                state = .began
                if state == .began { action?(.began(translation)) }
            } else if state == .began || state == .changed {
                state = .changed
                action?(.moved(translation))
            }
        }

        /// 已开始拖动的手指只结算拖动，静止抬手只触发点击。
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            guard let translation = translation(of: touches) else { cancelTouch(); return }
            let wasDragging = state == .began || state == .changed
            state = .ended
            if state == .ended { action?(wasDragging ? .ended(translation) : .tap) }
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

private struct CanvasScrollOffset: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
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
                withAnimation(.easeOut(duration: 0.55)) { rising = true }
                try? await Task.sleep(for: .milliseconds(180))
                if !Task.isCancelled {
                    withAnimation(.easeOut(duration: 0.47)) { fading = true }
                }
            }
    }
}

private extension View {
    @ViewBuilder
    func ifIdea(_ isIdea: Bool, perform action: @escaping () -> Void) -> some View {
        if isIdea { accessibilityAction(named: Text("移入项目"), action) } else { self }
    }
}

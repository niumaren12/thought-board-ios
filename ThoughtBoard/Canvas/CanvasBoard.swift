import SwiftUI
import UIKit

struct CanvasNode: Identifiable, Equatable, Sendable {
    let id: UUID
    let text: String
    var color: String? = nil
    var count = 0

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

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var placement = CanvasPlacement(frames: [:], height: 0)
    @State private var previousSeed: UInt64?
    @State private var jump: CanvasJump?
    @State private var measurements: [UUID: BubbleMeasurement] = [:]
    @State private var drag: ActiveDrag?
    @GestureState private var activeGestureID: UUID?
    @State private var feedback: DropFeedback?
    @State private var flight: DropFlight?
    @State private var flightArrived = false
    @State private var focusedProject: UUID?
    @State private var scrollY: CGFloat = 0
    @State private var settledScrollY: CGFloat = 0
    @State private var scrolling = false
    @State private var scrollPause: Task<Void, Never>?
    @State private var hoverDelay: Task<Void, Never>?
    @State private var activeOffset: TimeInterval = 0
    @State private var resumedAt: Date?
    @ScaledMetric(relativeTo: .body) private var regularHeight: CGFloat = 56
    @ScaledMetric(relativeTo: .body) private var planetDiameter: CGFloat = 102
    @ScaledMetric(relativeTo: .body) private var horizontalTextSpace: CGFloat = 22
    @ScaledMetric(relativeTo: .body) private var measuredPointSize: CGFloat = 14

    private var paused: Bool {
        suspended || scrolling || drag != nil || reduceMotion || voiceOver || !driftEnabled || nodes.isEmpty
    }

    var body: some View {
        GeometryReader { proxy in
            let viewport = Self.geometry(for: proxy)
            let geometry = viewport.translatedIntoContent(scrollY: settledScrollY)
            let request = LayoutRequest(
                items: nodes.map { MeasuredNode(id: $0.id, preview: $0.isProject ? "" : preview($0.text), isProject: $0.isProject) },
                geometry: geometry, seed: seed, metrics: MeasurementMetrics(
                    regularHeight: regularHeight, planetDiameter: planetDiameter,
                    textPadding: horizontalTextSpace, fontSize: measuredPointSize,
                    accessibilitySize: typeSize.isAccessibilitySize
                )
            )
            ScrollViewReader { reader in
                ScrollView {
                if nodes.isEmpty {
                    emptyCanvas(height: proxy.size.height)
                } else {
                    ZStack(alignment: .topLeading) {
                        Color.clear
                        if let jump {
                            VStack(spacing: 0) {
                                Color.clear.frame(height: max(0, jump.y))
                                Color.clear.frame(height: 1).id(jump.id)
                            }
                            .allowsHitTesting(false).accessibilityHidden(true)
                        }
                        TimelineView(.animation(minimumInterval: 1 / 30, paused: paused)) { context in
                            layer(at: context.date, geometry: geometry)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                    .frame(width: proxy.size.width, height: max(proxy.size.height, placement.height))
                }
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
            .coordinateSpace(name: "cosmos-canvas-viewport")
            .scrollIndicators(.hidden)
            .scrollDisabled(drag != nil)
            .background(alignment: .topLeading) { Color.clear.allowsHitTesting(false) }
            .task(id: request) { await arrange(request) }
            .onChange(of: viewport) { _, _ in cancelDrag() }
            .onAppear { updateClock(pausing: paused) }
            .onChange(of: suspended) { _, suspended in
                if suspended { cancelDrag() }
            }
            .onChange(of: activeGestureID) { old, current in
                guard let old, current == nil else { return }
                Task { @MainActor in
                    await Task.yield()
                    if activeGestureID == nil && drag?.id == old { cancelDrag() }
                }
            }
            .onChange(of: paused, initial: true) { _, value in updateClock(pausing: value) }
            .onPreferenceChange(CanvasScrollOffset.self, perform: observeScroll)
            .onDisappear {
                scrollPause?.cancel()
                scrolling = false
                cancelDrag()
                updateClock(pausing: true)
            }
        }
        .accessibilityIdentifier("idea-canvas")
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
                              top: insets.top + 12, bottom: insets.bottom + 12,
                              leading: insets.leading + 22, trailing: insets.trailing + 22)
    }

    private func emptyCanvas(height: CGFloat) -> some View {
        VStack(spacing: 25) {
            Text("念头来了，就留住它。")
                .font(CosmosType.font(15))
                .padding(.horizontal, 24)
                .frame(minHeight: 100)
                .background(Cosmos.surface, in: Ellipse())
            Text("写下第一个念头\n或点右下角开始说")
                .font(CosmosType.font(13))
                .foregroundStyle(contrast == .increased ? Cosmos.accessibleInk : Cosmos.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(5)
        }
        .foregroundStyle(Cosmos.ink)
        .frame(maxWidth: .infinity, minHeight: height)
        .padding(.horizontal, 22)
    }

    /// 只缓存可见预览所需的尺寸，长正文继续保存在数据层。
    private func measure(_ request: LayoutRequest) -> [CanvasItem] {
        var updated: [UUID: BubbleMeasurement] = [:]
        let insetWidth = max(44, request.geometry.size.width - 56)
        let metrics = request.metrics
        let font = UIFont(name: CosmosType.regular, size: metrics.fontSize)
            ?? UIFont.systemFont(ofSize: metrics.fontSize)
        for node in request.items {
            let key = BubbleMeasureKey(node: node, availableWidth: insetWidth, metrics: metrics)
            if let existing = measurements[node.id], existing.key == key {
                updated[node.id] = existing
                continue
            }
            let size: CGSize
            if node.isProject {
                let diameter = min(insetWidth, metrics.planetDiameter)
                size = CGSize(width: diameter, height: diameter)
            } else {
                let maximumWidth = min(insetWidth, metrics.accessibilitySize ? 248 : 174)
                let text = node.preview as NSString
                let textWidth = text.size(withAttributes: [.font: font]).width
                let width = min(maximumWidth, max(81, ceil(textWidth) + metrics.textPadding * 2))
                let box = text.boundingRect(
                    with: CGSize(width: max(1, width - metrics.textPadding * 2), height: font.lineHeight * 2),
                    options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil
                )
                size = CGSize(width: width, height: max(metrics.regularHeight, min(ceil(box.height), font.lineHeight * 2) + 24))
            }
            updated[node.id] = BubbleMeasurement(key: key, size: size)
        }
        measurements = updated
        return request.items.compactMap { node in
            updated[node.id].map { CanvasItem(id: node.id, size: $0.size) }
        }
    }

    private func preview(_ text: String) -> String {
        let head = text.prefix(181)
        return head.count > 180 ? String(head.prefix(180)) + "…" : String(head)
    }

    private func layer(at date: Date, geometry: CanvasGeometry) -> some View {
        let seconds = activeOffset + (resumedAt.map { max(0, date.timeIntervalSince($0)) } ?? 0)
        return ZStack(alignment: .topLeading) {
            GeometryReader { reader in
                Color.clear.preference(key: CanvasScrollOffset.self,
                                       value: -reader.frame(in: .named("cosmos-scroll")).minY)
            }.allowsHitTesting(false)
            ForEach(nodes) { node in
                if let frame = placement.frames[node.id],
                   voiceOver || drag?.id == node.id || frame.maxY >= scrollY - 100 &&
                    frame.minY <= scrollY + geometry.size.height + 100 {
                    let point = driftPoint(for: node.id, frame: frame, seconds: seconds)
                    let dragged = drag?.id == node.id
                    nodeView(node, frame: frame)
                        .position(dragged ? drag?.position ?? point : point)
                        .zIndex(dragged ? 3 : (focusedProject == node.id ? 1 : 0))
                        .opacity(dragged ? 0.92 : 1)
                        .onTapGesture { if drag == nil { onOpen(node) } }
                        .simultaneousGesture(dragGesture(for: node, origin: point, geometry: geometry))
                        .accessibilityElement(children: .ignore)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityLabel(node.isProject ? "项目，\(node.text)，\(node.count) 个念头" : "未归类念头，\(node.text)")
                        .accessibilityAction { onOpen(node) }
                        .ifIdea(!node.isProject) { onChooseProject(node) }
                }
            }
            if let flight {
                nodeView(flight.node, frame: flight.frame)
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
        .coordinateSpace(name: "cosmos-nodes")
    }

    @ViewBuilder
    private func nodeView(_ node: CanvasNode, frame: CGRect) -> some View {
        if let color = node.color {
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 5) {
                    Text(node.text)
                        .font(CosmosType.font(15))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                    Text(node.count.formatted()).font(CosmosType.font(12)).monospacedDigit()
                }
                .foregroundStyle(Cosmos.planetInk(color))
                .padding(.horizontal, 12)
                .frame(width: frame.width, height: frame.height)
                .background(Cosmos.planet(color, increased: contrast == .increased), in: Circle())
                .contentShape(Circle())
                .overlay {
                    if focusedProject == node.id {
                        Circle().strokeBorder(Cosmos.accent.opacity(0.23), lineWidth: 1).padding(-11)
                        Circle().strokeBorder(Cosmos.accent.opacity(0.12), lineWidth: 1).padding(-19)
                    }
                }
                .scaleEffect(focusedProject == node.id && !reduceMotion ? 1.025 : 1)
                if let feedback, feedback.projectID == node.id {
                    PlusOne(reduceMotion: reduceMotion)
                        .id(feedback.id)
                        .offset(x: 6, y: -8)
                        .accessibilityHidden(true)
                }
            }
        } else {
            Text(preview(node.text))
                .font(CosmosType.font(14))
                .foregroundStyle(Cosmos.ink)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .padding(.horizontal, min(horizontalTextSpace, max(6, frame.width / 5)))
                .frame(width: frame.width, height: frame.height)
                .background(Cosmos.surface, in: Ellipse())
                .overlay(Ellipse().strokeBorder(Cosmos.ink.opacity(0.08)))
                .contentShape(Ellipse())
                .scaleEffect(drag?.id == node.id && !reduceMotion ? 1.025 : 1)
        }
    }

    private func driftPoint(for id: UUID, frame: CGRect, seconds: TimeInterval) -> CGPoint {
        guard driftEnabled, !reduceMotion, !voiceOver else { return CGPoint(x: frame.midX, y: frame.midY) }
        let bytes = id.uuid
        let phaseX = Double(bytes.0) / 255 * 2 * .pi
        let phaseY = Double(bytes.1) / 255 * 2 * .pi
        let cycleX = 52 + Double(bytes.2 % 35)
        let cycleY = 60 + Double(bytes.3 % 41)
        let x = (2 + Double(bytes.4 % 4)) * sin(seconds * 2 * .pi / cycleX + phaseX)
        let y = (3 + Double(bytes.5 % 4)) * sin(seconds * 2 * .pi / cycleY + phaseY)
        return CGPoint(x: frame.midX + x, y: frame.midY + y)
    }

    private func updateClock(pausing: Bool) {
        if pausing {
            if let resumedAt { activeOffset += Date().timeIntervalSince(resumedAt) }
            resumedAt = nil
        } else if resumedAt == nil {
            resumedAt = Date()
        }
    }

    /// 从独立计算任务回收新布局，丢弃窗口再次变化后的过期结果。
    private func arrange(_ request: LayoutRequest) async {
        guard request.geometry.size.width > 70, request.geometry.size.height > 0 else { return }
        let previous = placement
        let items = measure(request)
        let firstLayout = previousSeed != request.seed
        let startY = scrollY
        let calculation = Task.detached(priority: .userInitiated) {
            if firstLayout {
                return CanvasLayoutEngine.scatter(items, geometry: request.geometry, seed: request.seed)
            }
            return CanvasLayoutEngine.reflow(items, geometry: request.geometry, previous: previous, preferredY: startY)
        }
        let result = await withTaskCancellationHandler {
            await calculation.value
        } onCancel: {
            calculation.cancel()
        }
        guard !Task.isCancelled else { return }
        placement = result
        previousSeed = request.seed
        if !firstLayout, !previous.frames.isEmpty,
           let added = items.first(where: { previous.frames[$0.id] == nil }),
           let frame = result.frames[added.id], frame.maxY > startY + request.geometry.size.height {
            jump = CanvasJump(y: frame.midY)
        }
    }

    private func observeScroll(_ offset: CGFloat) {
        let current = max(0, offset)
        guard abs(current - scrollY) > 0.5 else { return }
        scrollY = current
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

    private func dragGesture(for node: CanvasNode, origin: CGPoint, geometry: CanvasGeometry) -> some Gesture {
        LongPressGesture(minimumDuration: 0.18)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("cosmos-nodes")))
            .updating($activeGestureID) { value, trackedID, _ in
                if case .second(true, _) = value { trackedID = node.id }
            }
            .onChanged { value in
                guard case .second(true, let movement) = value else { return }
                if drag == nil {
                    drag = ActiveDrag(id: node.id, origin: origin, position: origin)
                }
                guard var active = drag, active.id == node.id else { return }
                if let movement {
                    active.position = CGPoint(x: active.origin.x + movement.translation.width,
                                              y: active.origin.y + movement.translation.height)
                }
                if !node.isProject {
                    let frames = projectFrames()
                    let candidate = CanvasLayoutEngine.target(at: active.position,
                        projects: nodes.filter(\.isProject).map(\.id), frames: frames, current: active.candidate)
                    if candidate != active.candidate {
                        active.candidate = candidate
                        active.entered = Date()
                        updateHover(candidate, dragging: node.id)
                    }
                }
                drag = active
            }
            .onEnded { value in
                guard let active = drag, active.id == node.id else { return }
                defer { cancelDrag() }
                guard case .second(true, let movement) = value, let movement else { return }
                let finalPoint = CGPoint(x: active.origin.x + movement.translation.width,
                                         y: active.origin.y + movement.translation.height)
                let frames = projectFrames()
                let actualTarget = CanvasLayoutEngine.target(at: finalPoint,
                    projects: nodes.filter(\.isProject).map(\.id), frames: frames, current: active.candidate)
                if !node.isProject, let projectID = active.candidate, actualTarget == projectID,
                   Date().timeIntervalSince(active.entered) >= 0.08,
                   let target = frames[projectID], let frame = placement.frames[node.id] {
                    if onDrop(node.id, projectID) {
                        feedback = DropFeedback(projectID: projectID)
                        flight = DropFlight(node: node, frame: frame, origin: finalPoint,
                                            destination: CGPoint(x: target.midX, y: target.midY))
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                    return
                }
                if let moved = CanvasLayoutEngine.move(node.id, to: finalPoint, geometry: geometry,
                                                       placement: placement) {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                        placement.frames[node.id] = moved
                    }
                }
            }
    }

    private func projectFrames() -> [UUID: CGRect] {
        var frames = placement.frames
        let seconds = activeOffset + (resumedAt.map { max(0, Date().timeIntervalSince($0)) } ?? 0)
        for node in nodes where node.isProject {
            guard let frame = frames[node.id] else { continue }
            let point = driftPoint(for: node.id, frame: frame, seconds: seconds)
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

private struct LayoutRequest: Equatable, Sendable {
    let items: [MeasuredNode]
    let geometry: CanvasGeometry
    let seed: UInt64
    let metrics: MeasurementMetrics
}

private struct MeasuredNode: Equatable, Sendable {
    let id: UUID
    let preview: String
    let isProject: Bool
}

private struct MeasurementMetrics: Equatable, Sendable {
    let regularHeight: CGFloat
    let planetDiameter: CGFloat
    let textPadding: CGFloat
    let fontSize: CGFloat
    let accessibilitySize: Bool
}

private struct BubbleMeasureKey: Equatable {
    let node: MeasuredNode
    let availableWidth: CGFloat
    let metrics: MeasurementMetrics
}

private struct BubbleMeasurement {
    let key: BubbleMeasureKey
    let size: CGSize
}

private struct CanvasJump {
    let id = UUID()
    let y: CGFloat
}

private struct ActiveDrag {
    let id: UUID
    let origin: CGPoint
    var position: CGPoint
    var candidate: UUID?
    var entered = Date()
}

private struct DropFeedback {
    let id = UUID()
    let projectID: UUID
}

private struct DropFlight {
    let id = UUID()
    let node: CanvasNode
    let frame: CGRect
    let origin: CGPoint
    let destination: CGPoint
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

import SwiftUI

/// 每个窗口共享一份短句历史。只在状态变更时选句，普通布局刷新复用已有结果。
@Observable @MainActor
final class BoardAppearance {
    private let preferences: AppearancePreferences
    private var presentation = PhrasePresentation()
    @ObservationIgnored var projectPalette = ProjectPalette()
    private(set) var palette = ThemePalette.lavender
    private(set) var greeting = ""
    private(set) var placeholder = ""
    private(set) var date = Date.now

    var daily: Bool {
        didSet { preferences.dailyThemeEnabled = daily; refresh() }
    }
    var fixed: ThemePalette {
        didSet { preferences.fixedPalette = fixed; refresh() }
    }
    var playful: Bool {
        didSet { preferences.playfulPhrasesEnabled = playful; refresh() }
    }

    init() {
        let preferences = AppearancePreferences()
        self.preferences = preferences
        daily = preferences.dailyThemeEnabled
        fixed = preferences.fixedPalette
        playful = preferences.playfulPhrasesEnabled
        refresh()
    }

    var background: Color { Cosmos.color(palette.colors.background) }
    var accent: Color { Cosmos.color(palette.colors.accent) }

    func refresh(now: Date = .now) {
        date = now
        palette = preferences.palette(for: now)
        greeting = phrase(.homeGreeting)
        placeholder = phrase(.composerPlaceholder)
    }

    func phrase(_ scene: PhraseBook.Scene, savedCount: Int? = nil, unfiled: Int? = nil,
                changed: Bool = false) -> String {
        var context = PhraseBook.Context(date: date)
        context.todayIdeaCount = savedCount
        context.unfiledCount = unfiled
        context.isEmpty = unfiled.map { $0 == 0 }
        return presentation.text(scene: scene, context: context, enabled: playful, stateChanged: changed)
    }
}

/// 首页按当前列表编号，整理和备忘录仍使用类型图标。
struct IdeaSummary: View {
    let idea: IdeaRecord
    let index: Int
    var numbered = false
    var project: String?
    var detail: String?
    var selected: Bool?
    @Environment(BoardAppearance.self) private var appearance
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric private var titleSize: CGFloat = 15
    @ScaledMetric private var captionSize: CGFloat = 12

    var body: some View {
        let colors = appearance.palette.colors.tints
        HStack(spacing: 12) {
            Group {
                if numbered {
                    Text(String(format: "%02d", index + 1)).font(.caption.monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.65)
                } else {
                    Image(systemName: idea.entryKind == .memo ? "doc.text" : (idea.entryKind == .todo ? "checkmark" : "bubble.left"))
                        .font(.system(size: 16))
                }
            }
                .frame(width: 32, height: 32)
                .background(Cosmos.color(colors[index % colors.count]), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(idea.entryKind == .memo ? idea.memoTitle : idea.text)
                    .font(.system(size: titleSize, weight: .medium))
                    .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                Text(detail ?? metadata)
                    .font(.system(size: captionSize))
                    .foregroundStyle(Cosmos.color(selected == true ? ThemeTokens.Color.secondaryText : ThemeTokens.Color.tertiaryText))
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .multilineTextAlignment(.leading)
            if let selected {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 24)).accessibilityHidden(true)
            }
        }
        .foregroundStyle(Cosmos.color(ThemeTokens.Color.mainText))
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .frame(minHeight: ThemeTokens.Layout.cardHeight)
        .background(selected == true ? Cosmos.color(ThemeTokens.Color.selectedCard) : .white,
                    in: RoundedRectangle(cornerRadius: ThemeTokens.Layout.cardCornerRadius))
        .shadow(color: .black.opacity(0.05), radius: 3, y: 1)
        .contentShape(Rectangle())
    }

    private var metadata: String {
        let time = idea.createdAt.formatted(date: .omitted, time: .shortened)
        if numbered {
            let stamp = Calendar.current.isDate(idea.createdAt, inSameDayAs: appearance.date)
                ? time : ideaTimeLabel(idea.createdAt) + " " + time
            return [project, idea.isWaiting ? "等等" : nil, stamp, idea.source == .speech ? "语音" : nil].compactMap { $0 }.joined(separator: " · ")
        }
        let day = Calendar.current.isDate(idea.createdAt, inSameDayAs: appearance.date)
            ? (project == nil ? "" : "今天 ") : ideaTimeLabel(idea.createdAt) + " "
        return [day + time, idea.source == .speech ? "语音" : nil, project].compactMap { $0 }.joined(separator: " · ")
    }
}

/// 保持状态与按钮固定。转写变长时，只有正文卡片滚动。
struct ListeningPage: View {
    let capture: VoiceCaptureState
    @Environment(BoardAppearance.self) private var appearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var started = Date.now
    @State private var hint = ""
    @State private var pauseHint = ""
    @ScaledMetric private var transcriptSize: CGFloat = 24

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button(action: capture.cancelQuickCapture) {
                    Text("取消").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("voice-quick-cancel")
                Spacer()
            }
            .overlay {
                Text(timerInterval: started...started.addingTimeInterval(3600), countsDown: false)
                    .monospacedDigit().multilineTextAlignment(.center)
                    .foregroundStyle(Cosmos.secondary)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if capture.phase == .recording {
                    Circle().fill(appearance.accent).frame(width: 10, height: 10)
                        .accessibilityHidden(true)
                }
                Text(capture.phase == .recording ? "正在听" : (capture.inlineStatus ?? "准备收音…"))
                    .foregroundStyle(appearance.accent).bold()
                    .accessibilityIdentifier("voice-quick-status")
                if capture.phase == .recording {
                    Text(capture.secondsLeft.map { "还剩 \($0) 秒" } ?? hint).font(.subheadline).foregroundStyle(Cosmos.secondary).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)
            ScrollViewReader { proxy in
                ScrollView {
                    Text(capture.draft.text)
                        .font(.system(size: transcriptSize))
                        .lineSpacing(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("voice-transcript")
                    Color.clear.frame(height: 1).id("end")
                }
                .onChange(of: capture.draft.text, initial: true) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
                .padding(22)
                .frame(maxWidth: .infinity, maxHeight: 300)
                .background(.white, in: RoundedRectangle(cornerRadius: 28))
                .shadow(color: .black.opacity(0.06), radius: 12, y: 5)
            }
            if let notice = capture.notice {
                Text(notice).font(.subheadline).foregroundStyle(Cosmos.ink)
            } else if !pauseHint.isEmpty {
                Text(pauseHint).font(.subheadline)
            }
            TimelineView(.animation(minimumInterval: 1 / 20, paused: reduceMotion || capture.phase != .recording)) { time in
                HStack(spacing: 5) {
                    ForEach(0..<13, id: \.self) { index in
                        let phase = time.date.timeIntervalSince(started) * 5 + Double(index) * 1.8
                        Capsule().fill(appearance.accent).frame(width: 5, height: 10 + 30 * abs(sin(phase)))
                    }
                }
            }
            .frame(height: 44)
            .accessibilityHidden(true)
            Spacer(minLength: 0)
            Button(action: capture.endQuickCapture) {
                Text("结束").font(.headline).frame(maxWidth: 220, minHeight: 52).contentShape(Capsule())
            }
            .foregroundStyle(.white)
            .background(Cosmos.ink, in: Capsule())
            .layoutPriority(1)
            .disabled(capture.phase == .finalizing)
            .accessibilityIdentifier("voice-quick-stop")
            Text("最长约 \(VoiceCaptureState.QuickCaptureTiming.hardCaptureTimeout.components.seconds) 秒，到点会保留草稿并停止")
                .font(.caption).foregroundStyle(Cosmos.secondary)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Cosmos.ink)
        .padding(.horizontal, 22)
        .padding(.bottom, 12)
        .background(appearance.background.ignoresSafeArea())
        .onChange(of: capture.phase, initial: true) { _, phase in
            if phase == .recording {
                started = .now
                hint = appearance.playful ? appearance.phrase(.voiceStart, changed: true) : ""
            }
        }
        .task(id: capture.draft.text) {
            pauseHint = ""
            guard !capture.draft.text.isEmpty else { return }
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, capture.phase == .recording, capture.notice == nil else { return }
            pauseHint = appearance.phrase(.voicePause, changed: true)
        }
    }
}

/// 时间标题不改变原列表顺序。旧版排序中如果日期交错，分别展示各连续区段。
struct HomeIdeaSection {
    let title: String
    let offset: Int
    var ideas: [IdeaRecord]

    static func group(_ ideas: [IdeaRecord], today: DateInterval?) -> [Self] {
        var result: [Self] = []
        for (index, idea) in ideas.enumerated() {
            let title = today.map { $0.start <= idea.createdAt && idea.createdAt < $0.end } == true ? "今天" : "更早"
            if result.last?.title != title {
                result.append(Self(title: title, offset: index, ideas: []))
            }
            result[result.count - 1].ideas.append(idea)
        }
        return result
    }
}

import AVFoundation
import Combine
import SwiftUI
import UIKit

@MainActor
struct VoiceCaptureView: View {
    let capture: VoiceCaptureState
    let onSave: (String, UUID, UUID?) throws -> Void
    let onClose: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var askToDiscard = false
    @State private var followsTranscript = true

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.height < 520
            VStack(spacing: 0) {
                header(compact: compact)
                transcriptPane
                    .padding(.horizontal, 34)
                    .padding(.top, compact ? 10 : 64)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .layoutPriority(1)
                if capture.phase != .editing { meter(compact: compact) }
                statusPanel
                    .padding(.horizontal, 22)
                    .padding(.top, compact ? 8 : 18)
                    .padding(.bottom, compact ? 4 : 16)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { controls }
        .background(Cosmos.canvas.ignoresSafeArea())
        .contentShape(Rectangle())
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { capture.sceneActive() }
            else { capture.sceneInactive(background: phase == .background) }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: RunLoop.main)) { note in
            let value = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            if value == AVAudioSession.InterruptionType.began.rawValue { capture.interrupted() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: RunLoop.main)) { note in
            handleRouteChange(note)
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification)
            .receive(on: RunLoop.main)) { _ in
            capture.interrupted()
        }
        .onDisappear { capture.leave() }
        .alert("放弃这段文字？", isPresented: $askToDiscard) {
            Button("继续编辑", role: .cancel) {}
            Button("放弃", role: .destructive) {
                if capture.discard() { onClose() }
            }
        }
    }

    private var secondary: Color { contrast == .increased ? Cosmos.accessibleInk : Cosmos.secondary }

    private func header(compact: Bool) -> some View {
        VStack(spacing: compact ? 4 : 45) {
            Text("语音快记")
                .font(CosmosType.font(13))
                .foregroundStyle(secondary)
            if !compact {
                Text("想到哪里，就说到哪里。")
                    .font(CosmosType.font(17))
                    .foregroundStyle(Cosmos.ink)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 22)
        .padding(.top, compact ? 4 : 24)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var transcriptPane: some View {
        if capture.phase == .editing {
            TextEditor(text: Binding(get: { capture.draft.text }, set: { capture.updateText($0) }))
                .font(CosmosType.font(23))
                .foregroundStyle(Cosmos.ink)
                .lineSpacing(11)
                .scrollContentBackground(.hidden)
                .background(Cosmos.surface, in: RoundedRectangle(cornerRadius: 20))
                .accessibilityLabel("校对念头文字")
                .accessibilityIdentifier("voice-edit-text")
        } else {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(transcript)
                            .font(CosmosType.font(23))
                            .lineSpacing(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("voice-transcript")
                        Color.clear.frame(height: 1).id("latest-transcript")
                    }
                }
                .simultaneousGesture(DragGesture(minimumDistance: 6).onChanged { value in
                    if value.translation.height > 5 { followsTranscript = false }
                })
                .onChange(of: capture.draft.text) { _, _ in
                    if followsTranscript { reader.scrollTo("latest-transcript", anchor: .bottom) }
                }
                .overlay(alignment: .bottomTrailing) {
                    if !followsTranscript {
                        Button("回到最新") {
                            followsTranscript = true
                            reader.scrollTo("latest-transcript", anchor: .bottom)
                        }
                        .font(CosmosType.font(13))
                        .foregroundStyle(Cosmos.ink)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(Cosmos.surface, in: Capsule())
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var transcript: AttributedString {
        var text = AttributedString(capture.draft.text)
        text.foregroundColor = Cosmos.ink
        if capture.unstableSuffixLength > 0,
           capture.unstableSuffixLength <= text.characters.count {
            let start = text.characters.index(text.endIndex, offsetBy: -capture.unstableSuffixLength)
            text[start..<text.endIndex].foregroundColor = secondary
        }
        return text
    }

    private func meter(compact: Bool) -> some View {
        VStack(spacing: compact ? 2 : 15) {
            HStack(spacing: 5) {
                ForEach(0..<17, id: \.self) { index in
                    let position = Double(index - 8) / 8
                    let envelope = (1 - abs(position) * 0.83) * (index.isMultiple(of: 2) ? 0.72 : 1)
                    Capsule()
                        .fill(Cosmos.accent.opacity(0.50))
                        .frame(width: 3, height: 4 + (compact ? 20 : 38) * capture.level * envelope)
                }
            }
            .frame(height: compact ? 24 : 44)
            .animation(reduceMotion ? nil : .linear(duration: 0.06), value: capture.level)
            if capture.phase == .recording {
                TimelineView(.periodic(from: .now, by: 1)) { _ in timerText }
            } else {
                timerText
            }
        }
        .padding(.bottom, compact ? 0 : 104)
        .accessibilityHidden(true)
    }

    private var timerText: some View {
        Text(capture.formattedDuration())
            .font(CosmosType.font(13))
            .monospacedDigit()
            .foregroundStyle(secondary)
    }

    private var statusPanel: some View {
        VStack(spacing: 4) {
            Text(capture.notice ?? statusText)
                .font(CosmosType.font(12))
                .foregroundStyle(secondary)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("voice-status")
            if capture.draftWriteFailed {
                Text("暂时没能自动保留草稿。")
                    .font(CosmosType.font(12))
                    .foregroundStyle(Cosmos.danger)
            }
            if capture.canSwitchToText || capture.phase == .draftUnavailable {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) { recoveryActions }
                    VStack(spacing: 2) { recoveryActions }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 18)
    }

    @ViewBuilder
    private var recoveryActions: some View {
        if capture.phase == .denied {
            slimAction("去设置") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        }
        if capture.phase == .draftUnavailable {
            slimAction("再试一次") { capture.open() }
        } else if capture.canSwitchToText {
            slimAction("改用文字") { capture.useEditableText() }
        }
    }

    private func slimAction(_ label: String, action: @escaping () -> Void) -> some View {
        Button(label, action: action)
            .font(CosmosType.font(13))
            .foregroundStyle(Cosmos.ink)
            .frame(minWidth: 44, minHeight: 44)
            .buttonStyle(.plain)
    }

    private var statusText: String {
        switch capture.phase {
        case .idle: return "按住麦克风说话。"
        case .preparing: return "正在准备…"
        case .requestingPermission: return "正在等待语音权限…"
        case .recording: return "正在聆听 · 本机转写"
        case .finalizing: return "正在收好…"
        case .editing: return "校对后保存这个念头。"
        default: return ""
        }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            RoundControl(icon: "xmark", label: "取消语音快记", size: 58) { requestClose() }
                .accessibilityIdentifier("voice-cancel")
            holdControl
            RoundControl(icon: "checkmark", label: "保存念头", filled: true, size: 58) {
                if capture.confirmSave(onSave) { onClose() }
            }
                .disabled(!capture.canSave)
                .opacity(capture.canSave ? 1 : 0.48)
                .accessibilityIdentifier("voice-save")
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 7)
        .background(Cosmos.canvas)
    }

    private var centerText: String {
        switch capture.phase {
        case .idle, .editing, .denied, .unavailable: return "按住说话"
        case .recording, .preparing, .requestingPermission:
            return capture.accessibilityRecording ? "结束录音" : "松手结束"
        default: return ""
        }
    }

    /// 保持控件身份稳定，录音、校对切换时仍能接收原触点的松手。
    private var holdControl: some View {
        let enabled = capture.canBeginPress || [.recording, .preparing, .requestingPermission].contains(capture.phase)
        return Text(centerText)
                .font(CosmosType.font(14))
                .foregroundStyle(enabled ? Cosmos.ink : secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(enabled ? Cosmos.surface : Color.clear, in: Capsule())
                .overlay { if enabled { Capsule().strokeBorder(Cosmos.line) } }
                .accessibilityHidden(true)
                .overlay {
                    VoicePressControl(label: centerText,
                                      hint: capture.canBeginPress ? "双击可开始录音" : nil,
                                      identifier: "voice-hold", enabled: enabled, onPress: capture.press)
                        .accessibilityHidden(!enabled)
                }
    }

    /// 先保留当前文字，再由用户确认是否清除本机草稿。
    private func requestClose() {
        capture.interrupted()
        if capture.hasText {
            askToDiscard = true
        } else {
            capture.leave()
            onClose()
        }
    }

    private func handleRouteChange(_ note: Notification) {
        let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
        guard let raw, let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
        switch reason {
        case .newDeviceAvailable, .oldDeviceUnavailable, .override, .routeConfigurationChange:
            let previous = note.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription
            let current = AVAudioSession.sharedInstance().currentRoute
            if previous?.inputs.map(\.uid) == current.inputs.map(\.uid),
               previous?.outputs.map(\.uid) == current.outputs.map(\.uid) { return }
            capture.interrupted()
        default: break
        }
    }
}

import AVFoundation
import SwiftUI

@MainActor
func makeSpeechCaptureService() -> any SpeechCaptureService {
    #if DEBUG && targetEnvironment(simulator)
    let environment = ProcessInfo.processInfo.environment
    if environment["THOUGHT_BOARD_UI_TEST_STORE"] != nil {
        switch environment["THOUGHT_BOARD_UI_TEST_VOICE"] {
        case "1": return UITestSpeechCapture()
        case "setup-unavailable": return UITestSpeechCapture(needsPermission: true, unavailable: true)
        case "unavailable": return UITestSpeechCapture(unavailable: true)
        default: break
        }
    }
    #endif
    return OnDeviceSpeechCapture()
}

extension VoiceCaptureState {
    var inlineStatus: String? {
        switch phase {
        case .requestingPermission, .preparing: "准备收音…"
        case .recording:
            if cancelArmed { "松开取消 · 滑回来继续说" }
            else if accessibilityRecording || isQuickCapture { notice ?? "正在听" }
            else { notice ?? "正在听 · 上滑取消" }
        case .finalizing: "正在整理转写…"
        default: notice ?? (draftWriteFailed ? "文字暂时保留在本页。" : nil)
        }
    }
}

struct InlineVoiceButton: View {
    let capture: VoiceCaptureState
    let size: CGFloat
    let identifier: String
    let onPress: (VoicePressEvent) -> Void
    /// 输入条的深色圆比触摸区小，编辑页维持原尺寸。
    var touchInset: CGFloat = 0

    var body: some View {
        let recording = capture.phase == .recording
        ZStack {
            Circle().fill(capture.cancelArmed ? Color.red : Cosmos.ink)
                .opacity(capture.phase == .finalizing ? 0.68 : 1)
            Image(systemName: recording ? "waveform" : "mic")
                .font(.system(size: size * 0.35, weight: .medium))
                .foregroundStyle(Cosmos.surface)
        }
        .padding(touchInset)
        .accessibilityHidden(true)
        .overlay {
            VoicePressControl(label: capture.accessibilityRecording ? "结束本次录音" : "按住说话",
                              hint: capture.inlineStatus, identifier: identifier, onPress: onPress)
        }
        .frame(width: size + 2 * touchInset, height: size + 2 * touchInset)
    }
}

/// 音频中断统一通知当前编辑器，回到前台保持停止收音。
struct VoiceCaptureLifecycle: ViewModifier {
    var capture: VoiceCaptureState?
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { capture?.sceneActive() }
                else { capture?.sceneInactive(background: phase == .background) }
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
                .receive(on: RunLoop.main)) { note in
                let value = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                if value == AVAudioSession.InterruptionType.began.rawValue { capture?.interrupted() }
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
                .receive(on: RunLoop.main), perform: handleRouteChange)
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification)
                .receive(on: RunLoop.main)) { _ in
                capture?.interrupted()
            }
    }

    /// 只有实际改变输入或输出设备的路由事件才结束当前录音。
    private func handleRouteChange(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
        switch reason {
        case .newDeviceAvailable, .oldDeviceUnavailable, .override, .routeConfigurationChange:
            let previous = note.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription
            let current = AVAudioSession.sharedInstance().currentRoute
            if previous?.inputs.map(\.uid) == current.inputs.map(\.uid),
               previous?.outputs.map(\.uid) == current.outputs.map(\.uid) { return }
            capture?.interrupted()
        default: break
        }
    }
}

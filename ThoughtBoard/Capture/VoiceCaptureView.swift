import AVFoundation
import Combine
import SwiftUI

/// 按住录音时画布保持可见，音频中断统一通知正在显示的输入栏。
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

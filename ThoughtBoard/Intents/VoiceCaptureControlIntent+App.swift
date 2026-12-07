import AppIntents

@available(iOS 18.0, *)
extension VoiceCaptureControlIntent {
    /// 只在主 App 中接入首页的单次请求，前台页面继续负责权限检查和录音。
    @MainActor
    func perform() async throws -> some IntentResult {
        switch target {
        case .voice:
            QuickCaptureEntry.shared.submit(.voice)
        }
        return .result()
    }
}

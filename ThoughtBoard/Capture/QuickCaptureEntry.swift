import Foundation
import Observation

enum QuickCaptureMode: Equatable {
    case keyboard, voice

    /// 只接受约定的两个入口，未知参数、路径或链接不会开启麦克风。
    init?(url: URL) {
        guard let url = URLComponents(url: url, resolvingAgainstBaseURL: false),
              url.scheme == "thoughtboard", url.host == "capture", url.path.isEmpty,
              url.user == nil, url.password == nil, url.port == nil, url.fragment == nil else { return nil }
        switch url.queryItems ?? [] {
        case []: self = .keyboard
        case [URLQueryItem(name: "mode", value: "voice")]: self = .voice
        default: return nil
        }
    }
}

/// 冷启动先收下来自系统的单次请求，首页进入前台后才取走。
@MainActor
@Observable
final class QuickCaptureEntry {
    struct Request: Identifiable {
        let id = UUID()
        let mode: QuickCaptureMode
    }

    static let shared = QuickCaptureEntry()
    private(set) var pending: Request?

    func submit(_ mode: QuickCaptureMode) { pending = Request(mode: mode) }

    func take() -> QuickCaptureMode? {
        let mode = pending?.mode
        pending = nil
        return mode
    }
}

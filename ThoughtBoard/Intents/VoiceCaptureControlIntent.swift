import AppIntents

/// 控制中心打开的目的地为固定枚举，可由 iPhone App 和小组件扩展共同编译。
@available(iOS 18.0, *)
enum VoiceCaptureControlDestination: String, AppEnum {
    case voice

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "快记入口")
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .voice: DisplayRepresentation(title: "语音快记")
    ]
}

/// 控制中心的专用入口。解锁后才允许系统打开主 App。
@available(iOS 18.0, *)
struct VoiceCaptureControlIntent: OpenIntent {
    static let title: LocalizedStringResource = "打开语音快记"
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static let isDiscoverable = false

    @Parameter(title: "入口")
    var target: VoiceCaptureControlDestination

    init() {}

    init(target: VoiceCaptureControlDestination) {
        self.target = target
    }
}

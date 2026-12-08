import AppIntents
import Foundation

/// 接收快捷指令或 Siri 听写结果，直接保存到未归类。
struct CaptureThoughtIntent: AppIntent {
    static let title: LocalizedStringResource = "记一个念头"
    static let description: IntentDescription? = IntentDescription("把一句话存入小念头的未归类列表。")
    static var openAppWhenRun: Bool { false }

    @Parameter(title: "念头", requestValueDialog: "想记下什么？")
    var text: String

    private let requestID = UUID()

    static var parameterSummary: some ParameterSummary {
        Summary("记下 \(\.$text)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let url = BoardRepository.sharedStoreDirectory?.appending(path: BoardRepository.storeFilename)
        do {
            try QuickCaptureStore.saveText(text, id: requestID, storeURL: url)
        } catch BoardRepositoryError.blankIdea {
            return .result(dialog: IntentDialog(stringLiteral: BoardRepositoryError.blankIdea.localizedDescription))
        } catch BoardRepositoryError.storeUnavailable {
            return .result(dialog: "请先打开一次小念头，再试一次")
        }
        return .result(dialog: "已记下")
    }
}

/// 由快捷指令显式打开首页语音入口，收音仍由前台页面执行。
struct CaptureVoiceThoughtIntent: AppIntent {
    static let title: LocalizedStringResource = "语音记一个念头"
    static let description: IntentDescription? = IntentDescription("打开小念头并开始语音快记。")
    static var openAppWhenRun: Bool { true }

    @available(iOS 26.0, *)
    static let supportedModes: IntentModes = .foreground(.immediate)

    @MainActor
    func perform() async throws -> some IntentResult {
        QuickCaptureEntry.shared.submit(.voice)
        return .result()
    }
}

struct ThoughtBoardShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: CaptureThoughtIntent(),
                    phrases: ["用\(.applicationName)记一个念头"],
                    shortTitle: "记一个念头", systemImageName: "square.and.pencil")
        AppShortcut(intent: CaptureVoiceThoughtIntent(),
                    phrases: ["用\(.applicationName)语音记一个念头"],
                    shortTitle: "语音记一个念头", systemImageName: "waveform")
    }
}

import SwiftUI
import WidgetKit

@main
struct QuickCaptureWidgetBundle: WidgetBundle {
    var body: some Widget {
        LockScreenVoiceCaptureWidget()
        if #available(iOS 18.0, *) {
            VoiceCaptureControl()
        }
    }
}

private enum VoiceCaptureWidgetAppearance {
    static let title: LocalizedStringKey = "语音快记"
    static let symbol = "mic.fill"
}

private struct LockScreenVoiceCaptureWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.local.c53a19.thoughtboard.lock-screen-voice",
                            provider: VoiceCaptureProvider()) { _ in
            VoiceCaptureLockScreenView()
                .widgetURL(URL(string: "thoughtboard://capture?mode=voice"))
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("语音快记")
        .description("解锁后打开小念头并开始录音。")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular])
    }
}

private struct VoiceCaptureLockScreenView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if family == .accessoryCircular {
                Image(systemName: VoiceCaptureWidgetAppearance.symbol)
                    .font(.system(size: 23, weight: .semibold))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Label(VoiceCaptureWidgetAppearance.title, systemImage: VoiceCaptureWidgetAppearance.symbol)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .foregroundStyle(.primary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(VoiceCaptureWidgetAppearance.title))
    }
}

/// 入口不展示念头数据，保持系统的静态时间线。
private struct VoiceCaptureProvider: TimelineProvider {
    struct Entry: TimelineEntry {
        let date: Date
    }

    func placeholder(in context: Context) -> Entry { Entry(date: .now) }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(placeholder(in: context))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [placeholder(in: context)], policy: .never))
    }
}

@available(iOS 18.0, *)
private struct VoiceCaptureControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.local.c53a19.thoughtboard.control-voice") {
            ControlWidgetButton(action: VoiceCaptureControlIntent(target: .voice)) {
                Label(VoiceCaptureWidgetAppearance.title, systemImage: VoiceCaptureWidgetAppearance.symbol)
                    .accessibilityLabel(Text(VoiceCaptureWidgetAppearance.title))
            }
        }
        .displayName("语音快记")
        .description("解锁后打开小念头并开始录音。")
    }
}

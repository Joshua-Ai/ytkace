import ActivityKit
import SwiftUI
import WidgetKit

@main
struct YTKACELiveActivityBundle: WidgetBundle {
    var body: some Widget {
        DownloadLiveActivity()
    }
}

struct DownloadLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DownloadActivityAttributes.self) { context in
            // Lock screen / banner presentation (iPhone 11 has no Dynamic Island).
            HStack(spacing: 12) {
                Image(systemName: context.state.finished
                        ? (context.state.success ? "checkmark.circle.fill" : "xmark.circle.fill")
                        : "arrow.down.circle.fill")
                    .font(.title2)
                    .foregroundStyle(context.state.finished && context.state.success
                                     ? .green : .red)
                VStack(alignment: .leading, spacing: 4) {
                    Text(context.state.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(context.state.stage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    ProgressView(value: context.state.progress)
                        .tint(context.state.finished && context.state.success
                              ? .green : .red)
                }
                Text("\(Int(context.state.progress * 100))%")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
            }
            .padding()
            .activityBackgroundTint(Color.black.opacity(0.85))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: context.state.finished
                            ? (context.state.success ? "checkmark.circle.fill" : "xmark.circle.fill")
                            : "arrow.down.circle.fill")
                        .foregroundStyle(context.state.finished && context.state.success
                                         ? .green : .red)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.state.title).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(Int(context.state.progress * 100))%")
                        .monospacedDigit()
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ProgressView(value: context.state.progress)
                        .tint(context.state.finished && context.state.success
                              ? .green : .red)
                }
            } compactLeading: {
                Image(systemName: context.state.finished
                        ? (context.state.success ? "checkmark.circle.fill" : "xmark.circle.fill")
                        : "arrow.down.circle.fill")
                    .foregroundStyle(context.state.finished && context.state.success
                                     ? .green : .red)
            } compactTrailing: {
                Text("\(Int(context.state.progress * 100))%")
                    .monospacedDigit()
            } minimal: {
                Image(systemName: context.state.finished
                        ? (context.state.success ? "checkmark.circle.fill" : "xmark.circle.fill")
                        : "arrow.down.circle.fill")
                    .foregroundStyle(context.state.finished && context.state.success
                                     ? .green : .red)
            }
        }
    }
}

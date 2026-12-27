// Widget extension that draws the recording indicator in the Dynamic Island.
// Built directly by scripts/build_app.sh because SwiftPM has no app extension product type.
import ActivityKit
import SwiftUI
import WidgetKit

private struct RecordingDot: View {
    var body: some View {
        Circle()
            .fill(.red)
            .frame(width: 11, height: 11)
            .accessibilityLabel("Recording screen")
    }
}

private struct RecordingDetails: View {
    let startDate: Date

    var body: some View {
        HStack(spacing: 8) {
            RecordingDot()
            Text("Recording screen")
            Text(startDate, style: .timer)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }
}

struct RecordingActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ScreenRecordingAttributes.self) { context in
            RecordingDetails(startDate: context.attributes.startDate)
                .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) {
                    RecordingDetails(startDate: context.attributes.startDate)
                }
            } compactLeading: {
                RecordingDot()
            } compactTrailing: {
                EmptyView()
            } minimal: {
                RecordingDot()
            }
        }
    }
}

@main
struct RecordingActivityWidgetBundle: WidgetBundle {
    var body: some Widget {
        RecordingActivityWidget()
    }
}

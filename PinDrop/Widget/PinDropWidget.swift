import ActivityKit
import SwiftUI
import WidgetKit

private let coral = Color(red: 0.94, green: 0.32, blue: 0.31)

@main
struct PinDropWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SpoofAttributes.self) { context in
            HStack(spacing: 14) {
                Image(systemName: icon(context)).font(.largeTitle).foregroundStyle(coral)
                VStack(alignment: .leading) {
                    Text(title(context)).font(.headline)
                    Text(context.state.detail).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: icon(context)).font(.title).foregroundStyle(coral)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(title(context)).font(.headline)
                    Text(context.state.detail).font(.subheadline.monospacedDigit())
                }
            } compactLeading: {
                Image(systemName: icon(context)).foregroundStyle(coral)
            } compactTrailing: {
                Text(context.isStale ? "?" : "On")
            } minimal: {
                Image(systemName: icon(context)).foregroundStyle(coral)
            }
        }
    }

    // Stale means the app stopped updating, so don't claim spoofing is still on.
    private func title(_ c: ActivityViewContext<SpoofAttributes>) -> String {
        c.isStale ? "PinDrop may have stopped" : c.state.title
    }

    private func icon(_ c: ActivityViewContext<SpoofAttributes>) -> String {
        c.isStale || c.state.title != "Spoofing on" ? "exclamationmark.triangle.fill" : "mappin.circle.fill"
    }
}

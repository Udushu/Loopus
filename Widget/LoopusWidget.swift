import SwiftUI
import WidgetKit

@main
struct LoopusWidgetBundle: WidgetBundle {
    var body: some Widget {
        GlanceWidget()
    }
}

/// The Home Screen widget (ADR 0019): the current glucose, insulin on board and Loop's forecast, small and
/// medium. Tapping it opens Loopus.
/// Display only: it is not monitoring and never an alarm.
struct GlanceWidget: Widget {
    static let kind = "LoopusGlance"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: GlanceProvider()) { entry in
            // The view sets its own background: its colour follows the app's Light/Dark setting.
            GlanceWidgetView(entry: entry)
        }
        .configurationDisplayName("Glucose")
        .description("The latest reading, insulin on board and Loop's forecast from your Nightscout site. iOS decides when it updates. Not an alarm.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

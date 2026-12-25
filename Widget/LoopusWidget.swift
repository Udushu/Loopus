import SwiftUI
import WidgetKit

@main
struct LoopusWidgetBundle: WidgetBundle {
    var body: some Widget {
        GlanceWidget()
    }
}

/// The Home Screen widget (ADR 0018): the current glucose, small and medium. Tapping it opens Loopus.
/// Display only: it is not monitoring and never an alarm.
struct GlanceWidget: Widget {
    static let kind = "LoopusGlance"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: GlanceProvider()) { entry in
            GlanceWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    Theme(palette: entry.palette).plate
                }
        }
        .configurationDisplayName("Glucose")
        .description("The latest reading from your Nightscout site, with its age. iOS decides when it updates. Not an alarm.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

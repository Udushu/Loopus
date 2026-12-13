import SwiftUI

struct InsulinView: View {
    var body: some View {
        PhasePlaceholder(
            title: "Insulin",
            heading: "Insulin reporting arrives in Phase 3",
            systemImage: "drop",
            description: "Total daily insulin, basal and bolus splits, and coverage will only be shown after the real Nightscout schema has been mapped. Confirmed, estimated and unknown insulin will be kept separate. No dose recommendations."
        )
    }
}

struct AnalysisView: View {
    var body: some View {
        PhasePlaceholder(
            title: "Analysis",
            heading: "Analysis arrives in Phase 4",
            systemImage: "magnifyingglass",
            description: "Time windows, meal episodes, overnight patterns and forecast error. Descriptive only, with coverage and confounders shown."
        )
    }
}

/// A tab whose content belongs to a later phase. Thin heading, secondary text, no system blue.
private struct PhasePlaceholder: View {
    let title: String
    let heading: String
    let systemImage: String
    let description: String
    @Environment(\.theme) private var theme

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    DemoBadge()
                    ContentUnavailableView {
                        Label {
                            Text(heading)
                                .font(.system(.title, weight: .thin))
                                .foregroundStyle(theme.ink)
                        } icon: {
                            Image(systemName: systemImage)
                                .fontWeight(.thin)
                                .foregroundStyle(theme.ink2)
                        }
                    } description: {
                        Text(description)
                            .font(.footnote)
                            .foregroundStyle(theme.ink2)
                    }
                    .padding(.top, 24)
                }
                .padding(.horizontal, 20)
            }
            .groundBackground()
            .navigationTitle(title)
        }
    }
}

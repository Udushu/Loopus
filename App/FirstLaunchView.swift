import SwiftUI

/// Shown until a connection is set up or demo mode is chosen.
struct FirstLaunchView: View {
    let onExplore: () -> Void
    @Environment(\.theme) private var theme
    @State private var showConnect = false

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                BrandMark(size: 112)
                    .shadow(color: Color.black.opacity(0.16), radius: 10, x: 0, y: 4)
                    .padding(.top, 72)
                Text("Loopus")
                    .font(.system(size: 40, weight: .thin))
                    .tracking(-1)
                    .foregroundStyle(theme.ink)
                    .padding(.top, 20)
                Text("A calm, read-only view of Nightscout data from DIY Loop, with the source and age of every reading.")
                    .font(.body)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(theme.ink2)
                    .padding(.top, 10)

                VStack(spacing: 12) {
                    Button("Explore with synthetic data", action: onExplore)
                        .buttonStyle(PrimaryButtonStyle())
                        .accessibilityIdentifier("exploreDemo")
                    Button("Connect Nightscout") { showConnect = true }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityIdentifier("connectNightscout")
                    Text("You need your site address and a read-only access token.")
                        .font(.footnote)
                        .foregroundStyle(theme.ink2)
                }
                .padding(.top, 40)

                Text("Read-only. Loopus never sends commands to Loop, changes pump settings or recommends doses. It is not an alarm.")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(theme.ink2)
                    .padding(.top, 28)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .groundBackground()
        .sheet(isPresented: $showConnect) {
            NavigationStack {
                ConnectionForm()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { showConnect = false }
                        }
                    }
            }
        }
    }
}

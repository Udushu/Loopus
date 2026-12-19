import Charts
import Domain
import SwiftUI

/// Reading callout for glucose charts (ADR 0016), used on Live and on a meal.
///
/// Touch and hold the plot, then slide: the callout latches to the nearest reading and shows its
/// value and time. Lift the finger and the callout stays; a short tap anywhere on the plot, the callout
/// included, closes it. Hold and slide again to move it. The hold before the slide keeps vertical scrolling of the screen working.
/// Only measured readings are picked, never a forecast or a point inside a gap.
struct ReadingPicker: View {
    /// How the chart's x axis shows time.
    enum TimeAxis {
        /// x is a `Date`.
        case date
        /// x is minutes (`Double`) from this time, as on the meal chart.
        case minutes(from: Date)
    }

    let proxy: ChartProxy
    /// Sorted by time, oldest first.
    let samples: [GlucoseSample]
    let unit: GlucoseUnit
    var axis: TimeAxis = .date
    /// The second line of the callout.
    var timeText: (Date) -> String = LiveFormat.time
    @Binding var picked: GlucoseSample?
    @Environment(\.theme) private var theme
    /// True while a hold and slide is under way; reset by SwiftUI when it ends or is cancelled.
    @GestureState private var sliding = false
    /// When the last hold and slide moved or ended.
    @State private var slideEnded = Date.distantPast

    var body: some View {
        GeometryReader { geo in
            if let frame = proxy.plotFrame {
                let plot = geo[frame]
                ZStack(alignment: .topLeading) {
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        // Two separate gestures: hold and slide, and a tap. The tap is simultaneous, so
                        // the hold, which waits for its quarter second, cannot swallow it (ADR 0016).
                        .gesture(
                            LongPressGesture(minimumDuration: 0.25)
                                .sequenced(before: DragGesture(minimumDistance: 0))
                                .updating($sliding) { value, state, _ in
                                    if case .second(true, _) = value { state = true }
                                }
                                .onChanged { value in
                                    if case .second(true, let drag?) = value {
                                        picked = reading(at: drag.location.x, plot: plot)
                                        slideEnded = .now
                                    }
                                }
                                .onEnded { _ in slideEnded = .now }
                        )
                        .simultaneousGesture(
                            SpatialTapGesture().onEnded { value in
                                // The lift at the end of a hold can also count as a tap. It must not
                                // close the callout the hold just opened.
                                guard !sliding, Date.now.timeIntervalSince(slideEnded) > 0.3 else { return }
                                // A tap on an open callout, or anywhere on the plot, closes it and the
                                // chart is back to its default state. With no callout, a tap opens one.
                                picked = picked == nil ? reading(at: value.location.x, plot: plot) : nil
                            }
                        )
                    if let picked {
                        callout(for: picked, in: plot)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }
        }
        .sensoryFeedback(.selection, trigger: picked?.id)
        .accessibilityHidden(true)
    }

    /// The open callout for the chart's accessibility value, or "" when none is open.
    /// VoiceOver reads it, and the UI test checks that a tap opens and closes the callout.
    static func spoken(_ picked: GlucoseSample?, unit: GlucoseUnit, time: (Date) -> String) -> String {
        guard let picked else { return "" }
        return ". Callout: \(picked.glucose.formatted(in: unit)) \(unit.symbol), \(time(picked.measuredAt))"
    }

    private func position(forTime date: Date) -> CGFloat? {
        switch axis {
        case .date: proxy.position(forX: date)
        case .minutes(let origin): proxy.position(forX: date.timeIntervalSince(origin) / 60)
        }
    }

    private func time(atPlotX x: CGFloat) -> Date? {
        switch axis {
        case .date: proxy.value(atX: x, as: Date.self)
        case .minutes(let origin): proxy.value(atX: x, as: Double.self).map { origin.addingTimeInterval($0 * 60) }
        }
    }

    private func reading(at x: CGFloat, plot: CGRect) -> GlucoseSample? {
        let clamped = min(max(x, plot.minX), plot.maxX)
        guard let date = time(atPlotX: clamped - plot.minX) else { return nil }
        return GlucoseSample.nearest(to: date, in: samples)
    }

    /// A rule through the plot at the reading, a ring on it, and a small plate with value and time.
    /// The plate sits above the reading, or below it when there is no room above, and stays inside the plot.
    @ViewBuilder
    private func callout(for sample: GlucoseSample, in plot: CGRect) -> some View {
        if let px = position(forTime: sample.measuredAt),
           let py = proxy.position(forY: sample.glucose.value(in: unit)) {
            let x = plot.minX + px, y = plot.minY + py
            let gap: CGFloat = 10
            Path { p in
                p.move(to: CGPoint(x: x, y: plot.minY))
                p.addLine(to: CGPoint(x: x, y: plot.maxY))
            }
            .stroke(theme.ink2, style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
            .allowsHitTesting(false)
            Circle()
                .fill(theme.ground)
                .overlay(Circle().stroke(theme.accent, lineWidth: 2))
                .frame(width: 11, height: 11)
                .offset(x: x - 5.5, y: y - 5.5)
                .allowsHitTesting(false)
            Color.clear.overlay(alignment: .topLeading) {
                VStack(spacing: 1) {
                    Text("\(sample.glucose.formatted(in: unit)) \(unit.symbol)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.ink)
                    Text(timeText(sample.measuredAt))
                        .font(.caption2)
                        .foregroundStyle(theme.ink2)
                }
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(theme.plate, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(theme.hair, lineWidth: 1))
                .alignmentGuide(.leading) { d in
                    -min(max(x - d.width / 2, plot.minX), max(plot.maxX - d.width, plot.minX))
                }
                .alignmentGuide(.top) { d in
                    let above = y - gap - d.height
                    return -(above >= plot.minY ? above : min(y + gap, plot.maxY - d.height))
                }
            }
            .allowsHitTesting(false)
        }
    }
}

import Domain
import SwiftUI

/// The last 24 hours of boluses and carbs, newest first, grouped by day (ADR 0006, spec L02).
/// Automatic boluses fold into one row per day with a count. Amounts are as uploaded by Loop.
/// No totals: insulin is never added up on Live (spec §6.2).
struct TreatmentListView: View {
    @Environment(LiveData.self) private var store
    @Environment(\.theme) private var theme
    let now: Date

    private enum Entry: Identifiable {
        case bolus(BolusRecord)
        case carbs(CarbRecord)

        var id: String {
            switch self {
            case .bolus(let b): "b-\(b.id)"
            case .carbs(let c): "c-\(c.id)"
            }
        }

        var at: Date {
            switch self {
            case .bolus(let b): b.at
            case .carbs(let c): c.at
            }
        }
    }

    private struct Day: Identifiable {
        let start: Date
        var entries: [Entry]
        var automatic: [BolusRecord]
        var id: Date { start }
    }

    var body: some View {
        let days = makeDays()
        Form {
            if days.isEmpty {
                Section {
                    Text("No boluses or carbs in the last 24 hours.")
                        .foregroundStyle(theme.ink2)
                        .accessibilityIdentifier("treatmentListEmpty")
                } footer: {
                    footer
                }
                .plateRows()
            }
            ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                Section {
                    if !day.automatic.isEmpty {
                        DisclosureGroup {
                            ForEach(Array(day.automatic.reversed())) { b in
                                row(time: b.at, marker: .automatic, title: "\(LiveFormat.units(b.units)) U", detail: nil)
                            }
                        } label: {
                            row(time: nil, marker: .automatic, title: "Automatic boluses",
                                detail: "\(day.automatic.count) \(isToday(day.start) ? "today" : "on this day"), each uploaded by Loop")
                        }
                        .accessibilityIdentifier("automaticBolusGroup")
                    }
                    ForEach(Array(day.entries.reversed())) { entry in
                        switch entry {
                        case .bolus(let b):
                            row(time: b.at, marker: b.kind == .manual ? .bolus : .unknownBolus,
                                title: "Bolus \(LiveFormat.units(b.units)) U", detail: b.kind.title)
                        case .carbs(let c):
                            row(time: c.at, marker: .carbs, title: "Carbs \(LiveFormat.grams(c.grams)) g",
                                detail: c.absorptionMinutes.map { "Absorption \(LiveFormat.duration(minutes: $0))" })
                        }
                    }
                } header: {
                    Text(dayTitle(day.start))
                } footer: {
                    if index == days.count - 1 { footer }
                }
                .plateRows()
            }
        }
        .plateList()
        .navigationTitle("Boluses and carbs")
        // Live hides its title bar; this pushed screen shows one for the back button.
        .toolbar(.visible, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("treatmentList")
    }

    private var footer: some View {
        Text("Last 24 hours. Amounts are as uploaded by Loop. An upload does not confirm delivery. Live does not add up insulin.")
    }

    private enum Marker { case bolus, unknownBolus, automatic, carbs }

    private func row(time: Date?, marker: Marker, title: String, detail: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(time.map(LiveFormat.time) ?? "")
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(theme.ink2)
                .frame(minWidth: 52, alignment: .leading)
            markerView(marker)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(theme.ink)
                if let detail {
                    Text(detail).font(.footnote).foregroundStyle(theme.ink2)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func markerView(_ marker: Marker) -> some View {
        Canvas { context, size in
            let x = size.width / 2, y = size.height / 2
            var p = Path()
            switch marker {
            case .carbs:
                p.move(to: CGPoint(x: x, y: y - 4.5)); p.addLine(to: CGPoint(x: x + 4.5, y: y + 3.5)); p.addLine(to: CGPoint(x: x - 4.5, y: y + 3.5)); p.closeSubpath()
                context.stroke(p, with: .color(theme.ink), lineWidth: 1.3)
            case .bolus, .unknownBolus:
                p.move(to: CGPoint(x: x, y: y + 4.5)); p.addLine(to: CGPoint(x: x + 4.5, y: y - 3.5)); p.addLine(to: CGPoint(x: x - 4.5, y: y - 3.5)); p.closeSubpath()
                if marker == .bolus { context.fill(p, with: .color(theme.ink)) } else { context.stroke(p, with: .color(theme.ink), lineWidth: 1.3) }
            case .automatic:
                p.move(to: CGPoint(x: x, y: y - 4)); p.addLine(to: CGPoint(x: x, y: y + 3))
                context.stroke(p, with: .color(theme.ink2), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
            }
        }
        .frame(width: 12, height: 12)
        .accessibilityHidden(true)
    }

    private func makeDays() -> [Day] {
        let from = now.addingTimeInterval(-24 * 3600)
        let to = now.addingTimeInterval(60)
        let log = store.treatments
        let calendar = Calendar.current
        var byDay: [Date: Day] = [:]
        func day(_ d: Date) -> Date { calendar.startOfDay(for: d) }
        for b in log.boluses(from: from, to: to) {
            let k = day(b.at)
            var d = byDay[k] ?? Day(start: k, entries: [], automatic: [])
            if b.kind == .automatic { d.automatic.append(b) } else { d.entries.append(.bolus(b)) }
            byDay[k] = d
        }
        for c in log.carbs(from: from, to: to) {
            let k = day(c.at)
            var d = byDay[k] ?? Day(start: k, entries: [], automatic: [])
            d.entries.append(.carbs(c))
            byDay[k] = d
        }
        return byDay.values
            .map { d in var d = d; d.entries.sort { $0.at < $1.at }; return d }
            .sorted { $0.start > $1.start }
    }

    private func isToday(_ d: Date) -> Bool { Calendar.current.isDate(d, inSameDayAs: now) }

    private func dayTitle(_ d: Date) -> String {
        if isToday(d) { return "Today" }
        if let y = Calendar.current.date(byAdding: .day, value: -1, to: now), Calendar.current.isDate(d, inSameDayAs: y) { return "Yesterday" }
        return d.formatted(date: .abbreviated, time: .omitted)
    }
}

/// The row on Live that opens the list.
struct TreatmentsRow: View {
    let now: Date
    @Environment(\.theme) private var theme

    var body: some View {
        NavigationLink {
            TreatmentListView(now: now)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Boluses and carbs").font(.subheadline.weight(.semibold)).foregroundStyle(theme.ink)
                    Text("Last 24 hours, as uploaded by Loop").font(.footnote).foregroundStyle(theme.ink2)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(theme.ink2)
            }
            .padding(.vertical, 10)
            .overlay(alignment: .bottom) { Hairline() }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("bolusListRow")
    }
}

import SwiftUI
import Charts

/// The hours written under the chart.
enum HourAxis {
    /// What an "00:00" of the axis takes with the space after it, and what the milligrams beside the plot take.
    static let label: CGFloat = 32
    static let amounts: CGFloat = 28
    static let steps = [2, 3, 4, 6]

    /// Hours from one label to the next: the smallest step at which no two of them touch.
    static func step(hours: Double, chartWidth: CGFloat) -> Int {
        let anHour = (chartWidth - amounts) / max(hours, 1)
        return steps.first { CGFloat($0) * anHour >= label } ?? 6
    }
}

/// Caffeine timeline chart: current level, bedtime projection, safe-limit
/// rule and optimal focus window. All values derive from THE ruled dose set
/// (L4) as `AppState.activeDoses` holds it, at the instant `AppState`'s own
/// figures are for. What was drunk is one line, and the cups still planned
/// lift a second one off it.
struct CaffeineTimelineChart: View {
    let doses: [Dose]
    let wakeTime: Date
    let sleepTime: Date
    let safeLimit: Double
    let metabolism: MetabolismRate
    /// The instant the row is for. An input, so SwiftUI draws the row again when it moves; nil reads the clock.
    var instant: Date?

    private var now: Date { instant ?? DateHelper.now }

    @State private var selectedTime: Date?

    private var doseTuples: [(Date, Double)] { timedAmounts(doses.filter { $0.amount > 0 }) }
    private var drunkTuples: [(Date, Double)] { timedAmounts(doses.filter { $0.amount > 0 && !$0.isPlanItem }) }

    /// Opened by the day's first dose: since midnight, or since the bedtime before when that was later.
    var focusWindow: FocusWindow? {
        let bedtimeBefore = DateHelper.calendar.date(byAdding: .day, value: -1, to: sleepTime) ?? .distantPast
        return calculateOptimalFocusWindow(
            doses: doseTuples, threshold: 50, from: max(DateHelper.startOfDay(for: wakeTime), bedtimeBefore),
            metabolism: metabolism
        )
    }

    /// A point of a line, in milligrams — the Y axis speaks mg, never percent-of-what.
    struct LevelPoint: Equatable {
        let time: Date
        let mg: Double
    }

    /// The day's level with every one of these doses in it, a point each half hour.
    private func curve(_ doses: [(Date, Double)]) -> [LevelPoint] {
        generateUnifiedCurvePoints(
            doses: doses, from: wakeTime, to: sleepTime.addingTimeInterval(3600 * 4), metabolism: metabolism
        ).map { LevelPoint(time: $0.time, mg: $0.totalLevel) }
    }

    /// The solid line: what was drunk, and nothing else.
    var drunkCurve: [LevelPoint] { curve(drunkTuples) }

    /// The dotted line: the level if the planned cups are taken. It leaves the solid one at the first of them.
    var plannedCurve: [LevelPoint] {
        guard let firstCup = doses.filter({ $0.isPlanItem && $0.amount > 0 }).compactMap(\.time).min() else { return [] }
        let start = max(firstCup, wakeTime)
        let rise = [drunkTuples, doseTuples].map {
            LevelPoint(time: start, mg: calculateCaffeineLevel(doses: $0, at: start, metabolism: metabolism))
        }
        return rise + curve(doseTuples).filter { $0.time > start }
    }

    var maxYValue: Double {
        max(60, safeLimit * 1.2, (drunkCurve + plannedCurve).map(\.mg).max() ?? 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if drunkCurve.isEmpty {
                emptyStateView
            } else {
                chartView
                chartLegendView
            }

            currentStatusView
        }
        .padding(10)
        .background(Color.clear)
        .clipShape(.rect(cornerRadius: 12))
    }

    private var emptyStateView: some View {
        Text("Add caffeine doses to see timeline")
            .font(.system(size: 12))
            .foregroundStyle(Ink.quiet)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var chartView: some View {
        GeometryReader { room in
            chart(hourStep: HourAxis.step(
                hours: sleepTime.addingTimeInterval(3600 * 4).timeIntervalSince(wakeTime) / 3600, chartWidth: room.size.width
            ))
        }
    }

    private func chart(hourStep: Int) -> some View {
        let data = drunkCurve
        let planned = plannedCurve
        let yMax = maxYValue

        let chartStart = data.first?.time ?? wakeTime
        let chartEnd = data.last?.time ?? sleepTime.addingTimeInterval(3600 * 4)

        return Chart {
            ForEach(data, id: \.time) { point in
                if point.mg > 0 {
                    LineMark(
                        x: .value("Time", point.time),
                        y: .value("Caffeine", point.mg),
                        series: .value("Line", "drunk")
                    )
                    .foregroundStyle(.orange)
                    .lineStyle(StrokeStyle(lineWidth: 3))
                }
            }

            // Two points share the cup's own instant, so a point goes by its place in the line.
            ForEach(planned.indices, id: \.self) { index in
                LineMark(
                    x: .value("Time", planned[index].time),
                    y: .value("Caffeine", planned[index].mg),
                    series: .value("Line", "planned")
                )
                .foregroundStyle(.orange)
                .lineStyle(Self.plannedLine)
            }

            RuleMark(y: .value("Sleep limit", safeLimit))
                .foregroundStyle(.red.opacity(0.5))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 5]))

            if yMax > safeLimit {
                RectangleMark(
                    xStart: .value("Start", wakeTime),
                    xEnd: .value("End", sleepTime),
                    yStart: .value("Limit", safeLimit),
                    yEnd: .value("Max", yMax)
                )
                .foregroundStyle(.red.opacity(0.05))
            }

            // Focus window rectangle
            if let window = focusWindow, window.start < window.end {
                RectangleMark(
                    xStart: .value("Start", window.start),
                    xEnd: .value("End", window.end),
                    yStart: .value("Y", 0),
                    yEnd: .value("Y", yMax)
                )
                .foregroundStyle(.green.opacity(0.15))
            }
        }
        .chartXScale(domain: chartStart...chartEnd)
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour, count: hourStep)) { value in
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        Text(formatHour(date))
                            .font(.system(size: 9))
                            .foregroundStyle(Ink.quiet)
                    }
                }
            }
        }
        .chartYScale(domain: 0...yMax)
        .chartYAxis {
            let step = yMax > 150 ? 50.0 : 25.0
            let steps = stride(from: 0, through: yMax, by: step).map { $0 }
            AxisMarks(values: steps) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let mg = value.as(Double.self) {
                        Text("\(Int(mg))")
                            .font(.system(size: 9))
                            .foregroundStyle(Ink.quiet)
                    }
                }
            }
        }
    }

    /// Round dots, so it is neither the solid line nor the sleep limit's thin dashes, in any colour or none.
    private static let plannedLine = StrokeStyle(lineWidth: 3, lineCap: .round, dash: [0.1, 6])

    /// Plain-SwiftUI legend: every region and line gets a swatch plus words,
    /// so no distinction rides on hue alone and nothing can clip off-canvas.
    /// One row where it fits, else the lines over the regions: an entry is never broken.
    private var chartLegendView: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                lineEntries
                regionEntries
            }
            VStack(spacing: 4) {
                HStack(spacing: 12) { lineEntries }
                HStack(spacing: 12) { regionEntries }
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.top, 2)
    }

    @ViewBuilder
    private var lineEntries: some View {
        legendEntry(NootropicCompound.caffeine.rawValue) {
            Circle()
                .fill(.orange)
                .frame(width: 8, height: 8)
        }
        if doses.contains(where: \.isPlanItem) {
            legendEntry("If you take the planned coffee") {
                Path { line in
                    line.move(to: CGPoint(x: 2, y: 4))
                    line.addLine(to: CGPoint(x: 21, y: 4))
                }
                .stroke(.orange, style: Self.plannedLine)
                .frame(width: 23, height: 8)
            }
        }
        legendEntry("Sleep limit \(Int(safeLimit))mg") {
            RoundedRectangle(cornerRadius: 2)
                .stroke(.red.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                .frame(width: 12, height: 8)
        }
    }

    @ViewBuilder
    private var regionEntries: some View {
        legendEntry("Over sleep limit") {
            RoundedRectangle(cornerRadius: 2)
                .fill(.red.opacity(0.25))
                .frame(width: 8, height: 8)
        }
        legendEntry("Best focus") {
            RoundedRectangle(cornerRadius: 2)
                .fill(.green.opacity(0.4))
                .frame(width: 8, height: 8)
        }
    }

    private func legendEntry(_ words: String, @ViewBuilder swatch: () -> some View) -> some View {
        HStack(spacing: 4) {
            swatch()
            Text(words)
                .font(.system(size: 9))
                .foregroundStyle(Ink.quiet)
                .lineLimit(1)
                .fixedSize()
        }
    }

    /// The instant the row annotates as the day's peak: where the drawn curve is highest.
    ///
    /// This used to be `doses.first?.time` plus a 45-minute absorption allowance, which named the
    /// *earliest* dose's peak — so a later, larger dose left the label behind (L5: the row printed
    /// "Peak 07:45" under a curve that topped out at 15:00). `Current Caffeine` and `At Bedtime` on
    /// the same row are read off this curve, and the peak is derived from it now too. The model has
    /// no absorption term (`calculateCaffeineLevel` is pure decay), so if one is ever added the
    /// label follows it rather than needing another allowance here.
    ///
    /// Exposed rather than private so a test can assert the value instead of reading it off a
    /// rendered label.
    var peakInstant: Date? {
        guard !doses.isEmpty else { return nil }
        return curve(doseTuples).max { $0.mg < $1.mg }?.time
    }

    /// The row's "Current Caffeine" value: the curve's level at this instant, the figure the tank and the
    /// menu bar show. It used to be the next of the curve's half-hour samples, up to 7% under them, and
    /// before the wake time the level at waking. Exposed so a test can assert it, like `peakInstant`.
    var currentCaffeine: Double {
        calculateCaffeineLevel(doses: doseTuples, at: now, metabolism: metabolism)
    }

    /// The row's "At Bedtime" value: THE funnel at this day's bedtime, not the curve.
    ///
    /// L4 (owner-ruled): one bedtime number. The row calls the funnel, the banner calls the funnel,
    /// the menu bar calls the funnel.
    /// Exposed rather than private so a test can assert the value, like `currentCaffeine`.
    var bedtimeCaffeineLevel: Double {
        projectBedtimeCaffeine(
            doses: doseTuples,
            wakeTime: wakeTime,
            sleepTime: sleepTime,
            metabolism: metabolism
        )
    }

    private var currentStatusView: some View {
        let bedtimeCaffeine = bedtimeCaffeineLevel
        let figureColor: Color = bedtimeCaffeine > 50 ? .red : .green

        let peakTime = peakInstant ?? now
        let isPeakPast = peakTime < now

        return HStack(spacing: 16) {
            VStack(alignment: .leading) {
                Text("Current Caffeine")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Ink.quiet)
                Text("\(Int(currentCaffeine))mg")
                    .font(.system(size: 16, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.orange.ink)
            }

            Divider().frame(height: 30)

            VStack(alignment: .leading) {
                Text("At Bedtime")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Ink.quiet)
                HStack(spacing: 4) {
                    Text("\(Int(bedtimeCaffeine))mg")
                        .font(.system(size: 16, weight: .bold, design: .monospaced))
                    if bedtimeCaffeine > 50 {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11))
                    }
                }
                .foregroundStyle(figureColor.ink)
            }

            if !doses.isEmpty {
                Divider().frame(height: 30)

                VStack(alignment: .leading) {
                    Text(isPeakPast ? "Peak" : "Peak At")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Ink.quiet)
                    Text(formatTime(peakTime))
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.purple.ink)
                }
            }
        }
    }

    private func formatTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    private func formatHour(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}

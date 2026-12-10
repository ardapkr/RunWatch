import RunCore
import SwiftUI

enum ZoneStyle {
    static func color(_ zone: Int?) -> Color {
        switch zone {
        case 1?: return .gray
        case 2?: return .green
        case 3?: return .yellow
        case 4?: return .orange
        case 5?: return .red
        default: return .secondary
        }
    }
}

struct StatTile: View {
    let label: String
    let value: String
    var unit: String?
    var color: Color = .primary

    init(_ label: String, _ value: String, unit: String? = nil, color: Color = .primary) {
        self.label = label
        self.value = value
        self.unit = unit
        self.color = color
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased())
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.title2.weight(.bold).monospacedDigit())
                    .foregroundStyle(color)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                if let unit {
                    Text(unit).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct StepRow: View {
    let step: Step
    let index: Int

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(index + 1)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 24, alignment: .trailing)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(step.title).font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(step.goalText).font(.subheadline.monospacedDigit())
                }
                if !step.targetText.isEmpty {
                    Text(step.targetText).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Parsed preview of workout text: the steps with resolved paces and HR, or the parse error.
struct WorkoutStepsSection: View {
    @Environment(AppModel.self) private var app
    let text: String
    var mode: RunMode = .outdoor

    var body: some View {
        switch Result(catching: { try WorkoutParser.parse(text, profile: app.profile) }) {
        case .success(let parsed):
            let steps = mode == .treadmill ? Workout.forTreadmill(parsed, profile: app.profile) : parsed
            let est = Workout.estimate(steps, profile: app.profile)
            Section {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                    StepRow(step: s, index: i)
                }
            } header: {
                Text("\(steps.count) steps · about \(Fmt.durationShort(est.seconds))\(est.hasOpen ? " + open" : "")")
            } footer: {
                if mode == .treadmill { Text("Treadmill: distance steps run by time at their target pace.") }
            }
        case .failure(let error):
            Section {
                Label(String(describing: error), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        }
    }
}

struct ZoneBars: View {
    let seconds: [Double]

    var body: some View {
        let total = max(1, seconds.reduce(0, +))
        VStack(spacing: 6) {
            ForEach(0..<5, id: \.self) { i in
                let s = i < seconds.count ? seconds[i] : 0
                HStack(spacing: 8) {
                    Text("Z\(i + 1)").font(.caption.bold()).frame(width: 26, alignment: .leading)
                    GeometryReader { g in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(ZoneStyle.color(i + 1))
                            .frame(width: max(2, g.size.width * s / total))
                    }
                    .frame(height: 14)
                    Text(Fmt.clock(s)).font(.caption.monospacedDigit()).frame(width: 60, alignment: .trailing)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Zone \(i + 1): \(Fmt.clock(s))")
            }
        }
        .padding(.vertical, 4)
    }
}

struct LapRow: View {
    let lap: LapSummary

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(lap.name).font(.subheadline.weight(.semibold))
                Text("\(Fmt.clock(lap.duration)) · \(Fmt.km(lap.distance)) km · \(Fmt.pace(lap.avgPace))/km")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if let hr = lap.avgHR { Text("\(hr) bpm").font(.caption.monospacedDigit()) }
                if let c = lap.compliance {
                    Text("\(Int((c * 100).rounded()))% on target")
                        .font(.caption2)
                        .foregroundStyle(c >= 0.7 ? .green : .orange)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct RunRow: View {
    let run: RunMeta

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(run.workoutName).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer()
                if run.stravaActivityID != nil {
                    Image(systemName: "checkmark.icloud").foregroundStyle(.orange).accessibilityLabel("On Strava")
                }
                if run.mode == .treadmill {
                    Image(systemName: "figure.run.treadmill").foregroundStyle(.secondary).accessibilityLabel("Treadmill")
                }
            }
            Text(run.start.formatted(date: .abbreviated, time: .shortened))
                .font(.caption).foregroundStyle(.secondary)
            if let s = run.summary {
                Text("\(Fmt.km(s.distance)) km · \(Fmt.clock(s.activeTime))\(s.avgHR.map { " · \($0) bpm" } ?? "")")
                    .font(.caption.monospacedDigit())
            } else if run.end == nil {
                Text("Unfinished").font(.caption).foregroundStyle(.orange)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct CheckRow: View {
    let ok: Bool
    let title: String
    let detail: String
    var warning = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: ok ? "checkmark.circle.fill" : (warning ? "exclamationmark.triangle.fill" : "circle.dashed"))
                .foregroundStyle(ok ? .green : (warning ? .orange : .secondary))
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

extension LiveSnapshot {
    static let placeholder = LiveSnapshot(
        stepTitle: "Starting…", stepTarget: "", stepRemaining: "0:00", stepProgress: nil, nextStep: nil,
        hr: nil, zone: nil, hrOverCeiling: false, pace: "--:--", avgPace: "--:--", elapsed: "0:00",
        distance: "0.00", cadence: nil, paused: false, finished: false, stepNumber: 1, stepCount: 1)
}

let workoutSyntaxHelp = """
15min wu E, 6x(800m I / 400m jog), 10min cd E

Amounts   90s  10min  1h  800m  5k  1.5km  open
Pace      E easy  M marathon  H half  T tempo
          I interval  R reps  @4:30-4:40  @4:30
Heart     Z1–Z5  <152  hr140-152   (E = under Z2)
Kind      wu  cd  jog  rest  walk
Repeat    6x(… / …)   4x200m R
"""

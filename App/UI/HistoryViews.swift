import Charts
import RunCore
import SwiftUI

struct HistoryView: View {
    @Environment(AppModel.self) private var app

    struct WeekKM: Identifiable {
        var id: Date { start }
        let start: Date
        let km: Double
    }

    struct Point: Identifiable {
        var id: Date { date }
        let date: Date
        let value: Double
    }

    var weekly: [WeekKM] {
        let cal = Calendar.current
        let thisWeek = TrainingPlan.monday(of: Date(), calendar: cal)
        return (0..<12).reversed().compactMap { back -> WeekKM? in
            guard let start = cal.date(byAdding: .day, value: -7 * back, to: thisWeek),
                  let end = cal.date(byAdding: .day, value: 7, to: start) else { return nil }
            let km = app.runs.filter { $0.start >= start && $0.start < end }
                .compactMap { $0.summary?.distance }.reduce(0, +) / 1000
            return WeekKM(start: start, km: km)
        }
    }

    var efficiency: [Point] {
        app.runs.filter { !Coach.isQuality($0.workoutText) }
            .compactMap { r in r.summary?.z2MetersPerBeat.map { Point(date: r.start, value: $0) } }
            .sorted { $0.date < $1.date }
    }

    var body: some View {
        NavigationStack {
            List {
                if app.runs.contains(where: { $0.summary != nil }) {
                    Section("Weekly distance (km)") {
                        Chart(weekly) { w in
                            BarMark(x: .value("Week", w.start, unit: .weekOfYear), y: .value("km", w.km))
                                .foregroundStyle(.green)
                        }
                        .frame(height: 150)
                    }
                }
                if efficiency.count >= 2 {
                    Section {
                        Chart(efficiency) { p in
                            LineMark(x: .value("Date", p.date), y: .value("m per beat", p.value))
                            PointMark(x: .value("Date", p.date), y: .value("m per beat", p.value))
                        }
                        .chartYScale(domain: .automatic(includesZero: false))
                        .frame(height: 150)
                    } header: {
                        Text("Easy-run efficiency (metres per heartbeat)")
                    } footer: {
                        Text("Rising means your aerobic base is building: same heart rate, more speed.")
                    }
                }
                Section("Runs") {
                    if app.runs.isEmpty {
                        Text("No runs yet. Your first one shows up here.").foregroundStyle(.secondary)
                    }
                    ForEach(app.runs) { r in
                        NavigationLink {
                            SummaryView(meta: r)
                        } label: {
                            RunRow(run: r)
                        }
                    }
                }
            }
            .navigationTitle("History")
            .refreshable { app.reloadRuns() }
        }
    }
}

struct SummaryView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let meta: RunMeta
    @State var tcxURL: URL?
    @State var message: String?
    @State var confirmDelete = false
    @State var speed = ""
    @State var incline = ""
    @State var distance = ""
    @State var importing = false
    @State var triedImport = false

    private var current: RunMeta { app.runs.first { $0.id == meta.id } ?? meta }

    var body: some View {
        let m = current
        List {
            if let s = m.summary {
                Section {
                    Grid(horizontalSpacing: 16, verticalSpacing: 14) {
                        GridRow {
                            StatTile("Distance", Fmt.km(s.distance), unit: "km")
                            StatTile("Time", Fmt.clock(s.activeTime))
                        }
                        GridRow {
                            StatTile("Avg pace", Fmt.pace(s.distance > 50 ? s.activeTime / s.distance * 1000 : nil), unit: "/km")
                            StatTile("Avg HR", s.avgHR.map(String.init) ?? "--", unit: "bpm")
                        }
                        GridRow {
                            StatTile("Max HR", s.maxHR.map(String.init) ?? "--", unit: "bpm")
                            StatTile("Cadence", s.avgCadence.map(String.init) ?? "--", unit: "spm")
                        }
                        if s.hasGPS {
                            GridRow {
                                StatTile("Climb", "\(Int(s.elevationGain.rounded()))", unit: "m")
                                StatTile("Efficiency", s.z2MetersPerBeat.map { Fmt.decimal($0, places: 2) } ?? "--", unit: "m/beat")
                            }
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text(m.start.formatted(date: .complete, time: .shortened))
                }

                if s.avgHR != nil {
                    Section("Heart-rate zones") { ZoneBars(seconds: s.zoneSeconds) }
                } else {
                    Section {
                        Button {
                            Task { await importHeartRate(m, quiet: false) }
                        } label: {
                            Label(importing ? "Looking in Apple Health…" : "Add heart rate from Apple Health", systemImage: "heart.text.square")
                        }
                        .disabled(importing)
                    } header: {
                        Text("Heart rate")
                    } footer: {
                        Text("Your band recorded it in its own workout. Open Huawei Health first so it syncs to Apple Health.")
                    }
                }

                let laps = s.laps.filter { $0.duration >= 1 }
                if laps.count > 1 {
                    Section("Laps") {
                        ForEach(Array(laps.enumerated()), id: \.offset) { _, lap in LapRow(lap: lap) }
                    }
                }
                if let d = s.decoupling {
                    Section {
                        LabeledContent("Cardiac drift", value: "\(Fmt.decimal(d, places: 1)) %")
                    } footer: {
                        Text("How much your heart rate drifted for the same pace from the first half to the second. Under 5% on a long easy run means a solid aerobic base.")
                    }
                }
            } else {
                Section { Text("No summary yet.").foregroundStyle(.secondary) }
            }

            if m.mode == .treadmill {
                Section {
                    TextField("Speed (km/h)", text: $speed).keyboardType(.decimalPad)
                    TextField("Incline (%)", text: $incline).keyboardType(.decimalPad)
                    TextField("Distance shown on the treadmill (km)", text: $distance).keyboardType(.decimalPad)
                    Button("Save treadmill numbers") {
                        app.setTreadmill(TreadmillEntry(speedKmh: num(speed), inclinePercent: num(incline), distanceKm: num(distance)), for: m)
                        message = "Saved. The treadmill distance also teaches RunWatch your stride for next time."
                    }
                } header: {
                    Text("Treadmill")
                }
            }

            Section("Export") {
                Button {
                    tcxURL = app.tcx(for: m)
                } label: {
                    Label("Create TCX file", systemImage: "doc.badge.gearshape")
                }
                if let url = tcxURL {
                    ShareLink(item: url) {
                        Label("Share TCX (save to Files, upload on strava.com)", systemImage: "square.and.arrow.up")
                    }
                }
                Button {
                    Task { await upload(m) }
                } label: {
                    if app.strava.busy {
                        Label("Uploading…", systemImage: "arrow.up.circle")
                    } else if m.stravaActivityID != nil {
                        Label("On Strava", systemImage: "checkmark.circle.fill")
                    } else {
                        Label(app.strava.connected ? "Upload to Strava" : "Upload to Strava (connect in Settings)", systemImage: "arrow.up.circle")
                    }
                }
                .disabled(!app.strava.connected || app.strava.busy || m.stravaActivityID != nil)
            }

            Section {
                Button("Use as time trial or race (updates paces)") {
                    if let v = app.applyTimeTrial(m) {
                        message = "VDOT is now \(Fmt.decimal(v, places: 1)). Predicted half marathon: \(app.predictedHalf). Every pace in your plan updated."
                    } else {
                        message = "This needs a hard effort of at least 1.5 km."
                    }
                }
                Button("Use as 30-min threshold test (updates zones)") {
                    if let l = app.applyThresholdTest(m) {
                        message = "Threshold HR is \(l) bpm. Zone 2 now tops out at \(app.profile.zoneTops[1]) bpm."
                    } else {
                        message = "This needs a 20+ minute hard effort with heart-rate data."
                    }
                }
            } header: {
                Text("Fitness tests")
            }

            Section {
                Button("Delete run", role: .destructive) { confirmDelete = true }
            }
        }
        .navigationTitle(m.workoutName)
        .navigationBarTitleDisplayMode(.inline)
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") {}
        }
        .confirmationDialog("Delete this run? Its log and summary are removed and can't be restored here.",
                            isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete run", role: .destructive) {
                app.delete(m)
                app.summaryToShow = nil
                dismiss()
            }
        }
        .onAppear {
            if !AppModel.isTesting, !triedImport, current.end != nil, current.summary?.avgHR == nil, current.liveHeartRate == false {
                triedImport = true
                Task { await importHeartRate(current, quiet: true) }
            }
            if let t = current.treadmill {
                speed = t.speedKmh.map { Fmt.decimal($0, places: 1) } ?? ""
                incline = t.inclinePercent.map { Fmt.decimal($0, places: 1) } ?? ""
                distance = t.distanceKm.map { Fmt.decimal($0, places: 2) } ?? ""
            }
        }
    }

    private func num(_ s: String) -> Double? {
        Double(s.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
    }

    /// Right after a "band buzzes" run this is tried quietly; it only speaks up once heart rate is found.
    private func importHeartRate(_ m: RunMeta, quiet: Bool) async {
        importing = true
        let text = await app.importHeartRate(m)
        importing = false
        if !quiet || current.summary?.avgHR != nil { message = text }
    }

    private func upload(_ m: RunMeta) async {
        guard let url = app.tcx(for: m), let data = try? Data(contentsOf: url) else { return }
        app.strava.busy = true
        defer { app.strava.busy = false }
        do {
            let id = try await app.strava.upload(tcx: data, name: m.workoutName, description: "\(m.workoutText) · RunWatch",
                                                 trainer: m.mode == .treadmill, externalID: "runwatch-\(m.id).tcx")
            var updated = m
            updated.stravaActivityID = id
            app.update(updated)
            message = "Uploaded. It's on Strava now."
        } catch {
            message = error.localizedDescription
        }
    }
}

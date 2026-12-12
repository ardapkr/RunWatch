import RunCore
import SwiftUI

struct PreRunView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let request: StartRequest
    @State var mode: RunMode = .outdoor

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Mode", selection: $mode) {
                        Text("Outdoor (GPS)").tag(RunMode.outdoor)
                        Text("Treadmill").tag(RunMode.treadmill)
                    }
                    .pickerStyle(.segmented)
                }

                Section("Checklist") {
                    CheckRow(ok: app.band.isStreaming, title: "Heart rate",
                             detail: app.band.isStreaming ? "\(app.band.bpm ?? 0) bpm from \(app.band.deviceName ?? "band")"
                                : (app.band.isPaired ? "\(app.band.status). Turn on HR broadcast on the band." : "No band paired: Settings › Heart-rate band"),
                             warning: !app.band.isStreaming)
                    CheckRow(ok: app.notifier.authorized, title: "Band alerts",
                             detail: app.notifier.denied ? "Notifications are off: iPhone Settings › RunWatch › Notifications" : (app.notifier.authorized ? "Silent notifications, mirrored to the band" : "Allow notifications when asked"),
                             warning: app.notifier.denied)
                    if mode == .outdoor {
                        CheckRow(ok: gpsReady, title: "GPS", detail: gpsDetail, warning: !app.location.authorized)
                    }
                    CheckRow(ok: true, title: "Music", detail: "RunWatch plays no sound. Spotify keeps playing and the band's music buttons still control it.")
                }

                Section {
                    Button("Test buzz now") { app.notifier.send(BandMessage(title: "> TEST", body: "RunWatch alert")) }
                    Button("Test buzz in 10 s (lock the phone now)") {
                        app.notifier.send(BandMessage(title: "> TEST", body: "Locked-phone test"), after: 10)
                    }
                } footer: {
                    Text("No buzz? In Huawei Health open your band › Notifications and allow RunWatch. Keep Focus/Do Not Disturb off while running.")
                }

                WorkoutStepsSection(text: request.text, mode: mode)
            }
            .navigationTitle(request.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    app.location.coolDown()
                    app.start(request, mode: mode)
                } label: {
                    Text("Start").font(.title3.weight(.bold)).frame(maxWidth: .infinity).padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .padding()
                .background(.bar)
            }
            .onAppear {
                mode = app.defaultMode
                guard !AppModel.isTesting else { return }
                app.notifier.requestAuthorization()
                app.location.requestPermission()
                app.location.warmUp()
                app.motion.requestPermission()
                app.band.activate()
            }
            .onDisappear { app.location.coolDown() }
        }
    }

    private var gpsReady: Bool { (app.location.accuracy ?? 999) <= 20 }

    private var gpsDetail: String {
        if !app.location.authorized { return "Allow location \"While Using the App\" when asked" }
        guard let a = app.location.accuracy, a > 0 else { return "Waiting for a fix…" }
        return a <= 20 ? "Locked, ±\(Int(a)) m" : "Weak signal, ±\(Int(a)) m. Wait a moment outside."
    }
}

struct LiveRunScreen: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let s = app.session
        LiveRunView(snapshot: s.snapshot ?? .placeholder, title: s.workoutName, isReplay: s.isReplay,
                    note: s.isReplay ? s.decisions.first?.text : nil, onPause: { s.pause() }, onResume: { s.resumeRun() }, onSkip: { s.skip() },
                    onEnd: { _ = s.end() })
    }
}

/// High-contrast live screen. Pure: everything comes from the snapshot, so it renders in tests too.
struct LiveRunView: View {
    let snapshot: LiveSnapshot
    let title: String
    var isReplay = false
    /// Replays show the latest coaching decision, so you can see why the band buzzed (or didn't).
    var note: String?
    var onPause: () -> Void = {}
    var onResume: () -> Void = {}
    var onSkip: () -> Void = {}
    var onEnd: () -> Void = {}
    @State var confirmEnd = false

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text(title).font(.headline).lineLimit(1)
                Spacer()
                if isReplay {
                    Text("REPLAY").font(.caption.bold()).padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.orange, in: Capsule()).foregroundStyle(.black)
                }
                if snapshot.paused {
                    Text("PAUSED").font(.caption.bold()).padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.yellow, in: Capsule()).foregroundStyle(.black)
                }
                Text("\(snapshot.stepNumber)/\(snapshot.stepCount)").font(.headline.monospacedDigit()).foregroundStyle(.secondary)
            }
            if let note {
                Text(note).font(.caption.monospaced()).foregroundStyle(.orange).frame(maxWidth: .infinity, alignment: .leading)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(snapshot.stepTitle).font(.system(size: 32, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.6)
                if !snapshot.stepTarget.isEmpty {
                    Text(snapshot.stepTarget).font(.headline).foregroundStyle(.secondary)
                }
                Text(snapshot.stepRemaining)
                    .font(.system(size: 58, weight: .bold, design: .rounded).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.5)
                if let p = snapshot.stepProgress {
                    ProgressView(value: p).tint(.green)
                }
                if let next = snapshot.nextStep {
                    Text(next).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))

            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("HEART RATE").font(.caption.bold()).foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(snapshot.hr.map(String.init) ?? "--")
                            .font(.system(size: 76, weight: .black, design: .rounded).monospacedDigit())
                        if let z = snapshot.zone { Text("Z\(z)").font(.title.weight(.heavy)) }
                    }
                    .foregroundStyle(ZoneStyle.color(snapshot.zone))
                }
                Spacer()
                if snapshot.hrOverCeiling {
                    Image(systemName: "arrow.down.heart.fill").font(.system(size: 44)).foregroundStyle(.red)
                        .accessibilityLabel("Heart rate above target, ease off")
                }
            }
            .accessibilityElement(children: .combine)

            Grid(horizontalSpacing: 16, verticalSpacing: 14) {
                GridRow {
                    StatTile("Pace", snapshot.pace, unit: "/km")
                    StatTile("Avg pace", snapshot.avgPace, unit: "/km")
                }
                GridRow {
                    StatTile("Time", snapshot.elapsed)
                    StatTile("Distance", snapshot.distance, unit: "km")
                }
                GridRow {
                    StatTile("Cadence", snapshot.cadence.map(String.init) ?? "--", unit: "spm")
                    StatTile("Status", snapshot.finished ? "Done" : (snapshot.paused ? "Paused" : "Running"),
                             color: snapshot.finished ? .green : .primary)
                }
            }

            Spacer(minLength: 0)

            HStack(spacing: 12) {
                if snapshot.paused {
                    Button(action: onResume) { Label("Resume", systemImage: "play.fill").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button(action: onPause) { Label("Pause", systemImage: "pause.fill").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)
                }
                Button(action: onSkip) { Label("Skip", systemImage: "forward.fill").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
                    .disabled(snapshot.finished)
                Button(role: .destructive) { confirmEnd = true } label: {
                    Label("End", systemImage: "stop.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.large)
        }
        .padding()
        .foregroundStyle(.white)
        .background(Color.black.ignoresSafeArea())
        .confirmationDialog(isReplay ? "Stop the replay?" : "End and save this run?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button(isReplay ? "Stop replay" : "End run", role: .destructive, action: onEnd)
        }
    }
}

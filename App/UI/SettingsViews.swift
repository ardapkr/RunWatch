import UserNotifications
import AppIntents
import RunCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @State var clientID = ""
    @State var clientSecret = ""
    @State var message: String?

    var body: some View {
        @Bindable var app = app
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Status", value: app.band.status)
                    if let name = app.band.deviceName { LabeledContent("Device", value: name) }
                    LabeledContent("Heart rate", value: app.band.isStreaming ? "\(app.band.bpm ?? 0) bpm" : "--")
                    Button(app.band.isPaired ? "Connect now" : "Search for devices") { app.band.activate() }
                    if !app.band.isPaired {
                        ForEach(app.band.found.sorted { ($0.rssi ?? 0) > ($1.rssi ?? 0) }) { d in
                            Button { app.band.pair(d.id) } label: {
                                LabeledContent(d.name, value: d.rssi.map { $0 > -60 ? "very close" : ($0 > -80 ? "nearby" : "far") } ?? "on this iPhone")
                            }
                        }
                    }
                    if app.band.isPaired {
                        Button("Forget band", role: .destructive) { app.band.forget() }
                    }
                } header: {
                    Text("Live heart rate (optional)")
                } footer: {
                    Text("Only for \"Live heart rate\" runs. On the band open Settings › HR Data Broadcasts, tap Search, then tap your band in the list (pick your band's name, held close to the phone). While it broadcasts, the band drops Huawei Health: no alerts on the band and no music buttons. RunWatch lets go of it when you leave this screen or end the run.")
                }

                Section {
                    Stepper("VDOT \(Fmt.decimal(app.profile.vdot, places: 1))", value: $app.profile.vdot, in: 25...80, step: 0.5)
                    Stepper("Threshold HR \(app.profile.lthr) bpm",
                            value: Binding(get: { app.profile.lthr }, set: { app.profile.setLTHR($0) }), in: 120...210)
                    LabeledContent("Zone tops", value: app.profile.zoneTops.map(String.init).joined(separator: " / "))
                    LabeledContent("Easy pace", value: Fmt.paceRange(app.profile.paceRange(.E)) + " /km")
                    LabeledContent("Threshold pace", value: Fmt.paceRange(app.profile.paceRange(.T)) + " /km")
                    LabeledContent("Half-marathon pace", value: Fmt.paceRange(app.profile.paceRange(.H)) + " /km")
                    LabeledContent("Predicted half", value: app.predictedHalf)
                    if app.profile.treadmillFactor != 1 {
                        LabeledContent("Treadmill stride correction", value: "× \(Fmt.decimal(app.profile.treadmillFactor, places: 3))")
                    }
                } header: {
                    Text("Fitness")
                } footer: {
                    Text("Both numbers update themselves from the plan's time trial and threshold test (open the run in History and tap \"Use as…\").")
                }

                Section {
                    Toggle("Heart-rate alerts", isOn: $app.alerts.hrAlerts)
                    Toggle("Pace alerts (intervals and tempo)", isOn: $app.alerts.paceAlerts)
                    Stepper(app.alerts.gelEvery > 0 ? "Gel every \(Int(app.alerts.gelEvery)) min" : "Gel reminders off",
                            value: $app.alerts.gelEvery, in: 0...90, step: 5)
                    Stepper(app.alerts.drinkEvery > 0 ? "Drink every \(Int(app.alerts.drinkEvery)) min" : "Drink reminders off",
                            value: $app.alerts.drinkEvery, in: 0...60, step: 5)
                    Toggle("Use symbols (▶ ▲) in band text", isOn: $app.alerts.symbols)
                } header: {
                    Text("Band alerts")
                } footer: {
                    Text("Fuel reminders only run on workouts of an hour or more. Check the Lab before turning on symbols: some bands show them as boxes.")
                }

                Section {
                    Label("RunWatch never plays sound and never takes the audio session.", systemImage: "music.note")
                    Text("Alerts are silent notifications that the band vibrates for, so Spotify keeps playing at full volume, and the band's music controls keep controlling Spotify.")
                        .font(.footnote).foregroundStyle(.secondary)
                } header: {
                    Text("Music")
                }

                Section {
                    Text("\"Hey Siri, skip step in RunWatch\"\n\"Hey Siri, pause RunWatch\"\n\"Hey Siri, resume RunWatch\"")
                        .font(.callout)
                    ShortcutsLink()
                } header: {
                    Text("Hands-free")
                } footer: {
                    Text("Siri may lower the music for a moment while it listens. You can also put these on the Action Button or Back Tap (Settings › Accessibility › Touch › Back Tap). The band buzzes to confirm.")
                }

                Section {
                    if app.strava.connected {
                        Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        Button("Disconnect") { app.strava.disconnect() }
                    } else if app.strava.hasKeys {
                        Button("Connect Strava") {
                            Task {
                                do { try await app.strava.connect() } catch { message = error.localizedDescription }
                            }
                        }
                    } else {
                        TextField("Client ID", text: $clientID).keyboardType(.numberPad)
                        SecureField("Client Secret", text: $clientSecret)
                        Button("Save keys") { app.strava.setKeys(clientID: clientID, clientSecret: clientSecret) }
                            .disabled(clientID.isEmpty || clientSecret.isEmpty)
                    }
                    if app.strava.hasKeys {
                        Button("Remove keys", role: .destructive) { app.strava.forgetAll() }
                    }
                } header: {
                    Text("Strava")
                } footer: {
                    Text("Free: create your own API app at strava.com/settings/api with Authorization Callback Domain \"localhost\", then paste its Client ID and Secret here. They stay in this iPhone's Keychain. Without this you can still share TCX files.")
                }

                Section {
                    NavigationLink("Lab: simulate, replay, diagnose") { LabView() }
                    LabeledContent("Your runs", value: "Files › On My iPhone › RunWatch")
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")
                }
            }
            .navigationTitle("Settings")
            .onDisappear { if !app.session.isActive { app.band.stop() } }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK") {}
            }
        }
    }
}

/// Test the whole coaching pipeline without running: simulated or recorded runs play through the real engine
/// and buzz the band for real, sped up. Also shows why each alert fired or was held back.
struct LabView: View {
    @Environment(AppModel.self) private var app
    @State var choice = 0
    @State var mode: RunMode = .outdoor
    @State var speed = 10.0

    private var options: [SavedWorkout] {
        var list: [SavedWorkout] = []
        if let s = app.todaySession() ?? app.nextSession() { list.append(SavedWorkout(name: s.title, text: s.workout)) }
        return list + app.customWorkouts + Presets.workouts
    }

    var body: some View {
        let opts = options
        Form {
            Section {
                Picker("Workout", selection: $choice) {
                    ForEach(Array(opts.enumerated()), id: \.offset) { i, w in Text(w.name).tag(i) }
                }
                Picker("Mode", selection: $mode) {
                    Text("Outdoor").tag(RunMode.outdoor)
                    Text("Treadmill").tag(RunMode.treadmill)
                }
                .pickerStyle(.segmented)
                Picker("Speed", selection: $speed) {
                    Text("1×").tag(1.0)
                    Text("10×").tag(10.0)
                    Text("30×").tag(30.0)
                    Text("60×").tag(60.0)
                }
                .pickerStyle(.segmented)
                Button {
                    let w = opts[min(choice, opts.count - 1)]
                    guard let events = app.simulatedEvents(for: w.text, mode: mode) else { return }
                    app.session.startReplay(events: events, name: w.name, text: w.text, mode: mode, profile: app.profile,
                                            alerts: app.alerts, speed: speed)
                } label: {
                    Label("Play simulated run", systemImage: "play.circle.fill")
                }
            } header: {
                Text("Simulate")
            } footer: {
                Text("A made-up run goes through the real coaching engine and buzzes your band as it happens. Heart rate jumps 12 bpm at minute 4 to test the zone alert. Lock the phone to test in the background.")
            }

            if !app.runs.isEmpty {
                Section("Replay a recorded run") {
                    ForEach(app.runs.prefix(10)) { r in
                        Button {
                            app.session.startReplay(events: app.store.events(r.id), name: r.workoutName, text: r.workoutText,
                                                    mode: r.mode, profile: r.profile, alerts: app.alerts, speed: speed)
                        } label: {
                            RunRow(run: r)
                        }
                        .foregroundStyle(.primary)
                    }
                }
            }

            Section {
                Button("Buzz now") { app.notifier.send(BandMessage(title: "> TEST", body: "RunWatch alert")) }
                Button("Buzz in 10 s (lock the phone)") {
                    app.notifier.send(BandMessage(title: "> TEST", body: "Locked-phone test"), after: 10)
                }
                Button("Buzz with symbols") { app.notifier.send(BandMessage(title: "▶ I 2/6 800m", body: "▲ HR ■ DONE")) }
                Button("Phone vibration (for live heart-rate runs)") { PhoneBuzz.now() }
                // Band test: does the band skip notifications that have no sound?
                Button("Test A in 10 s: no sound") {
                    app.notifier.send(BandMessage(title: "> TEST A", body: "No sound"), after: 10)
                }
                Button("Test B in 10 s: silent sound file") {
                    app.notifier.send(BandMessage(title: "> TEST B", body: "Silent sound"), after: 10, sound: Notifier.silentSound)
                }
                Button("Test C in 10 s: normal sound") {
                    app.notifier.send(BandMessage(title: "> TEST C", body: "Normal sound"), after: 10, sound: .default)
                }
            } header: {
                Text("Band")
            } footer: {
                Text("The band only shows notifications while it's linked to Huawei Health, so stop HR Data Broadcasts first. Tap a test, lock the phone, and note whether the band vibrates. Test C makes a sound on the phone.")
            }

            Section("Diagnostics") {
                LabeledContent("Bluetooth", value: app.band.bluetoothOn ? "On" : "Off / not started")
                LabeledContent("HR packets last minute", value: "\(app.band.packetsLastMinute)")
                LabeledContent("Notifications", value: app.notifier.authorized ? "Allowed" : (app.notifier.denied ? "Denied" : "Not asked"))
                LabeledContent("Location", value: app.location.authorized ? "Allowed" : "Not allowed")
                LabeledContent("Step counter", value: MotionTracker.available ? (MotionTracker.denied ? "Denied" : "Available") : "Not available")
            }

            Section {
                if app.session.decisions.isEmpty {
                    Text("Nothing yet. Play a simulated run.").foregroundStyle(.secondary)
                }
                ForEach(app.session.decisions) { d in
                    HStack(alignment: .firstTextBaseline) {
                        Text(d.time.formatted(date: .omitted, time: .standard)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        Text(d.text).font(.caption.monospaced()).foregroundStyle(d.sent ? .primary : .secondary)
                    }
                }
            } header: {
                Text("Last session: what buzzed and what was held")
            }
        }
        .navigationTitle("Lab")
        .onAppear { if !AppModel.isTesting { app.notifier.refresh() } }
    }
}

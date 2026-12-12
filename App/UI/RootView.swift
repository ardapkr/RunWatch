import RunCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        Group {
            if app.session.isActive {
                LiveRunScreen()
            } else {
                TabView {
                    TodayView().tabItem { Label("Today", systemImage: "figure.run") }
                    PlanView().tabItem { Label("Plan", systemImage: "calendar") }
                    WorkoutsView().tabItem { Label("Workouts", systemImage: "list.bullet.rectangle") }
                    HistoryView().tabItem { Label("History", systemImage: "chart.xyaxis.line") }
                    SettingsView().tabItem { Label("Settings", systemImage: "gearshape") }
                }
                .sheet(item: $app.pendingStart) { request in
                    PreRunView(request: request)
                }
                .sheet(item: $app.summaryToShow) { meta in
                    NavigationStack {
                        SummaryView(meta: meta)
                            .toolbar {
                                ToolbarItem(placement: .confirmationAction) {
                                    Button("Done") { app.summaryToShow = nil }
                                }
                            }
                    }
                }
            }
        }
        .alert("Unfinished run", isPresented: Binding(get: { app.unfinished != nil }, set: { _ in }),
               presenting: app.unfinished) { _ in
            Button("Resume") { app.resumeUnfinished() }
            Button("Save as it is") { app.saveUnfinished() }
            Button("Discard", role: .destructive) { app.discardUnfinished() }
        } message: { m in
            Text("\(m.workoutName) from \(m.start.formatted(date: .abbreviated, time: .shortened)) didn't finish. The app was closed or the phone restarted.")
        }
        .alert("Something went wrong", isPresented: Binding(get: { app.lastError != nil }, set: { if !$0 { app.lastError = nil } })) {
            Button("OK") {}
        } message: {
            Text(app.lastError ?? "")
        }
    }
}

struct TodayView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        NavigationStack {
            List {
                if let advice = app.fatigueAdvice {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(advice.title, systemImage: "bed.double.fill").font(.headline).foregroundStyle(.orange)
                            Text(advice.reason).font(.subheadline)
                            if let r = advice.replacement {
                                Button("Run \(r) instead") {
                                    app.pendingStart = StartRequest(name: "Easy (instead of plan)", text: r, planDayID: app.todaySession()?.id)
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                Section("Today") {
                    if app.planStart == nil {
                        NavigationLink {
                            PlanList()
                        } label: {
                            Label("Set up the 18-week half-marathon plan", systemImage: "calendar.badge.plus")
                        }
                    } else if let s = app.todaySession() {
                        SessionCard(session: s)
                    } else {
                        Label("Rest day", systemImage: "moon.zzz.fill")
                        if let next = app.nextSession() {
                            NavigationLink {
                                WorkoutDetail(name: next.title, text: next.workout, planDayID: next.id)
                            } label: {
                                VStack(alignment: .leading) {
                                    Text("Next: \(next.title)").font(.subheadline.weight(.semibold))
                                    Text(next.date.formatted(.dateTime.weekday(.wide).day().month())).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }

                Section("Quick start") {
                    Button {
                        app.pendingStart = StartRequest(name: "Easy run", text: "open E", planDayID: nil)
                    } label: {
                        Label("Easy run (Zone 2 cap)", systemImage: "heart")
                    }
                    Button {
                        app.pendingStart = StartRequest(name: "Free run", text: "open", planDayID: nil)
                    } label: {
                        Label("Free run (no targets)", systemImage: "figure.run")
                    }
                    NavigationLink {
                        WorkoutsList()
                    } label: {
                        Label("Pick a workout", systemImage: "list.bullet.rectangle")
                    }
                }

                Section("Fitness") {
                    LabeledContent("VDOT", value: Fmt.decimal(app.profile.vdot, places: 1))
                    LabeledContent("Predicted half marathon", value: app.predictedHalf)
                    LabeledContent("Zone 2 ceiling", value: "\(app.profile.zoneTops[1]) bpm")
                    LabeledContent("Band", value: app.band.isStreaming ? "\(app.band.bpm ?? 0) bpm live" : (app.liveHeartRate ? "Live heart rate runs" : "Buzzes via Huawei Health"))
                }
            }
            .navigationTitle("Today")
        }
    }
}

struct SessionCard: View {
    @Environment(AppModel.self) private var app
    let session: PlanSession

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Week \(session.week) · \(session.focus)").font(.caption).foregroundStyle(.secondary)
            Text(session.title).font(.title3.weight(.bold))
            Text(session.workout).font(.caption.monospaced()).foregroundStyle(.secondary)
            if app.completed.contains(session.id) {
                Label("Done", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.subheadline)
            }
            Button {
                app.pendingStart = StartRequest(name: session.title, text: session.workout, planDayID: session.id)
            } label: {
                Label("Start", systemImage: "play.fill").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(.vertical, 6)
    }
}

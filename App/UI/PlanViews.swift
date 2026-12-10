import RunCore
import SwiftUI
import UniformTypeIdentifiers

struct PlanView: View {
    var body: some View {
        NavigationStack { PlanList() }
    }
}

struct PlanList: View {
    @Environment(AppModel.self) private var app
    @State var pickStart = Date()
    @State var importing = false
    @State var message: String?

    var body: some View {
        ScrollViewReader { proxy in
            List {
                if app.planStart == nil {
                    Section {
                        DatePicker("First week starts", selection: $pickStart, displayedComponents: .date)
                        Button("Start the plan") { app.planStart = pickStart }
                    } header: {
                        Text(app.plan.name)
                    } footer: {
                        Text("Weeks run Monday to Sunday. Race day is the Sunday of week \(app.plan.weeks.count). Paces and zones come from your fitness numbers, so week 1 starts with a 5K time trial and week 2 with a threshold test.")
                    }
                } else {
                    let sessions = app.sessions
                    ForEach(Array(app.plan.weeks.enumerated()), id: \.offset) { w, week in
                        Section("Week \(w + 1) · \(week.focus)") {
                            ForEach(sessions.filter { $0.week == w + 1 }) { s in
                                NavigationLink {
                                    WorkoutDetail(name: s.title, text: s.workout, planDayID: s.id)
                                } label: {
                                    SessionRow(session: s, done: app.completed.contains(s.id))
                                }
                            }
                        }
                        .id(w + 1)
                    }
                }
            }
            .onAppear { if let week = app.todaySession()?.week ?? app.nextSession()?.week { proxy.scrollTo(week, anchor: .top) } }
        }
        .navigationTitle("Plan")
        .toolbar {
            Menu {
                if app.planStart != nil {
                    Button("Change start date") { app.planStart = nil }
                }
                Button("Import plan JSON…") { importing = true }
                Button("Restore built-in plan") { app.plan = DefaultPlan.halfMarathon }
            } label: {
                Image(systemName: "ellipsis.circle").accessibilityLabel("Plan options")
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let plan = try TrainingPlan.decode(Data(contentsOf: url))
                let problems = plan.problems(profile: app.profile)
                if problems.isEmpty {
                    app.plan = plan
                    message = "Imported \(plan.name): \(plan.weeks.count) weeks."
                } else {
                    message = "Not imported, some workouts don't parse:\n" + problems.prefix(5).joined(separator: "\n")
                }
            } catch {
                message = "Couldn't read that plan: \(error.localizedDescription)"
            }
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") {}
        }
    }
}

struct SessionRow: View {
    let session: PlanSession
    let done: Bool

    var body: some View {
        let today = Calendar.current.isDateInToday(session.date)
        let past = !today && session.date < Date()
        HStack(spacing: 12) {
            VStack(spacing: 0) {
                Text(session.date.formatted(.dateTime.weekday(.abbreviated))).font(.caption2).foregroundStyle(.secondary)
                Text(session.date.formatted(.dateTime.day())).font(.headline.monospacedDigit())
            }
            .frame(width: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.title).font(.subheadline.weight(today ? .bold : .regular))
                Text(session.workout).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            if done {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Done")
            } else if today {
                Image(systemName: "circle.fill").foregroundStyle(.green).accessibilityLabel("Today")
            } else if past {
                Text("skipped").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct WorkoutsView: View {
    var body: some View {
        NavigationStack { WorkoutsList() }
    }
}

struct WorkoutsList: View {
    @Environment(AppModel.self) private var app
    @State var editing: SavedWorkout?

    var body: some View {
        List {
            Section("My workouts") {
                ForEach(app.customWorkouts) { w in
                    NavigationLink {
                        WorkoutDetail(name: w.name, text: w.text, planDayID: nil, saved: w)
                    } label: {
                        WorkoutRow(workout: w)
                    }
                }
                .onDelete { app.customWorkouts.remove(atOffsets: $0) }
                Button {
                    editing = SavedWorkout(name: "", text: "")
                } label: {
                    Label("New workout", systemImage: "plus")
                }
            }
            Section("Presets") {
                ForEach(Presets.workouts) { w in
                    NavigationLink {
                        WorkoutDetail(name: w.name, text: w.text, planDayID: nil)
                    } label: {
                        WorkoutRow(workout: w)
                    }
                }
            }
            Section("Writing workouts") {
                Text(workoutSyntaxHelp).font(.caption.monospaced())
            }
        }
        .navigationTitle("Workouts")
        .sheet(item: $editing) { w in WorkoutEditor(workout: w) }
    }
}

struct WorkoutRow: View {
    let workout: SavedWorkout

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(workout.name).font(.subheadline.weight(.semibold))
            Text(workout.text).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(2)
        }
    }
}

struct WorkoutDetail: View {
    @Environment(AppModel.self) private var app
    let name: String
    let text: String
    let planDayID: String?
    var saved: SavedWorkout?
    @State var editing: SavedWorkout?

    var body: some View {
        List {
            Section {
                Text(text).font(.body.monospaced()).textSelection(.enabled)
            }
            WorkoutStepsSection(text: text)
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let s = saved {
                Button("Edit") { editing = s }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                app.pendingStart = StartRequest(name: name, text: text, planDayID: planDayID)
            } label: {
                Label("Start", systemImage: "play.fill").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .padding()
            .background(.bar)
            .disabled((try? WorkoutParser.parse(text, profile: app.profile)) == nil)
        }
        .sheet(item: $editing) { w in WorkoutEditor(workout: w) }
    }
}

struct WorkoutEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State var workout: SavedWorkout

    private var valid: Bool {
        !workout.name.trimmingCharacters(in: .whitespaces).isEmpty
            && (try? WorkoutParser.parse(workout.text, profile: app.profile)) != nil
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Name", text: $workout.name)
                    TextField("15min wu E, 6x(800m I / 400m jog), 10min cd E", text: $workout.text, axis: .vertical)
                        .font(.body.monospaced())
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .lineLimit(3...8)
                } footer: {
                    Text(workoutSyntaxHelp).font(.caption2.monospaced())
                }
                if !workout.text.isEmpty { WorkoutStepsSection(text: workout.text) }
            }
            .navigationTitle(workout.name.isEmpty ? "New workout" : workout.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let i = app.customWorkouts.firstIndex(where: { $0.id == workout.id }) {
                            app.customWorkouts[i] = workout
                        } else {
                            app.customWorkouts.append(workout)
                        }
                        dismiss()
                    }
                    .disabled(!valid)
                }
            }
        }
    }
}

import AppIntents
import Foundation

// Hands-free control while the phone is in the belt and Spotify keeps playing:
// "Hey Siri, skip step in RunWatch", or bind these to the Action Button / Back Tap via Shortcuts.
// The band confirms each one with a buzz.

struct PauseRunIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause run"

    func perform() async throws -> some IntentResult {
        await MainActor.run { AppModel.shared.session.pause() }
        return .result()
    }
}

struct ResumeRunIntent: AppIntent {
    static let title: LocalizedStringResource = "Resume run"

    func perform() async throws -> some IntentResult {
        await MainActor.run { AppModel.shared.session.resumeRun() }
        return .result()
    }
}

struct SkipStepIntent: AppIntent {
    static let title: LocalizedStringResource = "Skip step"

    func perform() async throws -> some IntentResult {
        await MainActor.run { AppModel.shared.session.skip() }
        return .result()
    }
}

struct RunWatchShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: SkipStepIntent(), phrases: ["Skip step in \(.applicationName)", "Next step in \(.applicationName)"],
                    shortTitle: "Skip step", systemImageName: "forward.fill")
        AppShortcut(intent: PauseRunIntent(), phrases: ["Pause \(.applicationName)", "Pause run in \(.applicationName)"],
                    shortTitle: "Pause run", systemImageName: "pause.fill")
        AppShortcut(intent: ResumeRunIntent(), phrases: ["Resume \(.applicationName)", "Resume run in \(.applicationName)"],
                    shortTitle: "Resume run", systemImageName: "play.fill")
    }
}

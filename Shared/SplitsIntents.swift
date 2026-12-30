#if os(iOS)
import Foundation
import AppIntents
import WidgetKit
#if canImport(ActivityKit)
import ActivityKit
#endif

@MainActor
private func syncPlatformExtensions() {
    #if !WIDGET_EXTENSION
    SplitsIOSBridge.bootstrap()
    #else
    WidgetCenter.shared.reloadAllTimelines()
    #endif
}

/// Starts the Splits stopwatch silently (from Lock Screen, Shortcuts, Action Button, or Focus automation).
struct StartSplitsIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Start Splits Stopwatch"
    static var description = IntentDescription("Starts counting focus time in Splits and shows the Lock Screen Live Activity.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult {
        syncPlatformExtensions()
        Store.shared.reloadFromDiskIfChanged()
        Store.shared.start()
        return .result()
    }
}

/// Stops the Splits stopwatch right from Lock Screen, Dynamic Island, or when Work Focus turns off.
struct StopSplitsIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Stop Splits Stopwatch"
    static var description = IntentDescription("Pauses the Splits stopwatch and saves your session to the activity graph.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult {
        syncPlatformExtensions()
        Store.shared.reloadFromDiskIfChanged()
        Store.shared.stop()
        return .result()
    }
}

/// Splits a new lap right from Lock Screen or Dynamic Island without unlocking iPhone.
struct LapSplitsIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Lap Splits Stopwatch"
    static var description = IntentDescription("Banks the current lap and starts the next lap.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult {
        syncPlatformExtensions()
        Store.shared.reloadFromDiskIfChanged()
        Store.shared.lap()
        return .result()
    }
}

#if !WIDGET_EXTENSION
/// Official iOS Focus Filter: add Splits to "Work" Focus in iOS Settings so turning on Work Focus
/// silences notifications AND automatically starts your Splits stopwatch.
struct SplitsFocusFilter: SetFocusFilterIntent {
    static var title: LocalizedStringResource = "Auto-Start Stopwatch in Focus"
    static var description: IntentDescription? = IntentDescription("Automatically starts the Splits stopwatch whenever this iOS Focus mode turns on.")

    @Parameter(title: "Start Stopwatch Automatically", default: true)
    var autoStart: Bool

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "Splits Stopwatch",
            subtitle: autoStart ? "Auto-starts when Focus turns on" : "Manual start"
        )
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        if autoStart {
            syncPlatformExtensions()
            Store.shared.reloadFromDiskIfChanged()
            Store.shared.start()
        }
        return .result()
    }
}

struct SplitsShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartSplitsIntent(),
            phrases: [
                "Start \(.applicationName)",
                "Start focus in \(.applicationName)"
            ],
            shortTitle: "Start Stopwatch",
            systemImageName: "stopwatch.fill"
        )
        AppShortcut(
            intent: StopSplitsIntent(),
            phrases: [
                "Stop \(.applicationName)",
                "Pause \(.applicationName)"
            ],
            shortTitle: "Stop Stopwatch",
            systemImageName: "pause.circle.fill"
        )
        AppShortcut(
            intent: LapSplitsIntent(),
            phrases: [
                "New lap in \(.applicationName)"
            ],
            shortTitle: "New Lap",
            systemImageName: "flag.checkered"
        )
    }
}
#endif
#endif

import AppIntents
import Foundation
import UIKit

// Batch 307 (#27): Siri / Shortcuts intents. Each intent
// only opens the app through its existing anikumo:// deep
// link, so landing logic stays in one place (Dart).
// App Intents requires iOS 16; the deployment target is
// 15.5, so every type is availability-guarded and older
// systems simply never see these intents.

@available(iOS 16.0, *)
private func openAnikumoLink(_ urlString: String) async {
    guard let url = URL(string: urlString) else { return }
    await UIApplication.shared.open(url)
}

@available(iOS 16.0, *)
struct ContinueWatchingIntent: AppIntent {
    static var title: LocalizedStringResource = "Continue Watching"
    static var description = IntentDescription(
        "Open the most recent continue-watching entry in Anikumo."
    )
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        await openAnikumoLink("anikumo://continue")
        return .result()
    }
}

@available(iOS 16.0, *)
struct OpenFollowingIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Following"
    static var description = IntentDescription(
        "Open the following list in Anikumo."
    )
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        await openAnikumoLink("anikumo://following")
        return .result()
    }
}

@available(iOS 16.0, *)
struct SearchWorkIntent: AppIntent {
    static var title: LocalizedStringResource = "Search in Anikumo"
    static var description = IntentDescription(
        "Search for a work in Anikumo."
    )
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Keyword")
    var query: String

    func perform() async throws -> some IntentResult {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let encoded = trimmed.addingPercentEncoding(
                withAllowedCharacters: .urlQueryAllowed
              ) else {
            return .result()
        }
        await openAnikumoLink("anikumo://search?query=\(encoded)")
        return .result()
    }
}

@available(iOS 16.0, *)
struct AnikumoShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ContinueWatchingIntent(),
            phrases: [
                "Continue watching in \(.applicationName)",
            ],
            shortTitle: "Continue Watching",
            systemImageName: "play.circle"
        )
        AppShortcut(
            intent: OpenFollowingIntent(),
            phrases: [
                "Open my following in \(.applicationName)",
            ],
            shortTitle: "Following",
            systemImageName: "bookmark"
        )
        AppShortcut(
            intent: SearchWorkIntent(),
            phrases: [
                "Search \(.applicationName)",
            ],
            shortTitle: "Search",
            systemImageName: "magnifyingglass"
        )
    }
}

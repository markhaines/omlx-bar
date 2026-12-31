import SwiftUI
import AppIntents

// The widget's interactive controls. The widget is sandboxed and cannot reach oMLX's admin API
// (no key, and the app's loopback listener is the only bridge), so the intent asks the menu bar
// app to force the unload on its behalf.

struct UnloadModelIntent: AppIntent {
    static var title: LocalizedStringResource = "Unload model"
    static var description = IntentDescription("Force oMLX to unload the loaded model.")
    static var isDiscoverable = false

    /// The app's per-launch feed token from the snapshot; the listener refuses /unload without it.
    @Parameter(title: "Token") var token: String

    init() {}
    init(token: String) { self.token = token }

    func perform() async throws -> some IntentResult {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:47823/unload")!, timeoutInterval: 3)
        request.httpMethod = "POST"
        request.setValue(token, forHTTPHeaderField: "X-OMLX-Bar-Token")
        _ = try? await URLSession.shared.data(for: request)
        return .result()
    }
}

/// Small eject button on the widget's model line, shown only while a model is loaded.
struct UnloadButton: View {
    var token: String

    var body: some View {
        Button(intent: UnloadModelIntent(token: token)) {
            Image(systemName: "eject.fill")
                .font(.system(size: 8, weight: .bold))
                .frame(width: 18, height: 18)
                .background(Circle().fill(Color.primary.opacity(0.10)))
                .widgetAccentable()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Unload model")
    }
}

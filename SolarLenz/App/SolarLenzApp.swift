import SwiftUI

@main
struct SolarLenzApp: App {
    @State private var explorer: Explorer
    @State private var talk: Talk

    init() {
        let x = Explorer.shared
        _explorer = State(initialValue: x)
        _talk = State(initialValue: Talk.shared)
        #if DEBUG
        LaunchScript.run(x, Talk.shared)
        #endif
    }

    /// Unit tests only need the code, not the screens.
    private let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    var body: some Scene {
        WindowGroup {
            Group { if isTesting { Color.black } else { RootView() } }
                .environment(explorer)
                .environment(talk)
                .environment(explorer.prefs)
                .task {
                    guard !isTesting else { return }
                    SoundStage.shared.useAmbientSession()
                    await Listener.prepare()
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in MaterialLibrary.shared.trim() }
        }
    }
}

extension Talk { static let shared = Talk(.shared) }

#if DEBUG
/// Opens a given screen at launch, for screenshots and interface tests: -link solarlenz://world/saturn -ask "how big is it"
enum LaunchScript {
    static func run(_ explorer: Explorer, _ talk: Talk) {
        let a = ProcessInfo.processInfo.arguments
        func value(_ key: String) -> String? { a.firstIndex(of: key).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil } }
        if a.contains("-fresh") { explorer.prefs.reset() }
        if a.contains("-skipIntro") { explorer.prefs.hasChosenLevel = true }
        if a.contains("-quiet") { explorer.prefs.speaksAnswers = false; explorer.prefs.ambienceVolume = 0; explorer.prefs.effectsVolume = 0 }
        if let u = value("-link").flatMap(URL.init) {
            if a.contains("-late") { Task { try? await Task.sleep(for: .seconds(1)); explorer.open(u) } } else { explorer.open(u) }
        }
        if let u = value("-then").flatMap(URL.init) { Task { try? await Task.sleep(for: .seconds(8)); explorer.open(u) } }
        if let q = value("-ask") { Task { try? await Task.sleep(for: .seconds(2)); talk.respondFromKeys(q.replacingOccurrences(of: "_", with: " ")) } }
    }
}
#endif

import SwiftUI
import PMD3BarCore

@main
struct PMD3BarApp: App {
    @State private var model: AppModel

    init() {
        if let i = CommandLine.arguments.firstIndex(of: "--ipa-check") {
            IPACheckCLI.main(Array(CommandLine.arguments[(i + 1)...]))
        }
        Self.migrateLegacyDefaults()
        let model = AppModel()
        _model = State(initialValue: model)
        MirrorWindows.shared.model = model
        DispatchQueue.main.async { MenuPanelController.shared.install(model: model) }
        // `open PhoneDeck.app --args --open <UDID>` starts mirroring that iPhone in its window at launch.
        let args = CommandLine.arguments
        if args.contains("--grid") {
            // Give the first device listing time to arrive.
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { MirrorWindows.shared.showGrid() }
        }
        // Opens the menu panel, then toggles Settings: shows both sizes without clicking.
        if args.contains("--debug-menu") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                MenuPanelController.shared.show()
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    let defaults = UserDefaults.standard
                    defaults.set(!defaults.bool(forKey: "settingsExpanded"), forKey: "settingsExpanded")
                }
            }
        }
        if args.contains("--test-notification") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { model.testNotification() }
        }
        if let i = args.firstIndex(of: "--open"), i + 1 < args.count {
            let udid = args[i + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MirrorWindows.shared.show(udid) }
        }
    }

    var body: some Scene {
        // The menu bar icon and its panel are AppKit (MenuPanelController). SwiftUI needs a scene:
        // a menu bar extra that is never inserted opens no window (a lone Settings scene did).
        MenuBarExtra("PhoneDeck", isInserted: .constant(false)) { EmptyView() }
    }

    /// Until 0.1 the bundle id was `local.experiments.PMD3Bar`. It changed because Notification Center
    /// had cached the generic icon for it for good. Copy the old settings over once.
    private static func migrateLegacyDefaults() {
        let legacy = "local.experiments.PMD3Bar"
        let defaults = UserDefaults.standard
        guard Bundle.main.bundleIdentifier != legacy, !defaults.bool(forKey: "migratedFromLegacyBundleID"),
              let old = defaults.persistentDomain(forName: legacy) else { return }
        for (key, value) in old where defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
        }
        defaults.set(true, forKey: "migratedFromLegacyBundleID")
        PMD3.log("Settings migrated from \(legacy) (\(old.count) keys)")
    }
}

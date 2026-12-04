import AppKit
import Carbon.HIToolbox
import Testing
@testable import ClipShelf

/// Settings stored in a throwaway defaults domain.
final class SettingsFixture {
    let suiteName = "ClipShelfTests-" + UUID().uuidString
    let defaults: UserDefaults
    let settings: AppSettings

    init() {
        defaults = UserDefaults(suiteName: suiteName)!
        settings = AppSettings(defaults: defaults)
    }

    deinit {
        defaults.removePersistentDomain(forName: suiteName)
    }

    func reloaded() -> AppSettings {
        AppSettings(defaults: defaults)
    }
}

/// Stands in for the system's login items.
final class FakeLoginItem: LoginItemControlling {
    var state: LoginItemState
    var stateAfterEnabling = LoginItemState.enabled
    var error: Error?
    private(set) var requests: [Bool] = []

    init(state: LoginItemState = .disabled) {
        self.state = state
    }

    func setEnabled(_ isEnabled: Bool) throws {
        requests.append(isEnabled)
        if let error { throw error }
        state = isEnabled ? stateAfterEnabling : .disabled
    }
}

private func combo(_ key: Int, _ modifiers: NSEvent.ModifierFlags = []) -> KeyCombo {
    KeyCombo(keyCode: UInt32(key), modifiers: modifiers)
}

@Suite("Key combinations")
struct KeyComboTests {
    @Test("Shortcuts are written the way macOS writes them")
    func display() {
        #expect(KeyCombo.showHistoryDefault.displayString == "⌥⌘V")
        #expect(KeyCombo.switchFavoritesDefault.displayString == "→")
        #expect(combo(kVK_F5, [.control, .shift]).displayString == "⌃⇧F5")
        #expect(combo(kVK_Space, [.command, .option, .control, .shift]).displayString == "⌃⌥⇧⌘Space")
        #expect(combo(kVK_Delete, .command).displayString == "⌘⌫")
        #expect(combo(kVK_ANSI_Comma, .command).displayString == "⌘,")
    }

    @Test("Shortcuts are spelled out for VoiceOver")
    func spoken() {
        #expect(KeyCombo.showHistoryDefault.spokenDescription == "Option Command V")
        #expect(combo(kVK_LeftArrow, .control).spokenDescription == "Control Left Arrow")
        #expect(ShortcutSetting.default(for: .switchFavorites).spokenDescription(for: .switchFavorites)
            == "Right Arrow, and Left Arrow to go back")
    }

    @Test("The default Favorites shortcut is shown as a pair of arrows")
    func favoritesPair() {
        #expect(ShortcutSetting.default(for: .switchFavorites).displayString(for: .switchFavorites) == "→ (←)")
        #expect(ShortcutSetting(combo: combo(kVK_ANSI_B, .command)).displayString(for: .switchFavorites) == "⌘B")
        #expect(ShortcutSetting.default(for: .showHistory).displayString(for: .showHistory) == "⌥⌘V")
    }

    @Test("Only the four modifier keys count")
    func modifiers() {
        let withCapsLock = KeyCombo(keyCode: UInt32(kVK_ANSI_V), modifiers: [.command, .option, .capsLock, .numericPad, .function])
        #expect(withCapsLock == .showHistoryDefault)
        #expect(withCapsLock.modifierFlags == [.command, .option])
    }

    @Test("A key press is compared by key and modifiers")
    func matching() throws {
        let event = try keyDown(kVK_ANSI_V, characters: "v", modifiers: [.command, .option])
        #expect(KeyCombo.showHistoryDefault.matches(event))
        #expect(!KeyCombo.showHistoryDefault.matches(try keyDown(kVK_ANSI_V, characters: "v", modifiers: .command)))
        #expect(!KeyCombo.showHistoryDefault.matches(try keyDown(kVK_ANSI_C, characters: "c", modifiers: [.command, .option])))
    }

    @Test("Menu items can show any shortcut")
    func menuKeyEquivalents() {
        #expect(KeyCombo.showHistoryDefault.menuKeyEquivalent == "v")
        #expect(KeyCombo.switchFavoritesDefault.menuKeyEquivalent == String(UnicodeScalar(NSRightArrowFunctionKey)!))
        #expect(combo(kVK_F12).menuKeyEquivalent == String(UnicodeScalar(NSF12FunctionKey)!))
        #expect(combo(kVK_Space, .control).menuKeyEquivalent == " ")
    }

    @Test("Shortcuts survive being stored")
    func coding() throws {
        let setting = ShortcutSetting(isEnabled: false, combo: combo(kVK_F5, [.control, .shift]))
        let data = try JSONEncoder().encode(setting)
        #expect(try JSONDecoder().decode(ShortcutSetting.self, from: data) == setting)
    }
}

@Suite("Shortcut rules")
struct ShortcutRulesTests {
    private let defaults = Dictionary(uniqueKeysWithValues: ShortcutAction.allCases.map { ($0, ShortcutSetting.default(for: $0)) })

    private func problem(_ combo: KeyCombo, _ action: ShortcutAction) -> ShortcutProblem? {
        ShortcutRules.problem(with: combo, for: action, current: defaults)
    }

    @Test("A shortcut for every app needs ⌘, ⌥ or ⌃, or a function key")
    func global() {
        #expect(problem(combo(kVK_ANSI_V), .showHistory) == .needsModifier)
        #expect(problem(combo(kVK_ANSI_V, .shift), .showHistory) == .needsModifier)
        #expect(problem(combo(kVK_RightArrow), .showHistory) == .needsModifier)
        #expect(problem(combo(kVK_ANSI_V, [.command, .shift]), .showHistory) == nil)
        #expect(problem(combo(kVK_Space, .control), .showHistory) == nil)
        #expect(problem(combo(kVK_F5), .showHistory) == nil)
        // Keeping the current shortcut is not a conflict with itself.
        #expect(problem(.showHistoryDefault, .showHistory) == nil)
    }

    @Test("A shortcut inside the panel must not be a key that types or that the panel uses")
    func panel() {
        #expect(problem(combo(kVK_ANSI_F), .switchFavorites) == .typesText)
        #expect(problem(combo(kVK_ANSI_F, .shift), .switchFavorites) == .typesText)
        #expect(problem(combo(kVK_Space), .switchFavorites) == .typesText)
        #expect(problem(combo(kVK_UpArrow), .switchFavorites) == .reservedByPanel)
        #expect(problem(combo(kVK_Return), .switchFavorites) == .reservedByPanel)
        #expect(problem(combo(kVK_Escape), .switchFavorites) == .reservedByPanel)
        #expect(problem(combo(kVK_Tab, .shift), .switchFavorites) == .reservedByPanel)
        #expect(problem(combo(kVK_ANSI_C, .command), .switchFavorites) == .reservedByPanel)
        #expect(problem(combo(kVK_ANSI_Z, [.command, .shift]), .switchFavorites) == .reservedByPanel)
        #expect(problem(combo(kVK_ANSI_Comma, .command), .switchFavorites) == .reservedByPanel)

        #expect(problem(combo(kVK_RightArrow), .switchFavorites) == nil)
        #expect(problem(combo(kVK_LeftArrow), .switchFavorites) == nil)
        #expect(problem(combo(kVK_RightArrow, .option), .switchFavorites) == nil)
        #expect(problem(combo(kVK_ANSI_B, .command), .switchFavorites) == nil)
        #expect(problem(combo(kVK_F6), .switchFavorites) == nil)
    }

    @Test("Two commands cannot share a shortcut")
    func duplicates() {
        #expect(problem(.showHistoryDefault, .switchFavorites) == .usedBy(.showHistory))
        var current = defaults
        current[.switchFavorites] = ShortcutSetting(combo: combo(kVK_F6))
        #expect(ShortcutRules.problem(with: combo(kVK_F6), for: .showHistory, current: current) == .usedBy(.switchFavorites))
    }

    @Test("Every problem has an explanation")
    func messages() {
        for problem in [ShortcutProblem.needsModifier, .typesText, .reservedByPanel, .usedBy(.showHistory)] {
            #expect(!problem.message.isEmpty)
        }
        #expect(ShortcutProblem.usedBy(.showHistory).message.contains("Show Clipboard History"))
    }
}

@Suite("Shortcut settings")
struct ShortcutSettingsTests {
    @Test("A new installation has the default shortcuts, switched on")
    func defaults() {
        let fixture = SettingsFixture()
        #expect(fixture.settings.shortcut(for: .showHistory) == ShortcutSetting(isEnabled: true, combo: .showHistoryDefault))
        #expect(fixture.settings.shortcut(for: .switchFavorites) == ShortcutSetting(isEnabled: true, combo: .switchFavoritesDefault))
    }

    @Test("Changes are stored and restored")
    func persistence() {
        let fixture = SettingsFixture()
        fixture.settings.shortcuts[.showHistory] = ShortcutSetting(isEnabled: false, combo: combo(kVK_F5, .control))
        fixture.settings.shortcuts[.switchFavorites]?.isEnabled = false

        let reloaded = fixture.reloaded()
        #expect(reloaded.shortcut(for: .showHistory) == ShortcutSetting(isEnabled: false, combo: combo(kVK_F5, .control)))
        #expect(reloaded.shortcut(for: .switchFavorites) == ShortcutSetting(isEnabled: false, combo: .switchFavoritesDefault))

        reloaded.restoreDefaultShortcuts()
        #expect(fixture.reloaded().shortcut(for: .showHistory) == .default(for: .showHistory))
        #expect(fixture.reloaded().shortcut(for: .switchFavorites) == .default(for: .switchFavorites))
    }

    @Test("Unreadable or partial stored shortcuts fall back to the defaults")
    func damagedStorage() throws {
        let fixture = SettingsFixture()
        fixture.defaults.set(Data("not json".utf8), forKey: "shortcuts")
        #expect(fixture.reloaded().shortcut(for: .showHistory) == .default(for: .showHistory))

        let partial = ["switchFavorites": ShortcutSetting(isEnabled: false, combo: combo(kVK_F6)), "fromTheFuture": .default(for: .showHistory)]
        fixture.defaults.set(try JSONEncoder().encode(partial), forKey: "shortcuts")
        let reloaded = fixture.reloaded()
        #expect(reloaded.shortcut(for: .showHistory) == .default(for: .showHistory))
        #expect(reloaded.shortcut(for: .switchFavorites) == ShortcutSetting(isEnabled: false, combo: combo(kVK_F6)))
    }
}

@Suite("Global shortcut registration", .serialized)
@MainActor
struct HotKeyCenterTests {
    // Keys nobody uses, so the tests never take a real shortcut away from
    // another app, even for a moment.
    private let first = combo(kVK_F19, [.control, .option, .shift, .command])
    private let second = combo(kVK_F18, [.control, .option, .shift, .command])

    @Test("The registered shortcut follows the settings")
    func followsSettings() {
        let fixture = SettingsFixture()
        fixture.settings.shortcuts[.showHistory] = ShortcutSetting(isEnabled: true, combo: first)
        let center = HotKeyCenter(settings: fixture.settings)
        #expect(center.activeShowHistoryCombo == first)
        #expect(center.isShowHistoryShortcutAvailable)

        fixture.settings.shortcuts[.showHistory] = ShortcutSetting(isEnabled: true, combo: second)
        #expect(center.activeShowHistoryCombo == second)

        fixture.settings.shortcuts[.showHistory]?.isEnabled = false
        #expect(center.activeShowHistoryCombo == nil)
        // Switched off is not the same as refused.
        #expect(center.isShowHistoryShortcutAvailable)

        fixture.settings.shortcuts[.showHistory]?.isEnabled = true
        #expect(center.activeShowHistoryCombo == second)
    }

    @Test("While suspended nothing is registered")
    func suspension() {
        let fixture = SettingsFixture()
        fixture.settings.shortcuts[.showHistory] = ShortcutSetting(isEnabled: true, combo: first)
        let center = HotKeyCenter(settings: fixture.settings)

        center.isSuspended = true
        #expect(center.activeShowHistoryCombo == nil)
        // A change made meanwhile takes effect afterwards.
        fixture.settings.shortcuts[.showHistory] = ShortcutSetting(isEnabled: true, combo: second)
        #expect(center.activeShowHistoryCombo == nil)
        center.isSuspended = false
        #expect(center.activeShowHistoryCombo == second)
    }
}

@Suite("Preferences")
@MainActor
struct PreferencesModelTests {
    private func makeModel(
        _ fixture: SettingsFixture,
        loginItem: FakeLoginItem = FakeLoginItem()
    ) -> PreferencesModel {
        PreferencesModel(settings: fixture.settings, hotKeys: nil, loginItem: loginItem)
    }

    // MARK: Shortcuts

    @Test("VoiceOver is told that recording started and why a shortcut was refused")
    func recordingIsSpoken() {
        let fixture = SettingsFixture()
        let model = makeModel(fixture)
        var spoken: [String] = []
        model.announce = { spoken.append($0) }

        model.startRecording(for: .showHistory)
        #expect(spoken == ["Press the new shortcut, or Escape to cancel."])

        #expect(!model.record(combo(kVK_ANSI_K), for: .showHistory))
        #expect(spoken.count == 2)
        #expect(spoken.last == model.shortcutMessage)
        // The same refusal again is not repeated.
        #expect(!model.record(combo(kVK_ANSI_K), for: .showHistory))
        #expect(spoken.count == 2)
        model.stopRecording()
    }

    @Test("A usable shortcut is stored and recording ends")
    func recordAccepted() {
        let fixture = SettingsFixture()
        let model = makeModel(fixture)
        model.startRecording(for: .switchFavorites)
        #expect(model.recordingAction == .switchFavorites)

        #expect(model.record(combo(kVK_ANSI_B, .command), for: .switchFavorites))
        #expect(model.recordingAction == nil)
        #expect(model.shortcutMessage == nil)
        #expect(fixture.settings.shortcut(for: .switchFavorites).combo == combo(kVK_ANSI_B, .command))
        #expect(!model.shortcutsAreDefault)
    }

    @Test("An unusable shortcut is explained and recording goes on")
    func recordRefused() {
        let fixture = SettingsFixture()
        let model = makeModel(fixture)
        model.startRecording(for: .showHistory)

        #expect(!model.record(combo(kVK_ANSI_V), for: .showHistory))
        #expect(model.shortcutMessage == ShortcutProblem.needsModifier.message)
        #expect(model.recordingAction == .showHistory)
        #expect(fixture.settings.shortcut(for: .showHistory) == .default(for: .showHistory))

        model.stopRecording()
        #expect(model.recordingAction == nil)
    }

    @Test("Recording a shortcut for a switched-off command switches it on")
    func recordEnables() {
        let fixture = SettingsFixture()
        let model = makeModel(fixture)
        model.setEnabled(false, for: .switchFavorites)
        #expect(!fixture.settings.shortcut(for: .switchFavorites).isEnabled)

        #expect(model.record(combo(kVK_F6), for: .switchFavorites))
        #expect(fixture.settings.shortcut(for: .switchFavorites) == ShortcutSetting(isEnabled: true, combo: combo(kVK_F6)))
    }

    @Test("Key presses are recorded while a row is waiting, and Escape backs out")
    func recordThroughTheEventQueue() async throws {
        let fixture = SettingsFixture()
        let model = makeModel(fixture)

        model.startRecording(for: .switchFavorites)
        NSApp.postEvent(try keyDown(kVK_ANSI_B, characters: "b", modifiers: [.command, .shift]), atStart: false)
        #expect(await waitUntil { model.recordingAction == nil })
        #expect(fixture.settings.shortcut(for: .switchFavorites).combo == combo(kVK_ANSI_B, [.command, .shift]))

        model.startRecording(for: .switchFavorites)
        NSApp.postEvent(try keyDown(kVK_Escape, characters: "\u{1B}"), atStart: false)
        #expect(await waitUntil { model.recordingAction == nil })
        #expect(fixture.settings.shortcut(for: .switchFavorites).combo == combo(kVK_ANSI_B, [.command, .shift]))
    }

    @Test("Clicking the row that is recording stops it; clicking another moves on")
    func toggleRecording() {
        let fixture = SettingsFixture()
        let model = makeModel(fixture)
        model.toggleRecording(for: .showHistory)
        #expect(model.recordingAction == .showHistory)
        model.toggleRecording(for: .switchFavorites)
        #expect(model.recordingAction == .switchFavorites)
        model.toggleRecording(for: .switchFavorites)
        #expect(model.recordingAction == nil)
    }

    @Test("Restore Defaults brings back both shortcuts, switched on")
    func restoreDefaults() {
        let fixture = SettingsFixture()
        let model = makeModel(fixture)
        #expect(model.shortcutsAreDefault)

        model.record(combo(kVK_F5, .control), for: .showHistory)
        model.setEnabled(false, for: .switchFavorites)
        #expect(!model.shortcutsAreDefault)

        model.startRecording(for: .showHistory)
        model.restoreDefaultShortcuts()
        #expect(model.shortcutsAreDefault)
        #expect(model.recordingAction == nil)
        #expect(fixture.reloaded().shortcut(for: .showHistory) == .default(for: .showHistory))
    }

    @Test("Recording suspends the global shortcut and registers the new one")
    func recordingWithRealRegistration() {
        let fixture = SettingsFixture()
        let unused = combo(kVK_F17, [.control, .option, .shift, .command])
        let alsoUnused = combo(kVK_F16, [.control, .option, .shift, .command])
        fixture.settings.shortcuts[.showHistory] = ShortcutSetting(isEnabled: true, combo: unused)
        let center = HotKeyCenter(settings: fixture.settings)
        let model = PreferencesModel(settings: fixture.settings, hotKeys: center, loginItem: FakeLoginItem())

        model.startRecording(for: .showHistory)
        #expect(center.isSuspended)
        #expect(center.activeShowHistoryCombo == nil)

        #expect(model.record(alsoUnused, for: .showHistory))
        #expect(!center.isSuspended)
        #expect(center.activeShowHistoryCombo == alsoUnused)

        model.setEnabled(false, for: .showHistory)
        #expect(center.activeShowHistoryCombo == nil)
        #expect(model.shortcutMessage == nil)
    }

    // MARK: Ignored apps

    private let calculator = URL(fileURLWithPath: "/System/Applications/Calculator.app")
    private let textEdit = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
    private let stickies = URL(fileURLWithPath: "/System/Applications/Stickies.app")

    @Test("Chosen apps are added once, by bundle identifier, and listed by name")
    func addIgnoredApps() {
        let fixture = SettingsFixture()
        let model = makeModel(fixture)

        model.addIgnoredApps(at: [textEdit, calculator])
        model.addIgnoredApps(at: [calculator])
        #expect(Set(fixture.settings.ignoredBundleIDs) == ["com.apple.TextEdit", "com.apple.calculator"])
        #expect(fixture.settings.ignoredBundleIDs.count == 2)
        #expect(model.ignoredApps.map(\.name) == ["Calculator", "TextEdit"])
        #expect(model.selectedIgnoredBundleID == "com.apple.calculator")
        #expect(fixture.reloaded().ignoredBundleIDs.count == 2)
    }

    @Test("Things that are not apps are skipped")
    func addNonApps() {
        let fixture = SettingsFixture()
        let model = makeModel(fixture)
        model.addIgnoredApps(at: [URL(fileURLWithPath: "/System/Library"), URL(fileURLWithPath: "/no/such/thing.app")])
        #expect(fixture.settings.ignoredBundleIDs.isEmpty)
        #expect(model.selectedIgnoredBundleID == nil)
    }

    @Test("The + button asks for apps and adds the answer")
    func addThroughChooser() {
        let fixture = SettingsFixture()
        let model = makeModel(fixture)
        let chosen = [calculator]
        model.chooseApplications = { completion in completion(chosen) }
        model.addIgnoredApps()
        #expect(fixture.settings.ignoredBundleIDs == ["com.apple.calculator"])
    }

    @Test("Removing an app selects its neighbour")
    func removeIgnoredApp() {
        let fixture = SettingsFixture()
        let model = makeModel(fixture)
        model.addIgnoredApps(at: [calculator, stickies, textEdit])
        #expect(model.ignoredApps.map(\.name) == ["Calculator", "Stickies", "TextEdit"])

        model.selectedIgnoredBundleID = "com.apple.Stickies"
        model.removeSelectedIgnoredApp()
        #expect(model.ignoredApps.map(\.name) == ["Calculator", "TextEdit"])
        #expect(model.selectedIgnoredBundleID == "com.apple.TextEdit")

        model.removeSelectedIgnoredApp()
        #expect(model.selectedIgnoredBundleID == "com.apple.calculator")
        model.removeSelectedIgnoredApp()
        #expect(model.ignoredApps.isEmpty)
        #expect(model.selectedIgnoredBundleID == nil)

        // Nothing selected: nothing happens.
        model.removeSelectedIgnoredApp()
        #expect(fixture.settings.ignoredBundleIDs.isEmpty)
    }

    @Test("An app that is not installed is listed by its identifier")
    func unknownApp() {
        let fixture = SettingsFixture()
        fixture.settings.ignoredBundleIDs = ["com.example.not-installed"]
        let model = makeModel(fixture)
        #expect(model.ignoredApps.map(\.name) == ["com.example.not-installed"])
    }

    // MARK: Login item

    @Test("The checkbox turns the login item on and off")
    func loginItem() {
        let loginItem = FakeLoginItem()
        let model = makeModel(SettingsFixture(), loginItem: loginItem)
        #expect(!model.opensAtLogin)

        model.setOpensAtLogin(true)
        #expect(loginItem.requests == [true])
        #expect(model.opensAtLogin)
        #expect(model.loginItemMessage == nil)

        model.setOpensAtLogin(false)
        #expect(loginItem.requests == [true, false])
        #expect(!model.opensAtLogin)
    }

    @Test("An item that needs approval says where to give it")
    func loginItemNeedsApproval() {
        let loginItem = FakeLoginItem()
        loginItem.stateAfterEnabling = .requiresApproval
        let model = makeModel(SettingsFixture(), loginItem: loginItem)

        model.setOpensAtLogin(true)
        #expect(model.opensAtLogin)
        #expect(model.loginItemMessage?.contains("Login Items") == true)
    }

    @Test("A failure is reported and the checkbox shows the real state")
    func loginItemFailure() {
        let loginItem = FakeLoginItem()
        loginItem.error = NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "Operation not permitted"])
        let model = makeModel(SettingsFixture(), loginItem: loginItem)

        model.setOpensAtLogin(true)
        #expect(!model.opensAtLogin)
        #expect(model.loginItemMessage?.contains("Operation not permitted") == true)
    }

    @Test("A change made in System Settings shows up when the window opens")
    func loginItemRefresh() {
        let loginItem = FakeLoginItem()
        let model = makeModel(SettingsFixture(), loginItem: loginItem)
        loginItem.state = .enabled
        #expect(!model.opensAtLogin)
        model.refreshLoginItem()
        #expect(model.opensAtLogin)
    }

    // MARK: Window

    @Test("The window is 300 points wide and closes with Done, Escape or ⌘W")
    func window() throws {
        let fixture = SettingsFixture()
        let controller = PreferencesWindowController(settings: fixture.settings, hotKeys: nil, loginItem: FakeLoginItem())
        controller.window.layoutIfNeeded()
        #expect(controller.window.title == "Clipboard History")
        #expect(controller.window.frame.width == 300)
        #expect(controller.window.standardWindowButton(.closeButton)?.isHidden == true)

        // Without showing it on screen, the closing paths can still be driven.
        controller.window.orderBack(nil)
        #expect(controller.isOpen)
        controller.model.onDone?()
        #expect(!controller.isOpen)

        controller.window.orderBack(nil)
        controller.window.cancelOperation(nil)
        #expect(!controller.isOpen)

        controller.window.orderBack(nil)
        controller.model.startRecording(for: .showHistory)
        #expect(controller.window.performKeyEquivalent(with: try keyDown(kVK_ANSI_W, characters: "w", modifiers: .command)))
        #expect(!controller.isOpen)
        // Closing ends a recording in progress.
        #expect(controller.model.recordingAction == nil)
    }
}

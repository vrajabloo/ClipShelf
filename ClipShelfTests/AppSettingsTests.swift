import Foundation
import Testing
@testable import ClipShelf

@Suite("Settings")
struct AppSettingsTests {
    private func makeDefaults() -> (UserDefaults, String) {
        let suite = "ClipShelfTests-" + UUID().uuidString
        return (UserDefaults(suiteName: suite)!, suite)
    }

    @Test func defaultsMatchTheSpecification() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.universalClipboardEnabled)
        #expect(settings.collectMode == .all)
        #expect(settings.retention == .days30)
        #expect(settings.ignoredBundleIDs.isEmpty)
    }

    @Test func changesPersistAcrossInstances() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        settings.universalClipboardEnabled = false
        settings.collectMode = .textAndImages
        settings.retention = .forever
        settings.ignoredBundleIDs = ["com.example.secrets"]

        let reloaded = AppSettings(defaults: defaults)
        #expect(!reloaded.universalClipboardEnabled)
        #expect(reloaded.collectMode == .textAndImages)
        #expect(reloaded.retention == .forever)
        #expect(reloaded.ignoredBundleIDs == ["com.example.secrets"])
    }

    @Test func captureOptionsReflectSettings() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        settings.collectMode = .textOnly
        settings.universalClipboardEnabled = false

        #expect(settings.captureOptions == CaptureOptions(collectMode: .textOnly, universalClipboardEnabled: false))
    }

    @Test func retentionIntervals() {
        let day: TimeInterval = 86_400
        #expect(Retention.day1.interval == day)
        #expect(Retention.days7.interval == 7 * day)
        #expect(Retention.days30.interval == 30 * day)
        #expect(Retention.days90.interval == 90 * day)
        #expect(Retention.year1.interval == 365 * day)
        #expect(Retention.forever.interval == nil)
        #expect(Retention.allCases.map(\.title) == ["1 day", "7 days", "30 days", "90 days", "1 year", "Forever"])
    }
}

import Foundation

/// App identity, read from the bundle at runtime.
///
/// The app's name is defined once, as `APP_NAME` in `Config/App.xcconfig`.
/// Everything that shows or uses the name goes through `AppInfo.name`.
enum AppInfo {
    static let name: String = {
        let info = Bundle.main.infoDictionary
        return (info?["CFBundleDisplayName"] as? String)
            ?? (info?["CFBundleName"] as? String)
            ?? "ClipShelf"
    }()

    static let bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "com.clipshelf.app"

    /// True when the app was launched as the host of the unit-test bundle.
    /// The app then skips its normal startup so tests never touch the real
    /// clipboard history.
    static let isRunningTests: Bool = {
        let environment = ProcessInfo.processInfo.environment
        return environment["XCTestConfigurationFilePath"] != nil
            || environment["XCTestBundlePath"] != nil
            || environment["XCTestSessionIdentifier"] != nil
    }()
}

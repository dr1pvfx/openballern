import Foundation

/// Display and export identity. Keep the existing bundle ID, Keychain service,
/// saved ride folders and MCP cache/IPC names stable across the app rename.
enum AppIdentity {
    static let name = "openballern"
    static let version: String = {
        let bundle = Bundle.main
        guard bundle.bundleIdentifier == "local.openzwift.ride" || bundle.bundleIdentifier == "local.openzwift.ride.ultra",
              let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else {
            return "0.1.6"
        }
        return version
    }()
}

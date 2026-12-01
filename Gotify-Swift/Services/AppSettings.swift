import Foundation
import Combine

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    static let statusBarMessageCountRange = 5...10
    private static let defaultStatusBarMessageCount = 5

    @Published var serverURL: String {
        didSet { defaults.set(serverURL, forKey: Keys.serverURL) }
    }

    @Published var clientToken: String {
        didSet { defaults.set(clientToken, forKey: Keys.clientToken) }
    }

    @Published var messageFontSize: Double {
        didSet { defaults.set(messageFontSize, forKey: Keys.messageFontSize) }
    }

    var statusBarMessageCount: Int {
        didSet { defaults.set(statusBarMessageCount, forKey: Keys.statusBarMessageCount) }
    }

    private let defaults: UserDefaults

    private enum Keys {
        static let serverURL = "gotify.serverURL"
        static let clientToken = "gotify.clientToken"
        static let messageFontSize = "gotify.messageFontSize"
        static let statusBarMessageCount = "gotify.statusBarMessageCount"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        serverURL = defaults.string(forKey: Keys.serverURL) ?? ""
        clientToken = defaults.string(forKey: Keys.clientToken) ?? ""
        let savedSize = defaults.double(forKey: Keys.messageFontSize)
        messageFontSize = savedSize == 0 ? 14 : savedSize
        let savedCount = defaults.integer(forKey: Keys.statusBarMessageCount)
        statusBarMessageCount = Self.statusBarMessageCountRange.contains(savedCount)
            ? savedCount : Self.defaultStatusBarMessageCount
    }
}

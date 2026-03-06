import Foundation

@Observable
class AppSettings {
    static let shared = AppSettings()

    var serverURL: String {
        didSet { UserDefaults.standard.set(serverURL, forKey: "serverURL") }
    }

    var authToken: String {
        didSet { UserDefaults.standard.set(authToken, forKey: "authToken") }
    }

    var alwaysListening: Bool {
        didSet { UserDefaults.standard.set(alwaysListening, forKey: "alwaysListening") }
    }

    var isConfigured: Bool {
        !serverURL.isEmpty && !authToken.isEmpty
    }

    private init() {
        self.serverURL = UserDefaults.standard.string(forKey: "serverURL") ?? ""
        self.authToken = UserDefaults.standard.string(forKey: "authToken") ?? ""
        self.alwaysListening = UserDefaults.standard.bool(forKey: "alwaysListening")
    }
}

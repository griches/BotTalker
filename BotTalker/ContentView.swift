import SwiftUI

struct ContentView: View {
    private var settings = AppSettings.shared

    var body: some View {
        SetupView(settings: settings)
    }
}

#Preview {
    ContentView()
}

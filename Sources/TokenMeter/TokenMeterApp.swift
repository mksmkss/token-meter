import SwiftUI

@main
struct TokenMeterApp: App {
    @StateObject private var store = Store()

    var body: some Scene {
        MenuBarExtra {
            PanelView().environmentObject(store)
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "gauge.with.dots.needle.33percent")
                Text(Fmt.usd(store.todayCost))
            }
        }
        .menuBarExtraStyle(.window)
    }
}

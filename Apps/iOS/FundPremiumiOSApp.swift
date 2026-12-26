import FundCore
import SwiftUI

@main
struct FundPremiumiOSApp: App {
    @State private var model = FundAppModel()

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
        }
    }
}

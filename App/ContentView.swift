import SwiftUI
import UIKit

struct ContentView: View {
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            AvatarView()
                .ignoresSafeArea()
        }
        .statusBarHidden(true)
        .onAppear {
            // It is meant to sit propped up and stay awake.
            UIApplication.shared.isIdleTimerDisabled = true
        }
    }
}

#Preview {
    ContentView()
}

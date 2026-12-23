import SwiftUI

struct WaitingView: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 16) {
            ProgressView()
                .accessibilityLabel("Waiting for the browser")
            Text("Finish signing in in your browser")
            HStack {
                Button("Cancel") { model.cancelSignIn() }
                    .keyboardShortcut(.cancelAction)
                Button("Open Browser Again") { model.openBrowserAgain() }
                    .disabled(model.approveURL == nil)
            }
        }
    }
}

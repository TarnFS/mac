import SwiftUI

struct WaitingView: View {
    let model: AppModel

    private var text: String {
        switch model.state {
        case .connecting(let host): "Connecting to \(host)"
        case .finishingSignIn: "Finishing sign-in"
        default: "Finish signing in in your browser"
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            ProgressView()
                .accessibilityLabel(text)
            Text(text)
            HStack {
                Button("Cancel") { model.cancelSignIn() }
                    .keyboardShortcut(.cancelAction)
                if model.state == .waitingForBrowser {
                    Button("Open Browser Again") { model.openBrowserAgain() }
                        .disabled(model.approveURL == nil)
                }
            }
        }
    }
}

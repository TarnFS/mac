import SwiftUI

struct ContentView: View {
    let model: AppModel

    var body: some View {
        Group {
            switch model.state {
            case .loading:
                ProgressView()
                    .accessibilityLabel("Loading")
            case .signedOut(let problem):
                SignInView(model: model, problem: problem)
            case .connecting, .waitingForBrowser, .finishingSignIn:
                WaitingView(model: model)
            case .signedIn(let username, let server):
                SignedInView(model: model, username: username, server: server.url.absoluteString)
            }
        }
        .padding(24)
        .frame(width: 440)
        .frame(minHeight: 180)
        .task { await model.restore() }
    }
}

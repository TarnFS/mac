import SwiftUI

struct SignedInView: View {
    let model: AppModel
    let username: String
    let server: String

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Form {
                LabeledContent("User:", value: username)
                LabeledContent("Server:", value: server)
            }
            .textSelection(.enabled)
            if model.signOutFailed {
                Text("The saved sign-in could not be removed from your Keychain. Try Sign Out again.")
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Sign Out") {
                    Task { await model.signOut() }
                }
                .disabled(model.isSigningOut)
            }
        }
    }
}

import SwiftUI

struct SignInView: View {
    @Bindable var model: AppModel
    let problem: SignInProblem?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Sign in to your drive")
                .font(.title2)
            Form {
                TextField("Server address:", text: $model.serverText, prompt: Text("drive.example.com"))
                    .autocorrectionDisabled()
            }
            if let problem {
                Text(problem.message)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Sign In") { model.signIn() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.serverText.allSatisfy(\.isWhitespace))
            }
        }
    }
}

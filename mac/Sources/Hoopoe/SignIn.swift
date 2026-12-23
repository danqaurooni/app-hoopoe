import SwiftUI

/// The sheet that drops from the title bar when Claude's sign-in has expired: Sign In opens Claude's page in your
/// browser; once you approve, Hoopoe keeps its own one-year sign-in and sends the question that failed. Later closes it.
struct SignInSheet: View {
    @Environment(AppModel.self) private var model
    @Local private var code = ""

    var body: some View {
        let s = model.signIn ?? SignInState()
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "person.badge.key").font(.system(size: 26)).foregroundStyle(model.accent)
                Text("Sign in to the AI model again").font(.headline)
            }
            Text("The AI model's sign-in has expired. " + (model.signInRetry == nil ? "" : "Your question is kept and sent once you're signed in. ")
                 + "Hoopoe then keeps its own sign-in, good for a year.")
                .fixedSize(horizontal: false, vertical: true)
            switch s.phase {
            case .waiting:
                if s.needsCode {
                    // Claude's page ends with a code instead of coming back by itself: it goes here.
                    Text("Claude's page shows a code. Copy it and paste it here:").fontWeight(.medium)
                    HStack(spacing: 6) {
                        TextField("Code", text: $code)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { model.sendSignInCode(code); code = "" }
                        Button("Send") { model.sendSignInCode(code); code = "" }.disabled(code.isEmpty).keyboardShortcut(.defaultAction)
                    }
                } else {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Waiting for your browser: approve on Claude's page.").foregroundStyle(.secondary)
                    }
                    HStack(spacing: 6) {
                        TextField("If Claude's page shows a code, paste it here", text: $code)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { model.sendSignInCode(code); code = "" }
                        Button("Send") { model.sendSignInCode(code); code = "" }.disabled(code.isEmpty)
                    }
                }
                if let url = URL(string: s.url), !s.url.isEmpty {
                    Link("Browser didn't open? Open Claude's page", destination: url).font(.callout)
                }
            case .failed:
                Label(s.error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            case .idle:
                EmptyView()
            }
            HStack {
                Spacer()
                Button("Later") { model.cancelSignIn() }.keyboardShortcut(.cancelAction)
                if s.phase != .waiting {
                    Button(s.phase == .failed ? "Try Again" : "Sign In") { model.startSignIn() }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 400)
    }
}

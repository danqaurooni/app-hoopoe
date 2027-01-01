import SwiftUI

/// The sheet that drops from the title bar when Claude's sign-in has expired: Sign In opens Claude's page in your
/// browser; once you approve, Hoopoe keeps its own one-year sign-in and sends the question that failed. Later closes it.
struct SignInSheet: View {
    @Environment(AppModel.self) private var model
    @Local private var code = ""
    @FocusState private var codeFocused: Bool

    var body: some View {
        let s = model.signIn ?? SignInState()
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "person.badge.key").font(.system(size: 26)).foregroundStyle(model.accent)
                Text("Sign in to the AI model").font(.headline)
            }
            Text(model.signInRetry == nil ? "The sign-in has expired." : "The sign-in has expired. Your question is sent once you're in.")
                .fixedSize(horizontal: false, vertical: true)
            switch s.phase {
            case .waiting:
                if s.needsCode {
                    // Claude's page ends with a code instead of coming back by itself: it goes here.
                    Text("Paste the code from Claude's page:").fontWeight(.medium)
                    HStack(spacing: 6) {
                        TextField("Code", text: $code)
                            .textFieldStyle(.roundedBorder).focused($codeFocused).onAppear { codeFocused = true }
                            .onSubmit { model.sendSignInCode(code); code = "" }
                        Button("Send") { model.sendSignInCode(code); code = "" }.buttonStyle(.borderedProminent).disabled(code.isEmpty).keyboardShortcut(.defaultAction)
                    }
                } else {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Approve in your browser…").foregroundStyle(.secondary)
                    }
                    HStack(spacing: 6) {
                        TextField("Code, if the page shows one", text: $code)
                            .textFieldStyle(.roundedBorder).focused($codeFocused).onAppear { codeFocused = true }
                            .onSubmit { model.sendSignInCode(code); code = "" }
                        Button("Send") { model.sendSignInCode(code); code = "" }.disabled(code.isEmpty)
                    }
                }
                if let url = URL(string: s.url), !s.url.isEmpty {
                    Link("Open the Page Again", destination: url).font(.callout)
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
                    Button(s.phase == .failed ? "Try Again" : "Sign In") { model.startSignIn() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 400)
    }
}

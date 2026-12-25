import SwiftUI

/// What you see before Mergrove has a login.
struct WelcomePage: View {
    @Environment(Store.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(width: 92, height: 92).accessibilityHidden(true)
            Group {
                if case .waiting(let code) = store.account.signingIn { waiting(code) } else { start }
            }
            .padding(.top, 18).frame(width: 380)
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8)))
        }
        .multilineTextAlignment(.center).padding(.bottom, 40)
        .animation(.smooth(duration: 0.3), value: store.account.signingIn)
    }

    private var start: some View {
        VStack(spacing: 0) {
            Text(store.ready ? "Include your private work" : "Sign in to Mergrove").font(.pageTitle).foregroundStyle(Palette.mist)
            Text(store.ready ? "GitHub counts it once you allow Mergrove to read your profile" : "Your repositories, reviews and workflow runs in one place").font(.body13).foregroundStyle(Palette.lichen).padding(.top, 6)
            if let note { Text(note).font(.small).foregroundStyle(Palette.red).textSelection(.enabled).padding(.top, 14) }
            if store.account.canSignIn {
                Button(store.account.signingIn == .asking ? "Asking GitHub" : "Sign in with GitHub") { store.account.signIn() }
                    .buttonStyle(Solid(primary: true)).keyboardShortcut(.defaultAction).disabled(store.account.signingIn == .asking).padding(.top, 22)
                if store.ready {
                    Button("Not now") { store.account.cancelSignIn() }.buttonStyle(.plain).font(.small).foregroundStyle(Palette.lichen).keyboardShortcut(.cancelAction).padding(.top, 14)
                } else {
                    Button("Use GitHub's command line tool") { store.account.useTool() }.buttonStyle(.plain).font(.small).foregroundStyle(Palette.lichen).padding(.top, 14)
                        .help("For when you already use gh in Terminal")
                }
            } else if store.account.access == Account.Access.none {
                Button("Use GitHub's command line tool") { store.account.useTool() }.buttonStyle(Solid(primary: true)).keyboardShortcut(.defaultAction).padding(.top, 22)
            }
        }
    }
    private var note: String? {
        if case .failed(let reason) = store.account.signingIn { return reason }
        // Someone new doesn't need to hear about a tool they never chose.
        guard let problem = store.problem, store.account.access != Account.Access.none, store.account.access != nil || !store.account.canSignIn else { return nil }
        return problem.message
    }

    private func waiting(_ code: GitHubSignIn.Code) -> some View {
        VStack(spacing: 0) {
            Text("Enter this code on GitHub").font(.pageTitle).foregroundStyle(Palette.mist)
            Text(code.userCode).font(.system(size: 34, weight: .medium, design: .monospaced)).tracking(3).foregroundStyle(Palette.blue).textSelection(.enabled)
                .padding(.vertical, 18).accessibilityLabel(code.userCode.map(String.init).joined(separator: " "))
            Button("Copy code and open GitHub") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(code.userCode, forType: .string)
                NSWorkspace.shared.open(GitHubSignIn.page)
            }
            .buttonStyle(Solid(primary: true)).keyboardShortcut(.defaultAction)
            HStack(spacing: 8) {
                ProgressView().controlSize(.mini)
                Text("Waiting for you to approve it")
            }
            .font(.small).foregroundStyle(Palette.lichen).padding(.top, 20)
            Button("Cancel") { store.account.cancelSignIn() }.buttonStyle(.plain).font(.small).foregroundStyle(Palette.lichen).keyboardShortcut(.cancelAction).padding(.top, 12)
            Text("Your login goes in this Mac's Keychain and is sent only to GitHub.").font(.small).foregroundStyle(Palette.lichen.opacity(0.75)).padding(.top, 26)
        }
    }
}

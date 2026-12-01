import Foundation

extension Harness {
    public func signInGmail() -> Result<GoogleCredentials, HarnessFailure> {
        journal.log("google", "opening the Google sign-in for Gmail in the browser")
        let result = gmailSignIn.run()
        if case let .failure(error) = result {
            journal.log("google", "gmail: \(error.message)")
        }
        notify(onGoogleChanged)
        return result
    }

    public func signInGmailInBackground() {
        guard !gmailSignIn.isRunning else {
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = self?.signInGmail()
        }
    }

    public func cancelGmailSignIn() {
        gmailSignIn.cancel()
    }

    public func signOutGmail() {
        gmailSignIn.cancel()
        gmail.signOut()
        notify(onGoogleChanged)
    }
}

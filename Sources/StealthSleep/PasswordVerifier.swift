import Foundation
import OpenDirectory

/// Verifies the current macOS user's login password via OpenDirectory without storing any secrets.
enum PasswordVerifier {
    static func verifyCurrentUserPassword(_ password: String) -> Bool {
        guard !password.isEmpty else { return false }
        let username = NSUserName()
        do {
            let session = ODSession.default()
            let node = try ODNode(session: session, type: ODNodeType(kODNodeTypeLocalNodes))
            let record = try node.record(
                withRecordType: kODRecordTypeUsers,
                name: username,
                attributes: nil
            )
            try record.verifyPassword(password)
            return true
        } catch {
            return false
        }
    }
}

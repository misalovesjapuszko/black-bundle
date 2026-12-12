import Foundation
import AltSign

// Temporary compile check for the vendored AltSign package. The full Apple
// Account flow is implemented in this file in the next step.
enum AppleAccountService {
    static var isAvailable: Bool {
        !ALTAppleAPI.sharedAPI.baseURL.absoluteString.isEmpty
    }
}

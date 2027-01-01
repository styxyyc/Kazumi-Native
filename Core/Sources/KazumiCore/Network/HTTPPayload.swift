import Foundation

struct HTTPPayload: Sendable {
    let data: Data
    var cacheControl: String?
    var age: String?
    var expires: String?
    var serverDate: String?
    var usedAlternateTransport = false
}

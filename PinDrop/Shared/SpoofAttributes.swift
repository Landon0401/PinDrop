import ActivityKit

struct SpoofAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var detail: String
    }
}

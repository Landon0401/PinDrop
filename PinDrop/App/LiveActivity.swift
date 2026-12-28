import ActivityKit
import Foundation

final class LiveActivity {
    private var activity: Activity<SpoofAttributes>?
    private var sent: SpoofAttributes.ContentState?
    private var sentAt = Date.distantPast

    /// Clears activities left over from a run that iOS closed.
    init() {
        for old in Activity<SpoofAttributes>.activities {
            Task { await old.end(nil, dismissalPolicy: .immediate) }
        }
    }

    func show(_ state: SpoofAttributes.ContentState) {
        // Send changes at once, otherwise only often enough to stay fresh.
        guard state != sent || Date().timeIntervalSince(sentAt) > 30 else { return }
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(90))
        if let activity, activity.activityState == .active || activity.activityState == .stale {
            Task { await activity.update(content) }
        } else {
            // iOS only allows starting one while the app is on screen.
            activity = try? Activity.request(attributes: SpoofAttributes(), content: content, pushType: nil)
            guard activity != nil else { return }
        }
        sent = state
        sentAt = Date()
    }

    func end() {
        if let activity { Task { await activity.end(nil, dismissalPolicy: .immediate) } }
        activity = nil
        sent = nil
    }
}

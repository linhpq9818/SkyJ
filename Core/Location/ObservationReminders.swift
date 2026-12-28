import Foundation
import UserNotifications
import Observation

@MainActor @Observable
final class ObservationReminders {
    private(set) var message: String?
    private let center = UNUserNotificationCenter.current()
    func schedule(id: String, title: String, date: Date, leadMinutes: Int, destination: String = "observations", target: ObservationTarget? = nil, event: AstronomyEvent? = nil) async {
        do {
            let fire = date.addingTimeInterval(-Double(leadMinutes) * 60)
            guard fire > Date() else { message = String(localized: "Reminder time has passed"); return }
            guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                message = String(localized: "Notification permission denied"); return
            }
            let requests = await center.pendingNotificationRequests()
            guard requests.count < 64 || requests.contains(where: { $0.identifier == id }) else {
                message = String(localized: "Notification limit reached"); return
            }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = String(localized: "Your astronomy reminder")
            content.sound = .default
            var info: [AnyHashable: Any] = ["destination": destination, "time": date.timeIntervalSince1970, "lead": leadMinutes]
            if let target, let data = try? JSONEncoder().encode(target) { info["target"] = data }
            if let event, event.local { info["localEvent"] = event.key }
            content.userInfo = info
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, fire.timeIntervalSinceNow), repeats: false)
            try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            message = String(localized: "Reminder scheduled")
        } catch { message = error.localizedDescription }
    }
    func rescheduleLocalEvents(using calculate: @MainActor (DateInterval, ObservationTarget?) async throws -> [AstronomyEvent]) async {
        let requests = await center.pendingNotificationRequests()
        for request in requests {
            let info = request.content.userInfo
            guard let key = info["localEvent"] as? String, let time = info["time"] as? Double, let lead = info["lead"] as? Int else { continue }
            let oldDate = Date(timeIntervalSince1970: time)
            guard oldDate > Date() else { continue }
            do {
                let target = (info["target"] as? Data).flatMap { try? JSONDecoder().decode(ObservationTarget.self, from: $0) }
                let candidates = try await calculate(DateInterval(start: oldDate.addingTimeInterval(-86400), duration: 172800), target)
                try Task.checkCancellation()
                if let event = candidates.filter({ $0.key == key && $0.date.addingTimeInterval(-Double(lead)*60) > Date() }).min(by: { abs($0.date.timeIntervalSince(oldDate)) < abs($1.date.timeIntervalSince(oldDate)) }) {
                    await schedule(id: request.identifier,title:event.title,date:event.date,leadMinutes:lead,target:event.target,event:event)
                } else { cancel(id: request.identifier) }
            } catch { if !Task.isCancelled { message = error.localizedDescription }; return }
        }
    }
    func rescheduleIfScheduled(id: String, title: String, date: Date, target: ObservationTarget?) async {
        let requests = await center.pendingNotificationRequests()
        guard let request = requests.first(where: { $0.identifier == id }) else { return }
        let lead = request.content.userInfo["lead"] as? Int ?? 30
        if date.addingTimeInterval(-Double(lead)*60) > Date() {
            await schedule(id:id,title:title,date:date,leadMinutes:lead,target:target)
        } else { cancel(id:id) }
    }
    func cancel(id: String) {
        center.removePendingNotificationRequests(withIdentifiers: [id])
        message = String(localized: "Reminder cancelled")
    }
}

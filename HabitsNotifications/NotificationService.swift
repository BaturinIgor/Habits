import Foundation
import UserNotifications

/// Расширение уведомлений: iOS запускает его на каждый push от iCloud об изменениях в семейной группе,
/// даже когда приложение закрыто. Оно забирает изменения (FamilyPull), снимает повторы напоминаний,
/// обновляет виджет и меняет текст push на «Дима отметил…».
final class NotificationService: UNNotificationServiceExtension {
    private let lock = NSLock()
    private var contentHandler: ((UNNotificationContent) -> Void)?
    private var original: UNNotificationContent?
    private var work: Task<Void, Never>?

    override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        guard FamilyCloud.isCloudKitPush(request.content.userInfo) else {
            contentHandler(request.content)
            return
        }
        lock.lock()
        self.contentHandler = contentHandler
        original = request.content
        lock.unlock()
        work = Task {
            let result = await FamilyPull.run()
            let content = await FamilyAlertText.content(for: result, original: request.content)
            self.finish(content)
        }
    }

    /// Время вышло (около 30 секунд): показываем тихую сводку вместо служебного текста.
    override func serviceExtensionTimeWillExpire() {
        work?.cancel()
        lock.lock()
        let original = self.original
        lock.unlock()
        finish(FamilyAlertText.quiet(original: original))
    }

    private func finish(_ content: UNNotificationContent) {
        lock.lock()
        let handler = contentHandler
        contentHandler = nil
        lock.unlock()
        handler?(content)
    }
}

/// Текст уведомления по итогам загрузки.
enum FamilyAlertText {
    /// Apple выдаёт право прятать push (com.apple.developer.usernotifications.filtering) по заявке.
    /// Когда оно есть, сборка ставит FamilyPushFiltering и служебные push не показываются вовсе.
    static var canHide: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "FamilyPushFiltering") as? Bool) == true
    }

    static func content(for result: FamilyPull.Result, original: UNNotificationContent) async -> UNNotificationContent {
        // Привычку могли и добавить, и отметить: в заголовке она одна.
        var seen = Set<UUID>()
        let all = (result.added + result.marks).filter { seen.insert($0.habit.id).inserted }
        guard result.settings.familyAlerts, !all.isEmpty else {
            await removeOldQuiet()
            return quiet(original: original)
        }
        let content = UNMutableNotificationContent()
        content.title = all.map { mark -> String in
            if case .emoji(let emoji) = mark.habit.icon { return "\(emoji) \(mark.habit.name)" }
            return mark.habit.name
        }.joined(separator: ", ")
        var lines: [String] = []
        if !result.added.isEmpty {
            let people = names(result.added)
            lines.append(people.isEmpty
                ? String(localized: "New habit in your family group")
                : String(localized: "Added by \(people)"))
        }
        if !result.marks.isEmpty {
            let people = names(result.marks)
            lines.append(people.isEmpty
                ? String(localized: "Checked off in your family group")
                : String(localized: "Checked off by \(people)"))
        }
        content.body = lines.joined(separator: "\n")
        content.sound = .default
        content.threadIdentifier = FamilyCloud.marksThread
        content.interruptionLevel = .active
        var info = original.userInfo
        if all.count == 1 {
            info["habitID"] = all[0].habit.id.uuidString
        }
        content.userInfo = info
        return content
    }

    private static func names(_ marks: [FamilyPull.Mark]) -> String {
        Set(marks.compactMap(\.by)).sorted().joined(separator: ", ")
    }

    /// Служебное обновление (правка привычки, своя отметка с другого устройства, отключённые уведомления).
    /// Без права на фильтрацию iOS всё равно покажет push, поэтому он тихий: без звука и баннера,
    /// одной строкой в Центре уведомлений; предыдущие такие же убираем.
    static func quiet(original: UNNotificationContent?) -> UNNotificationContent {
        if canHide { return UNNotificationContent() }
        let content = UNMutableNotificationContent()
        content.body = String(localized: "Family habits updated")
        content.sound = nil
        content.threadIdentifier = FamilyCloud.quietThread
        content.interruptionLevel = .passive
        content.relevanceScore = 0
        content.userInfo = original?.userInfo ?? [:]
        return content
    }

    private static func removeOldQuiet() async {
        let center = UNUserNotificationCenter.current()
        let ids = await center.deliveredNotifications()
            .filter { $0.request.content.threadIdentifier == FamilyCloud.quietThread }
            .map(\.request.identifier)
        if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
    }
}

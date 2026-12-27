import CloudKit
import UIKit
import UserNotifications

/// Открытие ссылки-приглашения в семейную группу.
final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        if let metadata = connectionOptions.cloudKitShareMetadata {
            Task { await FamilySync.shared.accept(metadata) }
        }
        DeepLink.shared.open(connectionOptions.urlContexts.map(\.url))
    }

    /// Ссылка zenhab://challenge из события App Store, когда приложение уже запущено.
    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        DeepLink.shared.open(URLContexts.map(\.url))
    }

    func windowScene(_ windowScene: UIWindowScene, userDidAcceptCloudKitShareWith cloudKitShareMetadata: CKShare.Metadata) {
        Task { await FamilySync.shared.accept(cloudKitShareMetadata) }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        Analytics.shared.start()
        UNUserNotificationCenter.current().delegate = self
        NotificationPlanner.registerCategories()
        // Apple Watch: отметки с часов могут прийти, даже когда приложение запущено в фоне.
        if !TestMode.isUITest { WatchSync.shared.start() }
        if FamilySync.isAvailable {
            // Push от iCloud, когда родные меняют общую группу.
            application.registerForRemoteNotifications()
            FamilySync.shared.observeExtensionPings()
        }
        // Отметки из виджета и Пункта управления выполняются в процессе приложения
        // (LiveActivityIntent) и сразу уходят родным.
        IntentHooks.afterMark = {
            // Кто пользуется только виджетами, приложение не открывает: конец Pro замечаем и здесь.
            await ProStore.shared.refreshEntitlements()
            HabitStore.shared.reloadFromDisk()
            // Кнопка в виджете не должна ждать сеть: ждём недолго, отправка продолжается в фоне.
            let app = UIApplication.shared
            var taskID = UIBackgroundTaskIdentifier.invalid
            var finished = false
            func end() {
                if taskID != .invalid {
                    app.endBackgroundTask(taskID)
                    taskID = .invalid
                }
            }
            taskID = app.beginBackgroundTask(withName: "FamilySyncIntent") { end() }
            Task { @MainActor in
                await FamilySync.shared.syncAll(reload: false)
                finished = true
                end()
            }
            for _ in 0..<30 where !finished {
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        return true
    }

    /// Свой делегат сцены нужен, чтобы открыть приглашение в семейную группу.
    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }

    /// iCloud сообщил об изменениях в общей группе (старые тихие push, до 1.7.3).
    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        guard CKNotification(fromRemoteNotificationDictionary: userInfo) != nil else {
            completionHandler(.noData)
            return
        }
        Task { @MainActor in
            // В фоне изменения забирает расширение уведомлений, если ему есть на чём запуститься.
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            if status == .authorized && UIApplication.shared.applicationState == .background {
                completionHandler(.noData)
                return
            }
            await FamilySync.shared.syncAll()
            completionHandler(.newData)
        }
    }

    /// Показываем баннер, даже если приложение открыто.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let content = notification.request.content
        if FamilyCloud.isCloudKitPush(content.userInfo) {
            // Push от iCloud при открытом приложении: сразу забираем изменения родных.
            // Баннер нужен только для отметок родных, служебные обновления не показываем.
            Task { @MainActor in await FamilySync.shared.syncAll() }
            completionHandler(content.threadIdentifier == FamilyCloud.marksThread ? [.banner, .list, .sound] : [])
            return
        }
        // Уведомление пришло при открытом приложении: оно уже увидено, номера следующих сдвигаем.
        Task { @MainActor in
            await NotificationPlanner.markSeen()
            await HabitStore.shared.reschedule()
        }
        completionHandler([.banner, .list, .sound])
    }

    /// Кнопки "Готово" и "Пропустить" в уведомлении.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let action = response.actionIdentifier
        let info = response.notification.request.content.userInfo
        let habitID = (info["habitID"] as? String).flatMap { UUID(uuidString: $0) }
        let day = info["day"] as? String
        let challenge = info["challenge"] as? Bool == true
        Task { @MainActor in
            if challenge { DeepLink.shared.challenge = true }
            await HabitStore.shared.handleNotificationAction(action, habitID: habitID, day: day)
            completionHandler()
        }
    }
}

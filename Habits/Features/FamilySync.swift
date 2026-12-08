import CloudKit
import Foundation
import UIKit
import UserNotifications

/// Общие семейные группы через iCloud (CloudKit sharing).
///
/// Каждая общая группа - отдельная зона в iCloud владельца. В зоне корневая запись группы,
/// записи привычек и отметок; все они дочерние к корню, поэтому одно приглашение (CKShare)
/// открывает доступ ко всей группе. У приглашённых зона видна в общей базе (sharedCloudDatabase).
///
/// Каждая запись хранит JSON того же типа, что и в локальном файле. При синхронизации
/// сравниваем локальный JSON с тем, что было при прошлой синхронизации: так понятно,
/// что изменилось на телефоне и что надо отправить.
///
/// Типы записей нужно один раз создать в CloudKit Console (поле json, тип Bytes)
/// и выкатить в Production: FamilyGroup, FamilyHabit, FamilyCheckIn.
@MainActor
final class FamilySync {
    static let shared = FamilySync()

    /// Семейные группы есть только в сборке для App Store: только ей Apple выдаёт iCloud.
    static var isAvailable: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "FamilySharingEnabled") as? Bool) == true
    }

    /// Последняя ошибка для экрана группы.
    private(set) var lastError: String?

    private lazy var container: CKContainer = FamilyCloud.container()

    private var isSyncing = false
    private var needsAnotherPass = false
    private var pending: Task<Void, Never>?
    /// Состояние зон лежит в общих настройках App Group: его двигает и расширение уведомлений,
    /// поэтому каждый раз читаем с диска, а не держим копию в памяти.
    private var states: [String: ZoneState] {
        get { FamilyCloud.loadStates() }
        set { FamilyCloud.saveStates(newValue) }
    }

    private typealias ZoneState = FamilyCloud.ZoneState
    private typealias RecordType = FamilyCloud.RecordType
    private typealias GroupPayload = FamilyCloud.GroupPayload
    private typealias LocalRecord = FamilyCloud.LocalRecord
    private static var encoder: JSONEncoder { FamilyCloud.encoder }

    private init() {}

    // MARK: Запуск синхронизации

    /// Синхронизация через пару секунд после изменений, чтобы несколько касаний ушли одним запросом.
    func scheduleSync() {
        guard Self.isAvailable, hasFamilyGroups else { return }
        pending?.cancel()
        // Отметка могла прийти, пока приложение в фоне (часы, кнопка в уведомлении, Siri):
        // просим у iOS время, чтобы она успела уйти родным до засыпания приложения.
        let app = UIApplication.shared
        var taskID = UIBackgroundTaskIdentifier.invalid
        taskID = app.beginBackgroundTask(withName: "FamilySyncSoon") {
            if taskID != .invalid {
                app.endBackgroundTask(taskID)
                taskID = .invalid
            }
        }
        pending = Task {
            defer {
                if taskID != .invalid {
                    app.endBackgroundTask(taskID)
                    taskID = .invalid
                }
            }
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            // Отдельная задача: следующая отметка отменяет только ожидание, не саму отправку.
            await Task { await self.syncAll() }.value
        }
    }

    var hasFamilyGroups: Bool {
        HabitStore.shared.data.groups.contains { $0.family != nil }
    }

    /// Полная синхронизация всех семейных групп. Если она уже идёт, ждём, пока закончится
    /// и сделает ещё один проход: вызывающий (push, фоновая задача) получает управление,
    /// только когда его изменения точно ушли.
    /// reload: перечитать файл (его могли изменить виджет или уведомление).
    func syncAll(reload: Bool = true) async {
        guard Self.isAvailable, hasFamilyGroups else { return }
        if isSyncing {
            needsAnotherPass = true
            while isSyncing {
                // В отменённой задаче sleep возвращается сразу: без выхода цикл занял бы главный поток.
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            }
            return
        }
        isSyncing = true
        var changed = false
        var firstPass = true
        repeat {
            needsAnotherPass = false
            let store = HabitStore.shared
            // Повторный проход нужен из-за новых изменений, их тоже могли записать в файл.
            if reload || !firstPass { store.reloadFromDisk() }
            firstPass = false
            for group in store.data.groups where group.family != nil {
                if await sync(groupID: group.id) { changed = true }
            }
        } while needsAnotherPass
        isSyncing = false
        await registerSubscriptionsIfNeeded()
        if changed {
            await HabitStore.shared.reschedule()
        }
    }

    // MARK: Пока приложение открыто

    /// Как часто проверять изменения родных, пока приложение на экране.
    /// Push от iCloud система может задержать на минуты, а опрос дешёвый:
    /// один запрос изменений с токеном на группу.
    private static let liveInterval: Duration = .seconds(15)
    private var liveTask: Task<Void, Never>?

    func startLiveUpdates() {
        guard Self.isAvailable else { return }
        liveTask?.cancel()
        FamilyCloud.markAppLive()
        liveTask = Task {
            while !Task.isCancelled {
                // Отметка «приложение на экране» для расширения уведомлений: живёт 25 секунд,
                // поэтому обновляем её чаще, чем опрашиваем iCloud.
                for _ in 0..<3 {
                    try? await Task.sleep(for: Self.liveInterval / 3)
                    guard !Task.isCancelled else { return }
                    FamilyCloud.markAppLive()
                }
                await syncAll(reload: false)
            }
        }
    }

    func stopLiveUpdates() {
        liveTask?.cancel()
        liveTask = nil
        FamilyCloud.clearAppLive()
    }

    /// Приложение уходит в фон: сразу отправляем то, что ещё ждёт отправки.
    /// Раньше отметка, сделанная прямо перед закрытием, уходила к родным
    /// только при следующем открытии приложения.
    func flushBeforeBackground() {
        stopLiveUpdates()
        guard Self.isAvailable, hasFamilyGroups else { return }
        pending?.cancel()
        pending = nil
        let app = UIApplication.shared
        var taskID = UIBackgroundTaskIdentifier.invalid
        taskID = app.beginBackgroundTask(withName: "FamilySync") {
            if taskID != .invalid {
                app.endBackgroundTask(taskID)
                taskID = .invalid
            }
        }
        Task {
            await syncAll(reload: false)
            if taskID != .invalid {
                app.endBackgroundTask(taskID)
                taskID = .invalid
            }
        }
    }

    // MARK: Синхронизация одной группы

    /// Возвращает true, если что-то пришло из iCloud или ушло туда.
    @discardableResult
    private func sync(groupID: UUID) async -> Bool {
        let store = HabitStore.shared
        guard let group = store.data.group(groupID), let family = group.family else { return false }
        let zoneID = CKRecordZone.ID(zoneName: family.zoneName, ownerName: family.ownerName)
        let database = family.isOwner ? container.privateCloudDatabase : container.sharedCloudDatabase
        let key = FamilyCloud.stateKey(zoneID)
        store.reloadIfChangedOnDisk()
        var state = states[key] ?? ZoneState()
        let startToken = state.token

        do {
            // 1. Что изменилось в iCloud.
            var fetched: FamilyCloud.Fetched
            do {
                fetched = try await FamilyCloud.fetchChanges(database: database, zoneID: zoneID, token: state.token.flatMap(FamilyCloud.unarchiveToken))
            } catch let error as CKError where error.code == .changeTokenExpired {
                state.synced = [:]
                fetched = try await FamilyCloud.fetchChanges(database: database, zoneID: zoneID, token: nil)
            }
            let token = fetched.token

            // Пока шёл запрос, расширение уведомлений могло записать файл и состояние.
            // Старой копией из памяти пользоваться нельзя: недостающие в ней записи ушли бы в iCloud как удаления.
            store.reloadIfChangedOnDisk()
            if states[key]?.token != startToken {
                needsAnotherPass = true
                return false
            }

            // 2. Применяем чужие изменения. Если запись поменяли или удалили и здесь, побеждает телефон.
            // Локальные правки считаем только сейчас, после загрузки: пока шёл запрос,
            // человек мог удалить привычку, и старая копия из iCloud не должна её вернуть.
            let lastSynced = state.synced
            var fromCloud = Set<String>()
            // Без изменений не трогаем данные: иначе каждый опрос сохранял бы файл,
            // обновлял виджеты и перепланировал уведомления.
            if !fetched.changed.isEmpty || !fetched.deleted.isEmpty {
                var doneKeys: [String] = []
                store.applyFamilyChanges { data in
                    let before = data.checkIns
                    fromCloud = FamilyCloud.applyChanges(fetched, groupID: groupID, lastSynced: lastSynced, to: &data)
                    doneKeys = fromCloud.compactMap(FamilyCloud.checkInKey(fromName:))
                        .filter { data.checkIns[$0]?.status == .done && before[$0]?.status != .done }
                }
                // Родные отметили привычку: убираем уже показанные напоминания о ней.
                for key in doneKeys {
                    let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
                    if parts.count == 2, let id = UUID(uuidString: parts[0]) {
                        Task { await NotificationPlanner.clearDelivered(habitID: id, day: parts[1]) }
                    }
                }
            }

            // 3. Отправляем свои изменения (всё, что отличается от прошлой синхронизации и пришло не из iCloud).
            let after = FamilyCloud.localRecords(groupID: groupID, data: store.data)
            let toSave = Set(after.filter { lastSynced[$0.key] != $0.value.json }.keys).subtracting(fromCloud)
            let locallyDeleted = Set(lastSynced.keys).subtracting(after.keys).subtracting(fromCloud)
            let rootName = groupID.uuidString
            let toDelete = locallyDeleted.filter { $0 != rootName }
            var failed = Set<String>()
            if !toSave.isEmpty || !toDelete.isEmpty {
                failed = try await push(
                    save: toSave.compactMap { name in after[name].map { (name, $0) } },
                    delete: Array(toDelete),
                    zoneID: zoneID,
                    rootName: rootName,
                    database: database
                )
            }

            // 4. Запоминаем, с чем синхронизировались.
            var synced: [String: Data] = [:]
            for (name, record) in after where !failed.contains(name) {
                synced[name] = record.json
            }
            // Неудачные сохранения и удаления оставляем в старом виде, чтобы повторить в следующий раз.
            for name in failed {
                if let old = lastSynced[name] { synced[name] = old } else { synced[name] = nil }
            }
            state.synced = synced
            state.token = token.flatMap(FamilyCloud.archiveToken)
            states[key] = state
            lastError = nil
            return !fromCloud.isEmpty || !toSave.isEmpty || !toDelete.isEmpty
        } catch let error as CKError where error.code == .zoneNotFound || error.code == .userDeletedZone {
            // Владелец перестал делиться или удалил группу. Привычки остаются у человека как обычные.
            store.setFamily(nil, for: groupID)
            states[key] = nil
            return true
        } catch {
            lastError = Self.describe(error)
            return false
        }
    }

    /// Сохраняет и удаляет записи. Возвращает имена, которые не удалось сохранить или удалить.
    private func push(
        save items: [(String, LocalRecord)],
        delete names: [String],
        zoneID: CKRecordZone.ID,
        rootName: String,
        database: CKDatabase
    ) async throws -> Set<String> {
        let rootID = CKRecord.ID(recordName: rootName, zoneID: zoneID)
        var failed = Set<String>()
        // Берём существующие записи с сервера, чтобы не потерять системные поля (в том числе связь с приглашением).
        for chunk in items.chunked(into: 200) {
            let ids = chunk.map { CKRecord.ID(recordName: $0.0, zoneID: zoneID) }
            let existing = (try? await database.records(for: ids)) ?? [:]
            var records: [CKRecord] = []
            for (name, item) in chunk {
                let id = CKRecord.ID(recordName: name, zoneID: zoneID)
                let record: CKRecord
                if case .success(let found)? = existing[id] {
                    record = found
                } else {
                    record = CKRecord(recordType: item.type, recordID: id)
                }
                record["json"] = item.json as CKRecordValue
                if name != rootName {
                    record.setParent(rootID)
                }
                records.append(record)
            }
            let (saveResults, _) = try await database.modifyRecords(
                saving: records, deleting: [], savePolicy: .changedKeys, atomically: false
            )
            for (id, result) in saveResults {
                if case .failure = result { failed.insert(id.recordName) }
            }
        }
        for chunk in names.chunked(into: 200) {
            let ids = chunk.map { CKRecord.ID(recordName: $0, zoneID: zoneID) }
            let (_, deleteResults) = try await database.modifyRecords(saving: [], deleting: ids, savePolicy: .changedKeys, atomically: false)
            for (id, result) in deleteResults {
                // Уже удалённая запись — это успех.
                if case .failure(let error) = result, (error as? CKError)?.code != .unknownItem {
                    failed.insert(id.recordName)
                }
            }
        }
        return failed
    }

    // MARK: Приглашение

    /// Делает группу общей и возвращает ссылку-приглашение.
    func share(groupID: UUID) async throws -> URL {
        let store = HabitStore.shared
        guard let group = store.data.group(groupID) else { throw FamilyError.groupNotFound }
        if let url = group.family?.url, group.family?.isOwner == true { return url }
        guard try await container.accountStatus() == .available else { throw FamilyError.noAccount }

        let database = container.privateCloudDatabase
        let zone = CKRecordZone(zoneName: "family-\(groupID.uuidString)")
        _ = try await database.modifyRecordZones(saving: [zone], deleting: [])

        let rootName = groupID.uuidString
        let root = CKRecord(recordType: RecordType.group, recordID: CKRecord.ID(recordName: rootName, zoneID: zone.zoneID))
        let payload = try Self.encoder.encode(GroupPayload(name: group.name))
        root["json"] = payload as CKRecordValue
        let share = CKShare(rootRecord: root)
        share[CKShare.SystemFieldKey.title] = group.name as CKRecordValue
        // Вступить может любой, у кого есть ссылка: её отправляют родным в мессенджере.
        share.publicPermission = .readWrite

        let (results, _) = try await database.modifyRecords(saving: [root, share], deleting: [], savePolicy: .allKeys)
        guard let saved = try results[share.recordID]?.get() as? CKShare, let url = saved.url else {
            throw FamilyError.noLink
        }

        // Корень уже в iCloud, остальное отправит обычная синхронизация.
        let key = FamilyCloud.stateKey(zone.zoneID)
        states[key] = ZoneState(token: nil, synced: [rootName: payload])
        store.setFamily(FamilyShare(zoneName: zone.zoneID.zoneName, ownerName: zone.zoneID.ownerName, isOwner: true, url: url), for: groupID)
        await syncAll()
        return url
    }

    /// Человек открыл ссылку-приглашение.
    func accept(_ metadata: CKShare.Metadata) async {
        guard Self.isAvailable, let rootID = metadata.hierarchicalRootRecordID,
              let groupID = UUID(uuidString: rootID.recordName) else { return }
        let store = HabitStore.shared
        // Владелец открыл свою же ссылку.
        if store.data.group(groupID)?.family?.isOwner == true { return }
        do {
            _ = try await container.accept(metadata)
            let title = metadata.share[CKShare.SystemFieldKey.title] as? String ?? String(localized: "Family")
            let zoneID = rootID.zoneID
            states[FamilyCloud.stateKey(zoneID)] = ZoneState()
            store.addFamilyGroup(
                id: groupID,
                name: title,
                family: FamilyShare(zoneName: zoneID.zoneName, ownerName: zoneID.ownerName, isOwner: false, url: metadata.share.url)
            )
            await syncAll()
        } catch {
            lastError = Self.describe(error)
        }
    }

    /// Владелец перестаёт делиться (зона удаляется у всех), приглашённый выходит из группы.
    func endSharing(groupID: UUID) async throws {
        let store = HabitStore.shared
        guard let family = store.data.group(groupID)?.family else { return }
        let zoneID = CKRecordZone.ID(zoneName: family.zoneName, ownerName: family.ownerName)
        let database = family.isOwner ? container.privateCloudDatabase : container.sharedCloudDatabase
        do {
            _ = try await database.modifyRecordZones(saving: [], deleting: [zoneID])
        } catch let error as CKError where error.code == .zoneNotFound || error.code == .userDeletedZone {
            // Уже удалена.
        }
        states[FamilyCloud.stateKey(zoneID)] = nil
        if family.isOwner {
            store.setFamily(nil, for: groupID)
        } else {
            store.removeGroupWithHabits(groupID)
        }
    }

    // MARK: Push от iCloud

    /// Подписки на push сохраняем при каждом запуске (один раз за запуск), а не один раз навсегда:
    /// если подписка на сервере пропала, push перестают приходить, и группа обновлялась
    /// только при открытии приложения.
    ///
    /// С 1.7.3 push видимые, а не тихие: тихие iOS задерживает на минуты и часы и вовсе не
    /// доставляет, если приложение смахнули. На видимый push iOS сразу запускает расширение
    /// уведомлений (HabitsNotifications): оно забирает изменения, снимает повторы напоминаний,
    /// обновляет виджет и пишет «Дима отметил…». Подписка с тем же ID заменяет старую, тихую.
    private var subscriptionsSaved = false

    private func registerSubscriptionsIfNeeded() async {
        guard !subscriptionsSaved else { return }
        let info = CKSubscription.NotificationInfo()
        info.alertLocalizationKey = FamilyCloud.fallbackAlertKey
        info.shouldSendMutableContent = true
        // content-available нужен тем, кто не разрешил уведомления: расширение у них не запускается.
        // Где разрешил, приложение в фоне такой push пропускает (AppDelegate), чтобы не мешать расширению.
        info.shouldSendContentAvailable = true
        var ok = true
        let ids = FamilyCloud.subscriptionIDs
        for (database, id) in [(container.privateCloudDatabase, ids.private), (container.sharedCloudDatabase, ids.shared)] {
            let subscription = CKDatabaseSubscription(subscriptionID: id)
            subscription.notificationInfo = info
            do {
                _ = try await database.save(subscription)
            } catch {
                ok = false
            }
        }
        if ok { subscriptionsSaved = true }
    }

    // MARK: Приложение на экране

    private var darwinObserverAdded = false

    /// Расширение уведомлений получило push, пока приложение открыто: данные оно не трогает,
    /// а зовёт приложение синхронизироваться сразу, не дожидаясь очередного опроса.
    func observeExtensionPings() {
        guard Self.isAvailable, !darwinObserverAdded else { return }
        darwinObserverAdded = true
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), nil,
            { _, _, _, _, _ in
                Task { @MainActor in
                    HabitStore.shared.reloadIfChangedOnDisk()
                    await FamilySync.shared.syncAll(reload: false)
                }
            },
            FamilyCloud.changedDarwinName as CFString, nil, .deliverImmediately
        )
    }

    /// Тихие сводки «Семья обновила привычки» больше не нужны, когда человек в приложении.
    func clearQuietUpdates() async {
        let center = UNUserNotificationCenter.current()
        let ids = await center.deliveredNotifications()
            .filter { $0.request.content.threadIdentifier == FamilyCloud.quietThread }
            .map(\.request.identifier)
        if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
    }

    // MARK: Ошибки

    enum FamilyError: LocalizedError {
        case groupNotFound
        case noAccount
        case noLink

        var errorDescription: String? {
            switch self {
            case .groupNotFound: return String(localized: "The group wasn't found.")
            case .noAccount: return String(localized: "Sign in to iCloud in Settings to share groups with your family.")
            case .noLink: return String(localized: "Couldn't create an invitation link. Try again later.")
            }
        }
    }

    private static func describe(_ error: Error) -> String {
        if let error = error as? CKError {
            switch error.code {
            case .notAuthenticated:
                return String(localized: "Sign in to iCloud in Settings to share groups with your family.")
            case .networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited:
                return String(localized: "No connection to iCloud. Changes will sync later.")
            case .quotaExceeded:
                return String(localized: "iCloud storage is full.")
            default:
                break
            }
        }
        return error.localizedDescription
    }
}

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}

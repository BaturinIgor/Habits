import CloudKit
import Foundation

/// Общая часть семейной синхронизации: формат записей в iCloud, состояние зон и опрос изменений.
/// Ей пользуются приложение (FamilySync) и расширение уведомлений (FamilyPull):
/// расширение запускается на каждый push от iCloud, даже когда приложение закрыто.
enum FamilyCloud {
    // MARK: Типы записей

    enum RecordType {
        static let group = "FamilyGroup"
        static let habit = "FamilyHabit"
        static let checkIn = "FamilyCheckIn"
    }

    struct GroupPayload: Codable {
        var name: String
    }

    struct LocalRecord {
        let type: String
        let json: Data
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    static func container() -> CKContainer {
        let id = Bundle.main.object(forInfoDictionaryKey: "CloudKitContainer") as? String ?? ""
        return CKContainer(identifier: id)
    }

    static func zoneID(_ family: FamilyShare) -> CKRecordZone.ID {
        CKRecordZone.ID(zoneName: family.zoneName, ownerName: family.ownerName)
    }

    static func database(_ family: FamilyShare, in container: CKContainer) -> CKDatabase {
        family.isOwner ? container.privateCloudDatabase : container.sharedCloudDatabase
    }

    // MARK: Push от iCloud

    /// Подписки на изменения в базах. Push видимые (с текстом): только такие iOS доставляет
    /// без задержек, и на каждый из них запускается расширение уведомлений.
    static let subscriptionIDs = (private: "family-private", shared: "family-shared")
    /// Текст push, если расширение не успело его заменить. Ключ есть в Localizable.strings.
    static let fallbackAlertKey = "Family habits updated"
    /// Неважные изменения (правка привычки, эхо своих отметок) собираются в одну тихую ветку.
    static let quietThread = "family-updates"
    /// Отметки родных.
    static let marksThread = "family-marks"

    static func isCloudKitPush(_ userInfo: [AnyHashable: Any]) -> Bool {
        userInfo["ck"] != nil
    }

    // MARK: Приложение на экране

    /// Пока приложение открыто, оно само опрашивает iCloud каждые 15 секунд и держит данные в памяти.
    /// Расширение в это время данные не пишет (иначе приложение затёрло бы их своей копией),
    /// а только будит приложение уведомлением Darwin.
    private static let liveKey = "familyAppLiveAt"
    static let liveWindow: TimeInterval = 25
    static let changedDarwinName = "com.zenhab.family.changed"

    static func markAppLive(_ now: Date = Date()) {
        defaults.set(now.timeIntervalSince1970, forKey: liveKey)
    }

    static func clearAppLive() {
        defaults.removeObject(forKey: liveKey)
    }

    static func isAppLive(_ now: Date = Date()) -> Bool {
        let t = defaults.double(forKey: liveKey)
        return t > 0 && now.timeIntervalSince1970 - t < liveWindow
    }

    static func postChanged() {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(changedDarwinName as CFString), nil, nil, true
        )
    }

    // MARK: Состояние синхронизации

    struct ZoneState: Codable {
        /// CKServerChangeToken в архиве.
        var token: Data?
        /// JSON каждой записи на момент последней синхронизации.
        var synced: [String: Data] = [:]
    }

    private static let statesKey = "familySyncStates"

    /// Общие настройки App Group: их читает и расширение уведомлений.
    static var defaults: UserDefaults {
        AppGroup.resolvedIdentifier.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    static func stateKey(_ zoneID: CKRecordZone.ID) -> String {
        zoneID.zoneName + "|" + zoneID.ownerName
    }

    static func loadStates() -> [String: ZoneState] {
        var raw = defaults.data(forKey: statesKey)
        // До 1.7.3 состояние лежало в настройках самого приложения: переносим в общие.
        if raw == nil, Bundle.main.bundleURL.pathExtension != "appex",
           let old = UserDefaults.standard.data(forKey: statesKey) {
            defaults.set(old, forKey: statesKey)
            raw = old
        }
        guard let raw, let states = try? JSONDecoder().decode([String: ZoneState].self, from: raw) else { return [:] }
        return states
    }

    static func saveStates(_ states: [String: ZoneState]) {
        if let data = try? JSONEncoder().encode(states) {
            defaults.set(data, forKey: statesKey)
        }
    }

    static func archiveToken(_ token: CKServerChangeToken) -> Data? {
        try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true)
    }

    static func unarchiveToken(_ data: Data) -> CKServerChangeToken? {
        try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: data)
    }

    // MARK: Изменения из iCloud

    struct Fetched {
        var changed: [CKRecord] = []
        var deleted: [String] = []
        var token: CKServerChangeToken?
    }

    static func fetchChanges(database: CKDatabase, zoneID: CKRecordZone.ID, token: CKServerChangeToken?) async throws -> Fetched {
        var fetched = Fetched(token: token)
        var moreComing = true
        while moreComing {
            let result = try await database.recordZoneChanges(inZoneWith: zoneID, since: fetched.token)
            for (_, modification) in result.modificationResultsByID {
                if case .success(let value) = modification {
                    fetched.changed.append(value.record)
                }
            }
            fetched.deleted += result.deletions.map(\.recordID.recordName)
            fetched.token = result.changeToken
            moreComing = result.moreComing
        }
        return fetched
    }

    // MARK: Локальные записи

    static func habitName(_ id: UUID) -> String { "habit-" + id.uuidString }
    static func checkInName(_ key: String) -> String { "check-" + key.replacingOccurrences(of: "|", with: "-") }

    static func localRecords(groupID: UUID, data: AppData) -> [String: LocalRecord] {
        var result: [String: LocalRecord] = [:]
        guard let group = data.group(groupID) else { return result }
        if let json = try? encoder.encode(GroupPayload(name: group.name)) {
            result[groupID.uuidString] = LocalRecord(type: RecordType.group, json: json)
        }
        let habits = data.habits.filter { $0.groupID == groupID }
        let ids = Set(habits.map(\.id.uuidString))
        for habit in habits {
            if let json = try? encoder.encode(habit) {
                result[habitName(habit.id)] = LocalRecord(type: RecordType.habit, json: json)
            }
        }
        for (key, checkIn) in data.checkIns {
            guard let separator = key.firstIndex(of: "|"), ids.contains(String(key[..<separator])),
                  let json = try? encoder.encode(checkIn) else { continue }
            result[checkInName(key)] = LocalRecord(type: RecordType.checkIn, json: json)
        }
        return result
    }

    /// "check-<UUID>-<yyyy-MM-dd>" -> "<UUID>|<yyyy-MM-dd>"
    static func checkInKey(fromName name: String) -> String? {
        let body = name.dropFirst("check-".count)
        guard body.count > 37 else { return nil }
        let id = body.prefix(36)
        let day = body.dropFirst(37)
        guard UUID(uuidString: String(id)) != nil else { return nil }
        return "\(id)|\(day)"
    }

    static func apply(name: String, type: String, json: Data, groupID: UUID, to data: inout AppData) {
        let decoder = JSONDecoder()
        switch type {
        case RecordType.group:
            guard let payload = try? decoder.decode(GroupPayload.self, from: json),
                  let index = data.groups.firstIndex(where: { $0.id == groupID }) else { return }
            data.groups[index].name = payload.name
        case RecordType.habit:
            guard var habit = try? decoder.decode(Habit.self, from: json) else { return }
            habit.groupID = groupID
            habit.proLocks = data.proLocks[habit.id.uuidString] ?? []
            if let index = data.habits.firstIndex(where: { $0.id == habit.id }) {
                data.habits[index] = habit
            } else {
                data.habits.append(habit)
            }
        case RecordType.checkIn:
            guard let key = checkInKey(fromName: name),
                  let checkIn = try? decoder.decode(CheckIn.self, from: json) else { return }
            data.checkIns[key] = checkIn
        default:
            break
        }
    }

    static func remove(name: String, groupID: UUID, from data: inout AppData) {
        if name.hasPrefix("habit-"), let id = UUID(uuidString: String(name.dropFirst("habit-".count))) {
            guard data.habits.first(where: { $0.id == id })?.groupID == groupID else { return }
            data.habits.removeAll { $0.id == id }
            data.removeCheckIns(for: id)
        } else if name.hasPrefix("check-"), let key = checkInKey(fromName: name) {
            data.checkIns[key] = nil
        }
    }

    /// Применяет изменения из iCloud к данным. Если запись поменяли или удалили и на этом телефоне
    /// (её JSON отличается от прошлой синхронизации), побеждает телефон.
    /// Возвращает имена записей, взятых из iCloud.
    static func applyChanges(
        _ fetched: Fetched,
        groupID: UUID,
        lastSynced: [String: Data],
        to data: inout AppData
    ) -> Set<String> {
        let current = localRecords(groupID: groupID, data: data)
        let editedHere = Set(current.filter { lastSynced[$0.key] != $0.value.json }.keys)
        let deletedHere = Set(lastSynced.keys).subtracting(current.keys)
        var fromCloud = Set<String>()
        for record in fetched.changed {
            let name = record.recordID.recordName
            guard let json = record["json"] as? Data,
                  !editedHere.contains(name), !deletedHere.contains(name) else { continue }
            apply(name: name, type: record.recordType, json: json, groupID: groupID, to: &data)
            fromCloud.insert(name)
        }
        for name in fetched.deleted where !editedHere.contains(name) {
            remove(name: name, groupID: groupID, from: &data)
            fromCloud.insert(name)
        }
        return fromCloud
    }
}

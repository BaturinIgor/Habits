import CloudKit
import Foundation
import UserNotifications
import WidgetKit

/// Забирает изменения семейных групп из iCloud прямо в расширении уведомлений, на каждый push.
/// Только читает iCloud: свои изменения отправляет приложение (FamilySync).
///
/// Пока приложение открыто, данные не пишет: приложение держит их в памяти и затёрло бы.
/// Тогда расширение только будит приложение (FamilyCloud.postChanged), а текст уведомления
/// всё равно собирает из загруженных изменений.
enum FamilyPull {
    struct Mark {
        let habit: Habit
        let by: String?
    }

    struct Result {
        var marks: [Mark] = []
        /// Привычки, которые родные добавили в группу.
        var added: [Mark] = []
        var settings = AppSettings()
    }

    static func run(now: Date = Date()) async -> Result {
        guard let data = DataFile.loadIfAvailable() else { return Result() }
        var result = Result(settings: data.settings)
        let groups = data.groups.compactMap { group in group.family.map { (group.id, $0) } }
        guard !groups.isEmpty else { return result }

        let container = FamilyCloud.container()
        let me = await myRecordName(container)
        let today = DayKey.make(now)
        var pulled: [Pulled] = []
        var doneKeys: [String] = []

        for (groupID, family) in groups {
            if Task.isCancelled { break }
            let zoneID = FamilyCloud.zoneID(family)
            let database = FamilyCloud.database(family, in: container)
            let key = FamilyCloud.stateKey(zoneID)
            let state = FamilyCloud.loadStates()[key] ?? FamilyCloud.ZoneState()
            // Без токена (группу только подключили) или с устаревшим токеном полную загрузку делает приложение.
            guard let token = state.token.flatMap(FamilyCloud.unarchiveToken),
                  let fetched = try? await FamilyCloud.fetchChanges(database: database, zoneID: zoneID, token: token),
                  !fetched.changed.isEmpty || !fetched.deleted.isEmpty else { continue }
            pulled.append(Pulled(groupID: groupID, key: key, token: state.token, fetched: fetched))

            let before = data.checkIns
            let knownHabits = Set(data.habits.map(\.id))
            var updated = data
            let fromCloud = FamilyCloud.applyChanges(fetched, groupID: groupID, lastSynced: state.synced, to: &updated)

            for record in fetched.changed where record.recordType == FamilyCloud.RecordType.habit {
                let name = record.recordID.recordName
                guard fromCloud.contains(name),
                      let habit = updated.habits.first(where: { FamilyCloud.habitName($0.id) == name }),
                      !knownHabits.contains(habit.id) else { continue }
                let author = authorName(of: record, me: me)
                if let author, author == me || author == CKCurrentUserDefaultName { continue }
                let by = await displayName(of: author, groupID: groupID, family: family, database: database)
                result.added.append(Mark(habit: habit, by: by))
            }

            for record in fetched.changed where record.recordType == FamilyCloud.RecordType.checkIn {
                let name = record.recordID.recordName
                guard fromCloud.contains(name), let checkKey = FamilyCloud.checkInKey(fromName: name),
                      updated.checkIns[checkKey]?.status == .done, before[checkKey]?.status != .done else { continue }
                doneKeys.append(checkKey)
                let parts = checkKey.split(separator: "|", maxSplits: 1).map(String.init)
                guard parts.count == 2, parts[1] == today,
                      let habitID = UUID(uuidString: parts[0]),
                      let habit = updated.habits.first(where: { $0.id == habitID }) else { continue }
                let author = authorName(of: record, me: me)
                // Своя отметка с другого устройства: сообщать не о чем.
                if let author, author == me || author == CKCurrentUserDefaultName { continue }
                let by = await displayName(of: author, groupID: groupID, family: family, database: database)
                if !result.marks.contains(where: { $0.habit.id == habit.id }) {
                    result.marks.append(Mark(habit: habit, by: by))
                }
            }
        }

        guard !pulled.isEmpty else { return result }
        guard let current = commit(pulled) else {
            // Приложение открыто (данные у него в памяти) или кто-то уже забрал эти изменения.
            FamilyCloud.postChanged()
            return result
        }
        WidgetCenter.shared.reloadAllTimelines()
        if #available(iOS 18.0, *) {
            ControlCenter.shared.reloadAllControls()
        }
        // Повторы напоминаний об отмеченных привычках снимаются при перепланировании,
        // а уже показанные напоминания убираем из Центра уведомлений.
        for checkKey in doneKeys {
            let parts = checkKey.split(separator: "|", maxSplits: 1).map(String.init)
            if parts.count == 2, let id = UUID(uuidString: parts[0]) {
                await NotificationPlanner.clearDelivered(habitID: id, day: parts[1])
            }
        }
        await NotificationPlanner.reschedule(data: current)
        return result
    }

    // MARK: Запись

    private struct Pulled {
        let groupID: UUID
        let key: String
        /// Токен, с которым шёл запрос: если на диске уже другой, изменения применил кто-то раньше.
        let token: Data?
        let fetched: FamilyCloud.Fetched
    }

    /// Пока шли запросы, файл могли изменить виджет, приложение или второй push,
    /// поэтому всё читаем заново и пишем под замком. Старую копию поверх не кладём:
    /// запись, которая есть в `synced`, но пропала из данных, приложение удалило бы из iCloud.
    private static func commit(_ pulled: [Pulled]) -> AppData? {
        DataFile.locked {
            guard !FamilyCloud.isAppLive(), var data = DataFile.loadIfAvailable() else { return nil }
            var states = FamilyCloud.loadStates()
            var written = false
            for item in pulled {
                guard var state = states[item.key], state.token == item.token else { continue }
                let fromCloud = FamilyCloud.applyChanges(item.fetched, groupID: item.groupID,
                                                         lastSynced: state.synced, to: &data)
                // С чем теперь совпадают данные: так приложение не примет эти записи за свои правки.
                let local = FamilyCloud.localRecords(groupID: item.groupID, data: data)
                for name in fromCloud {
                    state.synced[name] = local[name]?.json
                }
                state.token = item.fetched.token.flatMap(FamilyCloud.archiveToken)
                states[item.key] = state
                written = true
            }
            guard written else { return nil }
            DataFile.save(data)
            FamilyCloud.saveStates(states)
            return data
        }
    }

    // MARK: Кто отметил

    /// «__defaultOwner__» в iCloud означает самого пользователя, и в своей, и в общей базе.
    private static func authorName(of record: CKRecord, me: String?) -> String? {
        let author = record.lastModifiedUserRecordID?.recordName
        guard author == CKCurrentUserDefaultName else { return author }
        return me ?? author
    }

    private static let myRecordKey = "familyMyRecordName"
    private static let namesKey = "familyMemberNames"

    private static func myRecordName(_ container: CKContainer) async -> String? {
        let defaults = FamilyCloud.defaults
        if let cached = defaults.string(forKey: myRecordKey) { return cached }
        guard let id = try? await container.userRecordID() else { return nil }
        defaults.set(id.recordName, forKey: myRecordKey)
        return id.recordName
    }

    /// Имя участника группы из приглашения (CKShare). Имена запоминаем, чтобы не спрашивать iCloud каждый раз.
    private static func displayName(of author: String?, groupID: UUID, family: FamilyShare, database: CKDatabase) async -> String? {
        guard let author else { return nil }
        let defaults = FamilyCloud.defaults
        var names = defaults.dictionary(forKey: namesKey) as? [String: String] ?? [:]
        if let name = names[author] { return name }

        let rootID = CKRecord.ID(recordName: groupID.uuidString, zoneID: FamilyCloud.zoneID(family))
        guard let root = try? await database.record(for: rootID),
              let shareID = root.share?.recordID,
              let share = try? await database.record(for: shareID) as? CKShare else { return nil }
        let formatter = PersonNameComponentsFormatter()
        formatter.style = .short
        for participant in share.participants {
            guard let comps = participant.userIdentity.nameComponents else { continue }
            let name = formatter.string(from: comps).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { continue }
            if let id = participant.userIdentity.userRecordID?.recordName, id != CKCurrentUserDefaultName {
                names[id] = name
            }
            if participant.role == .owner {
                names[family.ownerName] = name
            }
        }
        defaults.set(names, forKey: namesKey)
        return names[author]
    }
}

import Foundation

/// Челлендж «21 день в январе» (1.7.4, KAN-242): отметь хотя бы одну привычку в 21 разный день января 2027.
///
/// Прогресс нигде не хранится, он считается из отметок. Засчитываются только честные отметки
/// (в тот же или на следующий день), поэтому заполнить январь задним числом нельзя. Пропуски ничего не обнуляют.
/// Награды по пути (`Milestone`): 7 дней — фон «Зима», 14 — аватар-снеговик, 21 — пингвин.
/// Каждая — обычное достижение, искры за него начисляются как за любое.
enum NewYearChallenge {
    static let goal = 21
    static let achievementID = Pets.winterAchievement
    static let petID = "penguin"
    static let avatarID = "snowman"
    static let backgroundID = "winter"
    static let year = 2027
    static let month = 1
    /// За сколько дней до начала появляется карточка с датой старта.
    static let teaserDays = 7

    enum Phase { case upcoming, active, ended }

    /// Награды по пути, по возрастанию.
    enum Milestone: Int, CaseIterable {
        case background = 7, avatar = 14, penguin = 21

        var days: Int { rawValue }
        var achievementID: String {
            switch self {
            case .background: return "newYear7"
            case .avatar: return "newYear14"
            case .penguin: return Pets.winterAchievement
            }
        }
    }

    static let achievementIDs = Set(Milestone.allCases.map(\.achievementID))

    struct State: Equatable {
        var phase: Phase
        /// Засчитанные дни, yyyy-MM-dd.
        var days: Set<String>
        /// До какой награды ещё можно дойти (или уже дошёл).
        var target: Milestone = .penguin
        /// Следующая награда на пути к `target`.
        var next: Milestone? { Milestone.allCases.first { $0.days > days.count && $0.days <= target.days } }
        var isComplete: Bool { days.count >= NewYearChallenge.goal }
        var count: Int { min(days.count, NewYearChallenge.goal) }
    }

    /// Январь: с начала 1-го до начала 1 февраля по местному времени.
    static func interval(now: Date = Date(), calendar: Calendar = .app) -> DateInterval? {
        #if DEBUG
        // Макеты: челлендж идёт 18-й день, история отметок уже есть в демо-данных.
        if TestMode.has("-uitest-challenge"),
           let start = calendar.date(byAdding: .day, value: -17, to: calendar.startOfDay(for: now)),
           let end = calendar.date(byAdding: .day, value: 31, to: start) {
            return DateInterval(start: start, end: end)
        }
        if TestMode.has("-uitest-challenge-done"),
           let start = calendar.date(byAdding: .day, value: -28, to: calendar.startOfDay(for: now)),
           let end = calendar.date(byAdding: .day, value: 31, to: start) {
            return DateInterval(start: start, end: end)
        }
        #endif
        guard let start = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let end = calendar.date(byAdding: .month, value: 1, to: start) else { return nil }
        return DateInterval(start: start, end: end)
    }

    static func state(_ data: AppData, now: Date = Date(), calendar: Calendar = .app) -> State {
        guard let interval = interval(now: now, calendar: calendar) else { return State(phase: .ended, days: []) }
        let phase: Phase = now < interval.start ? .upcoming : (now < interval.end ? .active : .ended)
        return State(phase: phase, days: days(data, in: interval, calendar: calendar),
                     target: reachable(data, now: now, calendar: calendar) ?? .penguin)
    }

    static func days(_ data: AppData, in interval: DateInterval, calendar: Calendar = .app) -> Set<String> {
        let first = DayKey.make(interval.start, calendar: calendar)
        let end = DayKey.make(interval.end, calendar: calendar)
        var result = Set<String>()
        for (key, entry) in data.checkIns where entry.status == .done {
            guard let bar = key.lastIndex(of: "|") else { continue }
            let day = String(key[key.index(after: bar)...])
            guard day >= first, day < end, !result.contains(day),
                  Sparks.isOnTime(entry, day: day, calendar: calendar) else { continue }
            result.insert(day)
        }
        return result
    }

    /// Идут ли дни челленджа: неделя до начала и весь январь.
    static func isSeason(now: Date = Date(), calendar: Calendar = .app) -> Bool {
        guard let interval = interval(now: now, calendar: calendar),
              let teaser = calendar.date(byAdding: .day, value: -teaserDays, to: interval.start) else { return false }
        return now >= teaser && now < interval.end
    }

    /// Самая большая награда, до которой ещё можно дойти: засчитанные дни плюс оставшиеся в январе.
    /// nil - уже ни до одной.
    static func reachable(_ data: AppData, now: Date = Date(), calendar: Calendar = .app) -> Milestone? {
        guard let interval = interval(now: now, calendar: calendar), now < interval.end else { return nil }
        let counted = days(data, in: interval, calendar: calendar)
        let from = max(calendar.startOfDay(for: now), interval.start)
        var left = calendar.dateComponents([.day], from: from, to: interval.end).day ?? 0
        if counted.contains(DayKey.make(from, calendar: calendar)) { left -= 1 }
        return Milestone.allCases.last { $0.days <= counted.count + left }
    }

    /// Показывать ли карточку на «Сегодня»: в сезон и пока есть до чего дойти или что уже получено.
    static func isCardShown(_ data: AppData, now: Date = Date(), calendar: Calendar = .app) -> Bool {
        isSeason(now: now, calendar: calendar) && reachable(data, now: now, calendar: calendar) != nil
    }

    /// Достижение и награду вне сезона видят только те, кто их получил: иначе их уже не открыть.
    static func isListed(_ achievementID: String, unlocked: Set<String>, now: Date = Date()) -> Bool {
        !achievementIDs.contains(achievementID) || unlocked.contains(achievementID) || isSeason(now: now)
    }

    /// Напоминания: не больше трёх за январь, в фиксированные дни вечером.
    static let reminderDays = [9, 16, 23]
    static let reminderHour = 19

    /// Только тем, кто уже начал (есть хотя бы один день) и ещё может получить награду.
    /// Если в этот день уже есть отметка, не напоминаем.
    static func reminders(_ data: AppData, now: Date, calendar: Calendar = .app) -> [(date: Date, day: String, left: Int)] {
        guard data.settings.challengeReminders,
              let interval = interval(now: now, calendar: calendar) else { return [] }
        let counted = days(data, in: interval, calendar: calendar)
        guard !counted.isEmpty else { return [] }
        return reminderDays.compactMap { number in
            guard let day = calendar.date(byAdding: .day, value: number - 1, to: interval.start),
                  let fire = calendar.date(byAdding: .hour, value: reminderHour, to: day),
                  fire > now.addingTimeInterval(2), fire < interval.end else { return nil }
            let key = DayKey.make(day, calendar: calendar)
            guard !counted.contains(key), let target = reachable(data, now: fire, calendar: calendar),
                  let next = Milestone.allCases.first(where: { $0.days > counted.count && $0.days <= target.days })
            else { return nil }
            return (fire, key, next.days - counted.count)
        }
    }

    /// Ссылка для события в App Store: zenhab://challenge.
    static func opens(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "zenhab" && url.host?.lowercased() == "challenge"
    }
}

import Foundation

/// Челлендж «21 день в январе» (1.7.4, KAN-242): отметь хотя бы одну привычку в 21 разный день января 2027.
///
/// Прогресс нигде не хранится, он считается из отметок. Засчитываются только честные отметки
/// (в тот же или на следующий день), поэтому заполнить январь задним числом нельзя. Пропуски ничего не обнуляют.
/// Награда: достижение `newYear21` (искры за него начисляются как за любое), питомец пингвин и фон «Зима».
enum NewYearChallenge {
    static let goal = 21
    static let achievementID = Pets.winterAchievement
    static let petID = "penguin"
    static let backgroundID = "winter"
    static let year = 2027
    static let month = 1
    /// За сколько дней до начала появляется карточка с датой старта.
    static let teaserDays = 7

    enum Phase { case upcoming, active, ended }

    struct State: Equatable {
        var phase: Phase
        /// Засчитанные дни, yyyy-MM-dd.
        var days: Set<String>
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
        return State(phase: phase, days: days(data, in: interval, calendar: calendar))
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

    /// Показывать ли карточку на «Сегодня»: за неделю до начала и пока идёт. После выполнения — до конца месяца.
    static func isCardShown(now: Date = Date(), calendar: Calendar = .app) -> Bool {
        guard let interval = interval(now: now, calendar: calendar),
              let teaser = calendar.date(byAdding: .day, value: -teaserDays, to: interval.start) else { return false }
        return now >= teaser && now < interval.end
    }

    /// Есть ли смысл показывать достижение и фон в профиле тем, кто их ещё не получил.
    static func isListed(unlocked: Set<String>, now: Date = Date()) -> Bool {
        unlocked.contains(achievementID) || isCardShown(now: now)
    }

    /// Ссылка для события в App Store: zenhab://challenge.
    static func opens(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "zenhab" && url.host?.lowercased() == "challenge"
    }
}

/// Ссылка, по которой открыли приложение: её принимает SceneDelegate, а экран показывает RootView.
@MainActor @Observable
final class DeepLink {
    static let shared = DeepLink()
    var challenge = false

    func open(_ urls: [URL]) {
        if urls.contains(where: NewYearChallenge.opens) { challenge = true }
    }
}

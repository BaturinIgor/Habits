import Foundation

struct HabitStats: Hashable {
    var currentStreak = 0
    var bestStreak = 0
    /// Доля выполненных дней (или недель у привычек "N раз в неделю").
    var completionRate: Double = 0
    var totalDone = 0
    /// Серии считаются в неделях.
    var isWeekly = false
    /// Пропуски, которые не прервали серию (до 2 в месяц).
    var frozenDays: Set<String> = []
    /// Пропуски, починенные за искры.
    var repairedDays: Set<String> = []
    /// Недель с выполненной целью (для "N раз в неделю").
    var goalsMet = 0
    /// Выполнено за последние 30 дней и сколько дней было нужно.
    var last30Done = 0
    var last30Total = 0
    /// Сколько раз привычку выполнили после пропуска.
    var comebacks = 0
    /// Сколько раз серия доходила до 7, 14, 21... и до 30, 60... дней (для бонусов искр).
    var weekMilestones = 0
    var monthMilestones = 0
}

enum Freeze {
    /// Сколько пропусков в месяц не прерывают серию.
    static let perMonth = 2

    /// Лимит на месяц с учётом докупленных за искры и бонуса питомца.
    static func limit(year: Int, month: Int, data: AppData) -> Int {
        let key = String(format: "%04d-%02d", year, month)
        return perMonth + data.wallet.extraFreezes[key, default: 0] + Pets.bonusFreezes(month: key, pet: data.wallet.pet)
    }

    /// Лимит на текущий месяц.
    static func limitThisMonth(data: AppData, now: Date = Date(), calendar: Calendar = .app) -> Int {
        let c = calendar.dateComponents([.year, .month], from: now)
        return limit(year: c.year ?? 0, month: c.month ?? 0, data: data)
    }
}

struct DayProgress: Identifiable, Hashable {
    let date: Date
    let done: Int
    let total: Int
    var id: Date { date }
    var fraction: Double { total == 0 ? 0 : Double(done) / Double(total) }
}

struct WeekRate: Identifiable, Hashable {
    let weekStart: Date
    let rate: Double
    let hasData: Bool
    var id: Date { weekStart }
}

enum Stats {
    /// Сколько дней назад максимум просматривать историю.
    private static let maxLookback = 1100

    static func habit(_ habit: Habit, in data: AppData, now: Date = Date(), calendar: Calendar = .app) -> HabitStats {
        if habit.schedule.kind == .weekly {
            return weekly(habit, in: data, now: now, calendar: calendar)
        }
        var result = HabitStats()
        let today = calendar.startOfDay(for: now)
        var day = habit.firstDay(calendar: calendar)
        if let earliest = calendar.date(byAdding: .day, value: -maxLookback, to: today), day < earliest {
            day = earliest
        }
        var last = today
        if let end = habit.lastDay(calendar: calendar), end < last { last = end }

        var run = 0
        var counted = 0
        var freezesUsed: [Int: Int] = [:]
        var missedBefore = false
        let repairs = Set(data.wallet.repairs)
        let window = calendar.date(byAdding: .day, value: -29, to: today) ?? today
        while day <= last {
            if habit.isScheduled(on: day, calendar: calendar) {
                let key = DayKey.make(day, calendar: calendar)
                let inWindow = day >= window
                switch data.status(habit.id, day: key) {
                case .some(.done):
                    run += 1
                    if run % 7 == 0 { result.weekMilestones += 1 }
                    if run % 30 == 0 { result.monthMilestones += 1 }
                    result.totalDone += 1
                    counted += 1
                    result.bestStreak = max(result.bestStreak, run)
                    if missedBefore { result.comebacks += 1 }
                    missedBefore = false
                    if inWindow { result.last30Done += 1; result.last30Total += 1 }
                case .some(.skipped):
                    break
                case .none:
                    if day < today {
                        counted += 1
                        missedBefore = true
                        if inWindow { result.last30Total += 1 }
                        let c = calendar.dateComponents([.year, .month], from: day)
                        let month = (c.year ?? 0) * 12 + (c.month ?? 0)
                        if repairs.contains(AppData.key(habit.id, key)) {
                            result.repairedDays.insert(key)
                        } else if run > 0 && freezesUsed[month, default: 0] < Freeze.limit(year: c.year ?? 0, month: c.month ?? 0, data: data) {
                            freezesUsed[month, default: 0] += 1
                            result.frozenDays.insert(key)
                        } else {
                            run = 0
                        }
                    }
                }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        result.currentStreak = habit.hasEnded(now: now, calendar: calendar) ? 0 : run
        result.completionRate = counted > 0 ? Double(result.totalDone) / Double(counted) : 0
        return result
    }

    /// "N раз в неделю": серия - недели подряд с выполненной целью.
    private static func weekly(_ habit: Habit, in data: AppData, now: Date, calendar: Calendar) -> HabitStats {
        var result = HabitStats(isWeekly: true)
        let today = calendar.startOfDay(for: now)
        let thisWeek = startOfWeek(today, calendar: calendar)
        var week = startOfWeek(habit.firstDay(calendar: calendar), calendar: calendar)
        // Первая неделя, если привычку завели не с её начала, засчитывается только при успехе.
        let firstWeek = habit.firstDay(calendar: calendar) > week
            ? calendar.date(byAdding: .day, value: 7, to: week) ?? week
            : week
        if let earliest = calendar.date(byAdding: .day, value: -maxLookback, to: thisWeek), week < earliest {
            week = startOfWeek(earliest, calendar: calendar)
        }
        let goal = max(1, habit.schedule.timesPerWeek)
        // Неделя, часть которой привычка была на паузе, серию не прерывает.
        let hasPauses = !habit.proLocks.isEmpty || habit.pausedFrom != nil
        func partlyPaused(_ week: Date) -> Bool {
            hasPauses && (0..<7).contains { offset in
                calendar.date(byAdding: .day, value: offset, to: week).map { habit.isPaused(on: $0, calendar: calendar) } ?? false
            }
        }
        var run = 0
        var counted = 0
        var met = 0
        while week <= thisWeek {
            let done = data.weekDoneCount(habit, weekOf: week, calendar: calendar)
            result.totalDone += done
            let active = (0..<7).contains { offset in
                calendar.date(byAdding: .day, value: offset, to: week).map { habit.isScheduled(on: $0, calendar: calendar) } ?? false
            }
            if active {
                if done >= goal {
                    run += 1
                    met += 1
                    result.goalsMet += 1
                    counted += 1
                    result.bestStreak = max(result.bestStreak, run)
                } else if week < thisWeek && week >= firstWeek && !partlyPaused(week) {
                    run = 0
                    counted += 1
                }
            }
            guard let next = calendar.date(byAdding: .day, value: 7, to: week) else { break }
            week = next
        }
        result.currentStreak = habit.hasEnded(now: now, calendar: calendar) ? 0 : run
        result.completionRate = counted > 0 ? Double(met) / Double(counted) : 0
        return result
    }

    /// Выполнено и всего на день. Пропущенные не считаются,
    /// а привычки "N раз в неделю" считаются только в дни, когда их сделали.
    static func day(_ date: Date, in data: AppData, calendar: Calendar = .app) -> DayProgress {
        let key = DayKey.make(date, calendar: calendar)
        var done = 0
        var total = 0
        for habit in data.habits(on: date, calendar: calendar) {
            let status = data.status(habit.id, day: key)
            if habit.schedule.kind == .weekly && status != .done { continue }
            switch status {
            case .some(.done):
                done += 1
                total += 1
            case .some(.skipped):
                break
            case .none:
                total += 1
            }
        }
        return DayProgress(date: calendar.startOfDay(for: date), done: done, total: total)
    }

    static func lastDays(_ count: Int, in data: AppData, now: Date = Date(), calendar: Calendar = .app) -> [DayProgress] {
        let today = calendar.startOfDay(for: now)
        return (0..<count).reversed().compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: today).map { day($0, in: data, calendar: calendar) }
        }
    }

    /// Процент выполнения за последние N дней по всем привычкам (сегодня считается, только если отмечено).
    static func overallRate(days: Int, in data: AppData, now: Date = Date(), calendar: Calendar = .app) -> Double {
        let today = calendar.startOfDay(for: now)
        var done = 0
        var total = 0
        for offset in 0..<days {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
            let p = day(date, in: data, calendar: calendar)
            done += p.done
            total += offset == 0 ? p.done : p.total
        }
        return total == 0 ? 0 : Double(done) / Double(total)
    }

    static func startOfWeek(_ date: Date, calendar: Calendar = .app) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    /// Процент выполнения по неделям для одной привычки.
    static func weeklyRates(_ habit: Habit, in data: AppData, weeks: Int, now: Date = Date(), calendar: Calendar = .app) -> [WeekRate] {
        let today = calendar.startOfDay(for: now)
        let thisWeek = startOfWeek(today, calendar: calendar)
        var result: [WeekRate] = []
        for w in (0..<weeks).reversed() {
            guard let weekStart = calendar.date(byAdding: .day, value: -7 * w, to: thisWeek) else { continue }
            if habit.schedule.kind == .weekly {
                let goal = max(1, habit.schedule.timesPerWeek)
                let done = data.weekDoneCount(habit, weekOf: weekStart, calendar: calendar)
                let started = weekStart >= startOfWeek(habit.firstDay(calendar: calendar), calendar: calendar)
                result.append(WeekRate(weekStart: weekStart, rate: min(1, Double(done) / Double(goal)), hasData: started))
                continue
            }
            var done = 0
            var total = 0
            for d in 0..<7 {
                guard let day = calendar.date(byAdding: .day, value: d, to: weekStart), day <= today else { continue }
                guard habit.isScheduled(on: day, calendar: calendar) else { continue }
                switch data.status(habit.id, day: DayKey.make(day, calendar: calendar)) {
                case .some(.done):
                    done += 1
                    total += 1
                case .some(.skipped):
                    break
                case .none:
                    if day < today { total += 1 }
                }
            }
            result.append(WeekRate(
                weekStart: weekStart,
                rate: total == 0 ? 0 : Double(done) / Double(total),
                hasData: total > 0
            ))
        }
        return result
    }
}

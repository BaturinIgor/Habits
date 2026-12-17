import Foundation

/// «Слово дня» (1.9): виджет показывает одно слово из словаря привычки со словами.
/// Слово выбирается по номеру дня, поэтому оно одинаково на всех устройствах и не меняется в течение суток.
enum WordOfDay {
    /// Привычка, по которой показываем слово: первая активная привычка со словами.
    static func habit(in data: AppData) -> Habit? {
        data.activeHabits.first { $0.isWords }
    }

    /// Слово на этот день из словаря уровня и языка привычки. Тот же порядок, что и в занятии.
    static func word(for habit: Habit, on date: Date, calendar: Calendar = .app) -> Word? {
        guard let language = habit.wordsLanguage else { return nil }
        let list = WordBank.shuffled(level: habit.wordsLevel ?? 0, language: language)
        guard !list.isEmpty else { return nil }
        // Календарные дни от фиксированной даты: не зависит от времени суток и перехода на летнее время.
        let anchor = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1)) ?? Date(timeIntervalSince1970: 0)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: anchor), to: calendar.startOfDay(for: date)).day ?? 0
        return list[((days % list.count) + list.count) % list.count]
    }

    /// Ссылка с виджета: zenhab://words.
    static let url = URL(string: "zenhab://words")!

    static func opens(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "zenhab" && url.host?.lowercased() == "words"
    }
}

import AVFoundation
import Foundation

// MARK: - Интервальное повторение

enum WordPlan {
    /// Через сколько дней повторить слово из коробки.
    static func interval(box: Int) -> Int {
        switch box {
        case ...1: return 1
        case 2: return 3
        case 3: return 7
        case 4: return 14
        case 5: return 30
        default: return 60
        }
    }

    /// Слово считается выученным с этой коробки.
    static let learnedBox = 4

    static let perDayOptions = [5, 10, 15, 20]

    static func key(_ language: String, _ wordID: String) -> String { language + "|" + wordID }

    /// Слова на сегодня: сначала повторение (любого уровня), потом новые слова выбранного уровня
    /// вразброс до дневной нормы. Повторение тоже идёт в случайном порядке.
    static func session(language: String, level: Int, perDay: Int, data: AppData, day: String, extraNew: Int = 0) -> [Word] {
        var reviews: [(Word, String)] = []
        var introducedToday = 0
        for word in WordBank.all {
            guard let card = data.words[key(language, word.id)] else { continue }
            if card.introduced == day { introducedToday += 1 }
            if card.due <= day && card.lastSeen != day { reviews.append((word, card.due)) }
        }
        let reviewLimit = max(perDay * 2, 10)
        let due = reviews.sorted { $0.1 < $1.1 }.prefix(reviewLimit).map { $0.0 }.shuffled()
        let newCount = max(0, perDay + extraNew - introducedToday)
        let newWords = WordBank.shuffled(level: level, language: language)
            .filter { data.words[key(language, $0.id)] == nil }
            .prefix(newCount)
        return Array(due) + newWords
    }

    struct Progress {
        var learned = 0
        var learning = 0
        var total = 0
    }

    /// Прогресс по словам выбранного уровня.
    static func progress(language: String, level: Int, data: AppData) -> Progress {
        var result = Progress()
        for word in WordBank.words(level: level) {
            result.total += 1
            guard let card = data.words[key(language, word.id)] else { continue }
            if card.box >= learnedBox { result.learned += 1 } else { result.learning += 1 }
        }
        return result
    }
}

extension AppData {
    /// Ответ на карточку: "знаю" поднимает слово в коробке, "ещё учу" возвращает в начало.
    mutating func answerWord(language: String, wordID: String, known: Bool, day: String, calendar: Calendar = .app) {
        let key = WordPlan.key(language, wordID)
        let isNew = words[key] == nil
        var card = words[key] ?? WordCard(box: 0, due: day, introduced: day, lastSeen: day)
        // Новое слово, которое уже знаешь, сразу считается выученным и вернётся на проверку
        // через пару недель. Если тогда ответить "ещё учу", оно вернётся в начало.
        card.box = known ? (isNew ? WordPlan.learnedBox : card.box + 1) : 1
        let today = DayKey.date(day, calendar: calendar) ?? Date()
        let next = calendar.date(byAdding: .day, value: WordPlan.interval(box: card.box), to: today) ?? today
        card.due = DayKey.make(next, calendar: calendar)
        card.lastSeen = day
        words[key] = card
    }
}

// MARK: - Озвучка

@MainActor
enum Speaker {
    private static let synthesizer = AVSpeechSynthesizer()

    static func say(_ text: String, language: String) {
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.duckOthers])
        synthesizer.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: WordLanguage.voiceCode(language))
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.9
        synthesizer.speak(utterance)
    }
}

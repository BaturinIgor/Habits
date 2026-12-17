import XCTest
@testable import Habits

final class WordOfDayTests: XCTestCase {
    private func data(with habits: [Habit]) -> AppData {
        var data = AppData()
        data.habits = habits
        return data
    }

    private func wordsHabit(language: String = "es", level: Int = 0) -> Habit {
        Habit(name: "Learn Spanish", icon: .symbol("character.book.closed.fill"), colorIndex: 0,
              schedule: HabitSchedule(startDate: Date()), wordsLanguage: language, wordsPerDay: 5, wordsLevel: level)
    }

    func testPicksTheFirstActiveWordsHabit() {
        let plain = Habit(name: "Water", icon: .symbol("drop.fill"), colorIndex: 0, schedule: HabitSchedule(startDate: Date()))
        let words = wordsHabit()
        XCTAssertEqual(WordOfDay.habit(in: data(with: [plain, words]))?.id, words.id)
        XCTAssertNil(WordOfDay.habit(in: data(with: [plain])))
    }

    func testWordIsStableWithinADayAndChangesNextDay() throws {
        let habit = wordsHabit()
        let calendar = Calendar.app
        let morning = calendar.startOfDay(for: Date()).addingTimeInterval(3600)
        let evening = calendar.startOfDay(for: Date()).addingTimeInterval(23 * 3600)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: morning) ?? morning
        let first = try XCTUnwrap(WordOfDay.word(for: habit, on: morning))
        XCTAssertEqual(first.id, WordOfDay.word(for: habit, on: evening)?.id)
        XCTAssertNotEqual(first.id, WordOfDay.word(for: habit, on: tomorrow)?.id)
    }

    func testWordComesFromTheHabitLevel() throws {
        for level in 0...2 {
            let word = try XCTUnwrap(WordOfDay.word(for: wordsHabit(level: level), on: Date()))
            XCTAssertEqual(word.level, level)
        }
    }

    func testNoWordForPlainHabit() {
        let plain = Habit(name: "Water", icon: .symbol("drop.fill"), colorIndex: 0, schedule: HabitSchedule(startDate: Date()))
        XCTAssertNil(WordOfDay.word(for: plain, on: Date()))
    }

    func testOnlyTheWordsLinkIsRecognised() {
        XCTAssertTrue(WordOfDay.opens(URL(string: "zenhab://words")!))
        XCTAssertTrue(WordOfDay.opens(URL(string: "ZenHab://Words")!))
        XCTAssertFalse(WordOfDay.opens(URL(string: "zenhab://challenge")!))
        XCTAssertFalse(WordOfDay.opens(URL(string: "https://words")!))
    }
}

/// Виджет читает словарь из собственного пакета (`Bundle.main` в расширении), поэтому файл должен быть в его ресурсах.
/// Без него виджет «Слово дня» всегда показывал бы заглушку, а в тестах приложения этого не видно.
final class WordWidgetResourcesTests: XCTestCase {
    func testWidgetTargetShipsTheWordList() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let yml = try String(contentsOf: root.appendingPathComponent("project.yml"), encoding: .utf8)
        let start = try XCTUnwrap(yml.range(of: "\n  HabitsWidget:\n"))
        let rest = yml[start.upperBound...]
        let block = rest.range(of: "\n  [A-Za-z]+:\n", options: .regularExpression).map { rest[..<$0.lowerBound] } ?? rest
        XCTAssertTrue(block.contains("Habits/Resources/words.tsv"), "words.tsv is not in the HabitsWidget sources")
    }
}

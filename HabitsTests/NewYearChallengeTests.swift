import SwiftUI
import XCTest
@testable import Habits

/// Челлендж «21 день в январе» (1.7.4): что засчитывается, когда виден, как открывается пингвин.
@MainActor
final class NewYearChallengeTests: XCTestCase {
    private let calendar = Calendar.app

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    /// Отметки в заданные дни января, поставленные через `lag` дней.
    private func data(days: [Int], month: Int = 1, lag: Int = 0) -> AppData {
        var data = AppData()
        let habit = Habit(name: "Test", schedule: HabitSchedule(startDate: date(2026, 12, 1)), createdAt: date(2026, 12, 1))
        data.habits = [habit]
        for day in days {
            let key = DayKey.make(date(2027, month, day), calendar: calendar)
            data.setStatus(.done, habitID: habit.id, day: key)
            for id in data.checkIns.keys where id.hasSuffix(key) {
                data.checkIns[id]?.updatedAt = date(2027, month, day + lag)
            }
        }
        return data
    }

    func testCountsDistinctDaysAndForgivesMisses() {
        let state = NewYearChallenge.state(data(days: Array(stride(from: 1, through: 31, by: 2))), now: date(2027, 1, 31))
        XCTAssertEqual(state.count, 16)
        XCTAssertFalse(state.isComplete)
        XCTAssertTrue(NewYearChallenge.state(data(days: Array(11...31)), now: date(2027, 1, 31)).isComplete, "начали 11-го")
        XCTAssertFalse(NewYearChallenge.state(data(days: Array(12...31)), now: date(2027, 1, 31)).isComplete, "20 дней мало")
    }

    func testBackdatedAndOtherMonthsDoNotCount() {
        XCTAssertEqual(NewYearChallenge.state(data(days: [1, 2, 3], lag: 5), now: date(2027, 1, 20)).count, 0, "задним числом")
        XCTAssertEqual(NewYearChallenge.state(data(days: [1, 2, 3], lag: 1), now: date(2027, 1, 20)).count, 3, "на следующий день")
        XCTAssertEqual(NewYearChallenge.state(data(days: [1, 2, 3], month: 2), now: date(2027, 2, 4)).count, 0, "февраль")
    }

    func testPhasesAndCard() {
        let empty = AppData()
        XCTAssertEqual(NewYearChallenge.state(empty, now: date(2026, 12, 31, hour: 23)).phase, .upcoming)
        XCTAssertEqual(NewYearChallenge.state(empty, now: date(2027, 1, 1, hour: 0)).phase, .active)
        XCTAssertEqual(NewYearChallenge.state(empty, now: date(2027, 1, 31, hour: 23)).phase, .active)
        XCTAssertEqual(NewYearChallenge.state(empty, now: date(2027, 2, 1, hour: 0)).phase, .ended)
        XCTAssertFalse(NewYearChallenge.isCardShown(empty, now: date(2026, 12, 24)))
        XCTAssertTrue(NewYearChallenge.isCardShown(empty, now: date(2026, 12, 25)))
        XCTAssertFalse(NewYearChallenge.isCardShown(empty, now: date(2027, 2, 1)))
    }

    func testNewcomerSeesReachableReward() {
        let empty = AppData()
        XCTAssertEqual(NewYearChallenge.reachable(empty, now: date(2027, 1, 11)), .penguin)
        XCTAssertEqual(NewYearChallenge.reachable(empty, now: date(2027, 1, 12)), .avatar)
        XCTAssertEqual(NewYearChallenge.reachable(empty, now: date(2027, 1, 18)), .avatar)
        XCTAssertEqual(NewYearChallenge.reachable(empty, now: date(2027, 1, 19)), .background)
        XCTAssertEqual(NewYearChallenge.reachable(empty, now: date(2027, 1, 25)), .background)
        XCTAssertNil(NewYearChallenge.reachable(empty, now: date(2027, 1, 26)))
        XCTAssertTrue(NewYearChallenge.isCardShown(data(days: Array(1...7)), now: date(2027, 1, 31)), "уже получил награду")
    }

    func testMilestonesUnlockInOrder() {
        let facts = AchievementFacts(data: data(days: Array(1...14)), now: date(2027, 1, 20))
        let unlocked = NewYearChallenge.Milestone.allCases.map { step in
            Achievements.all.first { $0.id == step.achievementID }?.isUnlocked(facts)
        }
        XCTAssertEqual(unlocked, [true, true, false])
    }

    func testAchievementUnlocksAndPenguinIsNotForSale() {
        let facts = AchievementFacts(data: data(days: Array(1...21)), now: date(2027, 1, 25))
        let achievement = Achievements.all.first { $0.id == NewYearChallenge.achievementID }
        XCTAssertEqual(achievement?.isUnlocked(facts), true)
        XCTAssertEqual(Rewards.background(NewYearChallenge.backgroundID).id, NewYearChallenge.backgroundID)

        let penguin = Pets.species(NewYearChallenge.petID)
        XCTAssertEqual(penguin.id, "penguin")
        var locked = AppData()
        locked.settings.proUnlocked = true
        locked.wallet.pet = PetState(species: "cat", name: "Cat", adoptedAt: date(2026, 12, 1))
        XCTAssertFalse(Pets.isOwned(penguin, data: locked), "даже с Pro")
        XCTAssertFalse(HabitStore(inMemory: locked).setPetSpecies(penguin))
        locked.settings.seenAchievements = [NewYearChallenge.achievementID]
        XCTAssertTrue(HabitStore(inMemory: locked).setPetSpecies(penguin))
    }

    func testAtMostThreeRemindersAndOnlyAfterStart() {
        XCTAssertTrue(NewYearChallenge.reminders(AppData(), now: date(2027, 1, 2)).isEmpty, "ещё не начал")
        let started = NewYearChallenge.reminders(data(days: [1, 2]), now: date(2027, 1, 3))
        XCTAssertEqual(started.map(\.day), ["2027-01-09", "2027-01-16", "2027-01-23"])
        XCTAssertEqual(started.first?.left, 5)
        XCTAssertFalse(NewYearChallenge.reminders(data(days: [9]), now: date(2027, 1, 9)).contains { $0.day == "2027-01-09" },
                       "сегодня уже отмечено")
        var off = data(days: [1])
        off.settings.challengeReminders = false
        XCTAssertTrue(NewYearChallenge.reminders(off, now: date(2027, 1, 3)).isEmpty)
        XCTAssertTrue(NewYearChallenge.reminders(data(days: Array(1...21)), now: date(2027, 1, 22)).isEmpty, "всё получено")
    }

    func testDeepLink() {
        XCTAssertTrue(NewYearChallenge.opens(URL(string: "zenhab://challenge")!))
        XCTAssertFalse(NewYearChallenge.opens(URL(string: "zenhab://pet")!))
        XCTAssertFalse(NewYearChallenge.opens(URL(string: "https://challenge")!))
    }
}

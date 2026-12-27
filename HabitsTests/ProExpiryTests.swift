import XCTest
@testable import Habits

/// Pro закончился (1.9.2): активными остаются 5 привычек, остальные на паузе, всё платное отключается.
@MainActor
final class ProExpiryTests: XCTestCase {
    private let calendar = Calendar.app
    private var today: Date { calendar.startOfDay(for: Date()) }

    private func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today)! }

    private func data(habits count: Int, pro: Bool) -> AppData {
        var data = AppData()
        data.settings.proUnlocked = pro
        data.habits = (0..<count).map { index in
            Habit(name: "Habit \(index)", schedule: HabitSchedule(startDate: day(-30)),
                  reminder: ReminderTime(hour: 23, minute: 59), createdAt: day(-30), sortOrder: index)
        }
        return data
    }

    func testFifteenHabitsAfterProEnds() {
        let store = HabitStore(inMemory: data(habits: 15, pro: true))
        store.setPro(false)

        XCTAssertEqual(store.data.habits.count, 15, "nothing is deleted")
        XCTAssertEqual(store.data.usableHabits.map(\.name), (0..<5).map { "Habit \($0)" })
        XCTAssertEqual(store.data.lockedHabits.count, 10)
        XCTAssertTrue(store.data.needsFreeChoice)
        XCTAssertFalse(store.data.canAddHabit)
        XCTAssertEqual(store.data.habits(on: today).count, 5, "Today, widgets and the watch show only 5")
        let reminded = Set(NotificationPlanner.plan(data: store.data, now: today).compactMap { $0.habit?.id })
        XCTAssertEqual(reminded, Set(store.data.usableHabits.map(\.id)))
    }

    func testLockedHabitCannotBeCheckedOffAnywhere() {
        let store = HabitStore(inMemory: data(habits: 6, pro: true))
        store.setPro(false)
        let locked = store.data.lockedHabits[0]
        store.toggleDone(locked.id, on: today)
        store.toggleDone(locked.id, on: day(-1))
        store.setStatus(.done, for: locked.id, on: today, byUser: true)
        store.markMinimum(locked.id, on: today)
        XCTAssertTrue(store.data.checkIns.isEmpty)

        var copy = store.data
        copy.tap(habitID: locked.id, day: DayKey.make(today))
        let mark = WatchMark(habitID: locked.id, day: DayKey.make(today), done: true, count: 0, at: Date())
        XCTAssertTrue(copy.applyWatchMarks([mark]).isEmpty)
        XCTAssertTrue(copy.checkIns.isEmpty)

        XCTAssertNil(store.status(locked.id, on: today))
        XCTAssertFalse(HabitEntityQuery.matching("Habit", in: store.data).contains { $0.id == locked.id })
        XCTAssertNotNil(MarkHabitDoneIntent.run(HabitEntity(locked), store: store))
        XCTAssertNil(store.status(locked.id, on: today))
    }

    func testChoiceIsKept() {
        let store = HabitStore(inMemory: data(habits: 8, pro: true))
        store.setPro(false)
        let mine = store.data.activeHabits.suffix(5).map(\.id)
        store.chooseFreeHabits(mine)
        XCTAssertEqual(store.data.usableHabits.map(\.id), mine)
        XCTAssertFalse(store.data.needsFreeChoice)
        // Ручной порядок не меняет выбор.
        store.applyManualOrder(store.data.activeHabits.map(\.id).reversed())
        XCTAssertEqual(Set(store.data.usableHabits.map(\.id)), Set(mine))
        // Место освободилось: возвращается одна из привычек на паузе.
        store.deleteHabit(mine[0])
        XCTAssertEqual(store.data.usableHabits.count, 5)
        XCTAssertEqual(store.data.lockedHabits.count, 2)
    }

    func testProBringsEverythingBackAndAsksAgainNextTime() {
        let store = HabitStore(inMemory: data(habits: 9, pro: true))
        store.setPro(false)
        store.chooseFreeHabits(store.data.activeHabits.prefix(5).map(\.id))
        store.setPro(true)
        XCTAssertTrue(store.data.lockedHabits.isEmpty)
        XCTAssertTrue(store.data.proLocks.isEmpty, "a pause within one day leaves no trace")
        XCTAssertEqual(store.data.habits(on: today).count, 9)
        store.setPro(false)
        XCTAssertTrue(store.data.needsFreeChoice)
    }

    func testStreakSurvivesThePause() {
        var data = data(habits: 6, pro: true)
        let id = data.habits[5].id
        for offset in -20 ... -11 { data.setStatus(.done, habitID: id, day: DayKey.make(day(offset))) }
        data.settings.proUnlocked = false
        data.updateProLocks(now: day(-10))
        XCTAssertTrue(data.isLocked(id))
        data.updateProLocks(now: day(-3))
        XCTAssertEqual(data.proLocks[id.uuidString]?.first?.from, day(-10), "the start does not move")
        XCTAssertEqual(Stats.habit(data.habits[5], in: data).currentStreak, 10)
        data.settings.proUnlocked = true
        data.updateProLocks()
        XCTAssertFalse(data.isLocked(id))
        XCTAssertEqual(Stats.habit(data.habits[5], in: data).currentStreak, 10)
        XCTAssertTrue(data.habits[5].isScheduled(on: today))
        XCTAssertFalse(data.habits[5].isScheduled(on: day(-1)))
    }

    func testCheckInMadeOnTheDayProEndsIsCounted() {
        var data = data(habits: 6, pro: true)
        let id = data.habits[5].id
        data.setStatus(.done, habitID: id, day: DayKey.make(today))
        data.settings.proUnlocked = false
        data.updateProLocks()
        XCTAssertTrue(data.isLocked(id))
        XCTAssertEqual(Stats.habit(data.habits[5], in: data).totalDone, 1)
        XCTAssertFalse(data.habits[5].isScheduled(on: day(1)))
    }

    func testLocksSurviveSavingAndStayOutOfFamilyRecords() throws {
        var data = data(habits: 7, pro: false)
        let group = HabitGroup(name: "Home", sortOrder: 0)
        data.groups = [group]
        data.habits[6].groupID = group.id
        let before = FamilyCloud.localRecords(groupID: group.id, data: data)
        data.updateProLocks()
        XCTAssertTrue(data.habits[6].isLocked)
        let after = FamilyCloud.localRecords(groupID: group.id, data: data)
        XCTAssertEqual(before.mapValues(\.json), after.mapValues(\.json))

        let restored = try JSONDecoder().decode(AppData.self, from: JSONEncoder().encode(data))
        XCTAssertEqual(restored.lockedHabits.map(\.id), data.lockedHabits.map(\.id))

        // Привычка заново пришла из iCloud: пауза остаётся.
        let name = FamilyCloud.habitName(data.habits[6].id)
        FamilyCloud.apply(name: name, type: FamilyCloud.RecordType.habit, json: after[name]!.json, groupID: group.id, to: &data)
        XCTAssertTrue(data.habits[6].isLocked)
    }

    func testHabitsSharedByFamilyAreNotPaused() {
        var data = data(habits: 9, pro: false)
        let group = HabitGroup(name: "Family", sortOrder: 0,
                               family: FamilyShare(zoneName: "z", ownerName: "mom", isOwner: false))
        data.groups = [group]
        for index in 5..<9 { data.habits[index].groupID = group.id }
        data.updateProLocks()
        XCTAssertTrue(data.lockedHabits.isEmpty)
    }

    func testFreeUserWithinTheLimitSeesNoChange() {
        var data = data(habits: 5, pro: false)
        XCTAssertFalse(data.updateProLocks())
        XCTAssertTrue(data.lockedHabits.isEmpty)
        XCTAssertFalse(data.needsFreeChoice)
    }

    func testProLooksAndPetAreTakenOff() {
        var data = data(habits: 1, pro: true)
        data.settings.appLock = true
        data.settings.backgroundID = "neon"
        data.wallet.ownedPets = ["fox"]
        data.wallet.pet = PetState(species: "dragon", name: "Smaug", adoptedAt: day(-20), names: ["dragon": "Smaug", "fox": "Rusty"])
        let store = HabitStore(inMemory: data)
        XCTAssertTrue(store.hasProLeftovers)
        store.setPro(false)
        XCTAssertFalse(store.hasProLeftovers)
        XCTAssertEqual(store.data.settings.backgroundID, Rewards.backgrounds[0].id)
        XCTAssertEqual(store.data.wallet.pet?.species, "fox")
        XCTAssertEqual(store.data.wallet.pet?.name, "Rusty")
        XCTAssertEqual(store.data.wallet.pet?.names["dragon"], "Smaug", "the dragon's name waits for Pro")
    }

    func testImportedFileDoesNotTurnProOn() {
        let store = HabitStore(inMemory: data(habits: 2, pro: false))
        store.replaceAll(with: data(habits: 12, pro: true))
        XCTAssertFalse(store.data.isPro)
        XCTAssertEqual(store.data.usableHabits.count, 5)
    }
}

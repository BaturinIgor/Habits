import XCTest
@testable import Habits

final class TodayCardsTests: XCTestCase {
    func testNoCardsNothingAboveTheList() {
        XCTAssertEqual(TodayCards.layout([]), TodayCards.Layout(top: nil, below: []))
    }

    func testOneCardGoesOnTop() {
        XCTAssertEqual(TodayCards.layout([.offer]), TodayCards.Layout(top: .offer, below: []))
    }

    func testBusyDayKeepsOnlyTheMostImportantCardAboveTheList() {
        let all = Set(TodayCard.allCases)
        let layout = TodayCards.layout(all)
        XCTAssertEqual(layout.top, .firstDay)
        XCTAssertEqual(layout.below, [.proEnded, .streakRepair, .recap, .challenge, .offer])
    }

    func testBrokenStreakBeatsRecapChallengeAndOffer() {
        let layout = TodayCards.layout([.offer, .challenge, .recap, .streakRepair])
        XCTAssertEqual(layout.top, .streakRepair)
        XCTAssertEqual(layout.below, [.recap, .challenge, .offer])
    }

    func testOfferIsTheLastToBeShown() {
        let layout = TodayCards.layout([.offer, .challenge])
        XCTAssertEqual(layout.top, .challenge)
        XCTAssertEqual(layout.below, [.offer])
    }

    func testNoCardIsLostOrDuplicated() {
        for mask in 0..<(1 << TodayCard.allCases.count) {
            let cards = Set(TodayCard.allCases.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element))
            for large in [false, true] {
                let layout = TodayCards.layout(cards, large: large)
                let shown = (layout.top.map { [$0] } ?? []) + layout.below
                XCTAssertEqual(Set(shown), cards)
                XCTAssertEqual(shown.count, cards.count)
                XCTAssertLessThanOrEqual(layout.top == nil ? 0 : 1, 1)
            }
        }
    }

    func testLargeTextKeepsOnlyFirstDayAbove() {
        XCTAssertEqual(TodayCards.layout([.streakRepair, .offer], large: true).top, nil)
        XCTAssertEqual(TodayCards.layout([.streakRepair, .offer], large: true).below, [.streakRepair, .offer])
        XCTAssertEqual(TodayCards.layout([.firstDay, .offer], large: true).top, .firstDay)
    }
}

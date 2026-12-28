import Foundation

/// Карточки «Сегодня» (1.9): всё, что не сама привычка и не прогресс дня.
enum TodayCard: Hashable, CaseIterable {
    /// Подсказка первого дня после онбординга.
    case firstDay
    /// Pro закончился: выбрать 5 привычек, которые останутся активными.
    case proEnded
    /// Вернуть серию, прерванную вчера: действует только сегодня.
    case streakRepair
    /// Итоги недели, месяца, года.
    case recap
    /// Челлендж «21 день в январе».
    case challenge
    /// Новогоднее предложение Pro.
    case offer
}

/// Какая карточка стоит над списком привычек, а какие уходят под него.
///
/// До 1.9 на «Сегодня» могли одновременно стоять акция, челлендж, итоги, восстановление серии,
/// питомец и подсказки: список привычек, ради которого экран открывают, уезжал за нижний край.
/// Теперь над списком одна карточка, самая важная. Остальные никуда не деваются, они идут под списком.
enum TodayCards {
    /// От самой важной к менее важной. Подсказка первого дня и серия, которая сгорит сегодня,
    /// не ждут, итоги и челлендж могут подождать, акция последняя.
    static let priority: [TodayCard] = [.firstDay, .proEnded, .streakRepair, .recap, .challenge, .offer]

    struct Layout: Equatable {
        /// Единственная карточка над списком привычек.
        var top: TodayCard?
        /// Остальные, под списком, в порядке важности.
        var below: [TodayCard]
    }

    /// - Parameter large: крупный шрифт (Accessibility): одна карточка там занимает пол-экрана,
    ///   поэтому над списком остаётся только подсказка первого дня.
    static func layout(_ candidates: Set<TodayCard>, large: Bool = false) -> Layout {
        let ordered = priority.filter(candidates.contains)
        guard let first = ordered.first else { return Layout(top: nil, below: []) }
        if large && first != .firstDay {
            return Layout(top: nil, below: ordered)
        }
        return Layout(top: first, below: Array(ordered.dropFirst()))
    }
}

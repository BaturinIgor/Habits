import Foundation
import Observation

/// Ссылка, по которой открыли приложение: её принимает SceneDelegate, а экран показывает RootView.
@MainActor @Observable
final class DeepLink {
    static let shared = DeepLink()
    var challenge = false
    /// zenhab://words из виджета «Слово дня»: открыть занятие по словам.
    var words = false

    func open(_ urls: [URL]) {
        if urls.contains(where: NewYearChallenge.opens) { challenge = true }
        if urls.contains(where: WordOfDay.opens) { words = true }
    }
}

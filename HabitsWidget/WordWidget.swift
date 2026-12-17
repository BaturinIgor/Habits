import SwiftUI
import WidgetKit

struct WordEntry: TimelineEntry {
    let date: Date
    var problem: WidgetProblem?
    /// Слово на изучаемом языке, его перевод на язык интерфейса и название языка.
    var word: String?
    var translation: String?
    var language: String?
    var category: String?

    static let sample = WordEntry(date: Date(), word: "Gracias", translation: "Thank you", language: "es", category: "Basics")
}

struct WordProvider: TimelineProvider {
    func placeholder(in context: Context) -> WordEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (WordEntry) -> Void) {
        completion(context.isPreview ? .sample : Self.entry(at: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WordEntry>) -> Void) {
        let now = Date()
        let first = Self.entry(at: now)
        if first.problem != nil {
            completion(Timeline(entries: [first], policy: .after(now.addingTimeInterval(15 * 60))))
            return
        }
        // Слово меняется в полночь: записи на сегодня и завтра.
        let calendar = Calendar.app
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86400)
        completion(Timeline(entries: [first, Self.entry(at: tomorrow)], policy: .atEnd))
    }

    static func entry(at date: Date) -> WordEntry {
        let (data, problem) = HabitsProvider.load()
        var entry = WordEntry(date: date, problem: problem)
        guard problem == nil,
              let habit = WordOfDay.habit(in: data),
              let language = habit.wordsLanguage,
              let word = WordOfDay.word(for: habit, on: date) else { return entry }
        entry.word = word.text(language)
        entry.translation = word.text(WordLanguage.interface)
        entry.language = language
        entry.category = word.category
        return entry
    }
}

struct WordWidget: Widget {
    let kind = "WordWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WordProvider()) { entry in
            Group {
                if let problem = entry.problem {
                    WidgetProblemView(problem: problem)
                } else {
                    WordWidgetView(entry: entry)
                }
            }
            .widgetURL(WordOfDay.url)
            .containerBackground(for: .widget) {
                LinearGradient(colors: [Color.indigo.opacity(0.20), Color.teal.opacity(0.14)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .configurationDisplayName("Word of the day")
        .description("A new word every day on your Home Screen.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct WordWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WordEntry

    var body: some View {
        if let word = entry.word, let translation = entry.translation, let language = entry.language {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: "character.book.closed.fill")
                    Text(WordLanguage.name(language))
                        .lineLimit(1)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(word)
                    .font(.system(size: family == .systemSmall ? 26 : 34, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.5)
                    .lineLimit(2)
                Text(translation)
                    .font(family == .systemSmall ? .subheadline : .title3)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        } else {
            VStack(spacing: 6) {
                Image(systemName: "character.book.closed.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(.indigo)
                Text("Learn words").font(.subheadline.weight(.semibold))
                Text("Add a language habit in the app.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

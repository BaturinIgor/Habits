import SwiftUI
import UserNotifications

private let frost = LinearGradient(
    colors: [Color(red: 0.25, green: 0.45, blue: 0.95), Color(red: 0.35, green: 0.75, blue: 0.95)],
    startPoint: .topLeading, endPoint: .bottomTrailing
)

/// Карточка челленджа на «Сегодня» (1.7.4).
struct NewYearChallengeCard: View {
    let state: NewYearChallenge.State
    var onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 14) {
                Image(systemName: state.isComplete ? "trophy.fill" : "snowflake")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(frost))
                VStack(alignment: .leading, spacing: 5) {
                    WordWrapText(String(localized: "New Year challenge"))
                        .font(.headline)
                    if state.phase == .upcoming {
                        Text("Starts on \(NewYearChallenge.startText)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(state.isComplete ? String(localized: "Challenge complete!")
                             : String(localized: "Days: \(state.count) of \(state.target.days)"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        ProgressView(value: Double(min(state.count, state.target.days)), total: Double(state.target.days))
                            .tint(Color(red: 0.3, green: 0.6, blue: 0.95))
                            .accessibilityHidden(true)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .foregroundStyle(Color.primary)
            .card(padding: 14, cornerRadius: 22)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("challenge.card")
    }
}

/// Экран челленджа: прогресс из 21 снежинки, правила и награда.
struct NewYearChallengeView: View {
    @Environment(HabitStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var showingPet = false
    @State private var notificationsDenied = false

    var body: some View {
        let state = NewYearChallenge.state(store.data)
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    header(state)
                    if state.phase != .upcoming { grid(state) }
                    rules(state)
                    reward(state)
                    if state.phase != .ended && !state.isComplete { remindersToggle }
                    if state.isComplete { shareButton }
                }
                .padding(20)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                button(state)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .background(.bar)
            }
            .background(AppBackground())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close")
                }
            }
        }
        .sheet(isPresented: $showingPet) { PetView() }
        .analyticsScreen(.challenge)
    }

    private func header(_ state: NewYearChallenge.State) -> some View {
        VStack(spacing: 10) {
            // Награда сразу видна: пингвин радуется, когда челлендж пройден.
            if let style = PetStyle.style(for: NewYearChallenge.petID) {
                PetArtView(style: style, stage: 2, mood: .happy, size: 150)
                    .accessibilityHidden(true)
            }
            Text("New Year challenge")
                .font(.largeTitle.weight(.bold))
                .multilineTextAlignment(.center)
            Text(status(state))
                .font(.title3.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .multilineTextAlignment(.center)
        }
    }

    private func status(_ state: NewYearChallenge.State) -> String {
        if state.isComplete { return String(localized: "Challenge complete!") }
        switch state.phase {
        case .upcoming: return String(localized: "Starts on \(NewYearChallenge.startText)")
        case .active: return String(localized: "Days: \(state.count) of \(state.target.days)")
        case .ended: return String(localized: "The challenge is over.")
        }
    }

    private func grid(_ state: NewYearChallenge.State) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 7), spacing: 10) {
            ForEach(0..<NewYearChallenge.goal, id: \.self) { index in
                let done = index < state.count
                Image(systemName: index == NewYearChallenge.goal - 1 ? "trophy.fill" : "snowflake")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(done ? AnyShapeStyle(.white) : AnyShapeStyle(.tertiary))
                    .frame(maxWidth: .infinity)
                    .aspectRatio(1, contentMode: .fit)
                    .background(Circle().fill(done ? AnyShapeStyle(frost) : AnyShapeStyle(Color.secondary.opacity(0.12))))
            }
        }
        .card(padding: 18, cornerRadius: 24)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Days: \(state.count) of \(NewYearChallenge.goal)"))
    }

    private func rules(_ state: NewYearChallenge.State) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            row("checkmark.circle.fill", String(localized: "Check off at least one habit on any 21 days in January."))
            row("heart.fill", String(localized: "You have the whole month, so a missed day is fine."))
            if state.phase == .active && state.target != .penguin {
                row("flag.fill", String(localized: "This January you can still reach the reward for \(state.target.days) days."))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 18, cornerRadius: 24)
    }

    private var remindersToggle: some View {
        Toggle(isOn: store.settingBinding(\.challengeReminders)) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Challenge reminders")
                Text(notificationsDenied || !store.data.settings.remindersEnabled
                     ? String(localized: "Notifications are off, so reminders won't arrive. Turn them on in Settings.")
                     : String(localized: "No more than three in January."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .card(padding: 18, cornerRadius: 24)
        .task(id: store.data.settings.challengeReminders) {
            if store.data.settings.challengeReminders && !TestMode.isUITest {
                await NotificationPlanner.requestAuthorizationIfNeeded()
            }
            notificationsDenied = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
        }
    }

    private var shareButton: some View {
        Button {
            ChallengeShareCard.share()
        } label: {
            Label("Share", systemImage: "square.and.arrow.up")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .glassButtonStyle(prominent: false)
        .accessibilityIdentifier("challenge.share")
    }

    private func reward(_ state: NewYearChallenge.State) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your rewards").font(.headline)
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
            layout {
                // По порядку получения: фон, снеговик, пингвин.
                rewardTile {
                    BackgroundSwatch(reward: Rewards.background(NewYearChallenge.backgroundID)).frame(width: 56, height: 72)
                } label: { Text("7 days") + Text(verbatim: "\n") + Text("Winter background") }
                rewardTile {
                    Text(verbatim: "⛄️").font(.system(size: 52)).frame(height: 72)
                } label: { Text("14 days") + Text(verbatim: "\n") + Text("Snowman avatar") }
                rewardTile {
                    if let style = PetStyle.style(for: NewYearChallenge.petID) {
                        PetArtView(style: style, stage: 0, mood: .happy, size: 72, motion: .none)
                    }
                } label: { Text("21 days") + Text(verbatim: "\n") + Text("Penguin for your pet") }
            }
            Text("Each step also gives \(Sparks.achievementBonus) sparks.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 18, cornerRadius: 24)
    }

    private func rewardTile<Art: View>(@ViewBuilder art: () -> Art, label: () -> Text) -> some View {
        VStack(spacing: 8) {
            art().accessibilityHidden(true)
            label()
                .font(.caption.weight(.medium))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .accessibilityElement(children: .combine)
    }

    private func row(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: icon).foregroundStyle(Color.accentColor).accessibilityHidden(true)
            Text(text).font(.subheadline)
        }
    }

    @ViewBuilder
    private func button(_ state: NewYearChallenge.State) -> some View {
        let species = Pets.species(NewYearChallenge.petID)
        let canMeet = state.isComplete && store.data.wallet.pet?.species != species.id && Pets.isOwned(species, data: store.data)
        Button {
            if canMeet {
                // Без питомца его предложит завести сам экран питомца: пингвин там уже в списке.
                if store.data.wallet.pet != nil { store.setPetSpecies(species) }
                showingPet = true
            } else {
                dismiss()
            }
        } label: {
            Text(canMeet ? String(localized: "Meet the penguin") : String(localized: "Done"))
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .glassButtonStyle(prominent: true)
        .accessibilityIdentifier("challenge.button")
    }
}

extension NewYearChallenge {
    /// «1 января».
    static var startText: String {
        interval().map { Fmt.dayMonthNoYear($0.start) } ?? ""
    }
}

/// Картинка «21 день пройден!» с пингвином и QR-кодом на App Store.
struct ChallengeShareCard: View {
    var body: some View {
        VStack(spacing: 16) {
            if let style = PetStyle.style(for: NewYearChallenge.petID) {
                PetArtView(style: style, stage: 2, mood: .happy, size: 200, motion: .none)
            }
            Text("21 days done!")
                .font(.largeTitle.weight(.heavy))
                .multilineTextAlignment(.center)
            Text("New Year challenge")
                .font(.headline)
                .opacity(0.85)
            ShareCardFooter(campaign: .challenge)
        }
        .foregroundStyle(.white)
        .padding(RecapCard.padding)
        .frame(width: 360)
        .background(frost)
    }

    @MainActor
    static func share() {
        let renderer = ImageRenderer(content: ChallengeShareCard()
            .environment(\.colorScheme, .light)
            .dynamicTypeSize(.large))
        renderer.scale = 3
        guard let png = renderer.uiImage?.pngData() else { return }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ZenHab-challenge.png")
        guard (try? png.write(to: file, options: .atomic)) != nil else { return }
        ShareSheet.present(image: file, campaign: .challenge)
    }
}

/// Лёгкий снег на «Сегодня»: около пяти секунд при входе, в январе. С «Уменьшением движения» его нет.
struct SnowOverlay: View {
    private static let duration: TimeInterval = 5

    private struct Flake {
        let x = Double.random(in: 0...1)
        let delay = Double.random(in: 0...1.5)
        let speed = Double.random(in: 0.22...0.38)
        let size = Double.random(in: 3...7)
        let sway = Double.random(in: 4...14)
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var flakes = (0..<45).map { _ in Flake() }
    @State private var start: Date?

    var body: some View {
        Group {
            if let start, !reduceMotion {
                TimelineView(.animation) { context in
                    Canvas { canvas, size in
                        let time = context.date.timeIntervalSince(start)
                        canvas.opacity = max(0, min(1, Self.duration - time))
                        for flake in flakes where time > flake.delay {
                            let y = (time - flake.delay) * flake.speed * size.height
                            let x = flake.x * size.width + sin(time * 2 + flake.delay * 5) * flake.sway
                            canvas.fill(Path(ellipseIn: CGRect(x: x, y: y - flake.size, width: flake.size, height: flake.size)),
                                        with: .color(Color(red: 0.6, green: 0.78, blue: 1)))
                        }
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .ignoresSafeArea()
        .task {
            guard !reduceMotion, !TestMode.isUITest, NewYearChallenge.state(HabitStore.shared.data).phase == .active else { return }
            start = Date()
            try? await Task.sleep(for: .seconds(Self.duration))
            start = nil
        }
    }
}

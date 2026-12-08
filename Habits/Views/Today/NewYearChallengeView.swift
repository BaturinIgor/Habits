import SwiftUI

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
                             : String(localized: "Days: \(state.count) of \(NewYearChallenge.goal)"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        ProgressView(value: Double(state.count), total: Double(NewYearChallenge.goal))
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

    var body: some View {
        let state = NewYearChallenge.state(store.data)
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    header(state)
                    if state.phase != .upcoming { grid(state) }
                    rules
                    reward(state)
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
                PetArtView(style: style, stage: 1, mood: .happy, size: 150)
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
        case .active: return String(localized: "Days: \(state.count) of \(NewYearChallenge.goal)")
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

    private var rules: some View {
        VStack(alignment: .leading, spacing: 14) {
            row("checkmark.circle.fill", String(localized: "Check off at least one habit on any 21 days in January."))
            row("heart.fill", String(localized: "You have the whole month, so a missed day is fine."))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 18, cornerRadius: 24)
    }

    private func reward(_ state: NewYearChallenge.State) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your reward").font(.headline)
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

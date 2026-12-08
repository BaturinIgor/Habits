import SwiftUI

/// Карточка питомца для профиля и главного экрана.
struct PetCard: View {
    @Environment(HabitStore.self) private var store
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                if let pet = store.data.wallet.pet {
                    let xp = Pets.xp(pet, data: store.data)
                    let stage = Pets.stage(pet, data: store.data)
                    let mood = Pets.mood(pet, data: store.data, now: Pets.moodClock)
                    PetAvatar(pet: pet, stage: stage, mood: mood, size: 64, reaction: store.petCheers)
                    VStack(alignment: .leading, spacing: 3) {
                        // Имя, стадию и настроение VoiceOver уже прочитал в подписи аватара.
                        Group {
                            Text(pet.name).font(.headline)
                            Text("\(stage.title) · \(mood.title)")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityHidden(true)
                        if let next = stage.next {
                            ProgressView(value: Double(min(max(0, xp - stage.threshold), next.threshold - stage.threshold)),
                                         total: Double(next.threshold - stage.threshold))
                                .tint(.orange)
                        }
                    }
                } else {
                    Text(verbatim: "🥚")
                        .font(.system(size: 44))
                        .frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Get a pet").font(.headline)
                        Text("It grows with every habit you check off.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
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
        .buttonStyle(PressableStyle())
    }
}

/// Экран питомца: рост, настроение, кормление и выбор вида.
struct PetView: View {
    @Environment(HabitStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var selectedSpecies = "cat"
    @State private var name = ""
    @State private var renaming = false
    @State private var renameText = ""
    @State private var phrase: Int?
    @State private var hearts = 0
    @State private var showingPaywall = false
    @State private var purchase: SparkPurchase?
    @State private var showingChallenge = false
    /// Шит «Как назовёшь?» после перехода на вид, который ещё не называли.
    @State private var naming = false
    /// Для макетов: сразу прокрутить к выбору вида.
    var scrollToSpecies = false

    @Environment(\.dynamicTypeSize) private var typeSize
    /// При крупном шрифте плитки шире (по две в ряд), иначе названия видов обрезаются.
    private var grid: [GridItem] {
        [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 150 : 76), spacing: 12)]
    }

    var body: some View {
        analyticsBody.analyticsScreen(.pet)
    }

    @ViewBuilder private var analyticsBody: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 22) {
                        if let pet = store.data.wallet.pet {
                            petSection(pet)
                        } else {
                            adoptSection
                        }
                    }
                    .padding(16)
                    .padding(.bottom, 24)
                }
                .onAppear {
                    if scrollToSpecies { proxy.scrollTo("species", anchor: .bottom) }
                }
            }
            .background(AppBackground())
            .navigationTitle(store.data.wallet.pet?.name ?? String(localized: "Pet"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
                ToolbarItem(placement: .topBarLeading) {
                    SparkBadge(amount: store.economy.balance)
                        .padding(.horizontal, 8)
                        .accessibilityLabel("Sparks")
                }
            }
            .sheet(isPresented: $showingPaywall) { PaywallView(highlight: .pets, source: .pet) }
            .designAlert("petRename", $renaming)
            .alert("Rename", isPresented: $renaming) {
                TextField("Pet name", text: $renameText)
                Button("Save") { store.renamePet(renameText) }
                Button("Cancel", role: .cancel) {}
            }
            .sparkPurchaseAlert($purchase)
            .sheet(isPresented: $showingChallenge) { NewYearChallengeView() }
            .designAlert("petNaming", $naming)
            .sheet(isPresented: $naming) { PetNamingSheet() }
        }
    }

    // MARK: Есть питомец

    @ViewBuilder
    private func petSection(_ pet: PetState) -> some View {
        let xp = Pets.xp(pet, data: store.data)
        let stage = Pets.stage(pet, data: store.data)
        let mood = Pets.mood(pet, data: store.data, now: Pets.moodClock)

        VStack(spacing: 10) {
            ZStack(alignment: .top) {
                PetAvatar(pet: pet, stage: stage, mood: mood, size: 200, reaction: hearts)
                    .id("\(pet.species)-\(stage.rawValue)")
                    .onTapGesture { pat() }
                    .sensoryFeedback(.impact(weight: .light), trigger: hearts)
                HeartsBurst(trigger: hearts)
                if let phrase {
                    Text(Pets.phrases[phrase])
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(Capsule().fill(.background).shadow(color: .black.opacity(0.12), radius: 4, y: 2))
                        .offset(y: -18)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            Button {
                renameText = pet.name
                renaming = true
            } label: {
                HStack(spacing: 6) {
                    Text(pet.name).font(.title2.weight(.bold))
                    Image(systemName: "pencil").font(.footnote).foregroundStyle(.secondary)
                }
                .foregroundStyle(Color.primary)
            }
            Text("\(stage.title) · \(mood.title)")
                .foregroundStyle(.secondary)
            if let next = stage.next {
                VStack(spacing: 4) {
                    ProgressView(value: Double(min(max(0, xp - stage.threshold), next.threshold - stage.threshold)),
                                 total: Double(next.threshold - stage.threshold))
                        .tint(.orange)
                        .frame(maxWidth: 240)
                    Text("\(max(1, next.threshold - xp)) more to \(next.title)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Text("Your pet grows with every habit you check off and gets sad when you disappear for a few days.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
        }

        Button {
            if store.feedsToday >= Sparks.feedsPerDay { return }
            // Кормление без подтверждения; окно появится, только если искр не хватает.
            if store.economy.balance >= Sparks.feedPrice {
                withAnimation(.snappy) { if store.feedPet() { hearts += 1 } }
            } else {
                purchase = SparkPurchase(title: String(localized: "Feeding"), price: Sparks.feedPrice) {}
            }
        } label: {
            HStack {
                Text(verbatim: "🍓")
                Text(store.feedsToday >= Sparks.feedsPerDay ? String(localized: "Full for today") : String(localized: "Feed"))
                Spacer()
                if store.feedsToday < Sparks.feedsPerDay {
                    SparkBadge(amount: Sparks.feedPrice)
                }
            }
            .font(.headline)
            .padding(.vertical, 6)
            .padding(.horizontal, 4)
        }
        .glassButtonStyle(prominent: true)
        .disabled(store.feedsToday >= Sparks.feedsPerDay)

        perksSection(current: stage, name: pet.name)

        speciesGrid(current: pet.species)
    }

    private func pat() {
        hearts += 1
        withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) {
            phrase = Pets.phrases.indices.randomElement()
        }
        let shown = phrase
        Task {
            try? await Task.sleep(for: .seconds(2.2))
            if phrase == shown {
                withAnimation { phrase = nil }
            }
        }
    }

    /// Что питомец даёт на каждой стадии: ради этого его стоит кормить и растить.
    private func perksSection(current: PetStage, name: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What \(name) gives you").font(.title3.weight(.bold))
            VStack(spacing: 0) {
                ForEach(PetStage.allCases.filter { $0 != .egg }, id: \.self) { stage in
                    let reached = stage <= current
                    HStack(spacing: 12) {
                        Image(systemName: reached ? "checkmark.circle.fill" : "lock.fill")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(reached ? Color.orange : Color.secondary)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(stage.title).font(.subheadline.weight(.semibold))
                                if stage == current {
                                    Text("Now")
                                        .font(.caption2.weight(.bold))
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(Capsule().fill(Color.orange.opacity(0.2)))
                                        .foregroundStyle(.orange)
                                }
                            }
                            Text(stage.perks)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        if !reached {
                            Text("\(stage.threshold) XP")
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 10)
                    .opacity(reached ? 1 : 0.6)
                    if stage != PetStage.allCases.last {
                        Divider().padding(.leading, 36)
                    }
                }
            }
            .padding(.horizontal, 14)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.opacity(0.7)))
            Text("Active day: at least one habit checked off on time. Feeding gives \(Sparks.feedXP) XP, so your pet grows faster.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func speciesGrid(current: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Species").font(.title3.weight(.bold))
            LazyVGrid(columns: grid, spacing: 12) {
                ForEach(listedSpecies) { species in
                    speciesTile(species, selected: species.id == current) {
                        guard species.id != current else { return }
                        if species.achievement != nil && !Pets.isOwned(species, data: store.data) {
                            showingChallenge = true
                        } else if species.needsPro && !store.data.isPro {
                            showingPaywall = true
                        } else if !Pets.isOwned(species, data: store.data), let price = species.price {
                            purchase = SparkPurchase(title: String(localized: species.title), price: price) {
                                switchSpecies(species)
                            }
                        } else {
                            withAnimation(.snappy) { switchSpecies(species) }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .id("species")
    }

    /// Вид за достижение челленджа вне января видят только те, кто его получил.
    private var listedSpecies: [PetSpecies] {
        Pets.all.filter { $0.achievement == nil || Pets.isOwned($0, data: store.data) || NewYearChallenge.isCardShown() }
    }

    /// Сменить вид; если этот вид ещё не называли, спросить имя.
    private func switchSpecies(_ species: PetSpecies) {
        guard store.setPetSpecies(species) else { return }
        if store.data.wallet.pet?.isNamed == false { naming = true }
    }

    private func speciesTile(_ species: PetSpecies, selected: Bool, showsName: Bool = true, action: @escaping () -> Void) -> some View {
        let owned = Pets.isOwned(species, data: store.data)
        // Имя под видом, который уже называли: видно, кто из питомцев кем был.
        let petName = showsName ? store.data.wallet.pet?.names[species.id] : nil
        return Button(action: action) {
            VStack(spacing: 4) {
                if let style = PetStyle.style(for: species.id) {
                    // У малыша верх рисунка пустой: показываем нижнюю часть квадрата.
                    PetArtView(style: style, stage: 0, mood: .happy, size: 64, motion: .none)
                        .frame(height: 44, alignment: .bottom)
                        .clipped()
                        .accessibilityHidden(true)
                } else {
                    Text(species.baby).font(.system(size: 38))
                }
                Text(species.title).font(.caption.weight(.medium))
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.8)
                if owned, let petName {
                    Text(petName)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 4)
                }
                if !owned {
                    if species.achievement != nil {
                        Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.secondary)
                            .accessibilityLabel(Text("New Year challenge"))
                    } else if species.needsPro {
                        ProBadge().scaleEffect(0.8)
                    } else if let price = species.price {
                        SparkBadge(amount: price, font: .caption2.weight(.bold))
                    }
                }
            }
            .foregroundStyle(Color.primary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            // Плитки в ряду одной высоты, даже если под одной есть имя питомца.
            .frame(maxHeight: .infinity, alignment: .top)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.opacity(0.7)))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 3)
            }
            .opacity(owned ? 1 : 0.75)
        }
        .buttonStyle(PressableStyle())
    }

    // MARK: Нет питомца

    private var adoptSection: some View {
        VStack(spacing: 18) {
            Text(verbatim: "🥚")
                .font(.system(size: 110))
                .padding(.top, 10)
            Text("Adopt a pet")
                .font(.title.weight(.bold))
            Text("It hatches from an egg and grows with every habit you check off. Feed it with sparks and don't leave it alone for long.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            LazyVGrid(columns: grid, spacing: 12) {
                ForEach(Pets.all.filter { Pets.isOwned($0, data: store.data) }) { species in
                    speciesTile(species, selected: species.id == selectedSpecies, showsName: false) {
                        selectedSpecies = species.id
                    }
                }
            }
            TextField("Pet name", text: $name)
                .textFieldStyle(.roundedBorder)
                .submitLabel(.done)
            Button {
                withAnimation(.snappy) { store.adoptPet(species: selectedSpecies, name: name) }
            } label: {
                Text("Adopt")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .glassButtonStyle(prominent: true)
            Text("More species are available for sparks and with Pro.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

/// Шит «Как назовёшь?»: у каждого вида своё имя, опыт и стадия общие.
struct PetNamingSheet: View {
    @Environment(HabitStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        // При крупном шрифте окно не влезает в половину экрана: прокрутка и сразу полная высота.
        ScrollView {
            content
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        // Непрозрачный фон: сквозь стеклянный шит просвечивала кнопка «Покормить».
        .presentationBackground { AppBackground() }
        .interactiveDismissDisabled()
        .onAppear { text = store.data.wallet.pet?.name ?? "" }
    }

    private var content: some View {
        VStack(spacing: 16) {
            if let pet = store.data.wallet.pet {
                PetAvatar(pet: pet, stage: Pets.stage(pet, data: store.data), mood: .happy, size: 120, reaction: 0)
                    .padding(.top, 8)
            }
            VStack(spacing: 6) {
                Text("What will you call them?")
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Each pet keeps its own name. Growth and mood stay shared.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            TextField("Pet name", text: $text)
                .textFieldStyle(.roundedBorder)
                .submitLabel(.done)
                .focused($focused)
                .onSubmit(save)
            Button(action: save) {
                Text("Done")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .glassButtonStyle(prominent: true)
            Button("Skip") {
                store.confirmPetName(nil)
                dismiss()
            }
            .foregroundStyle(.secondary)
        }
        .padding(20)
    }

    private func save() {
        store.confirmPetName(text)
        dismiss()
    }
}

/// Сердечки, которые взлетают при поглаживании и кормлении.
struct HeartsBurst: View {
    let trigger: Int
    @State private var items: [UUID] = []

    var body: some View {
        ZStack {
            ForEach(items, id: \.self) { id in
                FloatingHeart(seed: id.hashValue)
            }
        }
        .allowsHitTesting(false)
        .onChange(of: trigger) { _, _ in
            let id = UUID()
            items.append(id)
            Task {
                try? await Task.sleep(for: .seconds(1.3))
                items.removeAll { $0 == id }
            }
        }
    }
}

private struct FloatingHeart: View {
    let seed: Int
    @State private var up = false

    var body: some View {
        let dx = CGFloat(seed % 80) - 40
        Text(verbatim: "❤️")
            .font(.title2)
            .offset(x: up ? dx : 0, y: up ? -50 : 60)
            .opacity(up ? 0 : 1)
            .scaleEffect(up ? 1.3 : 0.6)
            .onAppear {
                withAnimation(.easeOut(duration: 1.2)) { up = true }
            }
    }
}

extension Pets {
    /// Время для настроения питомца. На скриншотах App Store (-design-store) всегда полдень:
    /// ночью питомец спит, и кадры одного набора, снятые в разное время, были бы разными.
    static var moodClock: Date {
        guard TestMode.has("-design-store") else { return Date() }
        return Calendar.app.date(bySettingHour: 12, minute: 0, second: 0, of: Date()) ?? Date()
    }
}

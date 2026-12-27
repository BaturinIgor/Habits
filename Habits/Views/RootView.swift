import StoreKit
import SwiftUI

enum AppTab: Hashable {
    case today
    case habits
    case stats
    case settings
}

struct RootView: View {
    @Environment(HabitStore.self) private var store
    @Environment(\.requestReview) private var requestReview
    @State private var selection: AppTab = .today
    @State private var banner: (achievement: Achievement, more: Int)?
    @State private var hideTask: Task<Void, Never>?
    @State private var lastBalance: Int?
    @State private var sparkGain: (id: Int, amount: Int)?
    @State private var showingWhatsNew = false
    @State private var showingNewHabit = false
    @State private var showingLimit = false
    /// Новая стадия питомца или достижение в этой сессии. Флаг живёт до конца сессии: задача ниже перезапускается
    /// при каждой правке данных (отметка «просмотрено» тоже правка), и без флага повод терялся бы до просьбы.
    @State private var happyMomentPending = false

    private var onboardingBinding: Binding<Bool> {
        Binding(get: { OnboardingPlan.shouldShowOnboarding(store.data.settings) },
                set: { if !$0 { store.updateSettings { $0.onboardingDone = true } } })
    }

    /// Экран челленджа: из карточки или по ссылке события App Store. До конца онбординга не открываем.
    private var challengeBinding: Binding<Bool> {
        Binding(get: { DeepLink.shared.challenge && !onboardingBinding.wrappedValue },
                set: { DeepLink.shared.challenge = $0 })
    }

    var body: some View {
        TabView(selection: $selection) {
            TodayView()
                .tabItem { Label("Today", systemImage: "checkmark.circle.fill") }
                .tag(AppTab.today)
            HabitsListView()
                .tabItem { Label("Habits", systemImage: "square.stack.fill") }
                .tag(AppTab.habits)
            StatsView()
                .tabItem { Label("Statistics", systemImage: "chart.bar.fill") }
                .tag(AppTab.stats)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                .tag(AppTab.settings)
        }
        .minimizeTabBarOnScroll()
        .overlay(alignment: .top) {
            if let banner {
                AchievementBanner(achievement: banner.achievement, more: banner.more)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onTapGesture { withAnimation { self.banner = nil } }
            }
        }
        .overlay(alignment: .bottom) {
            if let gain = sparkGain {
                HStack(spacing: 4) {
                    Text(verbatim: "+")
                    SparkBadge(amount: gain.amount, font: .headline)
                }
                .font(.headline)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .glassBackground(in: Capsule())
                .padding(.bottom, 96)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .id(gain.id)
                .allowsHitTesting(false)
            }
        }
        .sensoryFeedback(.success, trigger: banner?.achievement.id)
        #if DEBUG
        .overlay(alignment: .topLeading) {
            if TestMode.isUITest { HangReport() }
        }
        .modifier(DesignGalleryPresenter(selection: $selection))
        #endif
        .fullScreenCover(isPresented: onboardingBinding) {
            OnboardingView()
        }
        .sheet(isPresented: $showingWhatsNew, onDismiss: {
            store.updateSettings { $0.whatsNewSeen = WhatsNewView.version }
        }) {
            WhatsNewView {
                showingWhatsNew = false
                // Окно новой привычки открываем после закрытия этого.
                Task {
                    try? await Task.sleep(for: .milliseconds(450))
                    if store.data.canAddHabit { showingNewHabit = true } else { showingLimit = true }
                }
            }
        }
        .sheet(isPresented: $showingNewHabit) {
            HabitEditorView(habit: nil)
        }
        .sheet(isPresented: $showingLimit) {
            PaywallView(highlight: .unlimited, source: .limit)
        }
        .onChange(of: DeepLink.shared.words) { _, requested in
            if requested { selection = .today }
        }
        .sheet(isPresented: challengeBinding) {
            NewYearChallengeView()
        }
        .task {
            // Тем, кто обновился, один раз показываем новые возможности.
            let settings = store.data.settings
            if settings.onboardingDone && settings.whatsNewSeen != WhatsNewView.version && !DeepLink.shared.challenge {
                try? await Task.sleep(for: .seconds(1))
                showingWhatsNew = true
            }
        }
        .task(id: store.revision) {
            if checkAchievements() == 1 { happyMomentPending = true }
            store.claimProGift()
            if store.syncPetStage() != nil { happyMomentPending = true }
            store.syncEarnedSnapshot()
            showSparkGain()
            if store.data.settings.onboardingDone {
                if await RatingPrompt.maybeAsk(data: store.data, happyMoment: happyMomentPending,
                                               requestReview: requestReview) {
                    happyMomentPending = false
                }
            }
        }
    }

    /// Всплывающее "+N искр", когда баланс вырос.
    private func showSparkGain() {
        let balance = store.economy.balance
        defer { lastBalance = balance }
        guard let last = lastBalance, balance > last, store.data.settings.onboardingDone else { return }
        let id = (sparkGain?.id ?? 0) + 1
        withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) {
            sparkGain = (id, balance - last)
        }
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            if sparkGain?.id == id {
                withAnimation { sparkGain = nil }
            }
        }
    }

    /// Показывает баннер, если появились новые ачивки.
    /// Сколько достижений открылось сейчас. Ровно одно - повод попросить оценку; несколько сразу
    /// обычно догоняющее открытие после обновления или восстановления.
    @discardableResult
    private func checkAchievements() -> Int {
        guard store.data.settings.onboardingDone else { return 0 }
        let unlocked = store.unlockedAchievementIDs
        let seen = Set(store.data.settings.seenAchievements)
        let fresh = Achievements.all.filter { unlocked.contains($0.id) && !seen.contains($0.id) }
        guard let first = fresh.first else { return 0 }
        store.updateSettings { $0.seenAchievements = Array(seen.union(unlocked)).sorted() }
        for achievement in fresh { Analytics.shared.send(.achievementUnlocked(id: achievement.id)) }
        withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) {
            banner = (first, fresh.count - 1)
        }
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled else { return }
            withAnimation { banner = nil }
        }
        return fresh.count
    }
}

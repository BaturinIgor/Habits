import SwiftUI

// Бесплатный лимит после конца Pro (1.9.2): карточка на «Сегодня», выбор 5 привычек и пояснение на экране привычки.

/// Карточка на «Сегодня»: Pro закончился, пора выбрать, какие привычки остаются.
struct ProEndedCard: View {
    var onChoose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "pause.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Choose 5 habits to keep active")
                        .font(.subheadline.weight(.semibold))
                    Text("Without Pro, 5 habits stay active. The rest are paused: their history is safe, and they come back with Pro.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            Button(action: onChoose) {
                Text("Choose habits")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("proEnded.choose")
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.orange.opacity(0.10))
        }
    }
}

/// Выбор привычек, которые остаются активными без Pro.
struct FreeHabitsView: View {
    @Environment(HabitStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<UUID>
    @State private var showingPaywall = false

    init() {
        _selected = State(initialValue: Set(HabitStore.shared.data.limitedHabits.filter { !$0.isLocked }.map(\.id)))
    }

    private var limit: Int { min(AppData.freeHabitLimit, store.data.limitedHabits.count) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(store.data.limitedHabits) { habit in
                        row(habit)
                    }
                } header: {
                    Text(verbatim: "\(selected.count)/\(limit)")
                        .monospacedDigit()
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Without Pro, 5 habits stay active. The rest are paused: their history is safe, and they come back with Pro.")
                        if store.data.limitedHabits.contains(where: { !store.data.canSwapOut($0) }) {
                            Text("A habit you checked off today can be swapped tomorrow.")
                        }
                    }
                }
                Section {
                    Button {
                        showingPaywall = true
                    } label: {
                        Label("Unlimited habits", systemImage: "crown.fill")
                    }
                    .accessibilityIdentifier("freeHabits.pro")
                }
            }
            .listStyle(.insetGrouped)
            .appBackground()
            .navigationTitle("Choose habits")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        // Порядок как в списке привычек.
                        store.chooseFreeHabits(store.data.limitedHabits.map(\.id).filter(selected.contains))
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(selected.count != limit)
                    .accessibilityIdentifier("freeHabits.done")
                }
            }
            .sheet(isPresented: $showingPaywall) {
                PaywallView(highlight: .unlimited, source: .limit)
            }
            // Купили Pro прямо отсюда: выбирать больше нечего.
            .onChange(of: store.data.isPro) { _, isPro in
                if isPro { dismiss() }
            }
        }
    }

    private func row(_ habit: Habit) -> some View {
        let isOn = selected.contains(habit.id)
        let isFull = selected.count >= limit
        // Отмеченную сегодня поменять можно только завтра.
        let isFixed = isOn && !store.data.canSwapOut(habit)
        let isDisabled = isFixed || (!isOn && isFull)
        return Button {
            if isOn { selected.remove(habit.id) } else if !isFull { selected.insert(habit.id) }
        } label: {
            HStack(spacing: 12) {
                HabitListRow(habit: habit)
                    .foregroundStyle(Color.primary)
                Spacer(minLength: 0)
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isOn ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.5 : 1)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("freeHabits.\(habit.id.uuidString)")
    }
}

/// На экране привычки, которая стоит на паузе без Pro.
struct LockedHabitCard: View {
    @State private var showingChoice = false
    @State private var showingPaywall = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Paused without Pro", systemImage: "pause.circle.fill")
                .font(.subheadline.weight(.semibold))
            Text("Your history is safe. To check this habit off again, get Pro or choose it as one of your 5 active habits.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                showingPaywall = true
            } label: {
                Text(verbatim: "ZenHab Pro")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            Button {
                showingChoice = true
            } label: {
                Text("Choose habits")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.orange.opacity(0.10))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("detail.locked")
        .sheet(isPresented: $showingChoice) {
            FreeHabitsView()
        }
        .sheet(isPresented: $showingPaywall) {
            PaywallView(highlight: .unlimited, source: .limit)
        }
    }
}

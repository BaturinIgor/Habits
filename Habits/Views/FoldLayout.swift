import SwiftUI

// Раскладка для складного iPhone Duo. На обычном iPhone ничего не меняет.

/// Две части экрана: на узком экране одна под другой, на широком (внутренний экран Duo) рядом.
/// Решает доступная ширина, а не модель телефона. Колонки равные, поэтому сгиб попадает между ними.
/// Это Layout, а не `if`: при складывании содержимое не создаётся заново и не теряет состояние.
struct FoldColumns: Layout {
    /// С какой ширины ставить части рядом. Обычный iPhone (до 440) и внешний экран Duo (466) уже этого.
    var minWidth: CGFloat = 600
    var spacing: CGFloat = 16
    var columnSpacing: CGFloat = 24

    private func isWide(_ width: CGFloat?, _ subviews: Subviews) -> Bool {
        guard subviews.count == 2, let width, width.isFinite else { return false }
        return width >= minWidth
    }

    private func columnWidth(_ width: CGFloat) -> CGFloat { max(0, (width - columnSpacing) / 2) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        if let width = proposal.width, isWide(width, subviews) {
            let column = ProposedViewSize(width: columnWidth(width), height: nil)
            return CGSize(width: width, height: subviews.map { $0.sizeThatFits(column).height }.max() ?? 0)
        }
        let sizes = subviews.map { $0.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) }
        // Пустая часть не оставляет после себя отступ.
        let visible = sizes.filter { $0.height > 0 }
        let height = visible.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, visible.count - 1))
        return CGSize(width: proposal.width ?? sizes.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        if isWide(bounds.width, subviews) {
            let width = columnWidth(bounds.width)
            for (index, subview) in subviews.enumerated() {
                subview.place(at: CGPoint(x: bounds.minX + CGFloat(index) * (width + columnSpacing), y: bounds.minY),
                              anchor: .topLeading, proposal: ProposedViewSize(width: width, height: nil))
            }
            return
        }
        var y = bounds.minY
        let column = ProposedViewSize(width: bounds.width, height: nil)
        for subview in subviews {
            let height = subview.sizeThatFits(column).height
            subview.place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading, proposal: column)
            if height > 0 { y += height + spacing }
        }
    }
}

/// Список и открытая привычка. На широком экране рядом, на узком список открывает привычку поверх себя.
/// При складывании открытая привычка остаётся открытой: выбор переходит в путь навигации и обратно.
/// Шиты и попапы вешать снаружи этого контейнера, иначе при складывании они закроются.
struct FoldSplit<Content: View, Detail: View, Placeholder: View>: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// Открытые привычки. На широком экране показана последняя.
    @Binding var path: [UUID]
    /// Есть ли ещё такая привычка: удалённую справа не показываем.
    var exists: (UUID) -> Bool
    @ViewBuilder var content: (_ wide: Bool) -> Content
    @ViewBuilder var detail: (UUID) -> Detail
    /// Что справа, пока привычка не выбрана.
    @ViewBuilder var placeholder: () -> Placeholder

    var body: some View {
        // ZStack, а не Group: модификаторы снаружи держатся за один и тот же контейнер.
        ZStack {
            if sizeClass == .regular {
                NavigationSplitView(columnVisibility: .constant(.all)) {
                    content(true)
                        .toolbar(removing: .sidebarToggle)
                        .navigationSplitViewColumnWidth(min: 330, ideal: 360, max: 480)
                } detail: {
                    NavigationStack {
                        if let id = path.last, exists(id) {
                            detail(id)
                                .id(id)
                                .toolbar {
                                    ToolbarItem(placement: .cancellationAction) {
                                        Button {
                                            path = []
                                        } label: {
                                            Label("Close", systemImage: "xmark")
                                        }
                                        .accessibilityIdentifier("split.close")
                                    }
                                }
                        } else {
                            placeholder()
                        }
                    }
                }
                .navigationSplitViewStyle(.balanced)
            } else {
                NavigationStack(path: $path) {
                    content(false)
                        .navigationDestination(for: UUID.self) { detail($0) }
                }
            }
        }
    }
}

import SwiftUI

/// The motion Matt likes from Class Hub: one thumb that simply slides to the option you pick (no stretching, no bubble, no bounce).
/// Tap an option, or drag across the pill. Same look as the system pill it replaces.
enum PillMotion {
    /// A steady glide with a soft stop. `smooth` has no overshoot, which is what keeps it from looking like a liquid blob.
    static let slide = Animation.smooth(duration: 0.28)
}

/// A drop-in for `Picker(...).pickerStyle(.segmented)`.
struct SlidingPicker<V: Hashable>: View {
    @Binding var selection: V
    let options: [(value: V, label: String)]
    @Environment(\.colorScheme) private var scheme

    init(selection: Binding<V>, options: [(value: V, label: String)]) {
        self._selection = selection; self.options = options
    }
    /// Convenience for lists of values with a label for each.
    init(selection: Binding<V>, values: [V], label: (V) -> String) {
        self._selection = selection; self.options = values.map { ($0, label($0)) }
    }

    private var index: Int { options.firstIndex { $0.value == selection } ?? 0 }
    private let inset: CGFloat = 3

    var body: some View {
        GeometryReader { g in
            let n = max(1, options.count), w = (g.size.width - inset * 2) / CGFloat(n)
            ZStack(alignment: .leading) {
                Capsule().fill(Color(.tertiarySystemFill))
                Capsule()
                    .fill(scheme == .dark ? Color(.systemGray3) : Color.white)
                    .shadow(color: .black.opacity(scheme == .dark ? 0.25 : 0.10), radius: 3, y: 1)
                    .frame(width: w, height: g.size.height - inset * 2)
                    .offset(x: inset + CGFloat(index) * w)
                    .animation(PillMotion.slide, value: selection)
                HStack(spacing: 0) {
                    ForEach(Array(options.enumerated()), id: \.offset) { i, o in
                        Text(o.label)
                            .font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                            .foregroundStyle(i == index ? Color.primary : Color.secondary)
                            .frame(width: w, height: g.size.height)
                            .animation(PillMotion.slide, value: selection)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(o.label)
                            .accessibilityAddTraits(i == index ? [.isButton, .isSelected] : .isButton)
                    }
                }
                .padding(.horizontal, inset)
            }
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                // dragging sideways scrubs across the options; a plain tap is handled when the finger lifts
                if abs(v.translation.width) > 10 { pick(at: v.location.x, width: g.size.width) }
            }.onEnded { v in
                if abs(v.translation.width) <= 10 { pick(at: v.location.x, width: g.size.width) }
            })
        }
        .frame(height: 34)
        .sensoryFeedback(.selection, trigger: index)
    }

    private func pick(at x: CGFloat, width: CGFloat) {
        guard !options.isEmpty else { return }
        let i = min(options.count - 1, max(0, Int(((x - inset) / max(1, width - inset * 2)) * CGFloat(options.count))))
        if options[i].value != selection { withAnimation(Motion.spring) { selection = options[i].value } }
    }
}

/// The bottom bar: the same floating glass pill as the system tab bar, but the highlight slides from tab to tab.
struct SlidingTabBar: View {
    @Binding var selection: AppTab
    struct Item: Identifiable { let tab: AppTab; let title: String; let symbol: String; var id: AppTab { tab } }
    let items: [Item]
    @Environment(\.colorScheme) private var scheme

    private var index: Int { items.firstIndex { $0.tab == selection } ?? 0 }
    private let inset: CGFloat = 5

    var body: some View {
        GeometryReader { g in
            let w = (g.size.width - inset * 2) / CGFloat(max(1, items.count))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(scheme == .dark ? 0.16 : 0.08))
                    .frame(width: w, height: g.size.height - inset * 2)
                    .offset(x: inset + CGFloat(index) * w)
                    .animation(PillMotion.slide, value: selection)
                HStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { i, it in
                        VStack(spacing: 3) {
                            Image(systemName: it.symbol).font(.system(size: 22, weight: .semibold)).frame(height: 26)
                            Text(it.title).font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .foregroundStyle(i == index ? Color.accentColor : Color.primary)
                        .frame(width: w, height: g.size.height)
                        .contentShape(Rectangle())
                        .onTapGesture { selection = it.tab } // the page swap itself is not animated: only the highlight glides (its own animation below)
                        .animation(PillMotion.slide, value: selection)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(it.title)
                        .accessibilityAddTraits(i == index ? [.isButton, .isSelected] : .isButton)
                    }
                }
                .padding(.horizontal, inset)
            }
        }
        .frame(height: 64)
        .background { barBackground }
        .padding(.horizontal, 20)
        .padding(.bottom, 2)
    }

    @ViewBuilder private var barBackground: some View {
        if #available(iOS 26.0, *) {
            Capsule().fill(.clear).glassEffect(.regular, in: Capsule())
        } else {
            Capsule().fill(.regularMaterial).shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        }
    }
}

extension View {
    /// Replaces the system tab bar with the sliding one. Put it on the `TabView`.
    func slidingTabBar(selection: Binding<AppTab>) -> some View {
        self.safeAreaInset(edge: .bottom, spacing: 0) {
                SlidingTabBar(selection: selection, items: [
                    .init(tab: .overview, title: "Overview", symbol: "square.grid.2x2.fill"),
                    .init(tab: .spending, title: "Spending", symbol: "chart.pie.fill"),
                    .init(tab: .investing, title: "Investing", symbol: "chart.line.uptrend.xyaxis"),
                    .init(tab: .money, title: "Money", symbol: "creditcard.fill"),
                    .init(tab: .ask, title: "Ask Folio", symbol: "text.bubble.fill"),
                ])
            }
    }
}

// MARK: - The Money-tab fade, for everything a pill switches

/// What the Transactions/Accounts pill does to its pages: the old one fades, softens and shrinks a touch while the new one comes in the same way.
struct FadeSoft: ViewModifier {
    let shown: Bool
    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown ? 1 : 0.98)
            .blur(radius: shown ? 0 : 6)
    }
}

extension AnyTransition {
    /// The same fade as a swap: use with `.id(value)`.
    static var pillFade: AnyTransition { .modifier(active: FadeSoft(shown: false), identity: FadeSoft(shown: true)) }
}

/// Softens its content for a moment when `key` changes (a range, a mode) and brings it back, like Money's fade. The content is NOT rebuilt (that made charts redraw from scratch).
struct PillSwap<K: Hashable, Content: View>: View {
    let key: K
    @ViewBuilder let content: () -> Content
    var body: some View {
        content()
            .keyframeAnimator(initialValue: 1.0, trigger: key) { c, v in c.opacity(v).blur(radius: (1 - v) * 7) } keyframes: { _ in
                CubicKeyframe(0.2, duration: 0.14)
                CubicKeyframe(1.0, duration: 0.36)
            }
    }
}

extension View {
    /// Switching tabs is the system's own instant swap (smooth, nothing rebuilt); this only softens the arrival: the new page starts a little faint and settles in.
    /// Light on purpose (no blur, no spring on the page) so the swap itself never waits on it. Apply to the TabView, not the bar.
    func tabSwapFade(_ tab: AppTab) -> some View {
        keyframeAnimator(initialValue: 1.0, trigger: tab) { c, v in c.opacity(v).scaleEffect(0.988 + 0.012 * v) } keyframes: { _ in
            MoveKeyframe(0.4)
            CubicKeyframe(1.0, duration: 0.26)
        }
    }
}

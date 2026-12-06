import SwiftUI
import UIKit

/// Infinite-scrolling week calendar with instant, momentum-canceling return-to-today.
struct CalendarView: View {
    @AppStorage("appearance") private var appearance = 2
    @AppStorage("enable_sub_calendar") private var showLunar = false
    @AppStorage("public_holidays_mainland_china") private var showHolidays = true

    @Environment(TodayClock.self) private var clock
    @Environment(CalendarStore.self) private var store

    @State private var timeline: WeekTimeline
    @State private var displayedYear: Int
    @State private var scrollTargetID: Int32?
    @State private var isScrolling = false
    @State private var didClearInitialAnchor = false
    @State private var showSettings = false
    @State private var scrollBridge = ScrollBridge()
    @State private var yearTracker = VisibleYearTracker()
    @State private var jumpTask: Task<Void, Never>?

    init() {
        let today = CalendarDay.today()
        _timeline = State(initialValue: WeekTimeline(anchor: today))
        _displayedYear = State(initialValue: today.year)
        _scrollTargetID = State(initialValue: today.mondayOfWeek.dayNumber)
    }

    var body: some View {
        let today = clock.today
        let selectedDay = store.selectedDay

        NavigationStack {
            VStack(spacing: 0) {
                WeekdayHeaderView()
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        ForEach(timeline) { weekStart in
                            WeekRowView(
                                weekStart: weekStart,
                                today: today,
                                selectedDayInWeek: Self.selected(selectedDay, inWeek: weekStart),
                                showLunar: showLunar,
                                showHolidays: showHolidays
                            )
                            .id(weekStart.id)
                            .onAppear { updateVisibleYear(weekStart.year, delta: 1) }
                            .onDisappear { updateVisibleYear(weekStart.year, delta: -1) }
                        }
                    }
                    .scrollTargetLayout()
                }
                .background(Theme.background)
                .background(ScrollViewIntrospector(bridge: scrollBridge))
                .scrollDismissesKeyboard(.interactively)
                .scrollPosition(id: $scrollTargetID, anchor: .top)
                .ignoresSafeArea(.keyboard)
                .onAppear {
                    guard !didClearInitialAnchor else { return }
                    didClearInitialAnchor = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(300))
                        if scrollTargetID == today.mondayOfWeek.dayNumber {
                            clearScrollTargetWithoutAnimation()
                        }
                    }
                }
                .onScrollPhaseChange { _, phase in
                    isScrolling = (phase != .idle)
                    // Immediately yield control when the user touches the screen so a recent
                    // "return to today" never fights a sudden downward drag or causes layout gaps.
                    if phase == .interacting {
                        jumpTask?.cancel()
                        clearScrollTargetWithoutAnimation()
                    }
                }
            }
            .background(Theme.background.ignoresSafeArea())
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            CalendarFooterView(year: displayedYear, onJumpToToday: jumpToToday, onOpenSettings: { showSettings = true })
                .background(Theme.background.ignoresSafeArea())
        }
        .sheet(isPresented: $showSettings) { NavigationStack { SettingsView() } }
        .preferredColorScheme(appearance == 1 ? .light : appearance == 2 ? .dark : nil)
    }

    private func clearScrollTargetWithoutAnimation() {
        guard scrollTargetID != nil else { return }
        var tx = Transaction(animation: nil)
        tx.disablesAnimations = true
        withTransaction(tx) { scrollTargetID = nil }
    }

    private func updateVisibleYear(_ year: Int, delta: Int) {
        if let dominant = yearTracker.update(year, delta: delta), dominant != displayedYear {
            displayedYear = dominant
        }
    }

    private static func selected(_ day: CalendarDay?, inWeek weekStart: CalendarDay) -> CalendarDay? {
        guard let day, (0..<7).contains(day.dayNumber - weekStart.dayNumber) else { return nil }
        return day
    }

    private func jumpToToday() {
        store.selectedDay = nil
        jumpTask?.cancel()
        let todayWeek = clock.today.mondayOfWeek
        if !timeline.contains(weekStart: todayWeek) { timeline = WeekTimeline(anchor: clock.today) }
        let target = todayWeek.id
        if isScrolling || scrollBridge.isMoving { scrollBridge.haltMomentum() }

        let needsResetTick = (scrollTargetID == target)
        if needsResetTick {
            clearScrollTargetWithoutAnimation()
        } else {
            withAnimation(.snappy(duration: 0.22, extraBounce: 0)) { scrollTargetID = target }
        }

        jumpTask = Task { @MainActor in
            if needsResetTick {
                await Task.yield()
                withAnimation(.snappy(duration: 0.22, extraBounce: 0)) { scrollTargetID = target }
            }
            for _ in 0..<6 {
                try? await Task.sleep(for: .milliseconds(40))
                guard !Task.isCancelled else { return }
                if scrollTargetID == target && !isScrolling { break }
                if scrollTargetID != target {
                    withAnimation(.snappy(duration: 0.2, extraBounce: 0)) { scrollTargetID = target }
                }
            }
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled else { return }
            if scrollTargetID == target { clearScrollTargetWithoutAnimation() }
        }
    }
}

private struct WeekdayHeaderView: View {
    private static let labels = ["一", "二", "三", "四", "五", "六", "日"]
    var body: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: 32, height: 1)
            ForEach(Self.labels, id: \.self) { label in
                Text(label).bold().foregroundStyle(Theme.text).frame(maxWidth: .infinity).padding(.horizontal, 4)
            }
        }
        .padding(.vertical, 16)
        .background(Theme.surface)
    }
}

private struct CalendarFooterView: View {
    let year: Int, onJumpToToday: () -> Void, onOpenSettings: () -> Void
    private static let haptic = UIImpactFeedbackGenerator(style: .light)

    var body: some View {
        HStack(spacing: 0) {
            Spacer()
            Text(String(year)).bold()
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.background))
                .foregroundStyle(Theme.text).frame(width: 100)
            Spacer()
            Button {
                Self.haptic.prepare(); Self.haptic.impactOccurred(); onJumpToToday()
            } label: {
                Text("回到今天").bold().foregroundStyle(.white)
                    .padding(.vertical, 8).padding(.horizontal, 32)
                    .background(
                        RoundedRectangle(cornerRadius: 16).fill(Theme.accent)
                            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.2), lineWidth: 1))
                            .shadow(color: Theme.accent.opacity(0.3), radius: 8, x: 0, y: 4)
                    )
            }
            Spacer()
            Button(action: onOpenSettings) {
                Image(systemName: "gearshape").imageScale(.large).foregroundStyle(Theme.text).frame(width: 100)
            }
            Spacer()
        }
        .padding(.vertical, 16)
        .background(Theme.surface)
    }
}

private final class VisibleYearTracker {
    private var counts: [Int: Int] = [:]
    func update(_ year: Int, delta: Int) -> Int? {
        let next = (counts[year] ?? 0) + delta
        counts[year] = next > 0 ? next : nil
        return counts.max(by: { $0.value < $1.value })?.key
    }
}

@MainActor
private final class ScrollBridge {
    weak var scrollView: UIScrollView?
    var isMoving: Bool { scrollView.map { $0.isDragging || $0.isDecelerating } ?? false }

    func attach(_ sv: UIScrollView) {
        guard scrollView !== sv else { return }
        scrollView = sv
        sv.scrollsToTop = false
        sv.keyboardDismissMode = .interactive
        sv.backgroundColor = UIColor(named: "background")
    }

    func haltMomentum() {
        guard let sv = scrollView else { return }
        sv.setContentOffset(sv.contentOffset, animated: false)
        if sv.isDecelerating || sv.isDragging {
            sv.isScrollEnabled = false; sv.isScrollEnabled = true
            sv.panGestureRecognizer.isEnabled = false; sv.panGestureRecognizer.isEnabled = true
        }
    }
}

private struct ScrollViewIntrospector: UIViewRepresentable {
    let bridge: ScrollBridge
    func makeUIView(context: Context) -> UIView {
        let v = UIView(frame: .zero); v.isUserInteractionEnabled = false
        DispatchQueue.main.async { attach(from: v) }
        return v
    }
    func updateUIView(_ uiView: UIView, context: Context) {
        if bridge.scrollView == nil { DispatchQueue.main.async { attach(from: uiView) } }
    }
    private func attach(from view: UIView) {
        var node: UIView? = view.superview
        while let current = node {
            if let sv = current as? UIScrollView { bridge.attach(sv); return }
            if let sib = current.subviews.first(where: { $0 is UIScrollView }) as? UIScrollView { bridge.attach(sib); return }
            node = current.superview
        }
        if let window = view.window, let sv = findScrollView(in: window) { bridge.attach(sv) }
    }
    private func findScrollView(in root: UIView) -> UIScrollView? {
        if let sv = root as? UIScrollView { return sv }
        for sub in root.subviews { if let found = findScrollView(in: sub) { return found } }
        return nil
    }
}

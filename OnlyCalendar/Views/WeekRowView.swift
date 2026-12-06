import SwiftUI
import UIKit

struct WeekRowView: View {
    let weekStart: CalendarDay, today: CalendarDay, selectedDayInWeek: CalendarDay?
    let showLunar: Bool, showHolidays: Bool
    @Environment(CalendarStore.self) private var store
    private static let haptic = UISelectionFeedbackGenerator()

    /// Deterministic collapsed height prevents LazyVStack height-estimation jumps when dragging down.
    private var collapsedHeight: CGFloat {
        8 + 32 + (showLunar ? 15 : 0) + (showHolidays ? 15 : 0) + 15 + 8
    }

    private var badge: (text: String, isWeek: Bool) {
        let (y, m, _) = weekStart.components, (py, pm, _) = weekStart.advanced(by: -7).components
        if y != py { return (String(y), false) }
        if m != pm { return ("\(m)月", false) }
        return ("\(weekStart.isoWeekOfYear)周", true)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                let (text, isWeek) = badge
                Text(text).multilineTextAlignment(.trailing)
                    .foregroundStyle(isWeek ? Theme.text : Theme.hintText)
                    .font(.system(size: 12))
                    .frame(width: 32, height: 16)
                    .background(isWeek ? nil : RoundedRectangle(cornerRadius: 4).fill(Theme.monthBadge))
                    .frame(width: 32, height: 30)

                ForEach(0..<7, id: \.self) { offset in
                    let day = weekStart.advanced(by: offset)
                    DayCellView(
                        day: day, isToday: day == today, isSelected: selectedDayInWeek == day,
                        showLunar: showLunar, showHolidays: showHolidays, stats: store.stats(for: day)
                    ) {
                        Self.haptic.prepare(); Self.haptic.selectionChanged()
                        store.toggleSelection(for: day)
                    }
                }
            }
            .frame(height: collapsedHeight)

            if let selectedDay = selectedDayInWeek { DayDetailCard(day: selectedDay) }
        }
        .background(Theme.background)
    }
}

private struct DayCellView: View {
    let day: CalendarDay, isToday: Bool, isSelected: Bool, showLunar: Bool, showHolidays: Bool
    let stats: (completed: Int, total: Int), onTap: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                Color.clear.frame(height: 8)
                ZStack {
                    if isToday {
                        RoundedRectangle(cornerRadius: 4).fill(Theme.accent)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.white.opacity(0.16), lineWidth: 1))
                            .padding(.vertical, 1)
                    }
                    Text(String(day.day))
                }
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(isToday ? Color.white : Theme.text)
                .frame(maxWidth: .infinity).frame(height: 32)

                if showLunar { StripPill(text: day.lunarString, color: Theme.lunarPill, alignment: .center) }
                if showHolidays {
                    let s = HolidayCalendar.status(for: day)
                    StripPill(text: s.label, color: s.isWorkday ? Theme.workDay : Theme.restDay, alignment: .leading)
                }
                TaskProgressBar(completed: stats.completed, total: stats.total)
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
            Color.clear.frame(height: 8)
        }
        .frame(maxWidth: .infinity).padding(.horizontal, 4)
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 6).fill(Theme.selectedFill)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.selectedStroke, lineWidth: 1))
                    .padding(.vertical, 3).allowsHitTesting(false)
            }
        }
    }
}

private struct StripPill: View {
    let text: String, color: Color, alignment: TextAlignment
    var body: some View {
        VStack(spacing: 0) {
            Text(text).foregroundStyle(Theme.text).font(.system(size: 8))
                .multilineTextAlignment(alignment).lineLimit(1).padding(.horizontal, 2)
                .frame(maxWidth: .infinity).frame(height: 14)
                .background(RoundedRectangle(cornerRadius: 2).fill(color))
            Color.clear.frame(height: 1)
        }
    }
}

private struct TaskProgressBar: View {
    let completed: Int, total: Int
    var body: some View {
        let done = max(0, min(completed, total))
        let ratio = total > 0 ? CGFloat(done) / CGFloat(total) : 0
        VStack(spacing: 0) {
            ZStack {
                if total > 0 {
                    RoundedRectangle(cornerRadius: 2).fill(Theme.taskRemaining)
                        .overlay(alignment: .leading) {
                            if ratio > 0 { Rectangle().fill(Theme.taskDone).scaleEffect(x: ratio, y: 1, anchor: .leading) }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 2))
                    Text("\(done)/\(total)").font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(Theme.text).padding(.horizontal, 2)
                } else {
                    RoundedRectangle(cornerRadius: 2).fill(Theme.taskDone)
                }
            }
            .frame(height: 14)
            Color.clear.frame(height: 1)
        }
    }
}

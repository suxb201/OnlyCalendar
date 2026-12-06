import SwiftUI

@main
struct OnlyCalendarApp: App {
    @State private var clock = TodayClock()
    @State private var store = CalendarStore()

    var body: some Scene {
        WindowGroup {
            CalendarView()
                .environment(clock)
                .environment(store)
        }
    }
}

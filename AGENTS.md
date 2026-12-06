# Repository Guidelines

## Architecture Overview
- `OnlyCalendar/Core/`:
  - `CalendarDay.swift`: Zero-allocation O(1) civil calendar day (`Int32` days since 1970-01-01), ISO 8601 week calculation, `WeekTimeline`, cached `LunarFormatter`, and `TodayClock`.
  - `HolidayCalendar.swift`: O(1) `YYYYMMDD` lookup table for Mainland China statutory holidays and makeup workdays (2023–2027).
  - `Theme.swift`: Centralized colors from `Assets.xcassets` and semantic UI tokens.
- `OnlyCalendar/Store/CalendarStore.swift`: `@Observable @MainActor` state store for manual tasks, ICS/`webcal` subscriptions, structured-concurrency refresh, and UserDefaults persistence.
- `OnlyCalendar/Views/`: `CalendarView.swift`, `WeekRowView.swift`, `DayDetailCard.swift`, `SettingsView.swift`.
- `Config/`: `Base.xcconfig` (default open-source settings) and optional gitignored `Local.xcconfig` for local signing overrides.

## Build & Test Commands
- Build (Simulator):
  `xcodebuild build -project OnlyCalendar.xcodeproj -scheme OnlyCalendar -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 17' CODE_SIGNING_ALLOWED=NO`
- Test (Simulator):
  `xcodebuild test -project OnlyCalendar.xcodeproj -scheme OnlyCalendar -destination 'platform=iOS Simulator,name=iPhone 17' CODE_SIGNING_ALLOWED=NO`

## Engineering Invariants
- Never allocate `DateFormatter`, `Calendar`, or `GeometryReader` inside per-day cell rendering (`WeekRowView` / `DayCellView`).
- Preserve infinite vertical scrolling performance and instant momentum-canceling "回到今天" behavior (`ScrollBridge` + `.scrollPosition(id:)`).
- Keep UserDefaults keys (`calendar_subscriptions`, `calendar_events_cache_v2`, `enable_sub_calendar`, `public_holidays_mainland_china`) backward compatible.
- Never commit `Config/Local.xcconfig`, team IDs, personal URLs, or `xcuserdata`.

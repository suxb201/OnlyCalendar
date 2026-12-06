# Contributing to OnlyCalendar

感谢你对 OnlyCalendar 的关注！欢迎提交 Issue 与 Pull Request。

## 开发与测试

1. 使用 Xcode 打开 `OnlyCalendar.xcodeproj`（无需任何私有签名配置即可在 iOS Simulator 运行）。
2. 提交前请确保所有单元测试通过：
   ```bash
   xcodebuild test \
     -project OnlyCalendar.xcodeproj \
     -scheme OnlyCalendar \
     -destination 'platform=iOS Simulator,name=iPhone 17' \
     CODE_SIGNING_ALLOWED=NO
   ```
3. 如安装了 `swift-format`，请按根目录 `.swift-format` 格式化代码。

## 更新年度中国法定节假日

在 `OnlyCalendar/Core/HolidayCalendar.swift` 中按国务院办公厅正式通知新增年份块：

```swift
// MARK: 2028 (国办发明电〔2027〕X号)
rest(2028_01_01, through: 2028_01_03, names: [2028_01_01: "元旦"])
work(2028_01_22)
```

并在 `OnlyCalendarTests/OnlyCalendarTests.swift` 中添加该年度节假日与调休上班日的单元测试。

## 关键性能约束

- 日历主列表热路径（`WeekRowView`、`DayCellView`、`HolidayCalendar`、`CalendarDay`）禁止分配 `DateFormatter`、`Calendar` 或在每个日格中引入 `GeometryReader`。
- 修改滚动或「回到今天」逻辑时，必须确保高速滑行中点击「回到今天」能立即刹停并准确归位，且状态栏点击不会触发回顶。
- 切勿提交 `Config/Local.xcconfig`、证书、个人订阅链接或 `xcuserdata`。

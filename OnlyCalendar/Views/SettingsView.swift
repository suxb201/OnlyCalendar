import SwiftUI

struct SettingsView: View {
    @AppStorage("appearance") private var appearance = 2
    @AppStorage("enable_sub_calendar") private var showLunar = false
    @AppStorage("public_holidays_mainland_china") private var showHolidays = true

    @Environment(CalendarStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private static let updatedFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()
    private static let issuesURL = URL(string: "https://github.com/suxb201/OnlyCalendar/issues")!
    private static let licenseURL = URL(string: "https://opensource.org/licenses/MIT")!

    var body: some View {
        @Bindable var bindableStore = store

        List {
            Section("显示") {
                Toggle(isOn: $showLunar) {
                    SettingsRow(icon: "moon.stars.fill", tint: .indigo, title: "显示农历")
                }
                Toggle(isOn: $showHolidays) {
                    SettingsRow(icon: "flag.fill", tint: .green, title: "法定节假日与调休")
                }
                Picker(selection: $appearance) {
                    Text("跟随系统").tag(0)
                    Text("浅色").tag(1)
                    Text("深色").tag(2)
                } label: {
                    SettingsRow(icon: "circle.lefthalf.filled", tint: .orange, title: "外观")
                }
            }

            Section {
                if !store.hasAnySubscription {
                    HStack(spacing: 10) {
                        Image(systemName: "calendar.badge.plus")
                            .foregroundStyle(.secondary)
                        Text("暂无已关联的日历订阅")
                            .foregroundStyle(.secondary)
                    }
                    .font(.subheadline)
                } else {
                    ForEach(store.calDAVAccounts) { account in
                        SubscriptionItemRow(
                            icon: "person.crop.circle.badge.checkmark",
                            tint: .cyan,
                            title: account.server,
                            subtitle: account.username,
                            count: store.itemsCountByAccount[account.id] ?? 0
                        )
                    }
                    .onDelete(perform: store.removeCalDAVAccounts)

                    ForEach(store.urls, id: \.self) { url in
                        SubscriptionItemRow(
                            icon: "link",
                            tint: .blue,
                            title: URL(string: url)?.host ?? url,
                            subtitle: url,
                            count: store.itemsCountByURL[url] ?? 0
                        )
                    }
                    .onDelete(perform: store.removeSubscriptions)
                }

                NavigationLink {
                    AddSubscriptionView()
                } label: {
                    SettingsRow(icon: "plus", tint: .blue, title: "添加日历订阅")
                }

                Button {
                    store.refreshAll()
                } label: {
                    HStack {
                        SettingsRow(icon: "arrow.clockwise", tint: .teal, title: "立即同步")
                        Spacer()
                        if store.isRefreshing { ProgressView().controlSize(.small) }
                    }
                }
                .disabled(!store.hasAnySubscription || store.isRefreshing)
                .foregroundStyle(.primary)
            } header: {
                Text("日历订阅")
            } footer: {
                Text("上次同步：\(store.lastUpdated.map(Self.updatedFormatter.string(from:)) ?? "从未")")
            }

            Section("关于") {
                Button { openURL(Self.issuesURL) } label: {
                    HStack {
                        SettingsRow(icon: "bubble.left.and.text.bubble.right.fill", tint: .gray, title: "问题反馈")
                        Spacer()
                        Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                }
                .foregroundStyle(.primary)

                NavigationLink { PrivacyView() } label: {
                    SettingsRow(icon: "hand.raised.fill", tint: .gray, title: "隐私政策")
                }

                Button { openURL(Self.licenseURL) } label: {
                    HStack {
                        SettingsRow(icon: "doc.text.fill", tint: .gray, title: "开源协议")
                        Spacer()
                        Text("MIT").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .foregroundStyle(.primary)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").fontWeight(.semibold)
                }
                .accessibilityLabel("关闭")
            }
        }
        .alert("同步失败", isPresented: $bindableStore.showError) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(store.lastErrorMessage ?? "请稍后重试")
        }
        .preferredColorScheme(appearance == 1 ? .light : appearance == 2 ? .dark : nil)
    }
}

private struct SettingsRow: View {
    let icon: String, tint: Color, title: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(tint.gradient))
            Text(title)
        }
    }
}

private struct SubscriptionItemRow: View {
    let icon: String, tint: Color, title: String, subtitle: String, count: Int

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(tint.gradient))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text("\(count)")
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(.quaternary))
        }
    }
}

private struct AddSubscriptionView: View {
    enum Mode: Int { case caldav, ics }

    @Environment(\.dismiss) private var dismiss
    @Environment(CalendarStore.self) private var store

    @State private var mode: Mode = .caldav
    @State private var server = ""
    @State private var username = ""
    @State private var password = ""
    @State private var icsURL = ""
    @State private var isConnecting = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section {
                Picker("类型", selection: $mode) {
                    Text("CalDAV 账号").tag(Mode.caldav)
                    Text("ICS 链接").tag(Mode.ics)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            }

            if mode == .caldav {
                Section {
                    HStack {
                        TextField("服务器地址，如 calendar.dingtalk.com", text: $server)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .keyboardType(.URL)
                        if server.isEmpty {
                            Button("钉钉") { server = "calendar.dingtalk.com" }
                                .font(.caption.weight(.medium))
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                    TextField("用户名", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                    SecureField("密码", text: $password)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                } header: {
                    Text("CalDAV 配置")
                } footer: {
                    Text("支持钉钉、iCloud、Nextcloud 等标准 CalDAV 服务。密码仅加密保存在本机钥匙串（Keychain）。")
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .font(.footnote)
                    }
                }

                Section {
                    Button { connectCalDAV() } label: {
                        HStack {
                            Spacer()
                            if isConnecting {
                                ProgressView().padding(.trailing, 6)
                                Text("正在验证并同步…")
                            } else {
                                Text("验证并添加").fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(isConnecting || server.trimmingCharacters(in: .whitespaces).isEmpty
                        || username.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
                }
            } else {
                Section {
                    TextField("webcal:// 或 https:// 订阅链接", text: $icsURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .keyboardType(.URL)
                } header: {
                    Text("ICS 订阅地址")
                } footer: {
                    Text("适用于公开或带 Token 的 .ics / webcal:// 日历订阅链接。")
                }

                Section {
                    Button {
                        if store.addSubscription(urlString: icsURL) { dismiss() }
                    } label: {
                        HStack { Spacer(); Text("添加订阅").fontWeight(.semibold); Spacer() }
                    }
                    .disabled(icsURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .navigationTitle("添加订阅")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func connectCalDAV() {
        errorMessage = nil
        isConnecting = true
        Task {
            do {
                try await store.addCalDAVAccount(server: server, username: username, password: password)
                isConnecting = false
                dismiss()
            } catch {
                isConnecting = false
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct PrivacyView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("《仅日历》不会向开发者上传任何数据。")
                .font(.headline)
            Text("所有日程、偏好设置均仅保存在您的设备本地；若您添加了 CalDAV 账号，凭据仅加密存储在 iOS 系统钥匙串（Keychain）中，并只直接与您填写的日历服务器通信。")
                .font(.body)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(20)
        .navigationTitle("隐私政策")
        .navigationBarTitleDisplayMode(.inline)
    }
}

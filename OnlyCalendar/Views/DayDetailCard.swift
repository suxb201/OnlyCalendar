import SwiftUI
import UIKit

struct DayDetailCard: View {
    let day: CalendarDay
    @Environment(CalendarStore.self) private var store

    var body: some View {
        let tasks = store.events(for: day)
        let stats = store.stats(for: day)

        HStack(alignment: .top, spacing: 0) {
            Color.clear.frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("\(day.storageKey) · \(day.lunarString)")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Theme.text)
                    Spacer()
                    if stats.total > 0 {
                        Text("\(stats.completed)/\(stats.total)")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(Theme.text)
                    }
                    Button {
                        AlertTextInputPresenter.present(
                            title: "添加日程",
                            placeholder: "输入一句话，例如：买牛奶",
                            confirmTitle: "添加",
                            cancelTitle: "取消"
                        ) { store.addManualEvent(for: day, title: $0) }
                    } label: {
                        Label("添加日程", systemImage: "plus.circle.fill")
                            .labelStyle(.iconOnly)
                            .foregroundStyle(Theme.accent)
                            .font(.system(size: 20, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                }

                if tasks.isEmpty {
                    Text("当日没有任务").foregroundStyle(Theme.text.opacity(0.6)).font(.system(size: 15))
                } else {
                    ForEach(tasks) { item in
                        let isDone = item.isCompleted(on: day)
                        HStack(spacing: 8) {
                            Button { store.toggleCompletion(for: day, id: item.id) } label: {
                                Image(systemName: isDone ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(isDone ? .green : Theme.text.opacity(0.75))
                                    .animation(.easeInOut(duration: 0.15), value: isDone)
                            }
                            .buttonStyle(.plain)

                            if item.source != .manual {
                                SourceMiniBadge(host: item.sourceHost)
                            }
                            Text(item.title)
                                .foregroundStyle(isDone ? Theme.text.opacity(0.5) : Theme.text)
                                .font(.system(size: 15))
                                .lineLimit(1)
                            Spacer(minLength: 0)

                            if item.source == .manual || isDone {
                                Button(role: .destructive) { store.removeEvent(for: day, id: item.id) } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.red)
                            }
                        }
                        .font(.system(size: 15))
                    }
                }
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 20)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Theme.detailCardBackground)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.detailCardBorder, lineWidth: 1))
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
        }
        .padding(.vertical, 6)
    }
}

/// 14×14pt inline source icon aligned with 15pt task titles to identify external calendar providers at a glance.
private struct SourceMiniBadge: View {
    let host: String?

    private var style: (symbol: String, color: Color) {
        let h = (host ?? "").lowercased()
        if h.contains("dingtalk") { return ("bolt.fill", Color(hex: 0x007FFF)) }
        if h.contains("dida365") || h.contains("ticktick") { return ("checkmark", Color(hex: 0x4772FA)) }
        if h.contains("icloud") || h.contains("apple") { return ("icloud.fill", Color(hex: 0x38BDF8)) }
        if h.contains("feishu") || h.contains("lark") { return ("paperplane.fill", Color(hex: 0x3370FF)) }
        if h.contains("google") { return ("calendar", Color(hex: 0x34A853)) }
        return ("link", Color.white.opacity(0.25))
    }

    var body: some View {
        let s = style
        Image(systemName: s.symbol)
            .font(.system(size: 8.5, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 14, height: 14)
            .background(RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(s.color))
    }
}

@MainActor
private enum AlertTextInputPresenter {
    private static var activeTarget: BackdropTarget?

    static func present(
        title: String,
        placeholder: String? = nil,
        confirmTitle: String = "确定",
        cancelTitle: String = "取消",
        onConfirm: @escaping (String) -> Void
    ) {
        guard let root = topViewController() else { return }
        let alert = UIAlertController(title: title, message: nil, preferredStyle: .alert)
        alert.addTextField { tf in
            tf.placeholder = placeholder
            tf.clearButtonMode = .whileEditing
            tf.autocapitalizationType = .none
            tf.autocorrectionType = .no
            tf.spellCheckingType = .no
            tf.returnKeyType = .done
        }
        alert.addAction(UIAlertAction(title: confirmTitle, style: .default) { _ in
            activeTarget = nil
            let text = (alert.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { onConfirm(text) }
        })
        alert.addAction(UIAlertAction(title: cancelTitle, style: .cancel) { _ in activeTarget = nil })

        root.present(alert, animated: true) {
            alert.textFields?.first?.becomeFirstResponder()
            if let overlay = alert.view.superview?.subviews.first {
                overlay.isUserInteractionEnabled = true
                let target = BackdropTarget(controller: alert) { activeTarget = nil }
                overlay.addGestureRecognizer(UITapGestureRecognizer(target: target, action: #selector(BackdropTarget.dismiss)))
                activeTarget = target
            }
        }
    }

    private static func topViewController() -> UIViewController? {
        guard let root = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .filter({ $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive })
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?.rootViewController
        else { return nil }
        return descend(from: root)
    }

    private static func descend(from vc: UIViewController) -> UIViewController {
        if let nav = vc as? UINavigationController, let v = nav.visibleViewController { return descend(from: v) }
        if let tab = vc as? UITabBarController, let s = tab.selectedViewController { return descend(from: s) }
        if let p = vc.presentedViewController { return descend(from: p) }
        return vc
    }

    @MainActor
    private final class BackdropTarget: NSObject {
        weak var controller: UIViewController?
        let onDismiss: () -> Void
        init(controller: UIViewController, onDismiss: @escaping () -> Void) {
            self.controller = controller; self.onDismiss = onDismiss
        }
        @objc func dismiss() { controller?.dismiss(animated: true); onDismiss() }
    }
}

import AppKit
import SwiftUI

// 统一的玻璃风格表单弹窗工具集。
// 让配置类弹窗复用统一的 SwiftUI 玻璃外观:
// 复用 TranslationModalPanelStyle 的玻璃外壳 + runModal 流程,内容则是 SwiftUI。

/// 把一个 SwiftUI 视图托管进玻璃弹窗并以 modal 方式运行,返回 modal 响应码。
/// 弹窗高度按内容自适应:在固定宽度下测量 SwiftUI 内容需要的合身高度,
/// 避免硬编码高度导致弹窗过高、底部大片留白。`fallbackHeight` 仅在测量失败时兜底。
/// 视图内部通过传入的闭包调用 `NSApp.stopModal(withCode:)` 结束会话,
/// 调用方在闭包里捕获结果。
enum TranslationGlassModalHost {
    @discardableResult
    static func runModal<Content: View>(
        width: CGFloat,
        fallbackHeight: CGFloat,
        title: String,
        @ViewBuilder content: () -> Content
    ) -> NSApplication.ModalResponse {
        let hostingView = TranslationModalHostingView(rootView: content())

        // 在固定宽度下测量内容合身高度(含多行文本换行),据此决定弹窗高度。
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        let widthConstraint = hostingView.widthAnchor.constraint(equalToConstant: width)
        widthConstraint.isActive = true
        hostingView.layoutSubtreeIfNeeded()
        let measuredHeight = hostingView.fittingSize.height
        widthConstraint.isActive = false

        let maxHeight = (NSScreen.main?.visibleFrame.height ?? 1000) - 80
        let resolvedHeight = min(max(measuredHeight > 1 ? measuredHeight : fallbackHeight, 120), maxHeight)

        let panel = TranslationModalPanelStyle.makePanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: resolvedHeight),
            title: title
        )
        panel.becomesKeyOnlyIfNeeded = false
        TranslationModalPanelStyle.installModalCancelHandler({
            NSApp.stopModal(withCode: .cancel)
        }, in: panel)

        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        TranslationModalPanelStyle.installGlassContent(hostingView, in: panel)

        NSApp.activate(ignoringOtherApps: true)
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        let response = NSApp.runModal(for: panel)
        panel.close()
        return response
    }
}

private final class TranslationModalHostingView<Content: View>: TranslationInteractiveHostingView<Content> {
    override var mouseDownCanMoveWindow: Bool {
        false
    }
}

/// 状态 / 校验提示文字的语气。
enum TranslationFormStatusTone {
    case neutral
    case success
    case warning
    case error

    var color: Color {
        switch self {
        case .neutral:
            return .secondary
        case .success:
            return TranslationTheme.leaf
        case .warning:
            return TranslationTheme.amber
        case .error:
            return TranslationTheme.coral
        }
    }
}

/// 弹窗顶部的图标 + 标题 + 说明,沿用浮窗 Alert 的视觉。
struct TranslationModalHeader: View {
    var icon: String
    var tint: Color = TranslationTheme.tint
    var title: String
    var message: String?

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle()
                    .fill(tint.opacity(0.16))
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(tint)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                if let message, !message.isEmpty {
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// 表单字段上方的小标题。
struct TranslationModalFieldLabel: View {
    var text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary)
    }
}

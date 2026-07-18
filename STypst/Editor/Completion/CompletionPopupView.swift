import SwiftUI

/// 补全弹窗主体。@ObservedObject 接 coordinator 后，
/// suggestions / currentIndex 变化自动重绘，coordinator 那边不用手动刷。
///
/// PyCharm 风格：
/// - 顶部「当前 / 总数」计数 + 当前项 kind 标签
/// - 选中行显示完整 doc 文档行（documentation 字段）
/// - 右侧用 kind icon + 选中色背景
struct CompletionPopupView: View {
    @ObservedObject var coordinator: CompletionCoordinator
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            if coordinator.suggestions.isEmpty {
                Text("没有匹配项")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.mutedColor)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
            } else {
                // 顶部：计数 + 类型提示（PyCharm 状态栏风格）
                HStack {
                    Text("\(coordinator.currentIndex + 1) / \(coordinator.suggestions.count)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(theme.mutedColor)
                    Spacer()
                    if coordinator.currentIndex < coordinator.suggestions.count {
                        Text(kindLabel(coordinator.suggestions[coordinator.currentIndex].kind))
                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                            .foregroundStyle(theme.mutedColor)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(theme.accentColor.opacity(0.12))
                            )
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 6)
                .padding(.bottom, 4)

                Divider().opacity(0.4)

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            let count = coordinator.suggestions.count
                            let current = coordinator.currentIndex
                            ForEach(0..<count, id: \.self) { idx in
                                let s = coordinator.suggestions[idx]
                                row(s, isSelected: idx == current)
                                    .id(idx)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        coordinator.accept(s)
                                    }
                            }
                        }
                    }
                    .frame(maxHeight: 220)
                    .onChange(of: coordinator.currentIndex) { _, new in
                        proxy.scrollTo(new, anchor: .center)
                    }
                }
            }
        }
        .frame(width: 320)
        .background(theme.surfaceColor)
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(theme.accentColor.opacity(0.3), lineWidth: 0.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func row(_ s: CompletionEngine.Suggestion, isSelected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 8) {
                Image(systemName: icon(for: s.kind))
                    .font(.system(size: 10))
                    .foregroundStyle(isSelected ? Color.white : theme.accentColor)
                    .frame(width: 14)
                Text(s.text)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(isSelected ? Color.white : .primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let detail = s.detail {
                    Text(detail)
                        .font(.system(size: 10))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.8) : theme.mutedColor)
                        .lineLimit(1)
                }
            }
            // 选中行：显示 documentation 文档行
            if isSelected, let doc = s.documentation, !doc.isEmpty {
                HStack(spacing: 0) {
                    Spacer().frame(width: 22)
                    Text(doc)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(theme.mutedColor)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .background(isSelected ? theme.accentColor : Color.clear)
    }

    private func icon(for kind: CompletionEngine.Suggestion.Kind) -> String {
        switch kind {
        case .word: return "textformat"
        case .keyword: return "key"
        case .function: return "function"
        case .module: return "shippingbox"
        case .snippet: return "chevron.left.forwardslash.chevron.right"
        case .postfix: return "arrow.turn.down.right"
        }
    }

    private func kindLabel(_ kind: CompletionEngine.Suggestion.Kind) -> String {
        switch kind {
        case .word: return "text"
        case .keyword: return "kw"
        case .function: return "fn"
        case .module: return "mod"
        case .snippet: return "snip"
        case .postfix: return "post"
        }
    }
}

import SwiftUI

/// 补全弹窗主体。@ObservedObject 接 coordinator 后，
/// suggestions / currentIndex 变化自动重绘，coordinator 那边不用手动刷。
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
                    .frame(maxHeight: 200)
                    .onChange(of: coordinator.currentIndex) { _, new in
                        proxy.scrollTo(new, anchor: .center)
                    }
                }
            }
        }
        .frame(width: 280)
        .background(theme.surfaceColor)
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(theme.accentColor.opacity(0.3), lineWidth: 0.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func row(_ s: CompletionEngine.Suggestion, isSelected: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon(for: s.kind))
                .font(.system(size: 10))
                .foregroundStyle(isSelected ? Color.white : theme.accentColor)
                .frame(width: 14)
            VStack(alignment: .leading, spacing: 0) {
                Text(s.text)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(isSelected ? Color.white : .primary)
                    .lineLimit(1)
                if let detail = s.detail {
                    Text(detail)
                        .font(.system(size: 10))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.8) : theme.mutedColor)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(isSelected ? theme.accentColor : Color.clear)
    }

    private func icon(for kind: CompletionEngine.Suggestion.Kind) -> String {
        switch kind {
        case .word: return "textformat"
        case .keyword: return "key"
        case .function: return "function"
        case .module: return "shippingbox"
        case .snippet: return "chevron.left.forwardslash.chevron.right"
        }
    }
}

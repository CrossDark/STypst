import SwiftUI

/// CodeEdit 风格标签栏：一排可滚动标签（图标 + 文件名 + 脏标记 + 关闭按钮），
/// 末尾「+」新建文档。背景使用液态玻璃。
struct TabBarView: View {
    @ObservedObject var workspace: WorkspaceState
    @Environment(\.appTheme) private var theme

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(workspace.documents) { doc in
                    TabItemView(
                        doc: doc,
                        isSelected: doc.id == workspace.selectedDocumentID,
                        onSelect: { workspace.selectedDocumentID = doc.id },
                        onClose: { workspace.close(doc) }
                    )
                    Divider().frame(height: 14)
                }
                Button {
                    workspace.newFile()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("新建文件")
                .padding(.horizontal, 4)
            }
            .padding(.horizontal, 4)
        }
        .frame(height: 30)
        .background(theme.surfaceColor)
    }
}

/// 单个标签页项。
private struct TabItemView: View {
    @ObservedObject var doc: DocumentState
    let isSelected: Bool
    let onSelect: () -> Void
    let onClose: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: iconName)
                .font(.system(size: 10))
                .foregroundStyle(isSelected ? theme.accentColor : .secondary)
            Text(doc.displayName)
                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                .lineLimit(1)
                .frame(maxWidth: 140)
            if doc.isDirty {
                Circle()
                    .fill(theme.warningColor)
                    .frame(width: 6, height: 6)
                    .help("有未存储的更改")
            }
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 14, height: 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .opacity(isSelected ? 1 : 0.3)
            .help("关闭标签页")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isSelected ? theme.accentColor.opacity(0.16) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
    }

    private var iconName: String {
        switch doc.language {
        case .typst: return "doc.text"
        case .markdown: return "doc.richtext"
        case .wikidot: return "globe" // FTML 走 wikidot 网站风，用 globe 标识
        case .plain: return "doc"
        }
    }
}

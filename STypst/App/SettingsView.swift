import SwiftUI

/// 应用设置窗口（菜单栏 STypst → 设置…，快捷键 ⌘,）。
struct SettingsView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @AppStorage("syncScrollEnabled") private var syncScrollEnabled = true
    @AppStorage("compileDebounceMs") private var compileDebounceMs = 250.0
    @AppStorage("autoSaveEnabled") private var autoSaveEnabled = true

    var body: some View {
        Form {
            // MARK: - 主题
            Section("主题") {
                Picker("配色", selection: $themeManager.themeID) {
                    ForEach(AppThemeID.allCases) { id in
                        ThemeRow(id: id, isSelected: id == themeManager.themeID)
                            .tag(id)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }

            // MARK: - 字体
            Section("编辑器字体") {
                Picker("字体族", selection: $themeManager.fontFamilyID) {
                    ForEach(EditorFontFamily.allFamilies) { family in
                        // 用 .font(.custom(...)) 实际显示字体样本，
                        // 找不到时 SwiftUI 会静默回退到系统默认。
                        Text(family.displayName)
                            .font(.custom(family.postScriptName, size: 13))
                            .tag(family.id)
                    }
                }

                HStack {
                    Text("字号")
                    Slider(value: $themeManager.fontSize, in: 9...24, step: 1)
                    Text("\(Int(themeManager.fontSize)) pt")
                        .monospacedDigit()
                        .frame(width: 46, alignment: .trailing)
                        .foregroundStyle(.secondary)
                }

                // 实时预览一行
                Text("The quick brown fox jumps over the lazy dog. 0123456789")
                    .font(.custom(themeManager.fontFamily.postScriptName,
                                  size: themeManager.fontSize))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
                    .padding(.horizontal, 8)
                    .background(themeManager.palette.backgroundColor.opacity(0.5),
                                in: RoundedRectangle(cornerRadius: 4))
            }

            // MARK: - 通用
            Section("通用") {
                Toggle("自动保存（停顿 1.5s 后写入磁盘）", isOn: $autoSaveEnabled)
                Text("未命名的占位文档不会自动保存。已合并到文件系统的更改会被覆盖，建议在受版本控制的文件上谨慎启用。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // MARK: - 代码补全
            Section("代码补全") {
                Toggle("自动触发（停顿后弹出）", isOn: Binding(
                    get: { CompletionCoordinator.autoTriggerEnabled },
                    set: { CompletionCoordinator.autoTriggerEnabled = $0 }
                ))
                Stepper(value: Binding(
                    get: { CompletionCoordinator.autoTriggerMinPrefix },
                    set: { CompletionCoordinator.autoTriggerMinPrefix = $0 }
                ), in: 1...6) {
                    HStack {
                        Text("最小前缀长度")
                        Spacer()
                        Text("\(CompletionCoordinator.autoTriggerMinPrefix) 字符")
                            .foregroundStyle(.secondary)
                    }
                }
                Stepper(value: Binding(
                    get: { CompletionCoordinator.autoTriggerDelayMs },
                    set: { CompletionCoordinator.autoTriggerDelayMs = $0 }
                ), in: 100...1000, step: 50) {
                    HStack {
                        Text("停顿延迟")
                        Spacer()
                        Text("\(CompletionCoordinator.autoTriggerDelayMs) ms")
                            .foregroundStyle(.secondary)
                    }
                }
                Text("提示：Ctrl+Space 仍可随时手动触发，与自动触发并存。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // MARK: - Typst 引擎
            Section("Typst 引擎") {
                Picker("后端", selection: Binding(
                    get: {
                        let raw = UserDefaults.standard.string(forKey: "typstBackend") ?? TypstCompiler.Mode.auto.rawValue
                        return TypstCompiler.Mode(rawValue: raw) ?? .auto
                    },
                    set: { TypstCompiler.setMode($0) }
                )) {
                    Text("自动（推荐）").tag(TypstCompiler.Mode.auto)
                    Text("Embedded（app 内嵌）").tag(TypstCompiler.Mode.embedded)
                    Text("Local（系统 typst CLI）").tag(TypstCompiler.Mode.local)
                }
                .pickerStyle(.inline)
                .labelsHidden()
                if TypstCompiler.localAvailable {
                    Label {
                        Text("已检测：\(TypstCompiler.localPath ?? "?") (v\(TypstCompiler.localVersion ?? "?"))")
                    } icon: {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(themeManager.palette.accentColor)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                } else {
                    Label {
                        Text("未检测到本地 typst（brew install typst）")
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(themeManager.palette.warningColor)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }

            // MARK: - 预览
            Section("预览") {
                Toggle("编辑器与预览同步滚动", isOn: $syncScrollEnabled)
                HStack {
                    Text("编译延迟")
                    Slider(value: $compileDebounceMs, in: 100...1000, step: 50)
                    Text("\(Int(compileDebounceMs)) ms")
                        .monospacedDigit()
                        .frame(width: 58, alignment: .trailing)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 540)
        .padding()
    }
}

/// 主题选择行：左侧色板（背景+强调色），右侧标题与副标题。
private struct ThemeRow: View {
    let id: AppThemeID
    let isSelected: Bool

    private var palette: ThemePalette {
        ThemePresets.palette(for: id)
    }

    var body: some View {
        HStack(spacing: 12) {
            // 双色块：浅色背景 + 强调色
            ZStack(alignment: .bottomTrailing) {
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color(nsColor: palette.background))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
                    )
                    .frame(width: 40, height: 28)
                Circle()
                    .fill(Color(nsColor: palette.accent))
                    .frame(width: 10, height: 10)
                    .padding(3)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(id.displayName)
                Text(id.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

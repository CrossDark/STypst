import SwiftUI

/// 应用设置窗口（菜单栏 STypst → 设置…，快捷键 ⌘,）。
struct SettingsView: View {
    @AppStorage("editorFontSize") private var editorFontSize = 12.0
    @AppStorage("syncScrollEnabled") private var syncScrollEnabled = true
    @AppStorage("compileDebounceMs") private var compileDebounceMs = 250.0

    var body: some View {
        Form {
            Section("编辑器") {
                HStack {
                    Text("字体大小")
                    Slider(value: $editorFontSize, in: 9...24, step: 1)
                    Text("\(Int(editorFontSize)) pt")
                        .monospacedDigit()
                        .frame(width: 46, alignment: .trailing)
                        .foregroundStyle(.secondary)
                }
            }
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
        .frame(width: 440)
        .padding()
    }
}

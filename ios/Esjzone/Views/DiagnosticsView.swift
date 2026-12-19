import SwiftUI
import UIKit

struct DiagnosticsView: View {
    @Environment(AppStore.self) private var store
    @State private var diagnostics = Diagnostics.shared

    var body: some View {
        Form {
            Section(
                header: Text(store.convert("日志开关")),
                footer: Text("开启后记录网络请求、朗读与点赞、头像缓存、首页轮播和我的贴文加载等排查信息，不记录密码、Cookie 或令牌。")
            ) {
                Toggle("启用诊断日志", isOn: Binding(
                    get: { diagnostics.enabled },
                    set: { diagnostics.enabled = $0 }
                ))
                .tint(store.palette.accent)
            }

            Section(header: Text(store.convert("最近日志 · \(diagnostics.entries.count)"))) {
                if diagnostics.entries.isEmpty {
                    Text("暂无日志")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(diagnostics.entries.reversed().enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .foregroundStyle(.primary)
                    }
                }
            }
        }
        .navigationTitle(store.convert("诊断日志"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("复制") {
                    UIPasteboard.general.string = diagnostics.exportText
                    store.showToast("已复制诊断日志")
                }
                .disabled(diagnostics.entries.isEmpty)
                Button("清空") {
                    diagnostics.clear()
                }
                .disabled(diagnostics.entries.isEmpty)
            }
        }
    }
}

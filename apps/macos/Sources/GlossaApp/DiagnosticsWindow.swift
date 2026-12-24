import AppKit
import GlossaCore
import SwiftUI

public struct DiagnosticsWindowView: View {
    @ObservedObject var store: DiagnosticsStore
    let onRefreshPermissions: () -> Void
    let onCopyReport: () -> Void

    private let paperBg = Color(red: 250 / 255, green: 249 / 255, blue: 245 / 255)
    private let borderColor = Color(red: 224 / 255, green: 228 / 255, blue: 220 / 255)

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("取词诊断")
                        .font(.system(size: 16, weight: .semibold))
                    Text("权限：\(store.isAXTrusted ? "已开启" : "未开启")  ·  端侧翻译：\(store.translationStatus.rawValue)")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("刷新", action: onRefreshPermissions)
                Button("复制报告", action: onCopyReport)
                Button("清空") { store.clear() }
            }

            Divider()

            Text("按应用汇总（总触发 \(store.records.count) 次）")
                .font(.system(size: 13, weight: .semibold))

            let summaries = store.summariesByApp()
            if summaries.isEmpty {
                Text("暂无记录。划选英文并按快捷键触发。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 12)
            } else {
                VStack(spacing: 6) {
                    ForEach(summaries) { item in
                        HStack {
                            Text(item.appName)
                                .font(.system(size: 12, weight: .medium))
                                .frame(width: 130, alignment: .leading)
                            Text(item.bundleID)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(width: 210, alignment: .leading)
                            Text("总 \(item.totalCount)")
                                .frame(width: 50, alignment: .trailing)
                            Text("AX \(item.axCount)")
                                .frame(width: 55, alignment: .trailing)
                            Text("剪贴板 \(item.clipboardCount)")
                                .frame(width: 75, alignment: .trailing)
                            Text("失败 \(item.failedCount)")
                                .frame(width: 55, alignment: .trailing)
                            Text("上下文 \(item.contextRichCount)")
                                .frame(width: 75, alignment: .trailing)
                            Text(String(format: "%.1fms", item.medianTotalMs))
                                .font(.system(size: 11, design: .monospaced))
                                .frame(width: 65, alignment: .trailing)
                        }
                        .font(.system(size: 12))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(borderColor, lineWidth: 1))
                    }
                }
            }

            Divider()

            Text("最近触发流水")
                .font(.system(size: 13, weight: .semibold))

            List(store.records.prefix(30)) { rec in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(rec.appName)
                            .font(.system(size: 12, weight: .semibold))
                        Text("[\(rec.channel.rawValue)]")
                            .font(.system(size: 11))
                            .foregroundStyle(rec.channel == .failed || rec.channel == .blocked ? .red : .secondary)
                        Text(rec.contextLevel.rawValue)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(String(format: "%.1fms", rec.timing.totalLocalMs))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    if let err = rec.errorHint {
                        Text(err)
                            .font(.system(size: 11))
                            .foregroundStyle(.red)
                    } else {
                        Text(rec.normalization.normalizedText)
                            .font(.system(size: 12))
                            .lineLimit(2)
                    }
                }
                .padding(.vertical, 2)
            }
            .listStyle(.inset)
        }
        .padding(18)
        .frame(minWidth: 780, minHeight: 520)
        .background(paperBg)
        .preferredColorScheme(.light)
        .tint(Color(red: 45 / 255, green: 90 / 255, blue: 74 / 255))
    }
}

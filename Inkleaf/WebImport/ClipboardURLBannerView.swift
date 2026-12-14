import SwiftUI
import UIKit

/// 静默剪贴板网页链接检测辅助工具。
///
/// 仅在检测阶段调用 iOS 17 `UIPasteboard.general.detectPatterns(for: [.probableWebURL])`，
/// 绝不读取剪贴板正文内容，从而避免触发系统粘贴确认弹窗；
/// 仅在用户主动点击「一键导入」后再读取实际链接。
enum ClipboardURLDetector {
    /// UI 测试启动参数：`-ui-test-clipboard-url <url>`，用于在模拟器中稳定复现剪贴板横幅。
    static var testClipboardURL: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-ui-test-clipboard-url"),
              args.indices.contains(index + 1)
        else {
            return nil
        }
        let value = args[index + 1].trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    struct DetectionResult: Equatable, Sendable {
        let hasWebURL: Bool
        let changeCount: Int
    }

    /// 静默检测剪贴板是否包含疑似网页链接。
    @MainActor
    static func detectProbableWebURL() async -> DetectionResult {
        if testClipboardURL != nil {
            return DetectionResult(hasWebURL: true, changeCount: -1)
        }
        let pasteboard = UIPasteboard.general
        let changeCount = pasteboard.changeCount
        guard pasteboard.hasStrings || pasteboard.hasURLs else {
            return DetectionResult(hasWebURL: false, changeCount: changeCount)
        }
        let hasPattern: Bool = await withCheckedContinuation { continuation in
            pasteboard.detectPatterns(for: [.probableWebURL]) { result in
                switch result {
                case .success(let patterns):
                    continuation.resume(returning: patterns.contains(.probableWebURL))
                case .failure:
                    continuation.resume(returning: false)
                }
            }
        }
        return DetectionResult(hasWebURL: hasPattern, changeCount: changeCount)
    }

    /// 仅在用户主动点击「一键导入」后调用，读取剪贴板中的链接文本。
    @MainActor
    static func readClipboardURLForImport() -> String? {
        if let testURL = testClipboardURL {
            return testURL
        }
        let pasteboard = UIPasteboard.general
        if let url = pasteboard.url {
            return url.absoluteString
        }
        if let text = pasteboard.string?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty {
            return text
        }
        return nil
    }
}

/// 书库顶部静默剪贴板链接一键导入横幅。
struct ClipboardURLBannerView: View {
    var onImport: () -> Void
    var onDismiss: () -> Void

    private let accentBlue = Color(red: 0.20, green: 0.43, blue: 0.95)

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "globe")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(accentBlue.gradient, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("检测到剪贴板中的网页链接")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text("可一键排版为可手写批注的矢量 PDF 笔记")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button(action: onImport) {
                Text("一键导入")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(accentBlue.gradient, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("library.clipboardURLBanner.import")

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(0.06), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("忽略剪贴板链接")
            .accessibilityIdentifier("library.clipboardURLBanner.dismiss")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(accentBlue.opacity(0.24), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.05), radius: 6, y: 2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("library.clipboardURLBanner")
    }
}

#Preview {
    ClipboardURLBannerView(onImport: {}, onDismiss: {})
        .padding()
}

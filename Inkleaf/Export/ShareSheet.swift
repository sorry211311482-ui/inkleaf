import SwiftUI
import UIKit

/// 待分享的导出文件。
struct ExportedFile: Identifiable {
    let id = UUID()
    let url: URL
}

/// 系统分享面板（可存储到文件、照片或打印）。
struct ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

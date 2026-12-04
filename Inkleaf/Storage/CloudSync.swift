import Foundation

/// iCloud 同步的最小封装：
/// 有 ubiquity 容器时用 NSFileCoordinator 把笔记本目录镜像到 iCloud；
/// 没有容器（未登录 / 未配置 entitlement / 模拟器）时平滑回退为纯本地，不报错。
enum CloudSync {
    static func ubiquityNotebooksURL(fileManager: FileManager = .default) -> URL? {
        fileManager.url(forUbiquityContainerIdentifier: nil)?
            .appendingPathComponent("Documents/Notebooks", isDirectory: true)
    }

    @discardableResult
    static func mirror(notebookDirectory: URL, to container: URL?) -> Bool {
        guard let container else { return false }
        let destination = container.appendingPathComponent(
            notebookDirectory.lastPathComponent,
            isDirectory: true
        )
        var coordinatorError: NSError?
        var copied = false
        NSFileCoordinator().coordinate(
            writingItemAt: destination,
            options: .forReplacing,
            error: &coordinatorError
        ) { url in
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try? FileManager.default.removeItem(at: url)
            copied = (try? FileManager.default.copyItem(at: notebookDirectory, to: url)) != nil
        }
        return copied
    }
}

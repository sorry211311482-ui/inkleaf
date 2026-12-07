import Foundation
import PencilKit

/// 编辑器搜索索引的防抖调度器。
///
/// 自身不参与 SwiftUI 状态更新：快速书写时只取消上一轮等待、重新计时，避免
/// 每次笔迹变化都直接修改视图状态。真正的索引计算交给串行化的
/// `NotebookTextIndexUpdater`，旧 OCR 结果按笔迹指纹合并。
@MainActor
final class NotebookSearchIndexCoordinator {
    private var task: Task<Void, Never>?
    private var generation = 0

    func schedule(
        notebookID: UUID,
        document: NotebookDocument,
        drawings: [UUID: PKDrawing],
        directory: URL,
        pdfURL: @escaping (UUID) -> URL?,
        delayNanoseconds: UInt64,
        onCompleted: (@MainActor () -> Void)? = nil
    ) {
        task?.cancel()
        generation += 1
        let generation = generation
        task = Task { @MainActor [weak self] in
            if delayNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: delayNanoseconds)
            }
            guard !Task.isCancelled, let self, generation == self.generation else { return }
            _ = await NotebookTextIndexUpdater.shared.update(
                notebookID: notebookID,
                document: document,
                drawings: drawings,
                directory: directory,
                pdfURL: pdfURL
            )
            guard !Task.isCancelled, generation == self.generation else { return }
            onCompleted?()
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        generation += 1
    }
}

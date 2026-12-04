import Foundation
import Darwin
import PencilKit

/// 仅用于性能验收的进程内存探针与 200 页测试数据生成器。
/// 只有带 `-perfProbe` / `-seedPerformanceNotebook <页数>` 启动参数时才启用。
enum PerformanceProbe {
    static var isEnabled: Bool {
        CommandLine.arguments.contains("-perfProbe")
    }

    /// 从启动参数读取要生成的性能测试页数。
    static var seededPageCount: Int {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "-seedPerformanceNotebook"),
              arguments.indices.contains(index + 1),
              let count = Int(arguments[index + 1]), count > 0
        else { return 0 }
        return count
    }

    /// 当前进程的物理内存占用（MB）。
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
        )
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Double(info.phys_footprint) / 1024 / 1024
    }
}

/// 生成带笔迹的多页笔记本，供 #95 的 200 页压测使用。
enum PerformanceFixture {
    static func makeNotebook(pageCount: Int) -> Notebook {
        var notebook = Notebook(name: "性能测试 \(pageCount) 页", cover: .slate,
                                paper: .grid, paperFormat: PaperFormat(size: .a4, color: .white))
        notebook.pageCount = pageCount
        let store = NotebookStore(notebookID: notebook.id)
        let pages = (0..<pageCount).map { _ in
            Page(template: .grid, paperFormat: notebook.paperFormat)
        }
        let document = NotebookDocument(id: notebook.id, name: notebook.name, pages: pages)
        try? store.save(document)
        for (index, page) in pages.enumerated() {
            autoreleasepool {
                try? store.saveDrawing(drawing(for: index), pageID: page.id)
            }
        }
        return notebook
    }

    /// 每页 24 条笔迹、每条 24 个点，用来制造接近真实的多页负载。
    private static func drawing(for pageIndex: Int) -> PKDrawing {
        let strokes: [PKStroke] = (0..<24).map { strokeIndex in
            let points = (0..<24).map { pointIndex -> PKStrokePoint in
                let x = CGFloat(60 + pointIndex * 20)
                let y = CGFloat(80 + strokeIndex * 34 + (pointIndex % 4) * 3)
                return PKStrokePoint(
                    location: CGPoint(x: x, y: y),
                    timeOffset: TimeInterval(pointIndex) * 0.01,
                    size: CGSize(width: 2.5, height: 2.5),
                    opacity: 1,
                    force: 0.6,
                    azimuth: 0,
                    altitude: .pi / 2
                )
            }
            let path = PKStrokePath(controlPoints: points, creationDate: Date())
            let ink = PKInk(.pen, color: pageIndex.isMultiple(of: 2) ? .black : .blue)
            return PKStroke(ink: ink, path: path)
        }
        return PKDrawing(strokes: strokes)
    }
}

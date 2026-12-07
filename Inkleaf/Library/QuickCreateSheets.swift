import PhotosUI
import SwiftUI
import UIKit
import VisionKit

// MARK: - 1. 新建无限白板面板

struct NewWhiteboardSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var template: PaperTemplate = .dotted
    @State private var color: PaperColor = .white

    let onCreate: (String, PaperTemplate, PaperColor) -> Void

    private let boardTemplates: [(PaperTemplate, String)] = [
        (.dotted, "点阵白板"),
        (.grid, "方格白板"),
        (.engineeringGrid, "坐标蓝图"),
        (.blank, "纯白画布")
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // 实时宽幅白板预览
                    VStack(spacing: 8) {
                        ZStack(alignment: .topTrailing) {
                            PaperTemplateThumbnailView(template: template, color: color, paperSize: .whiteboard)
                                .aspectRatio(4.0 / 3.0, contentMode: .fit)
                                .frame(maxHeight: 168)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                                }
                                .shadow(color: .black.opacity(0.12), radius: 8, y: 4)

                            Label("无边漫游 45%–400%", systemImage: "infinity")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.ultraThinMaterial, in: Capsule())
                                .padding(10)
                        }
                        Text("宽幅二维自由画布，适合长链数学公式推导与架构脑图")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("名称")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        TextField("未命名白板", text: $name)
                            .padding(12)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .accessibilityIdentifier("newWhiteboard.name")
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("白板底纹")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 12)], spacing: 12) {
                            ForEach(boardTemplates, id: \.0.id) { item in
                                let selected = template == item.0
                                Button {
                                    withAnimation(.easeOut(duration: 0.15)) { template = item.0 }
                                } label: {
                                    VStack(spacing: 6) {
                                        PaperTemplateThumbnailView(template: item.0, color: color, paperSize: .whiteboard)
                                            .aspectRatio(4.0 / 3.0, contentMode: .fit)
                                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                            .overlay {
                                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                    .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.14), lineWidth: selected ? 2.5 : 0.8)
                                            }
                                        Text(item.1)
                                            .font(.caption.weight(selected ? .semibold : .regular))
                                            .foregroundStyle(selected ? Color.accentColor : .secondary)
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("newWhiteboard.template.\(item.0.rawValue)")
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("画布底色")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        HStack(spacing: 14) {
                            ForEach(PaperColor.allCases) { option in
                                Button {
                                    withAnimation(.easeOut(duration: 0.15)) { color = option }
                                } label: {
                                    VStack(spacing: 5) {
                                        Circle()
                                            .fill(option.surface)
                                            .frame(width: 28, height: 28)
                                            .overlay {
                                                Circle().strokeBorder(Color.primary.opacity(0.22), lineWidth: 1)
                                            }
                                            .overlay {
                                                if color == option {
                                                    Circle().strokeBorder(Color.accentColor, lineWidth: 2.5).padding(-3)
                                                }
                                            }
                                        Text(option.title)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("newWhiteboard.color.\(option.rawValue)")
                            }
                        }
                    }
                }
                .padding(18)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("新建无限白板")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") {
                        onCreate(name, template, color)
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .accessibilityIdentifier("newWhiteboard.create")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - 2. 新建学习闪卡组面板

struct NewStudySetSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var cover: CoverStyle = .brightSky
    @State private var color: PaperColor = .cream
    @State private var cardCount: Int = 5

    let onCreate: (String, CoverStyle, PaperColor, Int) -> Void

    private let presetCounts = [3, 5, 10, 20]
    private let deckCovers: [CoverStyle] = [.brightSky, .brightMint, .brightLemon, .brightCoral, .mathBlueprint, .kraftClassic]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 16) {
                        PaperTemplateThumbnailView(template: .flashcard, color: color, paperSize: .landscapeB5)
                            .frame(width: 148, height: 106)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 1.5)
                            }
                            .shadow(color: .black.opacity(0.12), radius: 6, y: 3)

                        VStack(alignment: .leading, spacing: 6) {
                            Label("手写问答闪卡", systemImage: "rectangle.stack.fill")
                                .font(.headline)
                            Text("上半区手写定理/问题，下半区手写证明/答案。进入编辑器后点击顶栏「练习闪卡」即可一键遮盖答案自测。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(14)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                    VStack(alignment: .leading, spacing: 8) {
                        Text("卡组名称")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        TextField("例如：泛函分析核心定理、英语高频词", text: $name)
                            .padding(12)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .accessibilityIdentifier("newStudySet.name")
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("初始卡片张数")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            ForEach(presetCounts, id: \.self) { count in
                                let active = cardCount == count
                                Button {
                                    cardCount = count
                                } label: {
                                    Text("\(count) 张")
                                        .font(.subheadline.weight(active ? .semibold : .medium))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 9)
                                        .background(
                                            active ? Color.accentColor.opacity(0.16) : Color(uiColor: .secondarySystemGroupedBackground),
                                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        )
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .strokeBorder(active ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: 1.2)
                                        }
                                        .foregroundStyle(active ? Color.accentColor : .primary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("newStudySet.count.\(count)")
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("卡片底色与封面色")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        HStack(spacing: 12) {
                            ForEach([PaperColor.cream, .white, .sage, .dark]) { opt in
                                Button {
                                    color = opt
                                } label: {
                                    Circle()
                                        .fill(opt.surface)
                                        .frame(width: 28, height: 28)
                                        .overlay { Circle().strokeBorder(Color.primary.opacity(0.22), lineWidth: 1) }
                                        .overlay {
                                            if color == opt {
                                                Circle().strokeBorder(Color.accentColor, lineWidth: 2.5).padding(-3)
                                            }
                                        }
                                }
                                .buttonStyle(.plain)
                            }
                            Divider().frame(height: 22)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(deckCovers) { cov in
                                        Button {
                                            cover = cov
                                        } label: {
                                            CoverView(cover: cov, showsBookPagesEdge: false)
                                                .frame(width: 34, height: 42)
                                                .overlay {
                                                    if cover == cov {
                                                        RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 2)
                                                    }
                                                }
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(18)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("新建学习闪卡组")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") {
                        onCreate(name, cover, color, cardCount)
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .accessibilityIdentifier("newStudySet.create")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - 3. VisionKit 实机文档扫描相机 + 模拟器回退面板

struct DocumentScannerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var fallbackPhotos: [PhotosPickerItem] = []

    let onScannedImages: ([UIImage], String) -> Void

    var body: some View {
        if VNDocumentCameraViewController.isSupported {
            SystemDocumentCameraRepresentable(
                onCompleted: { images in
                    dismiss()
                    if !images.isEmpty {
                        let formatter = DateFormatter()
                        formatter.dateFormat = "MM-dd HH:mm"
                        onScannedImages(images, "扫描文稿 \(formatter.string(from: Date()))")
                    }
                },
                onCancel: {
                    dismiss()
                }
            )
            .ignoresSafeArea()
        } else {
            NavigationStack {
                VStack(spacing: 18) {
                    Image(systemName: "doc.viewfinder")
                        .font(.system(size: 52, weight: .light))
                        .foregroundStyle(Color.accentColor)
                        .padding(.top, 24)

                    Text("相机扫描文稿")
                        .font(.title3.weight(.bold))

                    Text("连接 iPad 真机时将直接调起系统自动边缘矫正文档扫描仪；当前环境可从相册多选讲义照片直接合成扫描本。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)

                    PhotosPicker(selection: $fallbackPhotos, maxSelectionCount: 24, matching: .images) {
                        Label("从相册选择照片合成文稿", systemImage: "photo.on.rectangle.angled")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                            .background(Color.accentColor, in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("scanner.pickPhotos")

                    Button {
                        let sample = Self.makeSampleScannedSheet()
                        dismiss()
                        onScannedImages([sample], "扫描讲义示例")
                    } label: {
                        Label("生成示例扫描页体验批注", systemImage: "sparkles.rectangle.stack")
                            .font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("scanner.createSample")

                    Spacer()
                }
                .padding()
                .navigationTitle("扫描文稿")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { dismiss() }
                    }
                }
            }
            .presentationDetents([.medium])
            .onChange(of: fallbackPhotos) { _, items in
                guard !items.isEmpty else { return }
                Task {
                    var loaded: [UIImage] = []
                    for item in items {
                        if let data = try? await item.loadTransferable(type: Data.self),
                           let img = UIImage(data: data) {
                            loaded.append(img)
                        }
                    }
                    await MainActor.run {
                        dismiss()
                        if !loaded.isEmpty {
                            let formatter = DateFormatter()
                            formatter.dateFormat = "MM-dd HH:mm"
                            onScannedImages(loaded, "图像讲义 \(formatter.string(from: Date()))")
                        }
                    }
                }
            }
        }
    }

    private static func makeSampleScannedSheet() -> UIImage {
        let size = CGSize(width: 595, height: 842)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor(red: 0.99, green: 0.99, blue: 0.98, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            let titleAttr: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 22, weight: .bold),
                .foregroundColor: UIColor(white: 0.14, alpha: 1)
            ]
            ("已扫描讲义 · 可直接用 Apple Pencil 批注" as NSString).draw(
                at: CGPoint(x: 48, y: 56),
                withAttributes: titleAttr
            )
            ctx.cgContext.setStrokeColor(UIColor(white: 0.82, alpha: 1).cgColor)
            ctx.cgContext.setLineWidth(1)
            for idx in 0..<24 {
                let y = CGFloat(120 + idx * 28)
                ctx.cgContext.move(to: CGPoint(x: 48, y: y))
                ctx.cgContext.addLine(to: CGPoint(x: size.width - 48, y: y))
            }
            ctx.cgContext.strokePath()
        }
    }
}

private struct SystemDocumentCameraRepresentable: UIViewControllerRepresentable {
    let onCompleted: ([UIImage]) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCompleted: onCompleted, onCancel: onCancel)
    }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let vc = VNDocumentCameraViewController()
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ uiViewController: VNDocumentCameraViewController, context: Context) {}

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let onCompleted: ([UIImage]) -> Void
        let onCancel: () -> Void

        init(onCompleted: @escaping ([UIImage]) -> Void, onCancel: @escaping () -> Void) {
            self.onCompleted = onCompleted
            self.onCancel = onCancel
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            var images: [UIImage] = []
            images.reserveCapacity(scan.pageCount)
            for idx in 0..<scan.pageCount {
                images.append(scan.imageOfPage(at: idx))
            }
            onCompleted(images)
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            onCancel()
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            onCancel()
        }
    }
}

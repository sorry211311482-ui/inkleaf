import PhotosUI
import SwiftUI
import UIKit

struct NotebookCreationRequest {
    var name: String
    var cover: CoverStyle
    var paper: PaperTemplate
    var paperFormat: PaperFormat
    var hasCoverPage: Bool
    var customCoverData: Data?
}

/// GoodNotes 风格新建笔记本面板：上半区「封面 + 纸张」双联立体实时预览与快捷规格开关，下半区分类封面/纸张微缩画廊。
struct NewNotebookSheet: View {
    enum GalleryFocus: String, CaseIterable {
        case all
        case cover
        case paper
    }

    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var cover: CoverStyle
    @State private var paper: PaperTemplate
    @State private var paperFormat: PaperFormat
    @State private var hasCoverPage: Bool
    @State private var galleryFocus: GalleryFocus = .all
    @State private var selectedCoverCategory: CoverCategory? = nil
    @State private var selectedPaperCategory: PaperTemplateCategory? = nil
    @State private var selectedPhotoItem: PhotosPickerItem? = nil
    @State private var customCoverData: Data? = nil
    @State private var customCoverPreview: UIImage? = nil

    private let onCreateDetailed: (NotebookCreationRequest) -> Void

    private static var isResetLibraryTestHarness: Bool {
        let args = ProcessInfo.processInfo.arguments
        return args.contains("-resetLibrary") && !args.contains("-enableDefaultCoverInTests")
    }

    init(onCreate: @escaping (String, CoverStyle, PaperTemplate, PaperFormat) -> Void) {
        self.init { req in
            onCreate(req.name, req.cover, req.paper, req.paperFormat)
        }
    }

    init(onCreateDetailed: @escaping (NotebookCreationRequest) -> Void) {
        self.onCreateDetailed = onCreateDetailed
        if Self.isResetLibraryTestHarness {
            _cover = State(initialValue: .forest)
            _paper = State(initialValue: .lined)
            _paperFormat = State(initialValue: PaperFormat(size: .a4, color: .white))
            _hasCoverPage = State(initialValue: false)
        } else {
            let defaults = UserDefaults.standard
            let savedCover = defaults.string(forKey: "newNotebook.lastCover")
                .flatMap(CoverStyle.init(rawValue:)) ?? .kraftClassic
            let savedPaper = defaults.string(forKey: "newNotebook.lastPaper")
                .flatMap(PaperTemplate.init(rawValue:)) ?? .lined
            let savedSize = defaults.string(forKey: "newNotebook.lastSize")
                .flatMap(PaperSize.init(rawValue:)) ?? .a4
            let savedColor = defaults.string(forKey: "newNotebook.lastColor")
                .flatMap(PaperColor.init(rawValue:)) ?? .cream
            let savedHasCover = defaults.object(forKey: "newNotebook.lastHasCover") as? Bool ?? true
            _cover = State(initialValue: savedCover)
            _paper = State(initialValue: savedPaper)
            _paperFormat = State(initialValue: PaperFormat(
                size: savedSize == .whiteboard ? .a4 : savedSize,
                color: savedColor
            ))
            _hasCoverPage = State(initialValue: savedHasCover)
        }
    }

    private var isLandscape: Bool {
        paperFormat.size.isLandscape
    }

    private var previewCardSize: CGSize {
        isLandscape ? CGSize(width: 118, height: 86) : CGSize(width: 86, height: 116)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                topStageSection
                Divider()
                galleryScrollSection
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("新建笔记本")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        commitCreate()
                    } label: {
                        Text("创建")
                            .fontWeight(.semibold)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .accessibilityIdentifier("newNotebook.create")
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self),
                   let img = UIImage(data: data) {
                    await MainActor.run {
                        customCoverData = data
                        customCoverPreview = img
                        hasCoverPage = true
                    }
                }
            }
        }
    }

    // MARK: - 上半区：双联立体实时预览舞台 + 规格面板

    private var topStageSection: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "character.cursor.ibeam")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.secondary)
                TextField("未命名笔记本", text: $name)
                    .font(.body.weight(.semibold))
                    .submitLabel(.done)
                    .accessibilityIdentifier("newNotebook.name")
                if !name.isEmpty {
                    Button {
                        name = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 18) {
                    dualPreviewCards
                    rightControlsColumn
                }
                VStack(spacing: 12) {
                    dualPreviewCards
                    rightControlsColumn
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private var dualPreviewCards: some View {
        HStack(spacing: 12) {
            // 封面实时预览槽位
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    galleryFocus = galleryFocus == .cover ? .all : .cover
                }
            } label: {
                VStack(spacing: 7) {
                    Text("封面")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ZStack {
                        CoverView(cover: cover, customImage: customCoverPreview)
                            .frame(width: previewCardSize.width, height: previewCardSize.height)
                            .opacity(hasCoverPage ? 1.0 : 0.34)
                            .saturation(hasCoverPage ? 1.0 : 0.25)
                            .shadow(color: .black.opacity(0.16), radius: 6, y: 3)

                        if !hasCoverPage {
                            Text("无封面")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                    }
                    .frame(width: 124, height: 120)

                    Text(!hasCoverPage ? "直接显示首页" : (customCoverPreview != nil ? "自选图封面" : cover.title))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Capsule()
                        .fill(galleryFocus == .cover ? Color.accentColor : Color.clear)
                        .frame(width: 36, height: 3)
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 8)
                .background(
                    galleryFocus == .cover
                        ? Color(uiColor: .secondarySystemGroupedBackground)
                        : Color(uiColor: .secondarySystemGroupedBackground).opacity(0.55),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("newNotebook.tab.cover")

            // 纸张实时预览槽位
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    galleryFocus = galleryFocus == .paper ? .all : .paper
                }
            } label: {
                VStack(spacing: 7) {
                    Text("纸张")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ZStack {
                        PaperTemplateThumbnailView(
                            template: paper,
                            color: paperFormat.color,
                            paperSize: paperFormat.size
                        )
                        .frame(width: previewCardSize.width, height: previewCardSize.height)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.black.opacity(0.10), lineWidth: 0.8)
                        }
                        .shadow(color: .black.opacity(0.13), radius: 5, y: 3)
                    }
                    .frame(width: 124, height: 120)

                    Text(paper.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Capsule()
                        .fill(galleryFocus == .paper ? Color.accentColor : Color.clear)
                        .frame(width: 36, height: 3)
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 8)
                .background(
                    galleryFocus == .paper
                        ? Color(uiColor: .secondarySystemGroupedBackground)
                        : Color(uiColor: .secondarySystemGroupedBackground).opacity(0.55),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("newNotebook.tab.paper")
        }
        .animation(.spring(duration: 0.24), value: isLandscape)
    }

    private var rightControlsColumn: some View {
        VStack(spacing: 8) {
            // 1. GoodNotes 真封面页开关
            HStack {
                Label("封面页", systemImage: "book.closed")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Toggle("封面页", isOn: $hasCoverPage)
                    .labelsHidden()
                    .accessibilityIdentifier("newNotebook.hasCover")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

            // 2. 纵横向一键切换 + 纸张尺寸菜单
            HStack(spacing: 8) {
                Menu {
                    ForEach([PaperSize.a4, .b5, .letter, .roll]) { baseSize in
                        Button {
                            if baseSize == .roll {
                                paperFormat.size = .roll
                            } else {
                                paperFormat.size = baseSize.withOrientation(landscape: isLandscape)
                            }
                        } label: {
                            Label(
                                baseSize.title,
                                systemImage: paperFormat.size.shortTitle == baseSize.shortTitle ? "checkmark" : "doc"
                            )
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(paperFormat.size.shortTitle)
                            .font(.subheadline.weight(.semibold))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.primary)
                }
                .accessibilityIdentifier("newNotebook.paperSize")

                Spacer(minLength: 4)

                if paperFormat.size != .roll {
                    HStack(spacing: 3) {
                        orientationButton(title: "纵向", icon: "rectangle.portrait", landscape: false, id: "newNotebook.orientation.portrait")
                        orientationButton(title: "横向", icon: "rectangle", landscape: true, id: "newNotebook.orientation.landscape")
                    }
                    .padding(3)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

            // 3. 纸张护眼底色圆点切换
            HStack {
                Text("底色")
                    .font(.subheadline.weight(.medium))
                Spacer()
                HStack(spacing: 10) {
                    ForEach(PaperColor.allCases) { colorOption in
                        Button {
                            withAnimation(.easeOut(duration: 0.15)) {
                                paperFormat.color = colorOption
                            }
                        } label: {
                            Circle()
                                .fill(colorOption.surface)
                                .frame(width: 22, height: 22)
                                .overlay {
                                    Circle()
                                        .strokeBorder(Color.primary.opacity(0.22), lineWidth: 1)
                                }
                                .overlay {
                                    if paperFormat.color == colorOption {
                                        Circle()
                                            .strokeBorder(Color.accentColor, lineWidth: 2.5)
                                            .padding(-3)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(colorOption.title)
                        .accessibilityIdentifier("newNotebook.paperColor.\(colorOption.rawValue)")
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("newNotebook.paperColor")
        }
        .frame(maxWidth: .infinity)
    }

    private func orientationButton(title: String, icon: String, landscape: Bool, id: String) -> some View {
        let active = isLandscape == landscape
        return Button {
            withAnimation(.spring(duration: 0.22)) {
                paperFormat.size = paperFormat.size.withOrientation(landscape: landscape)
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.caption2.weight(.semibold))
                Text(title)
                    .font(.caption.weight(active ? .semibold : .medium))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                active ? Color(uiColor: .systemBackground) : Color.clear,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .foregroundStyle(active ? .primary : .secondary)
            .shadow(color: .black.opacity(active ? 0.08 : 0), radius: 2, y: 1)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    // MARK: - 下半区：分类封面与纸张画廊

    private var galleryScrollSection: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if galleryFocus != .paper {
                    coverGallerySection
                }
                if galleryFocus != .cover {
                    paperGallerySection
                }
            }
            .padding(18)
        }
        .background(Color(uiColor: .systemBackground))
    }

    private var visibleCovers: [CoverStyle] {
        guard let selectedCoverCategory else { return CoverStyle.allCases }
        return CoverStyle.allCases.filter { $0.category == selectedCoverCategory }
    }

    private var coverGallerySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("封面模板")
                    .font(.headline.weight(.bold))
                Spacer()
                PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                    Label("相册自选图", systemImage: "photo.badge.plus")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("newNotebook.customCoverPicker")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    filterPill(title: "全部 (\(CoverStyle.allCases.count))", isSelected: selectedCoverCategory == nil) {
                        selectedCoverCategory = nil
                    }
                    ForEach(CoverCategory.allCases) { cat in
                        filterPill(title: cat.title, isSelected: selectedCoverCategory == cat) {
                            selectedCoverCategory = cat
                        }
                    }
                }
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: isLandscape ? 116 : 92), spacing: 14)], spacing: 16) {
                ForEach(visibleCovers) { style in
                    coverCard(style)
                }
            }
        }
    }

    private func coverCard(_ style: CoverStyle) -> some View {
        let isSelected = customCoverPreview == nil && cover == style
        return Button {
            withAnimation(.easeOut(duration: 0.16)) {
                customCoverData = nil
                customCoverPreview = nil
                cover = style
                if !Self.isResetLibraryTestHarness && !hasCoverPage {
                    hasCoverPage = true
                }
            }
        } label: {
            VStack(spacing: 6) {
                ZStack(alignment: .bottom) {
                    CoverView(cover: style)
                        .aspectRatio(isLandscape ? 4.0 / 3.0 : 3.0 / 4.0, contentMode: .fit)
                        .overlay {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(Color.accentColor, lineWidth: 2.5)
                            }
                        }
                        .shadow(color: .black.opacity(0.10), radius: 3, y: 2)

                    if isSelected {
                        selectionCheckBadge
                            .padding(.bottom, 6)
                    }
                }

                Text(style.title)
                    .font(.caption2.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("newNotebook.cover.\(style.rawValue)")
        .accessibilityValue(isSelected ? "已选择" : "")
    }

    private var visiblePapers: [PaperTemplate] {
        guard let selectedPaperCategory else { return PaperTemplate.allCases }
        return PaperTemplate.allCases.filter { $0.category == selectedPaperCategory }
    }

    private var paperGallerySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("纸张模板")
                    .font(.headline.weight(.bold))
                Spacer()
                Text(isLandscape ? "横向预览" : "纵向预览")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    filterPill(title: "全部 (\(PaperTemplate.allCases.count))", isSelected: selectedPaperCategory == nil) {
                        selectedPaperCategory = nil
                    }
                    ForEach(PaperTemplateCategory.allCases) { cat in
                        filterPill(title: cat.title, isSelected: selectedPaperCategory == cat) {
                            selectedPaperCategory = cat
                        }
                    }
                }
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: isLandscape ? 116 : 92), spacing: 14)], spacing: 16) {
                ForEach(visiblePapers) { templateOption in
                    paperCard(templateOption)
                }
            }
        }
    }

    private func paperCard(_ templateOption: PaperTemplate) -> some View {
        let isSelected = paper == templateOption
        return Button {
            withAnimation(.easeOut(duration: 0.16)) {
                paper = templateOption
            }
        } label: {
            VStack(spacing: 6) {
                ZStack(alignment: .bottom) {
                    PaperTemplateThumbnailView(
                        template: templateOption,
                        color: paperFormat.color,
                        paperSize: paperFormat.size
                    )
                    .aspectRatio(isLandscape ? 4.0 / 3.0 : 3.0 / 4.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                isSelected ? Color.accentColor : Color.primary.opacity(0.14),
                                lineWidth: isSelected ? 2.5 : 0.8
                            )
                    }
                    .shadow(color: .black.opacity(0.08), radius: 3, y: 1)

                    if isSelected {
                        selectionCheckBadge
                            .padding(.bottom, 6)
                    }
                }

                Text(templateOption.title)
                    .font(.caption2.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(templateOption.title)
        .accessibilityIdentifier("newNotebook.paper.\(templateOption.rawValue)")
        .accessibilityValue(isSelected ? "已选择" : "")
    }

    private var selectionCheckBadge: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(Color.accentColor, in: Circle())
            .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
    }

    private func filterPill(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.15)) { action() }
        } label: {
            Text(title)
                .font(.caption.weight(isSelected ? .semibold : .medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    isSelected ? Color.accentColor : Color(uiColor: .secondarySystemGroupedBackground),
                    in: Capsule()
                )
                .foregroundStyle(isSelected ? Color.white : .primary)
        }
        .buttonStyle(.plain)
    }

    private func commitCreate() {
        if !Self.isResetLibraryTestHarness {
            let defaults = UserDefaults.standard
            defaults.set(cover.rawValue, forKey: "newNotebook.lastCover")
            defaults.set(paper.rawValue, forKey: "newNotebook.lastPaper")
            defaults.set(paperFormat.size.rawValue, forKey: "newNotebook.lastSize")
            defaults.set(paperFormat.color.rawValue, forKey: "newNotebook.lastColor")
            defaults.set(hasCoverPage, forKey: "newNotebook.lastHasCover")
        }
        onCreateDetailed(
            NotebookCreationRequest(
                name: name,
                cover: cover,
                paper: paper,
                paperFormat: paperFormat,
                hasCoverPage: hasCoverPage,
                customCoverData: hasCoverPage ? customCoverData : nil
            )
        )
        dismiss()
    }
}

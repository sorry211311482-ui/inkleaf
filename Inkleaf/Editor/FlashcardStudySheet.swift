import SwiftUI
import UIKit

/// 学习闪卡组交互式遮盖自测复习面板：先看上半幅手写问题，点击揭晓下半幅手写答案并标记掌握度。
struct FlashcardStudySheet: View {
    enum Rating {
        case again
        case good
        case mastered
    }

    @Environment(\.dismiss) private var dismiss
    let notebookName: String
    let model: EditorModel

    @State private var queue: [Page] = []
    @State private var currentIndex: Int = 0
    @State private var isAnswerRevealed: Bool = false
    @State private var masteredIDs: Set<UUID> = []
    @State private var reviewAgainIDs: [Page] = []
    @State private var renderedCard: UIImage? = nil

    private var studyPages: [Page] {
        model.pages.filter { !$0.isCoverPage }
    }

    private var currentCard: Page? {
        guard queue.indices.contains(currentIndex) else { return nil }
        return queue[currentIndex]
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color(uiColor: .systemGroupedBackground).ignoresSafeArea()

                if let card = currentCard {
                    activeStudyCardView(card)
                } else {
                    summaryView
                }
            }
            .navigationTitle("\(notebookName) · 闪卡练习")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                        .accessibilityIdentifier("flashcardStudy.close")
                }
                if currentCard != nil {
                    ToolbarItem(placement: .principal) {
                        Text("第 \(currentIndex + 1) / \(max(1, queue.count)) 张 · 已掌握 \(masteredIDs.count)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("flashcardStudy.progress")
                    }
                }
            }
        }
        .onAppear {
            startFullRound()
        }
        .onChange(of: currentCard?.id) { _, _ in
            renderCurrentCard()
        }
    }

    private func activeStudyCardView(_ card: Page) -> some View {
        VStack(spacing: 20) {
            GeometryReader { proxy in
                let maxW = min(proxy.size.width - 36, 760)
                let aspect = max(0.5, card.effectiveAspectRatio)
                let fitH = min(proxy.size.height - 16, maxW / aspect)
                let fitW = fitH * aspect

                ZStack(alignment: .bottom) {
                    if let renderedCard {
                        Image(uiImage: renderedCard)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: fitW, height: fitH)
                    } else {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(card.paperFormat.color.surface)
                            .frame(width: fitW, height: fitH)
                    }

                    // 未揭晓时用磨砂幕布遮盖下半区 55% 的「ANSWER · 答案」区域
                    if !isAnswerRevealed {
                        Button {
                            withAnimation(.spring(duration: 0.26)) {
                                isAnswerRevealed = true
                            }
                        } label: {
                            VStack(spacing: 8) {
                                Image(systemName: "eye.fill")
                                    .font(.system(size: 24, weight: .semibold))
                                Text("轻点揭晓答案")
                                    .font(.headline)
                                Text("先在脑中默想或推导，再核对下半区答案")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(width: fitW, height: fitH * 0.55)
                            .background(.regularMaterial)
                            .overlay(alignment: .top) {
                                Divider()
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("flashcardStudy.reveal")
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.14), radius: 12, y: 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            // 底部操作栏
            if isAnswerRevealed {
                HStack(spacing: 14) {
                    ratingButton(title: "没记住 · 重来", icon: "arrow.counterclockwise", tint: .red, id: "flashcardStudy.rate.again") {
                        rateCurrent(.again)
                    }
                    ratingButton(title: "有点模糊", icon: "clock.arrow.circlepath", tint: .orange, id: "flashcardStudy.rate.good") {
                        rateCurrent(.good)
                    }
                    ratingButton(title: "已掌握", icon: "checkmark.circle.fill", tint: .green, id: "flashcardStudy.rate.mastered") {
                        rateCurrent(.mastered)
                    }
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 18)
            } else {
                Button {
                    withAnimation(.spring(duration: 0.26)) {
                        isAnswerRevealed = true
                    }
                } label: {
                    Label("显示答案", systemImage: "eye")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(maxWidth: 320)
                        .padding(.vertical, 13)
                        .background(Color.accentColor, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.bottom, 18)
                .accessibilityIdentifier("flashcardStudy.showAnswerButton")
            }
        }
        .padding(.top, 12)
    }

    private func ratingButton(title: String, icon: String, tint: Color, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                Text(title)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(tint.opacity(0.35), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    private var summaryView: some View {
        VStack(spacing: 16) {
            Image(systemName: reviewAgainIDs.isEmpty ? "checkmark.seal.fill" : "sparkles")
                .font(.system(size: 56))
                .foregroundStyle(reviewAgainIDs.isEmpty ? Color.green : Color.accentColor)

            Text(reviewAgainIDs.isEmpty ? "全部闪卡已掌握！" : "本轮练习完成")
                .font(.title2.weight(.bold))

            Text("共掌握 \(masteredIDs.count) / \(studyPages.count) 张卡片")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("flashcardStudy.summary")

            HStack(spacing: 12) {
                if !reviewAgainIDs.isEmpty {
                    Button {
                        queue = reviewAgainIDs
                        reviewAgainIDs = []
                        currentIndex = 0
                        isAnswerRevealed = false
                        renderCurrentCard()
                    } label: {
                        Label("专练未掌握 (\(reviewAgainIDs.count) 张)", systemImage: "arrow.triangle.2.circlepath")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 18)
                            .padding(.vertical, 11)
                            .background(Color.accentColor, in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("flashcardStudy.retryUnmastered")
                }

                Button("重新开始整组") {
                    masteredIDs.removeAll()
                    startFullRound()
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
            }
            .padding(.top, 6)
        }
        .padding(32)
    }

    private func startFullRound() {
        queue = studyPages
        reviewAgainIDs = []
        currentIndex = 0
        isAnswerRevealed = false
        renderCurrentCard()
    }

    private func rateCurrent(_ rating: Rating) {
        guard let card = currentCard else { return }
        switch rating {
        case .mastered:
            masteredIDs.insert(card.id)
        case .again, .good:
            if !reviewAgainIDs.contains(where: { $0.id == card.id }) {
                reviewAgainIDs.append(card)
            }
        }
        withAnimation(.easeInOut(duration: 0.2)) {
            isAnswerRevealed = false
            currentIndex += 1
        }
    }

    private func renderCurrentCard() {
        guard let card = currentCard else {
            renderedCard = nil
            return
        }
        model.ensureDrawingLoaded(card.id)
        let drawing = model.drawing(for: card.id)
        renderedCard = PageExporter.image(
            page: card,
            drawing: drawing,
            elements: card.elements,
            imageURL: model.imageURL(assetID:),
            width: 720,
            scale: 2,
            pdfURL: model.pdfURL(assetID:)
        )
    }
}

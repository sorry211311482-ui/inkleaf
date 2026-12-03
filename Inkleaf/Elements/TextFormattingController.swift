import SwiftUI
import UIKit

enum TextFont: String, CaseIterable, Identifiable {
    case system, georgia, monospaced

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "系统字体"
        case .georgia: return "Georgia"
        case .monospaced: return "等宽字体"
        }
    }

    func font(at size: CGFloat) -> UIFont {
        switch self {
        case .system: return .systemFont(ofSize: size)
        case .georgia: return UIFont(name: "Georgia", size: size) ?? .systemFont(ofSize: size)
        case .monospaced: return .monospacedSystemFont(ofSize: size, weight: .regular)
        }
    }
}

enum TextFormat {
    case font(TextFont)
    case size(CGFloat)
    case color(Color)
    case toggle(UIFontDescriptor.SymbolicTraits)
    case alignment(NSTextAlignment)
}

/// Applies formatting to the actual selection in the editor's UIKit text view.
final class TextFormattingController {
    weak var view: UITextView?
    var onChange: ((UITextView) -> Void)?

    func apply(_ format: TextFormat) {
        guard let view, let content = view.attributedText, content.length > 0 else { return }
        let selection = view.selectedRange.location == NSNotFound ? NSRange(location: 0, length: 0) : view.selectedRange
        let all = NSRange(location: 0, length: content.length)
        let intersection = NSIntersectionRange(selection, all)
        let range = intersection.length > 0 ? intersection : all
        let updated = NSMutableAttributedString(attributedString: content)

        switch format {
        case .font(let family):
            updateFonts(in: updated, range: range) { old in
                let base = family.font(at: old.pointSize)
                let traits = old.fontDescriptor.symbolicTraits.intersection([.traitBold, .traitItalic])
                return font(base, with: base.fontDescriptor.symbolicTraits.union(traits))
            }
        case .size(let size):
            updateFonts(in: updated, range: range) { UIFont(descriptor: $0.fontDescriptor, size: size) }
        case .color(let color):
            updated.addAttribute(.foregroundColor, value: UIColor(color), range: range)
        case .toggle(let trait):
            let first = content.attribute(.font, at: range.location, effectiveRange: nil) as? UIFont
            let enable = first?.fontDescriptor.symbolicTraits.contains(trait) != true
            updateFonts(in: updated, range: range) { old in
                var traits = old.fontDescriptor.symbolicTraits
                if enable { traits.insert(trait) }
                else { traits.remove(trait) }
                return font(old, with: traits)
            }
        case .alignment(let alignment):
            let paragraphs = (content.string as NSString).paragraphRange(for: range)
            updated.enumerateAttribute(.paragraphStyle, in: paragraphs) { value, span, _ in
                let style = (value as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle
                    ?? NSMutableParagraphStyle()
                style.alignment = alignment
                updated.addAttribute(.paragraphStyle, value: style, range: span)
            }
        }

        view.attributedText = updated
        view.selectedRange = selection
        onChange?(view)
    }

    private func updateFonts(in text: NSMutableAttributedString, range: NSRange, transform: (UIFont) -> UIFont) {
        text.enumerateAttribute(.font, in: range) { value, span, _ in
            let old = value as? UIFont ?? .systemFont(ofSize: TextElement.fontSize)
            text.addAttribute(.font, value: transform(old), range: span)
        }
    }

    private func font(_ base: UIFont, with traits: UIFontDescriptor.SymbolicTraits) -> UIFont {
        guard let descriptor = base.fontDescriptor.withSymbolicTraits(traits) else { return base }
        return UIFont(descriptor: descriptor, size: base.pointSize)
    }
}

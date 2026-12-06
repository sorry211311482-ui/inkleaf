import SwiftUI
import UIKit
import XCTest
@testable import Inkleaf

final class ChromeLaserTapeTests: XCTestCase {
    private let black = ElementColor(Color.black.resolve(in: EnvironmentValues()))

    func testLegacyElementsAndTapeRoundTrip() throws {
        let id = UUID()
        let oldText = """
        {"text":{"_0":{"id":"\(id.uuidString)","origin":[10,12],"width":120,"text":"legacy",
        "color":{"red":0,"green":0,"blue":0,"opacity":1}}}}
        """
        let legacy = try JSONDecoder().decode(PageElement.self, from: Data(oldText.utf8))
        guard case .text(let box) = legacy else { return XCTFail("Existing text should decode unchanged") }
        XCTAssertEqual(box.id, id)
        XCTAssertEqual(box.text, "legacy")

        let tape = TapeElement(start: CGPoint(x: 20, y: 40), end: CGPoint(x: 150, y: 45),
                               thickness: 26, color: black)
        let elements = [legacy, .tape(tape)]
        let encoded = try JSONEncoder().encode(elements)
        XCTAssertEqual(try JSONDecoder().decode([PageElement].self, from: encoded), elements)
        XCTAssertEqual(elements[1].id, tape.id)
        XCTAssertFalse(tape.isRevealed)
    }

    func testTapeRevealPersistsAndDeletionCanBeUndone() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = NotebookStore(directory: directory)
        let notebook = Notebook(name: "胶带", cover: .forest, paper: .lined)
        let model = EditorModel(notebook: notebook, store: store)
        let pageID = try XCTUnwrap(model.currentPageID)
        var tape = TapeElement(start: CGPoint(x: 12, y: 18), end: CGPoint(x: 90, y: 18),
                               thickness: 16, color: black)
        model.addElement(.tape(tape), to: pageID, undoManager: nil)
        tape.isRevealed.toggle()
        model.updateElement(.tape(tape), on: pageID, undoManager: nil)
        model.saveNow()

        let reopened = EditorModel(notebook: notebook, store: store)
        XCTAssertEqual(reopened.pages[0].elements, [.tape(tape)])
        XCTAssertTrue(reopened.drawing(for: pageID).strokes.isEmpty)

        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        reopened.removeElement(tape.id, on: pageID, undoManager: undo)
        undo.endUndoGrouping()
        XCTAssertTrue(reopened.pages[0].elements.isEmpty)
        undo.undo()
        XCTAssertEqual(reopened.pages[0].elements, [.tape(tape)])
        undo.redo()
        XCTAssertTrue(reopened.pages[0].elements.isEmpty)
    }

    func testTextPresetAppliesDefaultAndCustomizedStyleToRichText() throws {
        let defaultPreset = TextStylePreset()
        let typing = defaultPreset.attributes(on: .dark)
        XCTAssertEqual((typing[.font] as? UIFont)?.pointSize, 24)
        XCTAssertEqual((typing[.paragraphStyle] as? NSParagraphStyle)?.alignment, .left)
        XCTAssertEqual(defaultPreset.resolvedColor(on: .dark),
                       ElementColor(Color.white.resolve(in: EnvironmentValues())))

        let preset = TextStylePreset(color: ElementColor(Color.red.resolve(in: EnvironmentValues())),
                                     size: 32, font: TextFont.georgia.rawValue, bold: true, italic: true,
                                     alignment: .center)
        let data = try JSONEncoder().encode(preset)
        let restored = try JSONDecoder().decode(TextStylePreset.self, from: data)
        let text = restored.makeElement(origin: CGPoint(x: 5, y: 7), width: 260, on: .white, text: "Draft")
        XCTAssertEqual(text.color, preset.color)
        XCTAssertEqual(text.attributedText.string, "Draft")
        let attributes = text.attributedText.attributes(at: 0, effectiveRange: nil)
        let font = try XCTUnwrap(attributes[.font] as? UIFont)
        XCTAssertEqual(font.pointSize, 32)
        XCTAssertEqual(font.familyName, "Georgia")
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains([.traitBold, .traitItalic]))
        XCTAssertEqual((attributes[.paragraphStyle] as? NSParagraphStyle)?.alignment, .center)
    }
}

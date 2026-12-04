import XCTest
@testable import Inkleaf

final class CloudSyncTests: XCTestCase {
    func testMirrorCopiesNotebookDirectoryToContainer() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let notebook = root.appendingPathComponent("A.inkleaf", isDirectory: true)
        try FileManager.default.createDirectory(at: notebook, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: notebook.appendingPathComponent("notebook.json"))

        let container = root.appendingPathComponent("cloud", isDirectory: true)
        XCTAssertTrue(CloudSync.mirror(notebookDirectory: notebook, to: container))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: container.appendingPathComponent("A.inkleaf/notebook.json").path
        ))
        try? FileManager.default.removeItem(at: root)
    }

    func testMirrorWithoutContainerFallsBackSilently() {
        XCTAssertFalse(CloudSync.mirror(notebookDirectory: URL(fileURLWithPath: "/tmp/x"), to: nil))
    }
}

import XCTest
@testable import Inkleaf

/// 冒烟测试：确认应用模块可加载。更细的测试见 LibraryModelTests。
final class InkleafTests: XCTestCase {
    func testAppModuleLoads() {
        _ = RootView()
    }
}

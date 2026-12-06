import XCTest
@testable import Inkleaf

/// #99 滚动方向设置的默认值与持久化。
final class ScrollDirectionTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "ScrollDirectionTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testScrollDirectionDefaultsToHorizontal() {
        let settings = AppSettings(defaults: defaults)

        XCTAssertEqual(settings.scrollDirection, .horizontal, "默认应为横向整页翻页")
        XCTAssertEqual(settings.scrollDirection.title, "横向翻页")
        XCTAssertEqual(ScrollDirection.vertical.title, "纵向连续滚动")
    }

    func testScrollDirectionPersistsBetweenInstances() {
        let settings = AppSettings(defaults: defaults)
        settings.scrollDirection = .vertical

        XCTAssertEqual(defaults.string(forKey: "settings.scrollDirection"), "vertical",
                       "切换后应写入 UserDefaults")
        XCTAssertEqual(AppSettings(defaults: defaults).scrollDirection, .vertical,
                       "重建实例仍应保留纵向连续滚动")

        let reloaded = AppSettings(defaults: defaults)
        reloaded.scrollDirection = .horizontal

        XCTAssertEqual(defaults.string(forKey: "settings.scrollDirection"), "horizontal")
        XCTAssertEqual(AppSettings(defaults: defaults).scrollDirection, .horizontal,
                       "切回横向后应正常持久化")
    }
}

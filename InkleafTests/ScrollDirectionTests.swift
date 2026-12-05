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

    func testScrollDirectionDefaultsToVertical() {
        let settings = AppSettings(defaults: defaults)

        XCTAssertEqual(settings.scrollDirection, .vertical, "默认应为纵向连续滚动")
        XCTAssertEqual(settings.scrollDirection.title, "纵向连续滚动")
        XCTAssertEqual(ScrollDirection.horizontal.title, "横向翻页")
    }

    func testScrollDirectionPersistsBetweenInstances() {
        let settings = AppSettings(defaults: defaults)
        settings.scrollDirection = .horizontal

        XCTAssertEqual(defaults.string(forKey: "settings.scrollDirection"), "horizontal",
                       "切换后应写入 UserDefaults")
        XCTAssertEqual(AppSettings(defaults: defaults).scrollDirection, .horizontal,
                       "重建实例仍应保留横向翻页")

        let reloaded = AppSettings(defaults: defaults)
        reloaded.scrollDirection = .vertical

        XCTAssertEqual(defaults.string(forKey: "settings.scrollDirection"), "vertical")
        XCTAssertEqual(AppSettings(defaults: defaults).scrollDirection, .vertical,
                       "改回纵向后应正常持久化")
    }
}

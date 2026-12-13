import XCTest

@testable import iWorks

/// 只测纯逻辑：页面映射是 S1 里唯一"约定型"代码，
/// 它错了整个侧栏都会指向不存在的地址。
final class AppPageTests: XCTestCase {

    func testLegacyFileMapping() {
        XCTAssertEqual(AppPage.briefing.legacyFile, "briefing.html")
        XCTAssertEqual(AppPage.reminders.legacyFile, "reminders.html")
        XCTAssertEqual(AppPage.doc.legacyFile, "doc.html")
    }

    func testPrimaryHasEightModules() {
        XCTAssertEqual(AppPage.primary.count, 8)
        XCTAssertFalse(AppPage.primary.contains(.doc), "排版不属于主导航")
    }

    func testToolsOnlyContainsDoc() {
        XCTAssertEqual(AppPage.tools, [.doc])
    }

    func testAllCasesAreGrouped() {
        let grouped = Set(AppPage.primary + AppPage.tools)
        XCTAssertEqual(grouped.count, AppPage.allCases.count, "每个页面都必须落进某个分组，否则侧栏会漏项")
    }
}

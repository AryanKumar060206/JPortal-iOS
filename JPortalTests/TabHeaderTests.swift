import XCTest
@testable import JPortal

final class TabHeaderTests: XCTestCase {
    func testCollapseAndReturnFollowTheScrollOffset() {
        let header = TabHeaderState()
        header.scroll(to: 24)
        XCTAssertEqual(header.lift, 24)
        XCTAssertFalse(header.collapsed)
        XCTAssertEqual(header.shade, 0)

        header.scroll(to: 58)
        XCTAssertTrue(header.collapsed)
        XCTAssertEqual(header.lift, 52)
        XCTAssertEqual(header.shade, 0.5)

        header.scroll(to: 24)
        XCTAssertEqual(header.lift, 24)
        XCTAssertFalse(header.collapsed)
        XCTAssertEqual(header.shade, 0)
    }

    func testPullToRefreshDoesNotMoveTheHeader() {
        let header = TabHeaderState()
        header.scroll(to: 120)
        for offset: CGFloat in [0, -15, -160, -60, 0] {
            header.scroll(to: offset)
            XCTAssertEqual(header.lift, 0)
            XCTAssertEqual(header.shade, 0)
            XCTAssertFalse(header.collapsed)
        }
    }

    func testMeasuredTitleHeightChangesWhileScrolled() {
        let header = TabHeaderState()
        header.scroll(to: 500)
        header.titleHeight = 82
        XCTAssertEqual(header.lift, 82)
        XCTAssertEqual(header.shade, 1)
        header.scroll(to: 60)
        XCTAssertFalse(header.collapsed)
        XCTAssertEqual(header.lift, 60)
        XCTAssertEqual(header.shade, 0)
    }

    func testAcademicsBlendsPagePositionsAndRestoresEachOne() {
        let pager = AcademicsScreen.Pager()
        pager.scrolled(.overview, 640)
        pager.scrolled(.marks, 0)
        pager.row = CGRect(x: -200, y: 0, width: 1600, height: 800)
        XCTAssertEqual(pager.header.lift, 26)
        XCTAssertEqual(pager.header.shade, 0.5)

        pager.row.origin.x = -400
        XCTAssertEqual(pager.header.lift, 0)
        XCTAssertEqual(pager.header.shade, 0)
        pager.row.origin.x = 0
        XCTAssertEqual(pager.header.lift, 52)
        XCTAssertEqual(pager.header.shade, 1)
    }
}

import XCTest
@testable import JPortal

/// bugs found running against a real account in november, when the portal
/// already lists next term's registration first
final class RealDataFixesTests: XCTestCase {
    // the order a real attendance list came back in
    private let codes = ["2027EVENSEM", "2026ODDSEM", "SUMMER2026", "2026EVESEM", "2025ODDSEM", "2025EVESEM"]
    private var sems: [Semester] { codes.enumerated().map { Semester(id: "R\($0.offset)", code: $0.element) } }

    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date { Day(year: y, month: m, day: d).at(Clock(hour: 12, minute: 0)) }

    func testCurrentSemesterSkipsNextTermsRegistration() {
        XCTAssertEqual(currentSemester(sems, now: date(2026, 11, 21))?.code, "2026ODDSEM")
        // once january comes the even term is the one going on
        XCTAssertEqual(currentSemester(sems, now: date(2027, 1, 10))?.code, "2027EVENSEM")
        XCTAssertEqual(currentSemester(sems, now: date(2026, 3, 1))?.code, "2026EVESEM")
        XCTAssertNil(currentSemester([], now: date(2026, 11, 21)))
        // nothing started yet: fall back to the head, as before
        XCTAssertEqual(currentSemester([Semester(id: "x", code: "2030ODDSEM")], now: date(2026, 11, 21))?.code, "2030ODDSEM")
    }

    func testAttendanceFollowsPortalPromotionBeforeJanuary() {
        let now = date(2026, 12, 29)
        var meta = AttendanceMeta(headers: [AttendanceHeader(semesterNumber: "5")], semesters: sems)
        XCTAssertEqual(meta.activeSemester(now: now)?.code, "2026ODDSEM")
        meta.headers[0].semesterNumber = "6"
        let automatic = SemesterSelection(meta: meta, pinned: nil, now: now)
        XCTAssertEqual(automatic.current?.code, "2027EVENSEM")
        XCTAssertEqual(automatic.selected?.code, "2027EVENSEM")
        XCTAssertEqual(meta.activeSemester(now: date(2027, 1, 2))?.code, "2027EVENSEM")
        XCTAssertEqual(semesterNumber("2026ODDSEM", current: automatic.current?.code, currentNumber: 6), 5)
        XCTAssertEqual(semesterNumber("2024ODDSEM", current: automatic.current?.code, currentNumber: 6), 1)
    }

    func testOverviewLinksAllFiveResultsToTheirGradeCardsAfterPromotion() {
        let meta = AttendanceMeta(headers: [AttendanceHeader(semesterNumber: "6")], semesters: sems)
        let terms = ["2024ODDSEM", "2025EVESEM", "2025ODDSEM", "2026EVESEM", "2026ODDSEM"]
        let results = (1...5).map { SemesterResult(semester: $0, earnedCredits: $0 == 5 ? 21 : 20) }
        // The first card predates the attendance list. Every card reports today's semester number.
        let cards = terms.enumerated().map { i, code in
            let entry = GradeEntry(code: "Course\(i + 1)", semester: 6)
            return (code, Resource(data: GradeCard(entries: [entry])))
        }
        let regs = codes.map { ($0, Resource(data: RegisteredSubjects())) }
        let data = Academics.assemble(meta: meta, results: Resource(data: results), cards: cards, regs: regs,
                                      loading: false, now: date(2026, 12, 29))
        XCTAssertEqual(data.gradedSemesters.map(\.code), Array(terms.reversed()))
        XCTAssertEqual(data.gradedSemesters.compactMap(\.number), [5, 4, 3, 2, 1])
        for (i, code) in terms.enumerated() {
            let card = data.semester(code)
            XCTAssertEqual(card?.result, results[i])
            XCTAssertEqual(card?.grades.first?.code, "Course\(i + 1)")
        }
        XCTAssertEqual(data.whatIfCredits(Credits(registeredCredits: 22, semester: "6"), after: 5), [6: 22])
    }

    func testAttendanceRespectsHistoryPinAfterPromotion() {
        let now = date(2026, 12, 29)
        let meta = AttendanceMeta(headers: [AttendanceHeader(semesterNumber: "6")], semesters: sems)
        let history = SemesterSelection(meta: meta, pinned: "2026ODDSEM", now: now)
        XCTAssertEqual(history.selected?.code, "2026ODDSEM")
        XCTAssertEqual(history.current?.code, "2027EVENSEM")
        XCTAssertFalse(history.isCurrent)
        XCTAssertTrue(SemesterSelection(meta: meta, pinned: "missing", now: now).isCurrent)
    }

    func testAttendancePromotionBeforeJulyIgnoresSummerAndListOrder() {
        let now = date(2026, 6, 25)
        var meta = AttendanceMeta(headers: [AttendanceHeader(semesterNumber: "4")], semesters: sems.reversed())
        XCTAssertEqual(meta.activeSemester(now: now)?.code, "2026EVESEM")
        meta.headers[0].semesterNumber = "5"
        XCTAssertEqual(meta.activeSemester(now: now)?.code, "2026ODDSEM")
    }

    func testAttendanceFallsBackWhenPromotionIsUnconfirmed() {
        let now = date(2026, 12, 29)
        for value in ["", "0", "unknown"] {
            let meta = AttendanceMeta(headers: [AttendanceHeader(semesterNumber: value)], semesters: sems)
            XCTAssertEqual(meta.activeSemester(now: now)?.code, "2026ODDSEM")
        }
        let missingNext = AttendanceMeta(headers: [AttendanceHeader(semesterNumber: "6")], semesters: Array(sems.dropFirst()))
        XCTAssertEqual(missingNext.activeSemester(now: now)?.code, "2026ODDSEM")
        XCTAssertNil(AttendanceMeta().activeSemester(now: now))
    }

    func testSemesterNumbersCountFromTheCurrentTerm() {
        func n(_ code: String) -> Int? { semesterNumber(code, current: "2026ODDSEM", currentNumber: 5) }
        XCTAssertEqual(n("2026ODDSEM"), 5)
        XCTAssertEqual(n("2026EVESEM"), 4)
        XCTAssertEqual(n("2025ODDSEM"), 3)
        XCTAssertEqual(n("2025EVESEM"), 2)
        XCTAssertEqual(n("2024ODDSEM"), 1)
        XCTAssertEqual(n("2027EVENSEM"), 6)
        XCTAssertNil(n("SUMMER2026"))
        XCTAssertNil(n("2023ODDSEM"))
    }

    func testCourseLengthIgnoresRegisteredMax() {
        XCTAssertEqual(courseLength(StudentProgram(programCode: "B.T", program: "BACHELOR OF TECHNOLOGY", maxSemesters: 6)), 8)
        XCTAssertEqual(courseLength(StudentProgram(programCode: "BCA", program: "BACHELOR OF COMPUTER APPLICATIONS", maxSemesters: 2)), 6)
        XCTAssertEqual(courseLength(StudentProgram(programCode: "M.T", program: "MASTER OF TECHNOLOGY", maxSemesters: 2)), 4)
        XCTAssertEqual(courseLength(nil), 8)
        XCTAssertEqual(courseLength(StudentProgram(programCode: "B.T", maxSemesters: 10)), 10)
    }

    func testTitleCaseAcrossHyphensAndVowelAcronyms() {
        XCTAssertEqual("SUMMER TRAINING-II (6 WEEKS)".titleCase, "Summer Training-II (6 Weeks)")
        XCTAssertEqual("INTRODUCTION TO FPGA DESIGN".titleCase, "Introduction to FPGA Design")
        XCTAssertEqual("PHYSICS LAB-I".titleCase, "Physics Lab-I")
        XCTAssertEqual("SELF-STUDY".titleCase, "Self-Study")
        // the cases that already worked still do
        XCTAssertEqual("SUMMER TRAINING - II".titleCase, "Summer Training - II")
        XCTAssertEqual("BLOCKCHAIN AND ITS APPLICATIONS".titleCase, "Blockchain and Its Applications")
    }

    func testSummerTermLabels() {
        XCTAssertEqual(prettySemester("SUMMER2026"), "Summer 2026")
        XCTAssertEqual(prettySemester("2026SUMSEM"), "Summer 2026")
        XCTAssertEqual(prettySemester("2027EVENSEM"), "Even 2027")
    }

    func testShortExamNamesAndOrder() {
        XCTAssertEqual(shortExamName("TEST-2-26ODD-20MARKS"), "T2")
        XCTAssertEqual(shortExamName("TEST-1"), "T1")
        XCTAssertEqual(shortExamName("MAKEUP TEST-20 MARKS"), "Makeup")
        XCTAssertEqual(shortExamName("END TERM 2026"), "End sem")
        XCTAssertEqual(ExamEvent(id: "E", code: "MAKEUP TEST-20 MARKS").short, "Makeup")
        let scores = ["TEST-2-26ODD-20MARKS", "TEST-1", "MAKEUP TEST-20 MARKS"].map { EventScore(event: $0) }
        XCTAssertEqual(orderedScores(scores).map(\.event), ["TEST-1", "TEST-2-26ODD-20MARKS", "MAKEUP TEST-20 MARKS"])
    }

    func testMoocRefreshFailureKeepsSavedRequestsAndHidesPortalDetails() {
        let saved = MoocStatus(requests: [MoocRequest(code: "A")], rejected: [MoocRequest(code: "B")])
        let fetchedAt = date(2026, 12, 20)
        let failure = PortalError.portal(errors: ["Null return value from advice"], code: 200)
        let cached = Resource(data: saved, fetchedAt: fetchedAt)
        let failed = Resource(data: saved, fetchedAt: fetchedAt, error: failure)
        for status in [failed.moocDisplayState(semesterError: nil), cached.moocDisplayState(semesterError: failure)] {
            XCTAssertNotNil(status.error)
            XCTAssertEqual(status.data, saved)
            XCTAssertEqual(status.fetchedAt, fetchedAt)
            XCTAssertEqual(status.moocFailureMessage, "Couldn’t refresh MOOC status. Showing saved data.")
        }
        XCTAssertNil(cached.moocDisplayState(semesterError: nil).error)
    }

    func testMoocFirstLoadFailureDoesNotClaimToHaveSavedData() {
        let failure = PortalError.portal(errors: ["Internal exception"], code: 200)
        let status = Resource<MoocStatus>().moocDisplayState(semesterError: failure)
        XCTAssertNil(status.data)
        XCTAssertNotNil(status.error)
        XCTAssertEqual(status.moocFailureMessage, "Couldn’t load MOOC status")
    }

    func testNotAHostellerMeansNoHostel() {
        XCTAssertTrue(PortalError.portal(errors: ["You are not a hosteller student"], code: 200).meansNoHostel)
        XCTAssertTrue(PortalError.portal(errors: ["NO RECORD FOUND"], code: 200).meansNoHostel)
        XCTAssertFalse(PortalError.portal(errors: ["Something else"], code: 200).meansNoHostel)
        XCTAssertFalse(PortalError.emptyResponse.meansNoHostel)
    }

    // a timeout gets one more go from the store, but never the transport's quick-fire retries
    func testTimeoutsAreTriedOnceMoreNotHammered() {
        let slow = PortalError.network("timed out", timedOut: true)
        XCTAssertTrue(slow.timedOut)
        XCTAssertFalse(slow.transient)
        let dropped = PortalError.network("connection lost", timedOut: false)
        XCTAssertFalse(dropped.timedOut)
        XCTAssertTrue(dropped.transient)
        XCTAssertFalse(PortalError.sessionExpired.timedOut)
    }
}

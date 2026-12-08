import XCTest
@testable import UpkeepCore

/// 12-08 另一台 Mac：公证过但没贴票据的 App（RustDesk、muCommander）被 spctl 判成没公证。常新改为直接向 Apple 查票据。
final class NotaryTests: XCTestCase {
    func testCDHashParsing() {
        let out = """
        Executable=/x/RustDesk.app/Contents/MacOS/RustDesk
        Hash type=sha256 size=32
        CandidateCDHash sha256=030f6c1a00000000000000000000000000000000
        CDHash=030F6C1A00000000000000000000000000000000
        TeamIdentifier=HZF9JMC8YN
        """
        let c = Notary.cdhash(fromCodesignOutput: out)
        XCTAssertEqual(c?.hash, "030f6c1a00000000000000000000000000000000")
        XCTAssertEqual(c?.type, 2)
        XCTAssertEqual(Notary.cdhash(fromCodesignOutput: "Hash type=sha1 size=20\nCDHash=" + String(repeating: "a", count: 40))?.type, 1)
        XCTAssertNil(Notary.cdhash(fromCodesignOutput: "CDHash=xyz"))
    }

    func testParse() {
        func j(_ s: String) -> Data { s.data(using: .utf8)! }
        XCTAssertEqual(Notary.parse(j(#"{"records":[{"recordName":"2/2/ab","recordType":"DeveloperIDTicket","fields":{},"deleted":false}]}"#)), .notarized)
        XCTAssertEqual(Notary.parse(j(#"{"records":[{"recordName":"2/2/ab","reason":"Record not found","serverErrorCode":"NOT_FOUND"}]}"#)), .notFound)
        XCTAssertEqual(Notary.parse(j(#"{"records":[{"recordName":"2/2/ab","recordType":"DeveloperIDTicket","deleted":true}]}"#)), .notFound)
        if case .unknown = Notary.parse(j("<html>")) {} else { XCTFail() }
        if case .unknown = Notary.parse(j(#"{"records":[{"serverErrorCode":"THROTTLED"}]}"#)) {} else { XCTFail() }
    }

    func testFailureClassification() {
        typealias E = Installer.InstallError
        XCTAssertEqual(E.notNotarized.override, .unnotarized)
        XCTAssertEqual(E.notarizationUnchecked.override, .unchecked)
        XCTAssertEqual(E.teamMismatch(old: "A", new: "B").override, .teamChange)
        XCTAssertNil(E.teamMismatch(old: "A", new: L10n.t("没有开发者签名", "unsigned")).override)
        XCTAssertNil(E.edSignatureInvalid.override)
        XCTAssertTrue(E.edSignatureInvalid.isPermanent)
        XCTAssertTrue(E.signatureInvalid("").isPermanent)
        XCTAssertFalse(E.download("timeout").isPermanent)
        XCTAssertFalse(E.notarizationUnchecked.isPermanent)
    }

    /// 实连 Apple（UPKEEP_NET_TESTS=1 时跑）：本机一个公证过的 App 应查到票据
    func testLiveLookup() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["UPKEEP_NET_TESTS"] == "1")
        let app = ["/Applications/Raycast.app", "/System/Applications/Calculator.app"].map(URL.init(fileURLWithPath:)).first { FileManager.default.fileExists(atPath: $0.path) }!
        let t = await Notary.lookup(app)
        if app.path.hasPrefix("/Applications") { XCTAssertEqual(t, .notarized) }
    }
}

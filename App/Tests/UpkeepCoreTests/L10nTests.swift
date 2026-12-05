import XCTest
@testable import UpkeepCore

final class L10nTests: XCTestCase {
    func testResolve() {
        XCTAssertEqual(L10n.resolve(["zh-Hans-CN"]), .zhHans)
        XCTAssertEqual(L10n.resolve(["zh-Hant-TW"]), .zhHant)
        XCTAssertEqual(L10n.resolve(["zh-HK"]), .zhHant)
        XCTAssertEqual(L10n.resolve(["ja-JP", "en"]), .ja)
        XCTAssertEqual(L10n.resolve(["pt-BR", "de-DE"]), .de)
        XCTAssertEqual(L10n.resolve(["pt-BR"]), .en)
        XCTAssertEqual(L10n.resolve(["es-419"]), .es)
    }

    func testExactAndTemplate() {
        let c = Catalog(table: [
            "Update All": "すべてアップデート",
            "%@ apps are waiting to update when you quit them": "%@ 個のアプリが終了待ちです",
            "Major version %@ → %@. May need a new license.": "Hauptversion %2$@ (vorher %1$@).",
        ])
        XCTAssertEqual(c.translate("Update All"), "すべてアップデート")
        XCTAssertEqual(c.translate("3 apps are waiting to update when you quit them"), "3 個のアプリが終了待ちです")
        XCTAssertEqual(c.translate("Major version 5 → 6. May need a new license."), "Hauptversion 6 (vorher 5).")
        XCTAssertNil(c.translate("Something else"))
    }

    func testFill() {
        XCTAssertEqual(Catalog.fill("%@ / %@", ["a", "b"]), "a / b")
        XCTAssertEqual(Catalog.fill("%2$@ then %1$@", ["a", "b"]), "b then a")
        XCTAssertEqual(Catalog.fill("100% sure %@", ["x"]), "100% sure x")
    }

    func testHant() {
        XCTAssertEqual(L10n.hant("软件更新"), "軟件更新")
    }
}

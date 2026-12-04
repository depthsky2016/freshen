import XCTest
import CryptoKit
@testable import UpkeepCore

/// 线上严选目录：签名对才用，改过一个字节就不用（目录里的 Team ID 决定装谁签的包）
final class PickCatalogSignatureTests: XCTestCase {
    let json = Data(#"{"version":9,"updated":"2026-12-04","groups":[],"picks":[]}"#.utf8)

    func testValidSignatureDecodes() throws {
        let key = Curve25519.Signing.PrivateKey()
        let sig = try key.signature(for: json)
        let pub = key.publicKey.rawRepresentation.base64EncodedString()
        let c = PickCatalog.verified(json, signature: sig, publicKey: pub)
        XCTAssertEqual(c?.version, 9)
        XCTAssertNotNil(c?.updatedDate)
    }

    func testTamperedCatalogRejected() throws {
        let key = Curve25519.Signing.PrivateKey()
        let sig = try key.signature(for: json)
        var bad = json; bad[bad.startIndex + 11] = UInt8(ascii: "8")
        XCTAssertNil(PickCatalog.verified(bad, signature: sig, publicKey: key.publicKey.rawRepresentation.base64EncodedString()))
    }

    func testWrongKeyRejected() throws {
        let sig = try Curve25519.Signing.PrivateKey().signature(for: json)
        XCTAssertNil(PickCatalog.verified(json, signature: sig))   // 用 App 里写死的公钥
    }

    func testBundledCatalogHasIntroForEveryPick() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Picks/picks.json")
        let c = try XCTUnwrap(PickCatalog.load(url))
        for p in c.picks { XCTAssertNotNil(p.about, p.id); XCTAssertFalse((p.uses ?? []).isEmpty, p.id) }
        XCTAssertFalse((c.ours ?? []).isEmpty)
    }
}

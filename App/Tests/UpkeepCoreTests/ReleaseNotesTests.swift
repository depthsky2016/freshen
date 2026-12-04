import XCTest
@testable import UpkeepCore

final class ReleaseNotesTests: XCTestCase {
    func testHTMLList() {
        let html = "<h2>What&apos;s new</h2><ul><li>Faster sync</li><li>Fix <b>crash</b> on launch</li></ul><script>x()</script>"
        XCTAssertEqual(ReleaseNotes.plainText(html), "What's new\n• Faster sync\n• Fix crash on launch")
    }
    func testPlainAndEmpty() {
        XCTAssertEqual(ReleaseNotes.plainText("  修复问题，提升稳定性  "), "修复问题，提升稳定性")
        XCTAssertNil(ReleaseNotes.plainText("<p>  </p>"))
    }
    func testSparkleDescription() {
        let xml = """
        <rss><channel><description>Channel text</description><item><title>2.0</title>
        <description><![CDATA[<ul><li>New editor</li></ul>]]></description>
        <enclosure url="https://e.com/a.zip" sparkle:shortVersionString="2.0" sparkle:version="20"/></item></channel></rss>
        """
        let items = SparkleSource.parse(Data(xml.utf8))
        XCTAssertEqual(items.first?.notes, "• New editor")
    }
}

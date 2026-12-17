import XCTest

@testable import Screenshot_Note

/// Sentences that used to be glued from pieces read the same as before in both languages.
final class LocalizationTests: XCTestCase {
  private func text(_ lang: String, _ key: String, _ args: CVarArg...) throws -> String {
    let path = try XCTUnwrap(Bundle.main.path(forResource: lang, ofType: "lproj"))
    let format = try XCTUnwrap(Bundle(path: path)).localizedString(forKey: key, value: nil, table: nil)
    XCTAssertNotEqual(format, key, "\(key) missing in \(lang)")
    return String(format: format, locale: Locale(identifier: lang), arguments: args)
  }

  func testQueueSummary() throws {
    let key = "home.queue.summary %lld %lld"
    XCTAssertEqual(try text("cs", key, 1, 1), "Ve frontě: 1 položka z 1 nahrávání")
    XCTAssertEqual(try text("cs", key, 3, 2), "Ve frontě: 3 položky z 2 nahrávání")
    XCTAssertEqual(try text("cs", key, 12, 5), "Ve frontě: 12 položek z 5 nahrávání")
    XCTAssertEqual(try text("en", key, 1, 1), "Queued: 1 item from 1 recording")
    XCTAssertEqual(try text("en", key, 12, 5), "Queued: 12 items from 5 recordings")
  }

  func testQueueItemTitle() throws {
    let key = "queue.item.title %@ %lld"
    XCTAssertEqual(try text("cs", key, "Bug", 1), "Bug · 1 položka")
    XCTAssertEqual(try text("cs", key, "Bug", 4), "Bug · 4 položky")
    XCTAssertEqual(try text("cs", key, "Bug", 5), "Bug · 5 položek")
    XCTAssertEqual(try text("en", key, "Bug", 1), "Bug · 1 item")
    XCTAssertEqual(try text("en", key, "Bug", 5), "Bug · 5 items")
  }

  func testDelivered() throws {
    XCTAssertEqual(try text("cs", "queue.status.deliveredCount", 3), "Doručeno 3.")
    XCTAssertEqual(try text("en", "queue.status.deliveredCount", 3), "Delivered 3.")
    let notices = ["a", "b"].formatted(.list(type: .and, width: .narrow).locale(Locale(identifier: "cs")))
    XCTAssertEqual(try text("cs", "queue.status.deliveredWithNotices", 3, notices), "Doručeno 3, a, b.")
    XCTAssertEqual(try text("en", "queue.status.deliveredWithNotices", 3, "a"), "Delivered 3, a.")
  }

  func testFoundList() throws {
    let cs = ["2 screenshoty", "1 záznam"].formatted(.list(type: .and).locale(Locale(identifier: "cs")))
    // The system list keeps "a" with the next word (no-break space), the only difference to the old " a ".
    XCTAssertEqual(try text("cs", "record.start.alreadyIncludes", cs), "Už teď zahrne 2 screenshoty a\u{00A0}1 záznam.")
    let en = ["2 screenshots", "1 screen recording"].formatted(.list(type: .and).locale(Locale(identifier: "en")))
    XCTAssertEqual(
      try text("en", "record.start.alreadyIncludes", en), "This already includes 2 screenshots and 1 screen recording.")
  }
}

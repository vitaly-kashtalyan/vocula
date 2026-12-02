import XCTest

@MainActor
final class SubtitlesPanelUITests: XCTestCase {
  func testThePanelShowsItsControls() throws {
    let app = try launch(arguments: ["-VoculaSubtitlesFixture"])
    let control = { app.descendants(matching: .any)[$0] }
    let autoScroll = control("subtitles.autoScroll")
    XCTAssertTrue(autoScroll.waitForExistence(timeout: 20), "the subtitles panel never appeared")
    for identifier in ["subtitles.autoScroll", "subtitles.source", "subtitles.target"] {
      XCTAssertTrue(control(identifier).exists, "\(identifier) is missing")
      XCTAssertFalse(control(identifier).label.isEmpty, "\(identifier) has no label")
    }
    let before = "\(autoScroll.value ?? "")"
    autoScroll.click()
    let flipped = NSPredicate { element, _ in
      "\((element as? XCUIElement)?.value ?? "")" != before
    }
    expectation(for: flipped, evaluatedWith: autoScroll)
    waitForExpectations(timeout: 5)
    for identifier in ["subtitles.source", "subtitles.target"] {
      control(identifier).click()
      let items = control(identifier).descendants(matching: .menuItem)
      XCTAssertTrue(items.firstMatch.waitForExistence(timeout: 5), "\(identifier) opened no menu")
      app.typeKey(.escape, modifierFlags: [])
      XCTAssertTrue(
        items.firstMatch.waitForNonExistence(timeout: 5), "Escape left \(identifier) open")
    }
  }
}

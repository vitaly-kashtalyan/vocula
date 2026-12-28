import XCTest

@MainActor
final class SubtitlesPanelUITests: XCTestCase {
  func testThePanelShowsItsControls() throws {
    let app = try launch(arguments: ["-VoculaSubtitlesFixture"])
    let control = { app.descendants(matching: .any)[$0] }
    XCTAssertTrue(
      control("subtitles.source").waitForExistence(timeout: 20),
      "the subtitles panel never appeared")
    for identifier in [
      "subtitles.source", "subtitles.target", "subtitles.speakers", "subtitles.mine",
      "subtitles.smaller", "subtitles.larger", "subtitles.download",
    ] {
      XCTAssertTrue(control(identifier).exists, "\(identifier) is missing")
      XCTAssertFalse(control(identifier).label.isEmpty, "\(identifier) has no label")
    }
    XCTAssertFalse(control("subtitles.autoScroll").exists, "the Auto-Scroll checkbox is back")
    let line = app.staticTexts["Thanks, see you on Friday."]
    XCTAssertTrue(line.waitForExistence(timeout: 5), "the newest fixture line is not in view")
    let before = line.frame.height
    control("subtitles.larger").click()
    let grew = NSPredicate { element, _ in
      ((element as? XCUIElement)?.frame.height ?? 0) > before
    }
    expectation(for: grew, evaluatedWith: line)
    waitForExpectations(timeout: 5)
    control("subtitles.smaller").click()
    for identifier in ["subtitles.source", "subtitles.target"] {
      control(identifier).click()
      let items = control(identifier).descendants(matching: .menuItem)
      XCTAssertTrue(items.firstMatch.waitForExistence(timeout: 5), "\(identifier) opened no menu")
      app.typeKey(.escape, modifierFlags: [])
      XCTAssertTrue(
        items.firstMatch.waitForNonExistence(timeout: 5), "Escape left \(identifier) open")
    }
  }

  func testShowSpeakersTicksAndUnticks() throws {
    let app = try launch(arguments: ["-VoculaSubtitlesFixture"])
    let box = app.descendants(matching: .any)["subtitles.speakers"]
    XCTAssertTrue(box.waitForExistence(timeout: 20), "the subtitles panel has no speakers box")
    XCTAssertEqual(box.value as? Int, 0, "the box is ticked in a fixture that remembers nothing")
    box.click()
    expectation(for: NSPredicate(format: "value == 1"), evaluatedWith: box)
    waitForExpectations(timeout: 5)
    box.click()
    expectation(for: NSPredicate(format: "value == 0"), evaluatedWith: box)
    waitForExpectations(timeout: 5)
  }

  func testScrollingUpOffersNewLines() throws {
    let app = try launch(arguments: ["-VoculaSubtitlesFixture"])
    let lines = app.descendants(matching: .any)["subtitles.lines"]
    XCTAssertTrue(lines.waitForExistence(timeout: 20), "the subtitles panel never appeared")
    let newLines = app.descendants(matching: .any)["subtitles.newLines"]
    XCTAssertFalse(newLines.exists, "New Lines shows while following")
    lines.scroll(byDeltaX: 0, deltaY: 400)
    XCTAssertTrue(newLines.waitForExistence(timeout: 5), "scrolling up offered no New Lines")
    newLines.click()
    XCTAssertTrue(newLines.waitForNonExistence(timeout: 5), "New Lines stayed after its click")
  }
}

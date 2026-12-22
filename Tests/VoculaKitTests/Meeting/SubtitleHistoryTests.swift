import Testing

@testable import VoculaKit

@Suite struct SubtitleHistoryTests {
  private func line(_ id: Int, _ speaker: MeetingSpeaker? = nil) -> SubtitleLine {
    SubtitleLine(id: id, text: "Line \(id).", marker: nil, speaker: speaker)
  }

  private func name(_ line: Int, _ number: Int) -> SubtitleName {
    SubtitleName(line: line, speaker: .numbered(number))
  }

  @Test func aNameIsWrittenIntoItsLineOnly() {
    var history = SubtitleHistory([line(3), line(4, .me), line(5)])
    history.name([name(5, 1), name(3, 2)])
    #expect(history.lines == [line(3, .numbered(2)), line(4, .me), line(5, .numbered(1))])
  }

  @Test func aNameForALineThatIsGoneIsDropped() {
    var history = SubtitleHistory([line(3)])
    history.name([name(1, 1)])
    #expect(history.lines == [line(3)])
  }

  @Test func forgettingNamesKeepsMine() {
    var history = SubtitleHistory([line(0, .numbered(1)), line(1, .me), line(2)])
    history.forgetNames()
    #expect(history.lines == [line(0), line(1, .me), line(2)])
  }

  @Test func theOldestLineGoesPastTheLimit() {
    var history = SubtitleHistory()
    for id in 0...500 { history.add(line(id)) }
    #expect(history.lines.count == 500)
    #expect(history.lines.first == line(1))
    history.name([name(500, 1)])
    #expect(history.lines.last == line(500, .numbered(1)))
  }
}

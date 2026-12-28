import SwiftUI
// Workaround: TranslationSession is not Sendable; .translationTask hands this view its session.
@preconcurrency import Translation
import VoculaKit

struct SubtitlesView: View {
  let subtitles: LiveSubtitles
  @State private var following = true
  @State private var userScrolling = false
  @State private var position = ScrollPosition(edge: .bottom)

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 10) {
          ForEach(subtitles.lines) { line in
            row(line, newest: line.id == subtitles.lines.last?.id)
          }
          if subtitles.pending {
            Text(MenuCopy.subtitlesPending).foregroundStyle(Theme.textSecondary)
              .accessibilityHidden(true)
          }
        }
        .font(.system(size: subtitles.textSize))
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .scrollPosition($position)
      .defaultScrollAnchor(.bottom, for: .initialOffset)
      .accessibilityIdentifier("subtitles.lines")
      .onScrollPhaseChange { _, phase in
        userScrolling = [.tracking, .interacting, .decelerating].contains(phase)
      }
      .onScrollGeometryChange(for: SubtitleScroll.self) { geometry in
        SubtitleScroll(
          offset: geometry.contentOffset.y, visible: geometry.containerSize.height,
          content: geometry.contentSize.height)
      } action: { old, new in
        following = SubtitleScroll.following(
          following, from: old, to: new, userScrolling: userScrolling)
        if SubtitleScroll.scrollsDown(following: following, at: new, userScrolling: userScrolling) {
          position.scrollTo(edge: .bottom)
        }
      }
      .overlay(alignment: .bottomTrailing) {
        if !following {
          Button {
            following = true
            position.scrollTo(edge: .bottom)
          } label: {
            Label {
              Text(MenuCopy.subtitlesNewLines)
            } icon: {
              Image(systemName: "arrow.down")
            }
            .lineLimit(1)
          }
          .buttonStyle(.bordered)
          .buttonBorderShape(.capsule)
          .controlSize(.small)
          .padding(10)
          .accessibilityIdentifier("subtitles.newLines")
        }
      }
      statusLine
        .subtitleNote()
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
      Divider()
      SubtitlesFooter(subtitles: subtitles)
    }
    .background(Theme.windowBackground)
  }

  private func row(_ line: SubtitleLine, newest: Bool) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(Self.attributedLine(line))
        .foregroundStyle(newest ? Theme.accentText : Theme.textPrimary)
      if let marker = line.marker {
        Self.marker(marker)
          .font(.caption)
          .foregroundStyle(Theme.textSecondary)
      }
    }
    .fixedSize(horizontal: false, vertical: true)
    .accessibilityElement(children: .combine)
  }

  static func attributedLine(_ line: SubtitleLine) -> AttributedString {
    let text = AttributedString(line.text)
    guard let speaker = line.speaker else { return text }
    var label = AttributedString(MenuCopy.meetingSpeakerLabel(speaker) + ":")
    label.foregroundColor = Theme.textSecondary
    return label + AttributedString(" ") + text
  }

  @ViewBuilder
  private var statusLine: some View {
    if let line = MenuCopy.subtitlesLine(subtitles.panelLine) { Text(line).help(Text(line)) }
  }

  private static func marker(_ marker: SubtitleMarker) -> Text {
    switch marker {
    case .notDownloaded: Text(MenuCopy.subtitlesNotDownloaded)
    case .unsupported: Text(MenuCopy.subtitlesUnsupported)
    case .couldNotTranslate: Text(MenuCopy.subtitlesCouldNotTranslate)
    }
  }
}

extension View {
  fileprivate func subtitleNote() -> some View {
    font(.callout)
      .lineLimit(3)
      .foregroundStyle(Theme.textSecondary)
      .fixedSize(horizontal: false, vertical: true)
  }
}

struct SubtitlesFooter: View {
  let subtitles: LiveSubtitles
  @State private var prompt: TranslationSession.Configuration?

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      if let pair = subtitles.missing { download(pair) }
      languages
      boxes
    }
    .buttonStyle(.borderless)
    .controlSize(.small)
    .padding(.horizontal, 14)
    .padding(.vertical, 8)
    .translationTask(prompt) { session in
      do {
        try await session.prepareTranslation()
        await subtitles.languagePrepared()
      } catch {
        subtitles.preparationFailed(error)
      }
    }
    .task {
      if let pair = await subtitles.downloadOffer() { offer(pair) }
    }
  }

  @ViewBuilder
  private func download(_ pair: SubtitlePair) -> some View {
    Text(MenuCopy.subtitlesNeedsLanguage)
      .subtitleNote()
      .help(Text(MenuCopy.subtitlesNeedsLanguage))
    Button(MenuCopy.subtitlesDownloadLanguage) { offer(pair) }
      .lineLimit(1)
      .buttonStyle(.bordered)
      .accessibilityIdentifier("subtitles.download")
  }

  private var languages: some View {
    HStack(spacing: 6) {
      Picker(MenuCopy.subtitlesSourceLabel, selection: source) {
        Text(MenuCopy.subtitlesDetect).tag(SubtitleSourceChoice.detect)
        Divider()
        ForEach(subtitles.sources, id: \.language) { entry in
          Text(verbatim: entry.name).tag(SubtitleSourceChoice.language(entry.language))
        }
      }
      .labelsHidden()
      .help(Text(MenuCopy.subtitlesSourceLabel))
      .accessibilityIdentifier("subtitles.source")
      .accessibilityLabel(Text(MenuCopy.subtitlesSourceLabel))
      Image(systemName: "arrow.right")
        .foregroundStyle(Theme.textSecondary)
        .accessibilityHidden(true)
      Picker(MenuCopy.subtitlesTargetLabel, selection: target) {
        Text(MenuCopy.subtitlesDontTranslate).tag(SubtitleLanguage?.none)
        Divider()
        ForEach(subtitles.targets, id: \.language) { entry in
          Text(verbatim: entry.name).tag(SubtitleLanguage?.some(entry.language))
        }
      }
      .labelsHidden()
      .help(Text(MenuCopy.subtitlesTargetLabel))
      .accessibilityIdentifier("subtitles.target")
      .accessibilityLabel(Text(MenuCopy.subtitlesTargetLabel))
      Spacer(minLength: 8)
      Button {
        subtitles.resize(larger: false)
      } label: {
        Image(systemName: "textformat.size.smaller")
      }
      .disabled(SubtitleTextSize.smaller(than: subtitles.textSize) == nil)
      .help(Text(MenuCopy.subtitlesTextSmaller))
      .accessibilityLabel(Text(MenuCopy.subtitlesTextSmaller))
      .accessibilityIdentifier("subtitles.smaller")
      Button {
        subtitles.resize(larger: true)
      } label: {
        Image(systemName: "textformat.size.larger")
      }
      .disabled(SubtitleTextSize.larger(than: subtitles.textSize) == nil)
      .help(Text(MenuCopy.subtitlesTextLarger))
      .accessibilityLabel(Text(MenuCopy.subtitlesTextLarger))
      .accessibilityIdentifier("subtitles.larger")
    }
  }

  private var boxes: some View {
    HStack(spacing: 14) {
      Toggle(isOn: speakers) {
        Text(MenuCopy.subtitlesSpeakers).lineLimit(1)
      }
      .help(Text(MenuCopy.subtitlesNamesDelay))
      .accessibilityIdentifier("subtitles.speakers")
      if subtitles.recording {
        Toggle(isOn: mine) {
          Text(MenuCopy.subtitlesMine).lineLimit(1)
        }
        .help(Text(MenuCopy.subtitlesMine))
        .accessibilityIdentifier("subtitles.mine")
      }
    }
    .toggleStyle(.checkbox)
  }

  private var source: Binding<SubtitleSourceChoice> {
    Binding(
      get: { subtitles.choice.source },
      set: { pick(SubtitleChoice(source: $0, target: subtitles.choice.target)) })
  }

  private var speakers: Binding<Bool> {
    Binding(
      get: { subtitles.showsSpeakers },
      set: { subtitles.showSpeakers($0) })
  }

  private var mine: Binding<Bool> {
    Binding(
      get: { subtitles.showsMine },
      set: { subtitles.showMine($0) })
  }

  private var target: Binding<SubtitleLanguage?> {
    Binding(
      get: { subtitles.choice.target },
      set: { pick(SubtitleChoice(source: subtitles.choice.source, target: $0)) })
  }

  private func pick(_ choice: SubtitleChoice) {
    let picked = subtitles.pick(choice)
    Task {
      guard let pair = await picked.value else { return }
      offer(pair)
    }
  }

  private func offer(_ pair: SubtitlePair) {
    let wanted = TranslationSession.Configuration(
      source: pair.source.localeLanguage, target: pair.target.localeLanguage)
    if prompt == wanted { prompt?.invalidate() } else { prompt = wanted }
  }
}

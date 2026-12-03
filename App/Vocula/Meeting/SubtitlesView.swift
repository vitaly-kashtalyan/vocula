import SwiftUI
// Workaround: TranslationSession is not Sendable; .translationTask hands this view its session.
@preconcurrency import Translation
import VoculaKit

struct SubtitlesView: View {
  private static let bottom = "subtitles.bottom"

  let subtitles: LiveSubtitles
  @State private var autoScroll = true

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 10) {
            ForEach(subtitles.lines) { line in
              row(line, newest: line.id == subtitles.lines.last?.id)
            }
            if subtitles.pending {
              Text(MenuCopy.subtitlesPending).foregroundStyle(Theme.textSecondary)
                .accessibilityHidden(true)
            }
            Color.clear.frame(height: 1).id(Self.bottom)
          }
          .font(.title3)
          .padding(14)
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .accessibilityIdentifier("subtitles.lines")
        .onChange(of: subtitles.lines.last?.id) { scrollDown(proxy) }
        .onChange(of: autoScroll) { scrollDown(proxy) }
      }
      VStack(alignment: .leading, spacing: 6) {
        statusLine
        if subtitles.footer {
          Text(MenuCopy.subtitlesNeedsLanguage)
        }
      }
      .font(.callout)
      .foregroundStyle(Theme.textSecondary)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 14)
      .padding(.bottom, 8)
      Divider()
      SubtitlesFooter(subtitles: subtitles, autoScroll: $autoScroll)
    }
  }

  private func row(_ line: SubtitleLine, newest: Bool) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(verbatim: line.text)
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

  private func scrollDown(_ proxy: ScrollViewProxy) {
    guard autoScroll else { return }
    proxy.scrollTo(Self.bottom, anchor: .bottom)
  }

  @ViewBuilder
  private var statusLine: some View {
    if let line = MenuCopy.subtitlesLine(subtitles.panelLine) { Text(line) }
  }

  private static func marker(_ marker: SubtitleMarker) -> Text {
    switch marker {
    case .notDownloaded: Text(MenuCopy.subtitlesNotDownloaded)
    case .unsupported: Text(MenuCopy.subtitlesUnsupported)
    case .couldNotTranslate: Text(MenuCopy.subtitlesCouldNotTranslate)
    }
  }
}

private struct SubtitlesFooter: View {
  let subtitles: LiveSubtitles
  @Binding var autoScroll: Bool
  @State private var prompt: TranslationSession.Configuration?

  var body: some View {
    HStack(spacing: 12) {
      Toggle(MenuCopy.subtitlesAutoScroll, isOn: $autoScroll)
        .toggleStyle(.checkbox)
        .accessibilityIdentifier("subtitles.autoScroll")
      Spacer(minLength: 0)
      Picker(MenuCopy.subtitlesSourceLabel, selection: source) {
        Text(MenuCopy.subtitlesDetect).tag(SubtitleSourceChoice.detect)
        Divider()
        ForEach(subtitles.sources, id: \.language) { entry in
          Text(verbatim: entry.name).tag(SubtitleSourceChoice.language(entry.language))
        }
      }
      .fixedSize()
      .accessibilityIdentifier("subtitles.source")
      .accessibilityLabel(Text(MenuCopy.subtitlesSourceLabel))
      Picker(MenuCopy.subtitlesTargetLabel, selection: target) {
        Text(MenuCopy.subtitlesDontTranslate).tag(SubtitleLanguage?.none)
        Divider()
        ForEach(subtitles.targets, id: \.language) { entry in
          Text(verbatim: entry.name).tag(SubtitleLanguage?.some(entry.language))
        }
      }
      .fixedSize()
      .accessibilityIdentifier("subtitles.target")
      .accessibilityLabel(Text(MenuCopy.subtitlesTargetLabel))
    }
    .controlSize(.small)
    .padding(.horizontal, 14)
    .padding(.vertical, 8)
    .translationTask(prompt) { session in
      do { try await session.prepareTranslation() } catch { subtitles.preparationFailed(error) }
    }
    .task {
      if let pair = await subtitles.downloadOffer() { offer(pair) }
    }
  }

  private var source: Binding<SubtitleSourceChoice> {
    Binding(
      get: { subtitles.choice.source },
      set: { pick(SubtitleChoice(source: $0, target: subtitles.choice.target)) })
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

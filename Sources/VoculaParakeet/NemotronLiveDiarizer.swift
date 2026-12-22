import CoreML
import FluidAudio
import Foundation
import VoculaKit

public actor NemotronLiveDiarizer: LiveDiarizing {
  static let computeUnits = MLComputeUnits.cpuAndGPU
  private static let config = Nemotron3Config.fast32

  private let queue = DispatchSerialQueue(label: "vocula.subtitles.diarizer", qos: .utility)
  private var diarizer: Nemotron3Diarizer?

  public nonisolated var unownedExecutor: UnownedSerialExecutor {
    queue.asUnownedSerialExecutor()
  }

  private init() {}

  public static func load(modelDirectory: URL) async throws -> NemotronLiveDiarizer {
    let made = NemotronLiveDiarizer()
    try await made.open(modelDirectory)
    return made
  }

  public func hear(_ samples: [Float]) throws -> LiveTurns {
    guard let diarizer else { throw Self.failure(0) }
    var frames = diarizer.streamedFrameCount
    diarizer.appendAudio(samples)
    var turns: [SpeakerTurn] = []
    for chunk in try Self.coded(diarizer.processBufferedAudio) {
      let offset = Self.seconds(frames)
      turns += Nemotron3Diarizer.segments(
        probabilities: chunk.probabilities, frameCount: chunk.frameCount, minDurationSeconds: 0
      ).map {
        SpeakerTurn(
          speaker: String($0.speakerIndex), start: offset + Double($0.startSeconds),
          end: offset + Double($0.endSeconds))
      }
      frames += chunk.frameCount
    }
    return LiveTurns(turns: turns, heard: Self.seconds(frames))
  }

  public func startOver() {
    diarizer?.reset()
  }

  private func open(_ directory: URL) throws {
    let configuration = MLModelConfiguration()
    configuration.computeUnits = Self.computeUnits
    let models = try Self.coded {
      let model = try MLModel(
        contentsOf: directory.appendingPathComponent(Self.config.modelFileName),
        configuration: configuration)
      let silence = try Data(
        contentsOf: directory.appendingPathComponent(ModelNames.Nemotron3.silenceEmbeddingFile))
      return try Nemotron3Models(
        config: Self.config, model: model,
        silenceEmbedding: silence.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) },
        compilationDuration: 0)
    }
    guard models.silenceEmbedding.count == Self.config.preEncoderDims else {
      throw Self.failure(0)
    }
    diarizer = Nemotron3Diarizer(config: Self.config, models: models)
  }

  private static func seconds(_ frames: Int) -> Double { Double(frames) / 100 }

  private static func coded<T>(_ work: () throws -> T) throws -> T {
    do { return try work() } catch { throw failure(code(of: error)) }
  }

  static func code(of error: any Error) -> Int {
    switch error {
    case Nemotron3Error.modelLoadFailed: 9040
    case Nemotron3Error.inferenceFailed: 9041
    case Nemotron3Error.invalidState: 9042
    case let error as NSError where error.domain == MLModelErrorDomain: error.code
    default: SubtitleFailures.code(of: error)
    }
  }

  private static func failure(_ code: Int) -> MeetingFailure {
    .failed(step: "speakers", code: Int32(truncatingIfNeeded: code))
  }
}

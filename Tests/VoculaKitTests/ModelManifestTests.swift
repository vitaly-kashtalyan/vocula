import Foundation
import Testing

@testable import VoculaKit

@Suite("Model manifest")
struct ModelManifestTests {
  @Test("every model is fetched over TLS")
  func everyModelIsFetchedOverTLS() {
    #expect(!ModelManifest.current.isEmpty)
    for model in ModelManifest.current {
      #expect(
        model.remoteURL.scheme == "https",
        "\(model.id) would be downloaded over \(model.remoteURL.scheme ?? "no scheme")")
    }
  }

  @Test("the weights are served from our own release, and moving them is deliberate")
  func theWeightsComeFromOurOwnRelease() {
    for model in ModelManifest.current {
      #expect(model.remoteURL.host() == "github.com")
      #expect(model.remoteURL.path().contains("/releases/download/models-v1/"))
      #expect(model.remoteURL.lastPathComponent == model.fileName)
    }
  }

  @Test("no two models share a file name")
  func fileNamesAreDistinct() {
    let names = ModelManifest.current.map(\.fileName)
    #expect(Set(names).count == names.count)
  }

  @Test("the speaker separation model is pinned, and it is not a transcription engine")
  func theDiarizerIsPinnedAndNotAnEngine() {
    let model = ModelManifest.descriptor(for: .speakerDiarizer)
    #expect(model.family == .parakeet)
    #expect(model.fileName == "speaker-diarizer-df2625a.zip")
    #expect(model.unpacked == "speaker-diarizer-df2625a")
    #expect(!ModelManifest.transcriptionModels.contains(.speakerDiarizer))
  }

  @Test("the live speaker model is pinned, and it is not a transcription engine")
  func theLiveDiarizerIsPinnedAndNotAnEngine() {
    let model = ModelManifest.descriptor(for: .liveDiarizer)
    #expect(model.family == .parakeet)
    #expect(model.fileName == "live-diarizer-25a90f9.zip")
    #expect(model.unpacked == "live-diarizer-25a90f9")
    #expect(model.licence.contains("OpenMDW-1.1"))
    #expect(!ModelManifest.transcriptionModels.contains(.liveDiarizer))
  }

  @Test("the Parakeet credit names the live speaker model, its maker and its licence")
  func theParakeetCreditNamesTheLiveDiarizer() {
    let credit = ModelFamily.parakeet.engineCredit
    for name in ["Nemotron 3 Diarization by NVIDIA", "Fluid Inference", "OpenMDW-1.1"] {
      #expect(credit.contains(name), "\(name)")
    }
  }

  @Test("the Parakeet credit says FluidAudio also separates speakers, and whose weights")
  func theParakeetCreditNamesSpeakerSeparation() {
    let credit = ModelFamily.parakeet.engineCredit
    #expect(credit.contains("separates speakers"))
    for name in ["pyannote", "WeSpeaker", "BUT Speech@FIT", "CC-BY-4.0"] {
      #expect(credit.contains(name), "\(name)")
    }
  }
}

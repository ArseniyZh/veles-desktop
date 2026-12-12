import Foundation

struct CoreConfiguration: Encodable {
  let schemaVersion = 1
  let api = API()
  let logging = Logging()
  let stt: RecordingSpeech?
  let sttStreaming: StreamingSpeech?

  static var recording: Self { Self(stt: RecordingSpeech(), sttStreaming: nil) }
  static var dictation: Self { Self(stt: nil, sttStreaming: StreamingSpeech()) }

  struct API: Encodable {
    let host = "127.0.0.1"
    let port = 8765
    // CLI не запускает HTTP, но общий контракт Core требует валидный токен.
    let authToken = UUID().uuidString.replacingOccurrences(of: "-", with: "")
    let shutdownTimeoutSeconds = 5
  }
  struct Logging: Encodable { let level = "WARNING" }
  struct RecordingSpeech: Encodable {
    let provider = "gigaam"
    let startupTimeoutSeconds = 300
    let recording = Recording()
    struct Recording: Encodable { let chunkSeconds = 10 }
  }
  struct StreamingSpeech: Encodable {
    let provider = "gigaam"
    let startupTimeoutSeconds = 300
    let partialIntervalSeconds = 1
    let silenceSeconds = 0.7
    let windowSeconds = 5
    let maxChunkSeconds = 0.25
    let queueCapacity = 32
  }
}

import Foundation

enum RecordingStatus: String, Codable, Sendable {
  case recording, finalizing, ready, interrupted, failed
}
enum RecordingOrigin: String, Codable, Sendable { case capture, imported }
enum CapturePhase: String { case idle, preparing, recording, finalizing, failed }
enum AudioSource: String { case system, microphone }

struct RecordingManifest: Codable, Sendable {
  static let fileName = "session.json"
  static let systemFile = "system.caf"
  static let microphoneFile = "microphone.caf"
  static let mixedFile = "Без названия.wav"

  let id: String
  let createdAt: String
  var durationMs: Int
  var status: RecordingStatus
  var microphoneName: String?
  var warning: String?
  var audioFileName: String?
  var origin: RecordingOrigin?

  func save(in directory: URL) throws {
    try JSONEncoder().encode(self).write(
      to: directory.appendingPathComponent(Self.fileName), options: .atomic)
  }

  static func load(from directory: URL) throws -> RecordingManifest {
    let data = try Data(contentsOf: directory.appendingPathComponent(fileName))
    let manifest = try JSONDecoder().decode(Self.self, from: data)
    guard UUID(uuidString: manifest.id) != nil,
      directory.lastPathComponent == manifest.id, manifest.durationMs >= 0
    else { throw RecordingError.invalidSession }
    return manifest
  }

  var channelValue: [String: Any] {
    var result: [String: Any] = [
      "id": id, "createdAt": createdAt, "durationMs": durationMs,
      "status": status.rawValue,
    ]
    if let microphoneName { result["microphoneName"] = microphoneName }
    if let origin { result["origin"] = origin.rawValue }
    if let warning { result["warning"] = warning }
    if let audioFileName { result["audioFileName"] = audioFileName }
    return result
  }
}

enum RecordingError: LocalizedError {
  case permission(String)
  case invalidSession
  case unavailable(String)
  case audio(String)

  var errorDescription: String? {
    switch self {
    case .permission(let message), .unavailable(let message), .audio(let message): return message
    case .invalidSession: return "Повреждены сведения о записи. Исходные файлы сохранены."
    }
  }
}

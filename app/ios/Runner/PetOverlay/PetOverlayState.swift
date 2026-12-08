import Foundation

// Consumes PetState.toMap(). Dart remains the only reducer of chat/approval
// signals. The native overlay only mirrors display demand and PiP preferences.
struct PetOverlayTarget: Equatable {
  let host: String
  let sessionID: String

  init?(_ raw: Any?) {
    guard let value = raw as? [String: Any],
      let host = value["host"] as? String, !host.isEmpty, host.utf8.count <= 8_192,
      let session = value["sessionId"] as? String, !session.isEmpty,
      session.utf8.count <= 2_048 else { return nil }
    self.host = host
    sessionID = session
  }

  var arguments: [String: String] { ["host": host, "sessionId": sessionID] }
}

struct PetOverlayBubble: Equatable {
  let id: String
  let text: String
  let untilMilliseconds: Double

  init?(_ raw: Any?) {
    guard let value = raw as? [String: Any],
      let id = value["id"] as? String, !id.isEmpty,
      let text = value["text"] as? String, !text.isEmpty,
      let until = value["untilMs"] as? NSNumber,
      until.doubleValue.isFinite else { return nil }
    self.id = String(id.prefix(256))
    // Only the already masked, localized title. Ignore ask, choices, detail.
    self.text = String(text.prefix(160))
    untilMilliseconds = until.doubleValue
  }
}

enum PetOverlaySize: String {
  case small, medium, large
  var bodyHeight: Double {
    switch self {
    case .small: return 22
    case .medium: return 30
    case .large: return 40
    }
  }
}

struct PetOverlayState: Equatable {
  static let names: Set<String> = [
    "idle", "thinking", "working", "juggling", "sweeping", "notification",
    "attention", "error", "carrying", "sleeping", "waking",
  ]
  var state = "idle"
  var tier = 0
  var packID: String?
  var size = PetOverlaySize.medium
  var quiet = false
  var reduceMotion = false
  var canStop = false
  var active = false
  var bubble: PetOverlayBubble?
  var target: PetOverlayTarget?

  init(_ values: [String: Any] = [:]) {
    if let name = values["state"] as? String, Self.names.contains(name) { state = name }
    tier = min(3, max(0, values["tier"] as? Int ?? 0))
    if let id = values["packId"] as? String, id != "none", Self.safeAssetComponent(id) { packID = id }
    size = PetOverlaySize(rawValue: values["size"] as? String ?? "") ?? .medium
    quiet = values["quiet"] as? Bool == true
    reduceMotion = values["reduceMotion"] as? Bool == true
    canStop = values["canStop"] as? Bool == true
    active = values["active"] as? Bool == true
    bubble = PetOverlayBubble(values["bubble"])
    target = PetOverlayTarget(values["target"])
    // `foreground` comes from UIApplication. A stale push cannot open a
    // background confirmation or make a hidden source count as visible.
  }

  static func safeAssetComponent(_ name: String) -> Bool {
    guard !name.isEmpty, name.utf8.count <= 96 else { return false }
    return name.utf8.allSatisfy {
      ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) ||
        ($0 >= 48 && $0 <= 57) || $0 == 45 || $0 == 95
    }
  }

  func visibleBubble(at milliseconds: Double) -> String? {
    guard !quiet, let bubble, bubble.untilMilliseconds > milliseconds else { return nil }
    return bubble.text
  }
}

/// A temporary environment failure must not become a permanent admission
/// latch, or hide an asset/render failure that still needs attention. Recovery
/// changes readiness only; display demand and snooze belong to the policy.
struct PetOverlayFailureState {
  private(set) var code: String?

  mutating func record(_ next: String) {
    if let code, !Self.isTransient(code), Self.isTransient(next) { return }
    code = next
  }

  mutating func clear() { code = nil }

  @discardableResult
  mutating func recover(protectedDataAvailable: Bool, audioMayPrepare: Bool) -> Bool {
    guard protectedDataAvailable, let code else { return false }
    switch code {
    case "overlay_device_locked": break
    case "overlay_audio_busy", "overlay_audio_failed", "overlay_audio_replaced",
      "overlay_audio_interrupted":
      guard audioMayPrepare else { return false }
    default: return false
    }
    self.code = nil
    return true
  }

  private static func isTransient(_ code: String) -> Bool {
    switch code {
    case "overlay_device_locked", "overlay_audio_busy", "overlay_audio_failed",
      "overlay_audio_replaced", "overlay_audio_interrupted": return true
    default: return false
    }
  }
}

/// Apple QA1749 requires a later user action before setActive after media reset.
/// Keep that gate independent of the displayed error: another failure or a
/// foreground/route/stop callback must not accidentally authorize activation.
struct PetOverlayAudioRecoveryState {
  var interrupted = false
  private(set) var requiresUserAction = false

  var blocker: String? {
    if requiresUserAction { return "overlay_media_reset" }
    return interrupted ? "overlay_audio_interrupted" : nil
  }

  mutating func mediaServicesReset() {
    interrupted = false
    requiresUserAction = true
  }

  mutating func retry(userInitiated: Bool) {
    interrupted = false
    if userInitiated { requiresUserAction = false }
  }
}

/// Independent of UIKit/AVKit so stale lifecycle callbacks and explicit
/// consent can be tested against the production policy on a Swift host.
struct PetOverlayPolicy {
  var enabled = false
  var alwaysShow = false
  var snoozed = false
  var active = false
  private(set) var wantsRestore = false

  var hasDemand: Bool { enabled && !snoozed && (active || alwaysShow) }
  var allowsTemporarySource: Bool { hasDemand }

  mutating func requestRestore() { wantsRestore = true }

  @discardableResult
  mutating func consumeRestore() -> Bool {
    let requested = wantsRestore
    wantsRestore = false
    return requested
  }
}

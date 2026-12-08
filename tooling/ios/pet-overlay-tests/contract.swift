import Foundation

@main
struct PetOverlayContract {
  static var checks = 0
  static func check(_ condition: @autoclosure () -> Bool, _ name: String) {
    precondition(condition(), name)
    checks += 1
  }

  static func main() throws {
    guard CommandLine.arguments.count == 2 else { fatalError("Pass app/assets/pets") }
    let assets = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    checkFailureRecovery()
    checkRestoreAndTemporarySource()
    var policy = PetOverlayPolicy()
    check(!policy.enabled && !policy.alwaysShow && !policy.hasDemand, "default off")
    policy.active = true
    check(!policy.hasDemand, "conversation activity cannot enable the feature")
    policy.enabled = true
    check(policy.hasDemand, "enabled active conversation has demand")
    policy.active = false
    check(!policy.hasDemand, "idle conversation ends ordinary demand immediately")
    policy.alwaysShow = true
    check(policy.hasDemand, "separately chosen alwaysShow survives idle")
    policy.snoozed = true
    check(!policy.hasDemand, "system close suppresses automatic restart")
    check(!PetOverlayState.safeAssetComponent("../deepy-whale"), "pack path cannot escape assets")
    let ignored = PetOverlayState(["state": "invented", "packId": "none", "active": true,
      "foreground": false, "bubble": ["id": "one", "text": "Approved title", "untilMs": 5000,
        "ask": ["text": "do not render private request"], "detail": "do not render reply"]])
    check(ignored.state == "idle" && ignored.packID == nil, "unknown mood and no-pet semantics")
    check(ignored.visibleBubble(at: 4000) == "Approved title", "only reduced bubble title is rendered")
    check(ignored.visibleBubble(at: 5000) == nil, "bubble expires without another Dart push")
    let quiet = PetOverlayState(["quiet": true, "bubble": ["id": "q", "text": "quiet", "untilMs": 10000]])
    check(quiet.visibleBubble(at: 0) == nil, "quiet suppresses title")

    let repeated = PetOverlayAnimation(name: "fixture", sheet: "fixture.png", frameWidth: 4,
      frameHeight: 3, columns: 2, box: PetOverlayBox(x: 1, y: 2, width: 4, height: 3),
      frames: [PetOverlayFrame(cell: 0, milliseconds: 40), PetOverlayFrame(cell: 0, milliseconds: 60),
        PetOverlayFrame(cell: 3, milliseconds: 90)], loops: true)
    check(repeated.frameIndex(at: 39) == 0 && repeated.frameIndex(at: 40) == 1,
      "unequal per-frame durations are not flattened")
    check(repeated.nextChange(after: 0) == 100 && repeated.nextChange(after: 80) == 20,
      "repeated cells preserve timing without redraw")
    check(repeated.sourceRect(cell: 3) == PetOverlayBox(x: 4, y: 3, width: 4, height: 3), "row-major grid")
    check(repeated.frameIndex(at: 190) == 0, "loop boundary wraps exactly")
    let oneShot = PetOverlayAnimation(name: "once", sheet: "fixture.png", frameWidth: 4,
      frameHeight: 3, columns: 2, box: repeated.box, frames: repeated.frames, loops: false)
    check(oneShot.frameIndex(at: 10000) == 2 && oneShot.nextChange(after: 190) == nil,
      "one-shot holds final frame with no timer")

    for id in ["deepy-whale", "whale-girl"] {
      let bytes = try Data(contentsOf: assets.appendingPathComponent(id + "/pack.json"))
      let pack = try PetOverlayPack(data: bytes, expectedID: id)
      check(pack.primary(state: "working", tier: 1).name == "typing", id + " working tier one")
      check(pack.primary(state: "working", tier: 3).name == "building", id + " working tier three")
      check(pack.primary(state: "juggling", tier: 2).name == "conducting", id + " subagent tier")
      check(pack.primary(state: "unknown", tier: 0).name == "idle", id + " fallback matches Dart")
      for density in [1.0, 2.0, 2.75, 3.0] {
        let s = pack.artScale(size: .small, deviceScale: density)
        let m = pack.artScale(size: .medium, deviceScale: density)
        let l = pack.artScale(size: .large, deviceScale: density)
        check(s.rounded() == s && m >= s + 1 && l >= m + 1, id + " distinct physical-pixel sizes")
      }
      for animation in pack.animations.values {
        var at = 0
        for (index, frame) in animation.frames.enumerated() {
          check(animation.frameIndex(at: at) == index, id + " " + animation.name + " boundary")
          check(animation.frameIndex(at: at + frame.milliseconds - 1) == index,
            id + " " + animation.name + " end-exclusive timing")
          at += frame.milliseconds
        }
      }
      let active = PetOverlayState(["packId": id, "state": "working", "tier": 1])
      var clock = PetOverlayFrameClock()
      let first = clock.frame(pack: pack, state: active, now: 1000, random: { 0.9 })
      clock.setPaused(true, now: 1020)
      let frozen = clock.frame(pack: pack, state: active, now: 9000, random: { 0.9 })
      check(first.index == frozen.index, id + " hiding freezes frame clock")
      clock.setPaused(false, now: 9000)
      let resumed = clock.frame(pack: pack, state: active, now: 9000, random: { 0.9 })
      check(resumed.index == frozen.index, id + " resume does not skip hidden time")
      let still = PetOverlayState(["packId": id, "state": "working", "tier": 1, "reduceMotion": true])
      let frame = clock.frame(pack: pack, state: still, now: 10000, random: { 0.9 })
      check(frame.index == 0 && frame.nextMilliseconds == nil, id + " reduced motion has no timer")
      var calm = PetOverlayFrameClock()
      let sleeping = PetOverlayState(["packId": id, "state": "sleeping"])
      _ = calm.frame(pack: pack, state: sleeping, now: 0, random: { 0 })
      let sleepAction = calm.frame(pack: pack, state: sleeping, now: 8000, random: { 0 })
      check(sleepAction.animation.name == "sleeping", id + " sleeping never invents a waking mood")
      var corrupt = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
      corrupt["scale"] = true
      do {
        _ = try PetOverlayPack(data: JSONSerialization.data(withJSONObject: corrupt), expectedID: id)
        fatalError("boolean scale accepted")
      } catch is PetOverlayPackFailure { checks += 1 }
    }
    print("PASS: \(checks) production Swift policy/pack/frame assertions; no AVKit/device claims")
  }

  static func checkRestoreAndTemporarySource() {
    var policy = PetOverlayPolicy()
    check(!policy.allowsTemporarySource && !policy.consumeRestore(), "idle has no preview or pending navigation")
    policy.enabled = true
    policy.active = true
    check(policy.hasDemand && policy.allowsTemporarySource,
      "active conversation permits a visible pet preview")
    policy.requestRestore()
    check(policy.consumeRestore() && !policy.consumeRestore(), "one explicit restore navigates once")
    check(policy.active && policy.hasDemand, "navigation does not change conversation activity")
    policy.active = false
    check(!policy.hasDemand && !policy.allowsTemporarySource, "idle removes the ordinary preview")
    policy.alwaysShow = true
    check(policy.hasDemand && policy.allowsTemporarySource, "separate alwaysShow permits a visible idle preview")
    policy.requestRestore()
    check(policy.consumeRestore() && !policy.consumeRestore(), "idle restore can target the current chat once")
    policy.snoozed = true
    check(!policy.hasDemand && !policy.allowsTemporarySource, "snooze forbids the preview")
    policy.snoozed = false
    policy.enabled = false
    check(!policy.hasDemand && !policy.allowsTemporarySource, "disabled forbids the preview even with alwaysShow")
  }

  static func checkFailureRecovery() {
    var failure = PetOverlayFailureState()
    check(!failure.recover(protectedDataAvailable: true, audioMayPrepare: true), "no spurious recovery")
    failure.record("overlay_device_locked")
    check(!failure.recover(protectedDataAvailable: false, audioMayPrepare: true), "locked data stays blocked")
    check(failure.code == "overlay_device_locked", "lock error survives an unrelated audio event")
    check(failure.recover(protectedDataAvailable: true, audioMayPrepare: false), "unlock clears only the lock latch")
    check(failure.code == nil, "idle unlock no longer needs an explicit Recover tap")

    for code in ["overlay_audio_busy", "overlay_audio_replaced", "overlay_audio_interrupted",
      "overlay_audio_failed"] {
      failure.record(code)
      check(!failure.recover(protectedDataAvailable: false, audioMayPrepare: true), code + " cannot recover while locked")
      check(!failure.recover(protectedDataAvailable: true, audioMayPrepare: false), code + " requires eligible audio")
      check(failure.code == code, code + " survives a still-busy route change")
      check(failure.recover(protectedDataAvailable: true, audioMayPrepare: true), code + " recovers when conditions allow a new attempt")
      check(failure.code == nil, code + " does not permanently block a new task")
      check(!failure.recover(protectedDataAvailable: true, audioMayPrepare: true), code + " recovery is idempotent")
    }

    for code in ["overlay_unsupported", "overlay_pack_missing", "overlay_pack_invalid", "overlay_sheet_invalid",
      "overlay_source_missing", "overlay_pip_start_failed", "overlay_display_stalled", "overlay_render_failed",
      "overlay_media_reset"] {
      failure.record(code)
      check(!failure.recover(protectedDataAvailable: true, audioMayPrepare: true), code + " is not cleared by unrelated recovery")
      failure.record("overlay_device_locked")
      failure.record("overlay_audio_interrupted")
      check(failure.code == code, code + " is not hidden by a later transient failure")
      failure.clear()
    }

    var audio = PetOverlayAudioRecoveryState()
    check(audio.blocker == nil, "audio starts without a reset gate")
    audio.interrupted = true
    check(audio.blocker == "overlay_audio_interrupted", "interruption blocks a new attempt")
    audio.retry(userInitiated: false)
    check(audio.blocker == nil, "foreground can retry an interruption without an ended event")
    audio.mediaServicesReset()
    check(audio.blocker == "overlay_media_reset", "reset requires a later user action")
    audio.retry(userInitiated: false)
    check(audio.blocker == "overlay_media_reset", "foreground alone cannot clear a reset gate")
    audio.interrupted = true
    audio.interrupted = false
    check(audio.blocker == "overlay_media_reset", "later interruption events cannot clear a reset gate")
    failure.record("overlay_pack_invalid")
    failure.clear()
    check(audio.blocker == "overlay_media_reset", "displayed error changes cannot authorize audio after reset")
    audio.retry(userInitiated: true)
    check(audio.blocker == nil, "explicit user recovery permits a new activation attempt")
    audio.mediaServicesReset()
    check(audio.requiresUserAction, "a second reset requires another user action")

    var policy = PetOverlayPolicy()
    policy.enabled = true
    policy.active = true
    policy.snoozed = true
    failure.record("overlay_audio_interrupted")
    check(failure.recover(protectedDataAvailable: true, audioMayPrepare: true), "readiness recovers independently")
    check(policy.snoozed && !policy.hasDemand,
      "automatic audio recovery cannot clear user-close snooze")
    policy.active = false
    check(failure.code == nil && !policy.hasDemand, "idle does not retain an old audio failure")
    policy.snoozed = false // Explicit user choice, not an effect of recovery.
    policy.active = true
    check(policy.hasDemand, "a fresh active conversation is eligible after explicit recovery")
  }
}

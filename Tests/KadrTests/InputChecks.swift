import AppKit
import AVFoundation
import ScreenCaptureKit

extension Checks {
    static func inputs() async throws {
        let suite = "KadrTest." + UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        let internalMic = MediaInput(id: "mac", name: "MacBook Air")
        let headset = MediaInput(id: "headset", name: "Wireless Headset")
        var devices = [internalMic, headset]
        var grants = 0
        let movie = MovieSession(store: prefs, microphones: { devices }, requestAudio: {
            grants += 1
            return true
        })
        check(!movie.microphone && grants == 0, "discovery does not activate a microphone")
        await movie.chooseMicrophone(headset.id)
        check(movie.input?.id == "headset" && movie.microphone, "choose a non-default microphone")
        let quick = MovieSession(store: prefs, microphones: { devices }, requestAudio: { true })
        check(quick.input?.id == "headset" && quick.microphone, "quick recording reuses the selected mic")
        devices = [internalMic]
        quick.refreshMicrophones()
        check(quick.input == nil && quick.microphone, "missing headset cannot silently switch to the internal mic")
        devices = [internalMic, headset]
        quick.refreshMicrophones()
        check(quick.input?.id == "headset", "reconnect by UID after device list change")
        await quick.chooseMicrophone(nil)
        let silent = MovieSession(store: prefs, microphones: { devices }, requestAudio: { true })
        check(!silent.microphone, "explicit mute persists")
        await silent.toggleMicrophone()
        check(silent.microphone && silent.input?.id == "headset", "unmute restores selected headset")
        await silent.chooseMicrophone(nil)
        let denied = MovieSession(store: prefs, microphones: { devices }, requestAudio: { false })
        await denied.chooseMicrophone(internalMic.id)
        check(!denied.microphone && denied.issue?.settings == .microphone, "refusal gives microphone settings, no recording")
        let refusal = NSError(domain: SCStreamErrorDomain, code: -3801)
        check(CaptureIssue.screenError(refusal).settings == .screen, "screen permission refusal identifies the right settings")
        let failure = NSError(domain: SCStreamErrorDomain, code: -3805)
        check(CaptureIssue.screenError(failure).settings == nil, "other stream errors must not be reported as denied access")
    }
}

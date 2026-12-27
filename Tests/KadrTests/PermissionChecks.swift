import AppKit
import AVFoundation

extension Checks {
    static func permissions() throws {
        for (access, service) in [(KadrAccess.screen as KadrAccess?, "ScreenCapture"),
                                  (.camera, "Camera"), (.microphone, "Microphone"), (nil, "All")] {
            var invocations: [[String]] = []
            try PermissionReset.perform(access, bundleID: "com.creatyvin.Kadr") { args in
                invocations.append(args)
                return 0
            }
            check(invocations == [["reset", service, "com.creatyvin.Kadr"]], "reset is scoped to Kadr, including All")
        }
        for wrongID in [nil, "", "com.apple.Terminal", "com.creatyvin.Kadr.other"] {
            var called = false
            do {
                try PermissionReset.perform(nil, bundleID: wrongID) { _ in called = true; return 0 }
                check(false, "unknown application accepted for permission reset")
            } catch { check(!called, "never reset system-wide permissions") }
        }
        do {
            try PermissionReset.perform(.screen, bundleID: "com.creatyvin.Kadr") { _ in 1 }
            check(false, "reset failure reported as success")
        } catch { check(!error.localizedDescription.isEmpty, "failed reset has an explanation") }
        check(AccessState.media(.notDetermined) == .notRequested, "request available")
        check(AccessState.media(.authorized) == .allowed, "authorization granted")
        check(AccessState.media(.denied) == .denied, "open settings for denied access")
        check(AccessState.media(.restricted) == .restricted, "restriction distinct from denial")
        var state: AccessState = .unconfirmed
        let access = PermissionModel { $0 == .screen ? state : .allowed }
        check(access.states[.screen] == .unconfirmed && access.states[.camera] == .allowed,
              "initial statuses do not claim a denied screen when preflight is false")
        state = .allowed
        access.refresh()
        check(access.states[.screen] == .allowed, "refresh after visiting System Settings")
    }
}

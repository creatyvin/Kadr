import Foundation
import CryptoKit

extension Checks {
    static func updates() throws {
        let key = Curve25519.Signing.PrivateKey()
        let pin = key.publicKey.rawRepresentation
        let sha = String(repeating: "a", count: 64)
        func signed(_ version: String, _ channel: String = "Kadr-public-v1", corrupt: Bool = false) throws -> Data {
            let item: [String: Any] = ["version":version, "channel":channel, "mac":["size":1000, "sha256":sha]]
            let bytes = try JSONSerialization.data(withJSONObject: item)
            let signature = try key.signature(for: bytes)
            return try JSONEncoder().encode(["payload":bytes, "signature":corrupt ? Data(repeating: 0, count: 64) : signature])
        }
        let bytes = try signed("0.13.0")
        let update = try KadrRelease.verified(bytes, pin: pin, current: "0.9.9")
        check(update?.version == "0.13.0", "new release after 0.9.9")
        check(update?.url.absoluteString == "https://github.com/creatyvin/Kadr/releases/download/v0.13.0/Kadr-0.13.0-macOS-Universal.dmg", "pinned release URL")
        check(update?.mac.matches(Data(repeating: 0, count: 1000)) == false, "refuse mismatched DMG")
        for version in ["0.13.0","1.0.0"] {
            try check(KadrRelease.verified(bytes, pin: pin, current: version) == nil, "no reinstall or downgrade")
        }
        for bad in try [signed("0.14.0", corrupt:true),signed("0.14.0","Other"), signed("../1"), signed("0.13.0-beta"), signed("0.14.01")] {
            do {
                _ = try KadrRelease.verified(bad, pin: pin, current: "0.1.0")
                check(false, "untrusted feed")
            } catch { check(true, "rejected") }
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let old = dir.appendingPathComponent("old.app"), new = dir.appendingPathComponent("new.app")
        for bundle in [new,old] { try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true) }
        defer { try? FileManager.default.removeItem(at: dir) }
        let marker = new.appendingPathComponent("build")
        try Data("new".utf8).write(to: marker)
        let candidate = try StagedMacUpdate(candidate:new,version:"2.0.0",fingerprint:StagedMacUpdate.digest(new))
        try Data("modified".utf8).write(to: marker)
        do { try candidate.swap(with: old); check(false,"altered candidate") } catch { check(true,"blocked") }
        try Data("new".utf8).write(to: marker)
        try candidate.swap(with: old)
        try check(Data(contentsOf: old.appendingPathComponent("build")) == Data("new".utf8), "atomic swap")
    }
}

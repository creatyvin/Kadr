import CoreGraphics

/// Order asynchronous ScreenCaptureKit filter changes. Mouse events delivered during a
/// switch replace the pending destination, so an old completion can't move the camera back.
@MainActor
final class DisplayRouter {
    private var current: CGDirectDisplayID
    private var pending: (id: CGDirectDisplayID, display: CGRect, circle: CGRect)?
    private var switching = false
    private let change: (CGDirectDisplayID) async throws -> Void
    private let apply: (CGRect, CGRect) -> Void
    private let failure: (Error) -> Void

    init(initial: CGDirectDisplayID, change: @escaping (CGDirectDisplayID) async throws -> Void,
         apply: @escaping (CGRect, CGRect) -> Void, failure: @escaping (Error) -> Void) {
        current = initial
        self.change = change
        self.apply = apply
        self.failure = failure
    }

    func move(to id: CGDirectDisplayID, display: CGRect, circle: CGRect) {
        if !switching && id == current { apply(display, circle); return }
        pending = (id, display, circle)
        guard !switching else { return }
        switching = true
        Task {
            defer { switching = false }
            while let next = pending {
                pending = nil
                do {
                    if current != next.id { try await change(next.id) }
                    current = next.id
                    if pending == nil { apply(next.display, next.circle) }
                } catch {
                    failure(error)
                    return
                }
            }
        }
    }
}

import AppKit

extension Checks {
    static func displays() async throws {
        let left = CGRect(x: -1280, y: 140, width: 1280, height: 720)
        let main = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let upper = CGRect(x: 300, y: 900, width: 900, height: 900)
        let displays = [main, left, upper]
        check(Screen.index(at: CGPoint(x: -1, y: 220), frames: displays) == 1, "cursor on display to the left")
        check(Screen.index(at: CGPoint(x: 0, y: 220), frames: displays) == 0, "cursor crossed display boundary")
        check(Screen.index(at: CGPoint(x: 350, y: 950), frames: displays) == 2, "cursor on display above primary")
        check(Screen.index(at: CGPoint(x: -1, y: -10), frames: displays) == nil, "don't record a display in a gap")
        let layout = MovieLayout(source: CGSize(width: 640, height: 360), display: left)
        let topCircle = CGRect(x: 400, y: 980, width: 100, height: 100)
        check(layout.outputCircle(topCircle, on: upper) == CGRect(x: 180, y: 32, width: 40, height: 40),
              "square monitor letterboxed inside widescreen movie")
        var changes: [CGDirectDisplayID] = []
        var placements: [CGRect] = []
        var blocked: CheckedContinuation<Void, Never>?
        let router = DisplayRouter(initial: 1) { id in
            changes.append(id)
            if id == 2 { await withCheckedContinuation { blocked = $0 } }
        } apply: { _, circle in
            placements.append(circle)
        } failure: { _ in fatalError("unexpected failure") }
        let start = CGRect(x: 80, y: 50, width: 160, height: 160)
        router.move(to: 1, display: main, circle: start)
        check(changes.isEmpty && placements == [start], "ordinary dragging does not restart the stream")
        router.move(to: 2, display: left, circle: start)
        for _ in 0..<50 where blocked == nil { try await Task.sleep(for: .milliseconds(5)) }
        check(blocked != nil, "switch to second display")
        router.move(to: 1, display: main, circle: start)
        router.move(to: 3, display: upper, circle: topCircle)
        blocked?.resume()
        for _ in 0..<50 where placements.last != topCircle { try await Task.sleep(for: .milliseconds(5)) }
        check(changes == [2,3] && placements.last == topCircle, "fast drags keep the final monitor and position")
        var reported = false
        let failing = DisplayRouter(initial: 1, change: { _ in throw Failure("lost display") },
                                    apply: { _, _ in fatalError("wrong display") }, failure: { _ in reported = true })
        failing.move(to: 2, display: left, circle: start)
        for _ in 0..<50 where !reported { try await Task.sleep(for: .milliseconds(5)) }
        check(reported, "failed display switch reports interruption instead of recording the wrong screen")
    }
}

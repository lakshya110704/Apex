import Foundation

/// Where an interval session is after so many seconds: each round is a hard effort, then an easy one.
struct IntervalClock: Equatable {
    var rounds: Int
    var hardSeconds: Int
    var easySeconds: Int

    enum Phase: Equatable {
        case hard, easy, finished
    }

    struct State: Equatable {
        /// 1-based.
        var round: Int
        var phase: Phase
        var secondsLeft: Int
        /// Hard efforts finished.
        var completed: Int
    }

    var totalSeconds: Int { rounds * (hardSeconds + easySeconds) }

    func state(after elapsed: TimeInterval) -> State {
        let length = hardSeconds + easySeconds
        let seconds = max(Int(elapsed), 0)
        guard length > 0, seconds < totalSeconds else {
            return State(round: rounds, phase: .finished, secondsLeft: 0, completed: rounds)
        }
        let done = seconds / length
        let into = seconds % length
        if into < hardSeconds {
            return State(round: done + 1, phase: .hard, secondsLeft: hardSeconds - into, completed: done)
        }
        return State(round: done + 1, phase: .easy, secondsLeft: length - into, completed: done + 1)
    }
}

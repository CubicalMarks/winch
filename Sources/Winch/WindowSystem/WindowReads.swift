import Dispatch
import Synchronization

package func readApps<Input: Sendable, Output: Sendable>(
    _ inputs: [Input], read: @Sendable (Input) -> Output
) -> [Output] {
    if inputs.count < 2 { return inputs.map(read) }
    let next = Mutex(0)
    let results = Mutex([Output?](repeating: nil, count: inputs.count))
    // Claim requests in input order and preserve that order regardless of completion time.
    DispatchQueue.concurrentPerform(iterations: min(4, inputs.count)) { _ in
        while true {
            let index = next.withLock { index in
                defer { index += 1 }
                return index
            }
            guard inputs.indices.contains(index) else { return }
            let result = read(inputs[index])
            results.withLock { $0[index] = result }
        }
    }
    return results.withLock { $0.compactMap { $0 } }
}

// Start a WindowServer or Accessibility read while the main thread does
// independent AppKit work. No main-thread callbacks are needed to finish it.
package final class WindowRead<Value: Sendable>: Sendable {
    private let group = DispatchGroup()
    private let result = Mutex<Value?>(nil)

    package init(_ read: @escaping @Sendable () -> Value) {
        DispatchQueue.global(qos: .userInitiated).async(group: group) { [self] in
            let value = read()
            result.withLock { $0 = value }
        }
    }

    package func wait() -> Value {
        group.wait()
        return result.withLock { $0! }
    }
}

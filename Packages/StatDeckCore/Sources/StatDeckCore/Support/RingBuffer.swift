import Foundation

/// A fixed-capacity FIFO. Appending past capacity overwrites the oldest element, so memory
/// use is bounded regardless of how long the app runs.
public struct RingBuffer<Element: Sendable>: Sendable, Sequence {
    private var storage: [Element?]
    private var head = 0        // index of the oldest element
    public private(set) var count = 0
    public let capacity: Int

    public init(capacity: Int) {
        precondition(capacity > 0, "RingBuffer capacity must be positive")
        self.capacity = capacity
        self.storage = Array(repeating: nil, count: capacity)
    }

    public var isEmpty: Bool { count == 0 }
    public var isFull: Bool { count == capacity }

    public mutating func append(_ element: Element) {
        if count < capacity {
            storage[(head + count) % capacity] = element
            count += 1
        } else {
            storage[head] = element
            head = (head + 1) % capacity
        }
    }

    public mutating func removeAll() {
        storage = Array(repeating: nil, count: capacity)
        head = 0
        count = 0
    }

    public var last: Element? {
        guard count > 0 else { return nil }
        return storage[(head + count - 1) % capacity]
    }

    public var first: Element? {
        guard count > 0 else { return nil }
        return storage[head]
    }

    public subscript(index: Int) -> Element {
        precondition(index >= 0 && index < count, "RingBuffer index out of range")
        return storage[(head + index) % capacity]!
    }

    public func makeIterator() -> AnyIterator<Element> {
        var index = 0
        return AnyIterator {
            guard index < self.count else { return nil }
            defer { index += 1 }
            return self[index]
        }
    }

    public var elements: [Element] { Array(self) }
}

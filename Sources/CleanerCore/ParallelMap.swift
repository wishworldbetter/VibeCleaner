import Foundation

/// 保序的并发 map。用来把大量彼此独立的 git 子进程和目录遍历摊到多核上——
/// 这类活儿单个都不重,但串起来就是几十秒。请在后台线程调用(内部阻塞)。
enum ParallelMap {
    private static let depthKey = "vibecleaner.parallelMap.depth"

    static func run<Input, Output>(_ items: [Input], _ transform: (Input) -> Output) -> [Output] {
        // 嵌套调用(并发遍历 worktree,里面又并发遍历子目录)退化为串行:
        // 外层已经把核占满了,再铺一层只会超额订阅线程。
        let nested = Thread.current.threadDictionary[depthKey] as? Bool ?? false
        guard items.count > 1, !nested else { return items.map(transform) }

        let lock = NSLock()
        var slots = [Output?](repeating: nil, count: items.count)
        DispatchQueue.concurrentPerform(iterations: items.count) { index in
            let dictionary = Thread.current.threadDictionary
            let outer = dictionary[depthKey]
            dictionary[depthKey] = true
            let value = transform(items[index])
            dictionary[depthKey] = outer
            lock.lock()
            slots[index] = value
            lock.unlock()
        }
        return slots.compactMap { $0 }
    }
}

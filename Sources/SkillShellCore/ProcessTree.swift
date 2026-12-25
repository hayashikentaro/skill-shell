import Darwin

/// 動かした道具が、さらに動かしたものまで、まとめて止める。
enum ProcessTree {
    static func terminate(_ pid: pid_t) {
        guard pid > 1 else { return }
        for one in descendants(of: pid) + [pid] { kill(one, SIGTERM) }
    }

    private static func descendants(of pid: pid_t) -> [pid_t] {
        var buffer = [pid_t](repeating: 0, count: 512)
        let count = proc_listchildpids(pid, &buffer, Int32(buffer.count * MemoryLayout<pid_t>.size))
        guard count > 0 else { return [] }
        return buffer.prefix(Int(count)).filter { $0 > 1 }.flatMap { descendants(of: $0) + [$0] }
    }
}

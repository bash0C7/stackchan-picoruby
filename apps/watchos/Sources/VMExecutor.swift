import Foundation

final class VMExecutor {
    static let shared = VMExecutor()

    private var vmThread: VMThread?
    private var timer: DispatchSourceTimer?
    private var pump: DispatchSourceTimer?
    private var pending: [Int: (method: String, arg: String, onResult: (String) -> Void)] = [:]
    private var nextId = 1

    private init() {}

    func start(bootSource: String, onResult: @escaping (String) -> Void) {
        guard vmThread == nil else { return }
        let t = VMThread(bootSource: bootSource, executor: self, onReady: onResult)
        t.stackSize = 4 * 1024 * 1024
        vmThread = t
        t.start()
    }

    private func invoke(_ vm: UnsafeMutableRawPointer, _ method: String, _ arg: String) -> String {
        let out = method.withCString { m in
            arg.withCString { a in vm_call(vm, m, a) }
        }
        let result = out.map { String(cString: $0) } ?? ""
        if let out = out { free(out) }
        return result
    }

    func call(_ method: String, _ arg: String, onResult: @escaping (String) -> Void) {
        guard let thread = vmThread else {
            DispatchQueue.main.async { onResult("(VM not ready)") }
            return
        }
        thread.enqueue {
            guard let vm = thread.vm else {
                DispatchQueue.main.async { onResult("(VM not ready)") }
                return
            }
            let id = self.nextId
            self.nextId += 1
            self.pending[id] = (method, arg, onResult)
            let out = self.invoke(vm, "later", "\(id) \(method) \(arg)")
            if !out.isEmpty { NSLog("[WatchStackchan] later ->\n%@", out) }
        }
    }

    func callNow(_ method: String, _ arg: String, onResult: @escaping (String) -> Void) {
        guard let thread = vmThread else {
            DispatchQueue.main.async { onResult("(VM not ready)") }
            return
        }
        thread.enqueue {
            let result = thread.vm.map { self.invoke($0, method, arg) } ?? "(VM not ready)"
            NSLog("[WatchStackchan] %@(%@) ->\n%@", method, arg, result)
            DispatchQueue.main.async { onResult(result) }
        }
    }

    private func collect(_ vm: UnsafeMutableRawPointer) {
        let out = invoke(vm, "results", "")
        if out.isEmpty { return }
        var id: Int?
        var lines: [String] = []
        func finish() {
            guard let id, let entry = pending.removeValue(forKey: id) else { return }
            let result = lines.joined(separator: "\n")
            NSLog("[WatchStackchan] %@(%@) ->\n%@", entry.method, entry.arg, result)
            DispatchQueue.main.async { entry.onResult(result) }
        }
        for line in out.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("="), let n = Int(line.dropFirst()) {
                finish()
                id = n
                lines = []
            } else {
                lines.append(String(line))
            }
        }
        finish()
    }

    func runBatch(_ spec: String) {
        let lines = spec.split(separator: ";")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard let thread = vmThread else {
            print("[batch] (VM not ready)")
            fflush(stdout)
            finishBatch()
            return
        }
        if lines.isEmpty { thread.enqueue { self.finishBatch() } }
        for (i, line) in lines.enumerated() {
            let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
            let method = parts[0]
            let arg = parts.count > 1 ? parts[1] : ""
            let last = i == lines.count - 1
            thread.enqueue {
                let result = thread.vm.map { self.invoke($0, method, arg) } ?? "(VM not ready)"
                NSLog("[WatchStackchan] %@(%@) ->\n%@", method, arg, result)
                for out in result.split(separator: "\n", omittingEmptySubsequences: true) {
                    print("[batch] \(out)")
                }
                fflush(stdout)
                if last { self.finishBatch() }
            }
        }
    }

    private func finishBatch() {
        print("[batch] end")
        fflush(stdout)
        exit(0)
    }

    fileprivate func startTick() {
        guard let thread = vmThread else { return }
        let t = DispatchSource.makeTimerSource(queue: thread.workQueue)
        t.schedule(deadline: .now() + 1.0, repeating: 1.0)
        t.setEventHandler {
            guard let vm = thread.vm else { return }
            let result = self.invoke(vm, "tick", "")
            if !result.isEmpty { NSLog("[WatchStackchan] tick ->\n%@", result) }
        }
        t.resume()
        self.timer = t
        let p = DispatchSource.makeTimerSource(queue: thread.workQueue)
        p.schedule(deadline: .now(), repeating: .milliseconds(10))
        p.setEventHandler {
            guard let vm = thread.vm else { return }
            vm_pump(vm)
            if !self.pending.isEmpty { self.collect(vm) }
        }
        p.resume()
        self.pump = p
    }
}

final class VMThread: Thread {
    var vm: UnsafeMutableRawPointer?
    let workQueue: DispatchQueue

    private let bootSource: String
    private weak var executor: VMExecutor?
    private let onReady: (String) -> Void

    init(bootSource: String, executor: VMExecutor, onReady: @escaping (String) -> Void) {
        self.bootSource = bootSource
        self.executor = executor
        self.onReady = onReady
        self.workQueue = DispatchQueue(label: "com.bash0c7.watchstackchan.vm")
        super.init()
    }

    func enqueue(_ work: @escaping () -> Void) {
        workQueue.async(execute: work)
    }

    override func main() {
        NSLog("[WatchStackchan] VMThread starting (stack: 4MB)")
        guard let handle = bootSource.withCString({ vm_open($0) }) else {
            NSLog("[WatchStackchan] vm_open returned NULL (app.rb failed to load)")
            DispatchQueue.main.async { self.onReady("(VM failed to start)") }
            return
        }
        workQueue.sync { self.vm = handle }
        NSLog("[WatchStackchan] VM opened")
        DispatchQueue.main.async { self.onReady("VM ready") }
        executor?.startTick()
        RunLoop.current.run()
    }
}

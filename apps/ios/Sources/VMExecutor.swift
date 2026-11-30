import Foundation

final class VMExecutor {
    static let shared = VMExecutor()

    private let queue = DispatchQueue(label: "com.bash0c7.stackchan.vm")
    private var vm: UnsafeMutableRawPointer?
    private var timer: DispatchSourceTimer?
    private var pump: DispatchSourceTimer?
    private var pending: [Int: (method: String, arg: String, onResult: (String) -> Void)] = [:]
    private var nextId = 1

    private init() {}

    func start(bootSource: String, onResult: @escaping (String) -> Void) {
        queue.async {
            guard self.vm == nil else { return }
            guard let handle = bootSource.withCString({ vm_open($0) }) else {
                NSLog("[Stackchan] vm_open returned NULL (app.rb failed to load)")
                onResult("(VM failed to start — app.rb did not load)")
                return
            }
            self.vm = handle
            NSLog("[Stackchan] VM opened")
            onResult("VM ready. Tap Connect to scan for Stack-chan.")
            self.startTick()
        }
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
        queue.async {
            guard let vm = self.vm else {
                DispatchQueue.main.async { onResult("(VM not ready)") }
                return
            }
            let id = self.nextId
            self.nextId += 1
            self.pending[id] = (method, arg, onResult)
            let out = self.invoke(vm, "later", "\(id) \(method) \(arg)")
            if !out.isEmpty { NSLog("[Stackchan] later ->\n%@", out) }
        }
    }

    func callNow(_ method: String, _ arg: String, onResult: @escaping (String) -> Void) {
        queue.async {
            let result = self.vm.map { self.invoke($0, method, arg) } ?? "(VM not ready)"
            NSLog("[Stackchan] %@(%@) ->\n%@", method, arg, result)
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
            NSLog("[Stackchan] %@(%@) ->\n%@", entry.method, entry.arg, result)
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
        if lines.isEmpty { queue.async { self.finishBatch() } }
        for (i, line) in lines.enumerated() {
            let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
            let method = parts[0]
            let arg = parts.count > 1 ? parts[1] : ""
            let last = i == lines.count - 1
            queue.async {
                let result = self.vm.map { self.invoke($0, method, arg) } ?? "(VM not ready)"
                NSLog("[Stackchan] %@(%@) ->\n%@", method, arg, result)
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

    private func startTick() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1.0, repeating: 1.0)
        t.setEventHandler { [weak self] in
            guard let self = self, let vm = self.vm else { return }
            let result = self.invoke(vm, "tick", "")
            if !result.isEmpty { NSLog("[Stackchan] tick ->\n%@", result) }
        }
        t.resume()
        self.timer = t
        let p = DispatchSource.makeTimerSource(queue: queue)
        p.schedule(deadline: .now(), repeating: .milliseconds(10))
        p.setEventHandler { [weak self] in
            guard let self = self, let vm = self.vm else { return }
            vm_pump(vm)
            if !self.pending.isEmpty { self.collect(vm) }
        }
        p.resume()
        self.pump = p
    }
}

import SwiftUI

struct AppAction: Identifiable {
    let name: String
    let label: String
    var id: String { name }

    static func parse(_ listing: String) -> [AppAction] {
        listing.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
            guard parts.count == 2, parts[0] != "connect", !parts[0].hasPrefix("auto_"), !parts[0].hasPrefix("react_") else { return nil }
            return AppAction(name: parts[0], label: parts[1])
        }
    }
}

struct ContentView: View {
    @State private var output: String = "Starting VM…"
    @State private var connected: Bool = false
    @State private var busy: Bool = false
    @State private var connectFailed: Bool = false
    @State private var text: String = "ぼくスタックチャン、かわいいよ"
    @State private var speaking: Bool = false
    @State private var actions: [AppAction] = []
    @State private var mode: String?
    @State private var modeTask: Task<Void, Never>?
    @State private var speech: Task<Void, Never>?
    @State private var inFlight: Set<String> = []
    @State private var talking = 0
    @AppStorage(SpeechSynth.gainKey) private var voiceGain = SpeechSynth.defaultGain

    private var running: Bool { mode != nil }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if mode == "react" {
                        group("Camera") { CameraPanel() }
                    }
                    if running {
                        group("Output") { outputView }
                    }

                    group("Text") {
                        VStack(spacing: 8) {
                            TextField("Subtitle / Speak", text: $text)
                                .textFieldStyle(.roundedBorder)
                            Button("Speak") { speak() }
                                .buttonStyle(.glass)
                                .disabled(speaking || talking > 0 || !inFlight.isEmpty || running || text.isEmpty)
                            HStack {
                                Text("Voice gain \(voiceGain, specifier: "%.3f")")
                                    .font(.caption)
                                Slider(value: $voiceGain, in: 0...1, step: 0.005)
                            }
                        }
                    }

                    group("Actions") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96))], alignment: .leading, spacing: 8) {
                            ForEach(actions) { action in
                                Button(action.label) { send(action.name, text) }
                                    .buttonStyle(.glass)
                                    .disabled(running || inFlight.contains(action.name))
                            }
                        }
                    }

                    if !running {
                        group("Output") { outputView }
                    }
                }
                .padding()
            }
            .navigationTitle("Stack-chan")
            .navigationSubtitle(statusText)
            .toolbar {
                ToolbarItem(placement: .bottomBar) {
                    Button(connected ? "Connected" : "Connect") {
                        connect()
                    }
                    .buttonStyle(.glassProminent)
                    .tint(statusColor)
                    .disabled(busy)
                }
                ToolbarItem(placement: .bottomBar) { modeButton("auto", "Auto") }
                ToolbarItem(placement: .bottomBar) { modeButton("react", "React") }
            }
        }
        .onAppear { boot() }
    }

    private func modeButton(_ name: String, _ label: String) -> some View {
        Button(mode == name ? "\(label) ON" : label) {
            toggle(name)
        }
        .buttonStyle(.glass)
        .tint(mode == name ? .orange : .accentColor)
        .disabled(running && mode != name)
    }

    private var outputView: some View {
        Text(output.isEmpty ? "—" : output)
            .font(.system(.caption, design: .monospaced))
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
            .padding()
            .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 20))
    }

    @ViewBuilder
    private func group<Content: View>(_ title: String,
                                      @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline).bold()
            content()
        }
    }

    private func boot() {
        guard let url = Bundle.main.url(forResource: "app", withExtension: "rb"),
              let src = try? String(contentsOf: url, encoding: .utf8) else {
            output = "(could not read bundled app.rb)"
            return
        }
        VMExecutor.shared.start(bootSource: src) { result in
            DispatchQueue.main.async {
                self.output = result
                VMExecutor.shared.callNow("actions", "list") { listing in
                    self.actions = AppAction.parse(listing)
                }
                if let batch = UserDefaults.standard.string(forKey: "StackchanBatch") {
                    VMExecutor.shared.runBatch(batch)
                }
                if let steps = UserDefaults.standard.string(forKey: "StackchanPress") {
                    Task { await self.press(steps) }
                }
            }
        }
    }

    private var statusText: String {
        if busy { return "scanning…" }
        if connected { return "connected" }
        if connectFailed { return "connect failed — see Output" }
        return "not connected"
    }

    private var statusColor: Color {
        if connected { return .green }
        if connectFailed && !busy { return .red }
        return .accentColor
    }

    private func connect() {
        busy = true
        connectFailed = false
        output = "Scanning for Stack-chan…"
        VMExecutor.shared.call("connect", "") { result in
            self.output = result.isEmpty ? "(no output)" : result
            self.connected = result.contains("Connected; dRuby pair bound")
            self.connectFailed = !self.connected
            self.busy = false
        }
    }

    private func press(_ steps: String) async {
        try? FileManager.default.removeItem(at: pressLog)
        for step in steps.split(separator: ";") {
            let parts = step.split(separator: " ", maxSplits: 1).map(String.init)
            let arg = parts.count > 1 ? parts[1] : ""
            record("press \(step)")
            switch parts[0] {
            case "connect":
                connect()
                while busy { try? await Task.sleep(for: .milliseconds(100)) }
            case "wait":
                try? await Task.sleep(for: .seconds(Double(arg) ?? 0))
            case "speak":
                text = arg
                speak()
            default:
                text = arg
                send(parts[0], arg)
            }
        }
        record("press end")
    }

    private var pressLog: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("press.log")
    }

    private func record(_ line: String) {
        guard UserDefaults.standard.string(forKey: "StackchanPress") != nil else { return }
        let data = Data(String(format: "%.3f %@\n", Date().timeIntervalSince1970, line).utf8)
        if let handle = try? FileHandle(forWritingTo: pressLog) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: pressLog)
        }
    }

    private func send(_ method: String, _ arg: String) {
        inFlight.insert(method)
        record("call \(method) \(arg)")
        VMExecutor.shared.call(method, arg) { result in
            self.record("done \(method) \(result.split(separator: "\n").joined(separator: " | "))")
            self.output = result.isEmpty ? "(no output)" : result
            let job = self.queueSpeech(result)
            Task {
                await job?.value
                _ = self.inFlight.remove(method)
            }
        }
    }

    @discardableResult
    private func queueSpeech(_ result: String) -> Task<Void, Never>? {
        guard result.split(separator: "\n").contains(where: { $0.hasPrefix("speak=") }) else { return nil }
        let previous = speech
        talking += 1
        let job = Task {
            await previous?.value
            await speakLines(result)
            talking -= 1
        }
        speech = job
        return job
    }

    private func callVM(_ method: String, _ arg: String) async -> String {
        record("call \(method) \(method == "speak_audio" ? "bytes=\(arg.prefix { $0 != " " }.count / 2)" : arg)")
        let result = await withCheckedContinuation { continuation in
            VMExecutor.shared.call(method, arg) { continuation.resume(returning: $0) }
        }
        record("done \(method) \(result.split(separator: "\n").joined(separator: " | "))")
        return result
    }

    private func synthesize(_ text: String) async -> String? {
        await withCheckedContinuation { continuation in
            SpeechSynth.shared.synthesize(text: text) { continuation.resume(returning: $0) }
        }
    }

    private func speakLines(_ result: String) async {
        for line in result.split(separator: "\n") where line.hasPrefix("speak=") {
            let spoken = String(line.dropFirst("speak=".count))
            if spoken.isEmpty { continue }
            guard let hex = await synthesize(spoken) else {
                output += "\nspeech synthesis failed"
                continue
            }
            _ = await callVM("speak_audio", "\(hex) \(spoken)")
        }
    }

    private func toggle(_ name: String) {
        if mode == name {
            modeTask?.cancel()
            return
        }
        guard mode == nil else { return }
        mode = name
        UIApplication.shared.isIdleTimerDisabled = true
        modeTask = Task { await loop(name) }
    }

    private func loop(_ name: String) async {
        output = await callVM("\(name)_start", "")
        while !Task.isCancelled {
            let result = await callVM("\(name)_step", "")
            output = result.isEmpty ? "(no output)" : result
            queueSpeech(result)
            let failed = result.split(separator: "\n").contains { $0.hasPrefix("busy:") || $0.hasPrefix("error:") }
            try? await Task.sleep(for: .seconds(failed ? 3 : 1.5))
        }
        output = await callVM("\(name)_stop", "")
        UIApplication.shared.isIdleTimerDisabled = false
        mode = nil
    }

    private func speak() {
        speaking = true
        output = "Speaking…"
        let job = queueSpeech("speak=\(text)")
        Task {
            await job?.value
            speaking = false
        }
    }
}

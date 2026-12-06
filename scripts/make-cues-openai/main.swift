import Foundation

// Renders every cue phrase to Shared/Cues/<key>.m4a with OpenAI text-to-speech, in an
// upbeat coach's voice. Run scripts/make-cues-openai.sh.
//
//   make-cues-openai.sh                 render phrases that have no clip yet
//   make-cues-openai.sh --all           re-render every clip
//   make-cues-openai.sh --samples DIR [voices...]
//                                       render a few lines in several voices into DIR
//   --style-file FILE                   speak with the instructions in FILE instead
//   --name NAME                         sample file name prefix (with --style-file)
//
// The API key comes from OPENAI_API_KEY or ~/.config/c25k/openai-key. Only the cue
// text is sent.

/// The voice and the way it speaks. Change these, then re-render with --all.
let model = "gpt-4o-mini-tts"
var voice = "nova"
var style = """
    You are Pip, a bouncy cartoon mascot: a round orange ball in a sweatband who loves \
    running. Bubbly, animated and full of sparkle, with lively ups and downs in your voice, \
    like a character in a kids' show, but still easy for an adult to listen to. \
    Instructions stay clear; celebrations are bursting with joy.
    """

let args = CommandLine.arguments
let outDir = URL(fileURLWithPath: args[1], isDirectory: true)
let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("c25k-cues-openai", isDirectory: true)
try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)

func apiKey() -> String {
    if let k = ProcessInfo.processInfo.environment["OPENAI_API_KEY"], !k.isEmpty { return k }
    let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/c25k/openai-key")
    if let k = try? String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), !k.isEmpty {
        return k
    }
    print("No API key: set OPENAI_API_KEY or put the key in ~/.config/c25k/openai-key")
    exit(1)
}
let key = apiKey()

if let i = args.firstIndex(of: "--style-file") {
    style = try! String(contentsOfFile: args[i + 1], encoding: .utf8)
}
let sampleName = args.firstIndex(of: "--name").map { args[$0 + 1] }

/// Speaks `text` and writes it as a 24 kHz mono AAC .m4a, like the other clips.
func render(_ text: String, voice: String, to m4a: URL) -> Bool {
    var req = URLRequest(url: URL(string: "https://api.openai.com/v1/audio/speech")!)
    req.httpMethod = "POST"
    req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.httpBody = try! JSONSerialization.data(withJSONObject: [
        "model": model, "voice": voice, "input": text, "instructions": style, "response_format": "wav",
    ])
    req.timeoutInterval = 60

    for attempt in 1...3 {
        let sem = DispatchSemaphore(value: 0)
        var result: (Data?, URLResponse?, Error?)
        URLSession.shared.dataTask(with: req) { result = ($0, $1, $2); sem.signal() }.resume()
        sem.wait()
        let status = (result.1 as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200, let wav = result.0 else {
            let body = result.0.flatMap { String(data: $0, encoding: .utf8) } ?? result.2?.localizedDescription ?? ""
            print("  attempt \(attempt) failed (\(status)): \(body.prefix(300))")
            if status == 401 || status == 400 || status == 404 { return false }
            Thread.sleep(forTimeInterval: Double(attempt) * 2)
            continue
        }
        let tmp = tmpDir.appendingPathComponent(UUID().uuidString + ".wav")
        try! wav.write(to: tmp)
        try? FileManager.default.removeItem(at: m4a)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
        p.arguments = ["-f", "m4af", "-d", "aac@24000", "-b", "32000", "-c", "1", tmp.path, m4a.path]
        try! p.run(); p.waitUntilExit()
        try? FileManager.default.removeItem(at: tmp)
        return p.terminationStatus == 0
    }
    return false
}

if let i = args.firstIndex(of: "--samples") {
    // A spread of plain instructions and Pip's lines, in each candidate voice.
    let lines = ["Start running for 90 seconds. Run 3 of 6.", "Walk for 2 minutes.",
                 "Boom. Another one done.", "One minute left. Finish strong!",
                 "Workout complete. That's week 2 done. I'm so proud of you!"]
    let dir = URL(fileURLWithPath: args[i + 1], isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let voices = args[(i + 2)...].prefix { !$0.hasPrefix("--") }
    for v in voices.isEmpty ? ["coral", "nova", "shimmer", "sage", "ash", "verse"] : Array(voices) {
        // One file per voice: the lines joined with pauses, to listen to in one go.
        let name = sampleName.map { "\(v)-\($0)" } ?? v
        let ok = render(lines.joined(separator: " ... "), voice: v, to: dir.appendingPathComponent("\(name).m4a"))
        print(ok ? "rendered \(v)" : "FAILED \(v)")
    }
    exit(0)
}

let all = CueClips.allPhrases
let redoAll = args.contains("--all")
let todo = all.sorted().filter { text in
    redoAll || !FileManager.default.fileExists(atPath: outDir.appendingPathComponent(CueClips.key(text) + ".m4a").path)
}
var failed: [String] = []
for (n, text) in todo.enumerated() {
    let m4a = outDir.appendingPathComponent(CueClips.key(text) + ".m4a")
    if render(text, voice: voice, to: m4a) { print("\(n + 1)/\(todo.count)  \(CueClips.key(text))") }
    else { failed.append(text); print("FAILED: \(text)") }
}
// Remove clips for phrases the app no longer says.
let keep = Set(all.map { CueClips.key($0) + ".m4a" })
for name in (try? FileManager.default.contentsOfDirectory(atPath: outDir.path)) ?? []
where name.hasSuffix(".m4a") && !keep.contains(name) {
    try? FileManager.default.removeItem(at: outDir.appendingPathComponent(name))
    print("removed", name)
}
if !failed.isEmpty { print("\(failed.count) phrases failed; run again to retry them."); exit(1) }

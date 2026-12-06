import AVFoundation

// Renders every cue phrase to Shared/Cues/<key>.m4a with the Mac's system voice
// (System Settings › Accessibility › Read & Speak › System voice). Run scripts/make-cues.sh.
//
// It uses the system voice setting rather than naming a voice because macOS only lets
// apps record the Siri voices that way.

let outDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("c25k-cues", isDirectory: true)
try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)

let all = CueClips.allPhrases
let redoAll = CommandLine.arguments.contains("--all")
let todo = all.sorted().filter { text in
    redoAll || !FileManager.default.fileExists(atPath: outDir.appendingPathComponent(CueClips.key(text) + ".m4a").path)
}

let synth = AVSpeechSynthesizer()
var index = 0
var file: AVAudioFile?
var lastAudio = Date()
var waiting = false
var gotAudio = false

func finishCurrent() {
    let text = todo[index - 1]
    let key = CueClips.key(text)
    let caf = tmpDir.appendingPathComponent(key + ".caf")
    file = nil   // closes the file
    guard gotAudio else { print("NO AUDIO:", text); return }
    let m4a = outDir.appendingPathComponent(key + ".m4a")
    try? FileManager.default.removeItem(at: m4a)
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
    p.arguments = ["-f", "m4af", "-d", "aac@24000", "-b", "32000", "-c", "1", caf.path, m4a.path]
    try! p.run(); p.waitUntilExit()
    print("\(index)/\(todo.count)  \(key)")
}

func next() {
    guard index < todo.count else {
        // Remove clips for phrases the app no longer says.
        let keep = Set(all.map { CueClips.key($0) + ".m4a" })
        for name in (try? FileManager.default.contentsOfDirectory(atPath: outDir.path)) ?? []
        where name.hasSuffix(".m4a") && !keep.contains(name) {
            try? FileManager.default.removeItem(at: outDir.appendingPathComponent(name))
            print("removed", name)
        }
        exit(0)
    }
    let text = todo[index]; index += 1
    let caf = tmpDir.appendingPathComponent(CueClips.key(text) + ".caf")
    let u = AVSpeechUtterance(string: text)
    u.prefersAssistiveTechnologySettings = true
    lastAudio = Date(); waiting = true; gotAudio = false
    synth.write(u) { buffer in
        guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else { return }
        DispatchQueue.main.async {
            if file == nil {
                file = try! AVAudioFile(forWriting: caf, settings: pcm.format.settings,
                                        commonFormat: pcm.format.commonFormat, interleaved: pcm.format.isInterleaved)
            }
            try? file!.write(from: pcm)
            lastAudio = Date(); gotAudio = true
        }
    }
}

// Some voices never send an end-of-utterance buffer, so a phrase is done once no
// audio has arrived for a second (the voice can take several seconds to start).
Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
    if waiting, Date().timeIntervalSince(lastAudio) > (gotAudio ? 1.0 : 15) {
        waiting = false
        synth.stopSpeaking(at: .immediate)
        finishCurrent()
        next()
    }
}
next()
RunLoop.main.run()

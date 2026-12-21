// Checks how the app runs save.py: progress lines arrive while it runs, the JSON answer at the end,
// and Cancel stops it with SIGTERM. Built and run by scripts/check-engine.sh, with a stand-in for
// save.py that prints like the real one, so nothing is downloaded.
import Foundation

let python = CommandLine.arguments[1], script = CommandLine.arguments[2]
let queue = DispatchQueue(label: "check")
var failures = 0
func check(_ ok: Bool, _ what: String) {
    print((ok ? "ok    " : "FAIL  ") + what)
    if !ok { failures += 1 }
}
func wait(_ seconds: TimeInterval, until done: () -> Bool) {
    let end = Date().addingTimeInterval(seconds)
    while !done() && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
}

// 1. Progress, then the answer.
var events: [String] = []
var answer: [String: Any]?
var finished = false
runScript(python: python, script: script, "progress", input: Data("https://example.com/x".utf8), timeout: 30,
          on: queue, progress: { event in
    switch event {
    case .percent(let value): events.append("\(value)")
    case .stage(let stage): events.append(stage)
    }
}) { answer = $0; finished = true }
wait(20) { finished }
check(events == ["0.0", "42.5", "100.0", "convert"], "progress lines arrive in order: \(events)")
check(answer?["ok"] as? Bool == true && answer?["account"] as? String == "@someone", "the JSON answer comes through")

// 2. Cancel while it runs: SIGTERM, and save.py answers that it stopped.
let job = EngineJob()
var cancelled: [String: Any]?
finished = false
var sawProgress = false
let started = Date()
runScript(python: python, script: script, "slow", input: Data(), timeout: 60, on: queue, job: job,
          progress: { _ in sawProgress = true }) { cancelled = $0; finished = true }
wait(10) { sawProgress }
job.cancel()
wait(10) { finished }
check(finished && Date().timeIntervalSince(started) < 8, "Cancel stops a running engine quickly")
check(cancelled?["reason"] as? String == "stopped", "the engine stopped cleanly after SIGTERM: \(String(describing: cancelled))")

// 3. Cancel before its turn: it never starts.
let blocker = EngineJob(), waiting = EngineJob()
var waited = false
runScript(python: python, script: script, "slow", input: Data(), timeout: 60, on: queue, job: blocker) { _ in }
runScript(python: python, script: script, "progress", input: Data(), timeout: 60, on: queue, job: waiting) { waited = $0 == nil }
waiting.cancel()
blocker.cancel()
wait(10) { waited }
check(waited, "a waiting download that was cancelled never runs")

exit(failures == 0 ? 0 : 1)

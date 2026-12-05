//
//  RefreshDiagnostics.swift
//  StickContainer integrated store
//
//  Breadcrumb log for install / refresh runs. The 9.4.1 device
//  report was "the app just exits during App ID / profile
//  preparation" with no error UI — a crash leaves nothing to
//  show. Each run appends a BEGIN marker, one line per
//  sub-step (synchronously, before the step runs), and an END
//  marker on completion. If the process dies mid-run, the
//  next launch finds BEGIN without END and surfaces the last
//  step reached, so a crash report names the exact call that
//  was in flight instead of a whole phase.
//

import Foundation

enum RefreshDiagnostics {
    private static var fileURL: URL {
        SharedAccountStorage.storeHome
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("RefreshDiagnostics.log")
    }

    private static let lock = NSLock()

    /// Starts a fresh breadcrumb log for one run.
    static func begin(_ operation: String) {
        lock.lock()
        defer { lock.unlock() }
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? "BEGIN \(operation)\n".write(to: fileURL, atomically: true, encoding: .utf8)
    }

    /// Records that `step` is about to run. Written
    /// synchronously so the line survives a crash inside the
    /// step itself.
    static func step(_ step: String) {
        lock.lock()
        defer { lock.unlock() }
        append("STEP \(step)\n")
    }

    /// Marks the run finished (success or handled error) and
    /// clears the log: only an unhandled termination leaves a
    /// BEGIN without END behind.
    static func end() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// If the previous run terminated without finishing,
    /// returns the last step it reached and clears the log so
    /// the notice is shown once.
    static func consumeInterruptedStep() -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let contents = try? String(contentsOf: fileURL, encoding: .utf8),
              contents.hasPrefix("BEGIN") else {
            return nil
        }
        try? FileManager.default.removeItem(at: fileURL)
        let lastStep = contents
            .split(separator: "\n")
            .last(where: { $0.hasPrefix("STEP ") })
            .map { String($0.dropFirst("STEP ".count)) }
        return lastStep ?? "開始直後"
    }

    private static func append(_ text: String) {
        guard let data = text.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
            try? handle.synchronize()
        } else {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

/// Launch breadcrumbs (9.4.9). The StickStore launch crash
/// ("開いた瞬間") left no trace: RefreshDiagnostics only
/// covers install/refresh runs. This log brackets the launch
/// sequence instead — begin() in InstallCoordinator.init,
/// step() at each launch phase, end() once the App-level
/// launch task (inbox + certificate ensure) completes. If a
/// launch dies mid-sequence, the next launch finds BEGIN
/// without END and names the last step reached.
enum LaunchDiagnostics {
    private static var fileURL: URL {
        SharedAccountStorage.storeHome
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("LaunchDiagnostics.log")
    }

    private static let lock = NSLock()
    private static let interruptedKey = "interruptedLaunchStep"

    /// Starts a fresh launch log. If the previous launch left
    /// BEGIN without END, its last step is stashed for
    /// consumeInterruptedStep() before the log is reset.
    static func begin() {
        lock.lock()
        defer { lock.unlock() }
        if let contents = try? String(contentsOf: fileURL, encoding: .utf8) {
            let lines = contents.split(separator: "\n").map(String.init)
            if let beginIndex = lines.lastIndex(where: { $0.hasPrefix("BEGIN") }),
               !lines[beginIndex...].contains(where: { $0.hasPrefix("END") }) {
                let lastStep = lines[beginIndex...]
                    .last(where: { $0.hasPrefix("STEP ") })
                    .map { String($0.dropFirst("STEP ".count)) } ?? "開始直後"
                UserDefaults.standard.set(lastStep, forKey: interruptedKey)
            }
        }
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? "BEGIN launch\n".write(to: fileURL, atomically: true, encoding: .utf8)
    }

    static func step(_ step: String) {
        lock.lock()
        defer { lock.unlock() }
        append("STEP \(step)\n")
    }

    static func end() {
        lock.lock()
        defer { lock.unlock() }
        append("END launch\n")
    }

    /// Returns (and clears) the step the previous launch died
    /// in, if any.
    static func consumeInterruptedStep() -> String? {
        let step = UserDefaults.standard.string(forKey: interruptedKey)
        if step != nil {
            UserDefaults.standard.removeObject(forKey: interruptedKey)
        }
        return step
    }

    private static func append(_ text: String) {
        guard let data = text.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
            try? handle.synchronize()
        } else {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

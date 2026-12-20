import Foundation

struct ShellResult {
    let code: Int32
    let output: String
    let timedOut: Bool

    var succeeded: Bool { code == 0 && !timedOut }

    var summary: String {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return succeeded ? "完成" : "退出码 \(code)" }
        return String(trimmed.suffix(400))
    }
}

private final class DataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = Data()

    func set(_ data: Data) {
        lock.lock()
        storage = data
        lock.unlock()
    }

    var value: Data {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

enum ShellRunner {
    static func run(
        _ executable: String,
        _ arguments: [String] = [],
        timeout: TimeInterval = 30,
        environment: [String: String]? = nil
    ) -> ShellResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        if let environment {
            process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        }

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        do {
            try process.run()
        } catch {
            return ShellResult(code: -1, output: error.localizedDescription, timedOut: false)
        }

        let box = DataBox()
        let semaphore = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            box.set((try? pipe.fileHandleForReading.readToEnd()) ?? Data())
            semaphore.signal()
        }

        var timedOut = false
        if semaphore.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            process.terminate()
            _ = semaphore.wait(timeout: .now() + 2)
        }
        process.waitUntilExit()

        return ShellResult(
            code: process.terminationStatus,
            output: String(data: box.value, encoding: .utf8) ?? "",
            timedOut: timedOut
        )
    }

    /// 通过系统授权弹窗以管理员身份执行命令（只触发一次密码/指纹确认）。
    static func runAdmin(
        _ executable: String,
        _ arguments: [String] = [],
        timeout: TimeInterval = 120
    ) -> ShellResult {
        let command = ([executable] + arguments)
            .map(shellQuote)
            .joined(separator: " ")
        return runAppleScript(shellCommand: command, timeout: timeout)
    }

    static func runAdminShell(_ script: String, timeout: TimeInterval = 120) -> ShellResult {
        runAdmin("/bin/sh", ["-c", script], timeout: timeout)
    }

    private static func runAppleScript(shellCommand: String, timeout: TimeInterval) -> ShellResult {
        let source = "do shell script \"\(appleScriptEscape(shellCommand))\" with administrator privileges"

        func execute() -> ShellResult {
            var error: NSDictionary?
            guard let script = NSAppleScript(source: source) else {
                return ShellResult(code: -1, output: "无法创建授权脚本", timedOut: false)
            }
            let output = script.executeAndReturnError(&error)
            if let error {
                let message = (error[NSAppleScript.errorMessage] as? String) ?? "管理员授权被取消或执行失败"
                let code = (error[NSAppleScript.errorNumber] as? Int32) ?? -1
                return ShellResult(code: code, output: message, timedOut: false)
            }
            return ShellResult(code: 0, output: output.stringValue ?? "", timedOut: false)
        }

        if Thread.isMainThread {
            return execute()
        }
        var result = ShellResult(code: -1, output: "授权执行失败", timedOut: false)
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.main.async {
            result = execute()
            group.leave()
        }
        _ = group.wait(timeout: .now() + timeout)
        return result
    }

    static func findExecutable(_ name: String) -> String? {
        let candidates = [
            "/usr/bin/\(name)",
            "/bin/\(name)",
            "/usr/sbin/\(name)",
            "/sbin/\(name)",
            "/usr/local/bin/\(name)",
            "/opt/homebrew/bin/\(name)"
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func appleScriptEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
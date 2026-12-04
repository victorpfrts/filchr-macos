import Foundation

/// `Filchr statusline [--chain "<comando original>"]`
/// O Claude Code envia o uso do limite da conta (rate_limits) ao statusline, e só a ele.
/// Este comando grava esse uso para o notch e repassa a mesma entrada ao statusline original,
/// então quem já tem um statusline (ex.: Orca) não perde nada.
enum StatuslineCommand {
    static func run(args: [String]) -> Never {
        let raw = FileHandle.standardInput.readDataToEndOfFile()

        if HookCommand.appAlive(),
           let o = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
           let limits = o["rate_limits"] as? [String: Any],
           let five = limits["five_hour"] as? [String: Any],
           let pct = five["used_percentage"] as? Double {
            var usage: [String: Any] = ["type": "usage", "five": pct / 100]
            if let r = five["resets_at"] as? Double { usage["fiveResets"] = r }
            if let seven = limits["seven_day"] as? [String: Any], let p = seven["used_percentage"] as? Double {
                usage["seven"] = p / 100
                if let r = seven["resets_at"] as? Double { usage["sevenResets"] = r }
            }
            HookCommand.emit(usage, status: nil)
        }

        if let i = args.firstIndex(of: "--chain"), i + 1 < args.count {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", args[i + 1]]
            let inPipe = Pipe(), outPipe = Pipe()
            p.standardInput = inPipe
            p.standardOutput = outPipe
            if (try? p.run()) != nil {
                inPipe.fileHandleForWriting.write(raw)
                try? inPipe.fileHandleForWriting.close()
                FileHandle.standardOutput.write(outPipe.fileHandleForReading.readDataToEndOfFile())
                p.waitUntilExit()
            }
        }
        exit(0)
    }
}

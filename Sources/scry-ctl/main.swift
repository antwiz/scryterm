// Drives a running Scry: list its panes, split one, type into one,
// read what one shows. For scripts and coding agents.
//
//   scry-ctl split right -- npm test
//   scry-ctl read --pane 4 --lines 20
//
// Inside a pane it talks to the app that pane belongs to, and "this pane" is
// the default target; outside one, to the most recently started Scry.

import Foundation
import TTYControl

let usage = """
    usage: scry-ctl <command> [options]

      list [--json]                       every pane: id, window, tab, mood, program,
                                          worktree, directory; --json adds the checkout, the
                                          branch, and files another agent has changed too
      split [right|down] [--pane ID] [--cwd DIR] [-- COMMAND…]
                                          open a pane beside ID (default: this one) and
                                          run COMMAND in its shell; prints the new pane's id.
                                          One quoted argument is a whole command line:
                                          -- 'npm i && npm run dev'
      tab [--pane ID] [--cwd DIR] [-- COMMAND…]
                                          the same, in a new tab of ID's window
      send --pane ID [--enter] TEXT…      type TEXT into pane ID; --enter presses Return after
      read [--pane ID] [--lines N | --all]
                                          what pane ID shows: its last N lines (default: a
                                          screenful), or all of its scrollback
      ci [--pane ID]                      the branch's CI for ID's repository, as JSON:
                                          state, commit, each pipeline and job
      ports [--pane ID]                   what ID's programs serve, as JSON: each port,
                                          a dev server's URL, open connections
      containers                          the container engine's containers, as JSON
      companion [--count N | --last] [--failed] [--json]
                                          the commands the user ran in this tab's companion
                                          pane, newest last, with their exit codes and output
                                          (default: the last 5). Secrets are blanked, and some
                                          commands are withheld whole.
      wrote FILE…                         tell Scry this pane's agent has just written FILE,
                                          for an agent's edit hook to call
      focus --pane ID                     bring pane ID forward
      close --pane ID                     close pane ID, without asking
      id                                  this pane's id

    Inside a Scry pane, ID defaults to the pane the command runs in.
    """

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("scry-ctl: \(message)\n".utf8))
    exit(code)
}

let environment = ProcessInfo.processInfo.environment
let here = environment[ControlSocket.paneVariable].flatMap { $0.isEmpty ? nil : $0 }
var arguments = Array(CommandLine.arguments.dropFirst())
guard let word = arguments.first else { fail(usage, code: 2) }
arguments.removeFirst()

if word == "help" || word == "--help" || word == "-h" {
    print(usage)
    exit(0)
}
if word == "id" {
    guard let here else { fail("not running in a Scry pane") }
    print(here)
    exit(0)
}
guard let command = ControlRequest.Command(rawValue: word) else {
    fail("unknown command '\(word)'\n\n\(usage)", code: 2)
}

var request = ControlRequest(command, pane: here)
var json = false
var enter = false
var paneGiven = false
var rest: [String] = []
var trailing: [String]?

while let argument = arguments.first {
    arguments.removeFirst()
    func value() -> String {
        guard let next = arguments.first else { fail("\(argument) needs a value", code: 2) }
        arguments.removeFirst()
        return next
    }
    switch argument {
    case "--":
        trailing = arguments
        arguments = []
    case "--pane":
        request.pane = value()
        paneGiven = true
    case "--cwd": request.directory = value()
    case "--lines":
        guard let lines = Int(value()), lines > 0 else { fail("--lines needs a positive number", code: 2) }
        request.lines = lines
    case "--all": request.all = true
    case "--count":
        guard let count = Int(value()), count > 0 else { fail("--count needs a positive number", code: 2) }
        request.count = count
    case "--last": request.count = 1
    case "--failed": request.failed = true
    case "--json": json = true
    case "--enter": enter = true
    default:
        if argument.hasPrefix("--") { fail("unknown option \(argument)", code: 2) }
        rest.append(argument)
    }
}

/// A command line typed into a shell. One argument is a command line
/// already, as in `ssh host 'make; make test'`, and is typed as given: an
/// agent writes `-- 'npm i && npm run dev'` and means the `&&`. Several
/// are words, each quoted unless it is plain, so `-- grep "a b" file`
/// keeps its argument whole.
func shellLine(_ words: [String]) -> String {
    if words.count == 1 { return words[0] }
    return words.map { word in
        let plain = word.allSatisfy { $0.isLetter || $0.isNumber || "-_./=:,+@%".contains($0) }
        return plain && !word.isEmpty ? word : "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }.joined(separator: " ")
}

switch command {
case .split:
    request.direction = rest.first ?? "right"
    guard ["right", "down"].contains(request.direction!) else { fail("split right or down", code: 2) }
    request.run = trailing.map(shellLine)
case .tab:
    request.run = trailing.map(shellLine)
case .send:
    // Typing into the pane you are in is almost never meant: name it.
    guard paneGiven else { fail("send needs --pane", code: 2) }
    let text = (rest + (trailing ?? [])).joined(separator: " ")
    request.text = enter ? text + "\r" : text
case .focus, .close:
    guard paneGiven else { fail("\(word) needs --pane", code: 2) }
case .wrote:
    let files = rest + (trailing ?? [])
    guard !files.isEmpty else { fail("wrote needs a file", code: 2) }
    let folder = FileManager.default.currentDirectoryPath
    request.paths = files.map { $0.hasPrefix("/") ? $0 : (folder as NSString).appendingPathComponent($0) }
case .list, .read, .ci, .ports, .containers, .companion:
    break
}

guard let socket = ControlSocket.find() else { fail("no running Scry found") }
let response: ControlResponse
do {
    response = try ControlSocket.send(request, to: socket)
} catch {
    fail("\(error)")
}
guard response.ok else { fail(response.error ?? "failed") }

switch command {
case .list:
    let panes = response.panes ?? []
    if json {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        print(String(decoding: (try? encoder.encode(panes)) ?? Data(), as: UTF8.self))
    } else {
        print("ID\tWINDOW\tTAB\tMOOD\tPROGRAM\tWORKTREE\tDIRECTORY")
        for pane in panes {
            let marker = pane.focused && pane.visible ? "*" : ""
            print(
                "\(pane.id)\(marker)\t\(pane.window)\t\(pane.tab)\t\(pane.mood)\t\(pane.program ?? "-")\t\(pane.worktree ?? "-")\t\(pane.directory ?? "-")"
            )
        }
    }
case .split, .tab:
    print(response.pane ?? "")
case .read, .ci, .ports, .containers:
    print(response.text ?? "", terminator: (response.text ?? "").hasSuffix("\n") ? "" : "\n")
case .send, .focus, .close, .wrote:
    break
case .companion:
    let commands = response.commands ?? []
    if json {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        print(String(decoding: (try? encoder.encode(commands)) ?? Data(), as: UTF8.self))
        break
    }
    if commands.isEmpty { print("no commands yet") }
    for (index, command) in commands.enumerated() {
        if index > 0 { print("") }
        var facts: [String] = []
        if command.finished == nil {
            facts.append("running")
        } else if let code = command.exitCode {
            facts.append("exit \(code)")
        }
        if let directory = command.directory { facts.append(directory) }
        let line = command.command.isEmpty ? "(private)" : command.command
        print("$ \(line)" + (facts.isEmpty ? "" : "    [\(facts.joined(separator: ", "))]"))
        if let reason = command.withheld {
            print("  withheld: \(reason)")
        } else if let output = command.output {
            if command.truncated == true { print("  …") }
            if !output.isEmpty { print(output) }
        } else {
            print("  (output no longer on screen)")
        }
    }
}

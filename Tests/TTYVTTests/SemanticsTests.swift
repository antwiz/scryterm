import Foundation
import TTYVT
import Testing

/// Collects each cell's semantic role across the first row.
private func roles(_ state: RenderState, row targetRow: Int) throws -> [RenderState.Cell.SemanticRole] {
    var found: [RenderState.Cell.SemanticRole] = []
    try state.forEachRow { row in
        guard row.viewportY == targetRow else { return }
        try row.forEachCell { cell in
            found.append(cell.semantics().role)
        }
    }
    return found
}

@Test func semanticRolesComeFromOSC133() throws {
    let terminal = try Terminal(columns: 20, rows: 4)
    let state = try RenderState()

    // OSC 133: A starts a prompt, B ends it and begins user input,
    // C begins command output.
    terminal.write("\u{1b}]133;A\u{7}")
    terminal.write("$ ")
    terminal.write("\u{1b}]133;B\u{7}")
    terminal.write("ls")
    terminal.write("\u{1b}]133;C\u{7}")
    terminal.write("\r\nfile.txt")

    try state.update(from: terminal)

    let firstRow = try roles(state, row: 0)
    #expect(firstRow.count > 3)
    // "$ " is the prompt, "ls" is input.
    #expect(firstRow[0] == .prompt, "the prompt marker should mark prompt cells")
    #expect(firstRow[2] == .input, "after OSC 133;B the cells are user input")

    let secondRow = try roles(state, row: 1)
    #expect(secondRow.first == .output, "after OSC 133;C the cells are output")
}

@Test func cellsAreOutputWithoutShellIntegration() throws {
    // Without OSC 133 everything reads as output, which is why a theme that
    // styles `output` looks wrong on a shell with no integration installed.
    let terminal = try Terminal(columns: 20, rows: 3)
    let state = try RenderState()
    terminal.write("plain text")
    try state.update(from: terminal)

    #expect(try roles(state, row: 0).allSatisfy { $0 == .output })
}

@Test func hyperlinksAreDetected() throws {
    let terminal = try Terminal(columns: 40, rows: 3)
    let state = try RenderState()

    // OSC 8: a hyperlink wrapping "click".
    terminal.write("\u{1b}]8;;https://example.com\u{1b}\\click\u{1b}]8;;\u{1b}\\ plain")
    try state.update(from: terminal)

    var linked: [Bool] = []
    try state.forEachRow { row in
        guard row.viewportY == 0 else { return }
        try row.forEachCell { cell in linked.append(cell.semantics().hyperlink) }
    }
    #expect(linked.prefix(5).allSatisfy { $0 }, "the linked run should be marked")
    #expect(linked[6] == false, "text outside the link should not be")
}

@Test func titlesComeFromOSC0And2() throws {
    let terminal = try Terminal(columns: 20, rows: 3)
    #expect(terminal.title == nil)

    // OSC 2 sets the window title; OSC 0 sets both icon and window title.
    terminal.write("\u{1b}]2;build — ~/projects\u{7}")
    #expect(terminal.title == "build — ~/projects")

    terminal.write("\u{1b}]0;vim\u{7}")
    #expect(terminal.title == "vim")
}

@Test func theWorkingDirectoryComesFromOSC7() throws {
    let terminal = try Terminal(columns: 20, rows: 3)
    #expect(terminal.workingDirectory == nil)

    terminal.write("\u{1b}]7;file://localhost/Users/me/projects\u{7}")
    let pwd = try #require(terminal.workingDirectory)
    #expect(pwd == "file://localhost/Users/me/projects")
}

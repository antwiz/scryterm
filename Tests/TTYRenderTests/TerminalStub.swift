import TTYVT

/// A small terminal with fixed content, for renderer tests that need a
/// populated render state but no process.
struct TTYVTTerminalStub {
    let terminal: Terminal
    let state: RenderState

    init(columns: Int = 20, rows: Int = 4, content: String = "pixels") throws {
        terminal = try Terminal(columns: columns, rows: rows)
        terminal.write(content)
        state = try RenderState()
        try state.update(from: terminal)
    }
}

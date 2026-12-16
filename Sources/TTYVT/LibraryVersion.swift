internal import GhosttyVt

/// The libghostty-vt linked into this binary, such as "1.0.2": the library's
/// own answer, not the headers'.
public var libghosttyVersion: String { String(cString: ghostty_version()) }

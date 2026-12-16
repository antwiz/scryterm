internal import GhosttyVt

// How every call into libghostty-vt is made. Each call's result goes through
// one of three doors, chosen by what its header says can go wrong:
//
// - `check`: a failure the caller can act on -- an allocation, a value the
//   program sent that the library refused. It throws `VTError`.
// - `hasValue`: a read whose one expected failure is `GHOSTTY_NO_VALUE`,
//   which means absent, not failed. It answers whether there is a value.
// - `expect`: a call that fails only on a programming error -- a null handle,
//   a value of the wrong type for its option, an option the pinned library
//   does not know. Debug builds stop there; release goes on, since a setter
//   or a getter on the frame path has no one to tell.
//
// No result is discarded with `_ =`: which door it takes is the decision.

/// Throws unless `result` is `GHOSTTY_SUCCESS`.
func check(_ result: GhosttyResult) throws {
    guard result != GHOSTTY_SUCCESS else { return }
    throw VTError(result)
}

/// Like ``check(_:)``, but treats `GHOSTTY_NO_VALUE` as an absent value.
/// Returns `false` when the value is absent.
func checkOptional(_ result: GhosttyResult) throws -> Bool {
    if result == GHOSTTY_SUCCESS { return true }
    if result == GHOSTTY_NO_VALUE { return false }
    throw VTError(result)
}

/// Whether a read found a value. `GHOSTTY_NO_VALUE` is an answer; anything
/// else but success is a misuse, stopped in debug and read as absent in
/// release. Free in a release build, so it suits a per-cell read.
@inline(__always)
func hasValue(_ result: GhosttyResult, file: StaticString = #fileID, line: UInt = #line) -> Bool {
    assert(
        result == GHOSTTY_SUCCESS || result == GHOSTTY_NO_VALUE,
        "libghostty-vt refused a read: \(VTError(result))", file: file, line: line)
    return result == GHOSTTY_SUCCESS
}

/// For a call that fails only on a programming error. See the top of this
/// file.
@inline(__always)
func expect(_ result: GhosttyResult, file: StaticString = #fileID, line: UInt = #line) {
    assert(result == GHOSTTY_SUCCESS, "libghostty-vt refused a call: \(VTError(result))", file: file, line: line)
}

/// libghostty-vt's sized-struct ABI: every such struct carries its own
/// `sizeof` so the library can tell which struct version the caller was
/// compiled against. The C header sets it with the `GHOSTTY_INIT_SIZED` macro,
/// and macros do not survive into Swift, so each call site sets `.size` on a
/// zero-initialized value instead. Imported C structs get a zeroing `init()`
/// from Swift for free, so `.zeroed` below is just that plus the size field.
///
/// Every sized struct the wrapper passes is declared here, and only made
/// through `.zeroed`: one built with `init()` reaches the library with a size
/// of zero, which it reads as a struct from no version at all.
protocol SizedStruct {
    init()
    var size: Int { get set }
}

extension SizedStruct {
    /// A zeroed value with `size` set, ready to pass to a `get` call.
    static var zeroed: Self {
        var value = Self()
        value.size = MemoryLayout<Self>.size
        return value
    }
}

extension GhosttyRenderStateCursor: SizedStruct {}
extension GhosttyRenderStateColors: SizedStruct {}
extension GhosttyRenderStateRowSelection: SizedStruct {}
extension GhosttyTerminalMemoryUsage: SizedStruct {}
extension GhosttyTerminalSelectWordOptions: SizedStruct {}
extension GhosttyTerminalSelectLineOptions: SizedStruct {}
extension GhosttyMouseEncoderSize: SizedStruct {}

extension String {
    /// Copies a borrowed `GhosttyString`. The library's strings are only
    /// valid until its next call, so nothing keeps one.
    init(copying value: GhosttyString) {
        guard let pointer = value.ptr, value.len > 0 else {
            self = ""
            return
        }
        self = String(decoding: UnsafeRawBufferPointer(start: pointer, count: value.len), as: UTF8.self)
    }
}

/// Calls `body` with a buffer of `capacity` bytes, and once more with the
/// size the library asked for if that was too small: the encoders' and
/// formatters' contract, which reports `GHOSTTY_OUT_OF_SPACE` with the size
/// it needs in the length it writes. Nil for any other failure.
func encodeGrowing(
    capacity: Int, _ body: (UnsafeMutableBufferPointer<UInt8>, inout Int) -> GhosttyResult
) -> [UInt8]? {
    var buffer = [UInt8](repeating: 0, count: capacity)
    var length = 0
    var result = buffer.withUnsafeMutableBufferPointer { body($0, &length) }
    if result == GHOSTTY_OUT_OF_SPACE, length > buffer.count {
        buffer = [UInt8](repeating: 0, count: length)
        result = buffer.withUnsafeMutableBufferPointer { body($0, &length) }
    }
    guard result == GHOSTTY_SUCCESS else { return nil }
    return Array(buffer.prefix(length))
}

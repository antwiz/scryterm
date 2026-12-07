import GhosttyVt

/// A failure reported by libghostty-vt.
///
/// `GHOSTTY_NO_VALUE` is deliberately absent: it means "this optional has no
/// value", not "something went wrong", so the wrapper maps it to `nil` at each
/// call site rather than throwing.
public enum VTError: Error, Equatable, Sendable {
    case outOfMemory
    case invalidValue
    case outOfSpace(required: Int)
    case ioError
    case limitExceeded
    case rejected
    /// The library does not know the option or data key it was asked for:
    /// headers newer than the library, or a key of the wrong kind.
    case unsupported
    case unknown(Int32)

    init(_ result: GhosttyResult, required: Int = 0) {
        switch result {
        case GHOSTTY_OUT_OF_MEMORY: self = .outOfMemory
        case GHOSTTY_INVALID_VALUE: self = .invalidValue
        case GHOSTTY_OUT_OF_SPACE: self = .outOfSpace(required: required)
        case GHOSTTY_IO_ERROR: self = .ioError
        case GHOSTTY_LIMIT_EXCEEDED: self = .limitExceeded
        case GHOSTTY_REJECTED: self = .rejected
        case GHOSTTY_UNSUPPORTED: self = .unsupported
        default: self = .unknown(result.rawValue)
        }
    }
}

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

/// libghostty-vt's sized-struct ABI: every such struct carries its own
/// `sizeof` so the library can tell which struct version the caller was
/// compiled against. The C header sets it with the `GHOSTTY_INIT_SIZED` macro,
/// and macros do not survive into Swift, so each call site sets `.size` on a
/// zero-initialized value instead. Imported C structs get a zeroing `init()`
/// from Swift for free, so `.zeroed` below is just that plus the size field.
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

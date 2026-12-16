internal import GhosttyVt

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

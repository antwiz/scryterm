import Foundation
import Metal

/// The instance data of one frame, for as long as the GPU reads it.
///
/// Unchecked because it has one owner at a time: the renderer while it
/// fills them, then the command buffer, then the pool.
final class FrameBuffers: @unchecked Sendable {
    var backgrounds: MTLBuffer?
    var text: MTLBuffer?
    var particles: MTLBuffer?
}

/// Buffers no frame is using, for the next one to fill.
///
/// A frame is committed and not waited for, so the next can be built while
/// the GPU still reads this one; written into the same buffer, the frame on
/// its way to the screen would show part of each. There is nothing to wait
/// on here: a layer hands out only a few drawables at a time, and that is
/// what bounds the frames in flight.
final class FrameBufferPool: @unchecked Sendable {
    /// Enough for one frame on the GPU and one being built. A pane at rest
    /// has drawn one at a time and holds one.
    static let idleLimit = 2

    private let lock = NSLock()
    private var idle: [FrameBuffers] = []

    func take() -> FrameBuffers {
        lock.withLock { idle.popLast() } ?? FrameBuffers()
    }

    /// Called from the command buffer's completion, on Metal's own thread.
    func giveBack(_ buffers: FrameBuffers) {
        lock.withLock {
            if idle.count < Self.idleLimit { idle.append(buffers) }
        }
    }
}

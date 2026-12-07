import AppKit
import GhosttyVt
import TTYVT

/// Turns AppKit mouse events into the bytes a program expects.
///
/// Same shape as ``KeyEncoder`` and for the same reason: what a click produces
/// depends on which tracking mode a program enabled -- X10, normal, button
/// event, any-event -- and on whether it asked for SGR or the legacy encoding.
/// The terminal knows; a table here would not.
public final class MouseEncoder {
    private let encoder: GhosttyMouseEncoder
    private let event: GhosttyMouseEvent

    public init() throws {
        var encoder: GhosttyMouseEncoder?
        guard ghostty_mouse_encoder_new(nil, &encoder) == GHOSTTY_SUCCESS,
            let encoder
        else { throw EncoderError.allocationFailed }
        self.encoder = encoder

        var event: GhosttyMouseEvent?
        guard ghostty_mouse_event_new(nil, &event) == GHOSTTY_SUCCESS, let event else {
            ghostty_mouse_encoder_free(encoder)
            throw EncoderError.allocationFailed
        }
        self.event = event

        // Motion within one cell says nothing new to a program, which reads
        // it as another event to redraw for.
        var track = true
        _ = ghostty_mouse_encoder_set(encoder, GHOSTTY_MOUSE_ENCODER_OPT_TRACK_LAST_CELL, &track)
    }

    deinit {
        ghostty_mouse_event_free(event)
        ghostty_mouse_encoder_free(encoder)
    }

    public enum EncoderError: Error {
        case allocationFailed
    }

    public enum Action: Sendable {
        case press
        case release
        case motion

        var cValue: GhosttyMouseAction {
            switch self {
            case .press: return GHOSTTY_MOUSE_ACTION_PRESS
            case .release: return GHOSTTY_MOUSE_ACTION_RELEASE
            case .motion: return GHOSTTY_MOUSE_ACTION_MOTION
            }
        }
    }

    public enum Button: Sendable {
        case left
        case middle
        case right
        /// Wheel movement is reported as buttons four and five, which is how
        /// scrolling has been encoded since xterm.
        case scrollUp
        case scrollDown

        var cValue: GhosttyMouseButton {
            switch self {
            case .left: return GHOSTTY_MOUSE_BUTTON_LEFT
            case .middle: return GHOSTTY_MOUSE_BUTTON_MIDDLE
            case .right: return GHOSTTY_MOUSE_BUTTON_RIGHT
            case .scrollUp: return GHOSTTY_MOUSE_BUTTON_FOUR
            case .scrollDown: return GHOSTTY_MOUSE_BUTTON_FIVE
            }
        }
    }

    /// Syncs with the terminal's tracking modes. Call with the lock held,
    /// before each encode.
    ///
    /// This carries the tracking mode and output format only. The encoder is
    /// explicit that it does not touch size, which has to be supplied
    /// separately by ``setSurfaceGeometry(screenWidth:screenHeight:cellWidth:cellHeight:padding:)``
    /// -- and without it every encode silently returns nothing, because the
    /// pixel-to-cell conversion divides by a zero cell size.
    public func sync(with terminal: Terminal) {
        _ = ghostty_mouse_encoder_set_from_terminal(encoder, terminal.handle)
    }

    /// Tells the encoder the geometry it converts positions against.
    ///
    /// Everything here is in the same pixel space the caller reports positions
    /// in, including the padding: the encoder subtracts it, so positions stay
    /// raw surface coordinates rather than grid-relative ones.
    public func setSurfaceGeometry(
        screenWidth: Int,
        screenHeight: Int,
        cellWidth: Int,
        cellHeight: Int,
        padding: Int
    ) {
        guard cellWidth > 0, cellHeight > 0 else { return }
        var size = GhosttyMouseEncoderSize()
        size.size = MemoryLayout<GhosttyMouseEncoderSize>.size
        size.screen_width = UInt32(max(0, screenWidth))
        size.screen_height = UInt32(max(0, screenHeight))
        size.cell_width = UInt32(cellWidth)
        size.cell_height = UInt32(cellHeight)
        size.padding_top = UInt32(max(0, padding))
        size.padding_bottom = UInt32(max(0, padding))
        size.padding_left = UInt32(max(0, padding))
        size.padding_right = UInt32(max(0, padding))
        _ = ghostty_mouse_encoder_set(encoder, GHOSTTY_MOUSE_ENCODER_OPT_SIZE, &size)
    }

    /// Resets the encoder's memory of which buttons are down.
    ///
    /// Needed when the terminal is reset or a drag is interrupted, or the
    /// encoder keeps reporting a button that was never released.
    public func reset() {
        _ = ghostty_mouse_encoder_reset(encoder)
    }

    /// Encodes one event, or returns nil when the current mode reports
    /// nothing for it -- motion without button tracking, for example.
    ///
    /// `position` is in raw surface pixels with the surface's top-left as the
    /// origin, matching the geometry given to
    /// ``setSurfaceGeometry(screenWidth:screenHeight:cellWidth:cellHeight:padding:)``.
    public func encode(
        action: Action,
        button: Button?,
        position: CGPoint,
        modifiers: NSEvent.ModifierFlags
    ) -> [UInt8]? {
        _ = ghostty_mouse_event_set_action(event, action.cValue)
        if let button {
            _ = ghostty_mouse_event_set_button(event, button.cValue)
        } else {
            _ = ghostty_mouse_event_clear_button(event)
        }
        _ = ghostty_mouse_event_set_mods(event, KeyEncoder.mods(from: modifiers))
        _ = ghostty_mouse_event_set_position(
            event,
            GhosttyMousePosition(x: Float(position.x), y: Float(position.y))
        )

        var buffer = [UInt8](repeating: 0, count: 64)
        var length = 0
        let result = buffer.withUnsafeMutableBufferPointer { pointer in
            ghostty_mouse_encoder_encode(
                encoder, event, pointer.baseAddress, pointer.count, &length
            )
        }
        guard result == GHOSTTY_SUCCESS, length > 0 else { return nil }
        return Array(buffer[0..<length])
    }
}

internal import GhosttyVt

/// Turns mouse events into the bytes a program expects.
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
        try check(ghostty_mouse_encoder_new(nil, &encoder))
        guard let encoder else { throw VTError.outOfMemory }
        var event: GhosttyMouseEvent?
        let result = ghostty_mouse_event_new(nil, &event)
        guard result == GHOSTTY_SUCCESS, let event else {
            ghostty_mouse_encoder_free(encoder)
            throw VTError(result == GHOSTTY_SUCCESS ? GHOSTTY_OUT_OF_MEMORY : result)
        }
        self.encoder = encoder
        self.event = event

        // Motion within one cell says nothing new to a program, which reads
        // it as another event to redraw for.
        var track = true
        expect(ghostty_mouse_encoder_set(encoder, GHOSTTY_MOUSE_ENCODER_OPT_TRACK_LAST_CELL, &track))
    }

    deinit {
        ghostty_mouse_event_free(event)
        ghostty_mouse_encoder_free(encoder)
    }

    public enum Action: Sendable {
        case press
        case release
        case motion

        var c: GhosttyMouseAction {
            switch self {
            case .press: GHOSTTY_MOUSE_ACTION_PRESS
            case .release: GHOSTTY_MOUSE_ACTION_RELEASE
            case .motion: GHOSTTY_MOUSE_ACTION_MOTION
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

        var c: GhosttyMouseButton {
            switch self {
            case .left: GHOSTTY_MOUSE_BUTTON_LEFT
            case .middle: GHOSTTY_MOUSE_BUTTON_MIDDLE
            case .right: GHOSTTY_MOUSE_BUTTON_RIGHT
            case .scrollUp: GHOSTTY_MOUSE_BUTTON_FOUR
            case .scrollDown: GHOSTTY_MOUSE_BUTTON_FIVE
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
        expect(ghostty_mouse_encoder_set_from_terminal(encoder, terminal.handle))
    }

    /// Tells the encoder the geometry it converts positions against.
    ///
    /// Everything here is in the same pixel space the caller reports positions
    /// in, including the padding: the encoder subtracts it, so positions stay
    /// raw surface coordinates rather than grid-relative ones.
    public func setSurfaceGeometry(
        screenWidth: Int, screenHeight: Int, cellWidth: Int, cellHeight: Int, padding: Int
    ) {
        guard cellWidth > 0, cellHeight > 0 else { return }
        var size = GhosttyMouseEncoderSize.zeroed
        size.screen_width = UInt32(clamping: screenWidth)
        size.screen_height = UInt32(clamping: screenHeight)
        size.cell_width = UInt32(clamping: cellWidth)
        size.cell_height = UInt32(clamping: cellHeight)
        size.padding_top = UInt32(clamping: padding)
        size.padding_bottom = UInt32(clamping: padding)
        size.padding_left = UInt32(clamping: padding)
        size.padding_right = UInt32(clamping: padding)
        expect(ghostty_mouse_encoder_set(encoder, GHOSTTY_MOUSE_ENCODER_OPT_SIZE, &size))
    }

    /// Resets the encoder's memory of which buttons are down.
    ///
    /// Needed when the terminal is reset or a drag is interrupted, or the
    /// encoder keeps reporting a button that was never released.
    public func reset() {
        expect(ghostty_mouse_encoder_reset(encoder))
    }

    /// Encodes one event, or returns nil when the current mode reports
    /// nothing for it -- motion without button tracking, for example.
    ///
    /// - Parameter position: raw surface pixels, origin at the surface's
    ///   top-left, in the space of the geometry given to
    ///   ``setSurfaceGeometry(screenWidth:screenHeight:cellWidth:cellHeight:padding:)``.
    public func encode(
        action: Action, button: Button?, position: (x: Double, y: Double), modifiers: KeyModifiers
    ) -> [UInt8]? {
        expect(ghostty_mouse_event_set_action(event, action.c))
        if let button {
            expect(ghostty_mouse_event_set_button(event, button.c))
        } else {
            expect(ghostty_mouse_event_clear_button(event))
        }
        expect(ghostty_mouse_event_set_mods(event, modifiers.rawValue))
        expect(
            ghostty_mouse_event_set_position(event, GhosttyMousePosition(x: Float(position.x), y: Float(position.y))))
        let bytes = encodeGrowing(capacity: 64) { out, written in
            ghostty_mouse_encoder_encode(encoder, event, out.baseAddress, out.count, &written)
        }
        return bytes?.isEmpty == false ? bytes : nil
    }
}

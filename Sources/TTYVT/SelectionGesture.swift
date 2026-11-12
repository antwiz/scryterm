import GhosttyVt

/// The click-and-drag state machine behind text selection.
///
/// Selection is more than "drag from A to B". A double click selects a word, a
/// triple click a line, a drag past the edge autoscrolls, and each of those
/// depends on click timing and distance. All of it lives in libghostty-vt,
/// which also owns the word-boundary rules -- so this feeds it events and
/// takes back selections rather than reimplementing any of it.
public final class SelectionGesture {
    /// Surface geometry the gesture resolves positions against.
    public struct Geometry: Sendable {
        public var columns: Int
        public var cellWidth: Int
        public var paddingLeft: Int
        public var screenHeight: Int

        public init(columns: Int, cellWidth: Int, paddingLeft: Int, screenHeight: Int) {
            self.columns = columns
            self.cellWidth = cellWidth
            self.paddingLeft = paddingLeft
            self.screenHeight = screenHeight
        }

        var cValue: GhosttySelectionGestureGeometry {
            var value = GhosttySelectionGestureGeometry()
            value.columns = UInt32(max(0, columns))
            value.cell_width = UInt32(max(0, cellWidth))
            value.padding_left = UInt32(max(0, paddingLeft))
            value.screen_height = UInt32(max(0, screenHeight))
            return value
        }
    }

    /// Longest gap between two presses that still counts as a repeat click,
    /// in nanoseconds.
    ///
    /// There is no default, and with none set no press ever counts as a
    /// second click -- so a double click never selects a word. The platform
    /// owns this value (on macOS, `NSEvent.doubleClickInterval`), which is why
    /// the library leaves it to the embedder.
    public var repeatInterval: UInt64 = 500_000_000

    /// How far the pointer may move between presses and still count as a
    /// repeat click, in pixels.
    public var repeatDistance: Double = 4

    private let gesture: GhosttySelectionGesture
    private let pressEvent: GhosttySelectionGestureEvent
    private let dragEvent: GhosttySelectionGestureEvent
    private let releaseEvent: GhosttySelectionGestureEvent

    public init() throws {
        var gesture: GhosttySelectionGesture?
        try check(ghostty_selection_gesture_new(nil, &gesture))
        guard let gesture else { throw VTError.outOfMemory }
        self.gesture = gesture

        func makeEvent(_ type: GhosttySelectionGestureEventType) throws -> GhosttySelectionGestureEvent {
            var event: GhosttySelectionGestureEvent?
            try check(ghostty_selection_gesture_event_new(nil, &event, type))
            guard let event else { throw VTError.outOfMemory }
            return event
        }

        // One reusable handle per event type, since the gesture is driven at
        // mouse-move rates.
        self.pressEvent = try makeEvent(GHOSTTY_SELECTION_GESTURE_EVENT_TYPE_PRESS)
        self.dragEvent = try makeEvent(GHOSTTY_SELECTION_GESTURE_EVENT_TYPE_DRAG)
        self.releaseEvent = try makeEvent(GHOSTTY_SELECTION_GESTURE_EVENT_TYPE_RELEASE)
    }

    deinit {
        ghostty_selection_gesture_event_free(releaseEvent)
        ghostty_selection_gesture_event_free(dragEvent)
        ghostty_selection_gesture_event_free(pressEvent)
        // Freeing needs the terminal, and there may no longer be one by the
        // time this runs. Passing nil frees the gesture's own memory, which
        // is all that is left to reclaim.
        ghostty_selection_gesture_free(gesture, nil)
    }

    public enum Phase: Sendable {
        case press
        case drag
        case release
    }

    /// Feeds one event and returns the selection it produced, if any.
    ///
    /// A press records an anchor and usually yields nothing; a drag yields the
    /// selection so far; a release never yields one. A second or third press
    /// in quick succession is what produces a word or line selection, which
    /// is why `time` matters.
    ///
    /// - Parameter position: surface pixels, origin at the surface's top-left.
    @discardableResult
    public func handle(
        _ phase: Phase,
        terminal: Terminal,
        column: Int,
        row: Int,
        position: (x: Double, y: Double),
        geometry: Geometry,
        time: UInt64
    ) throws -> GhosttySelection? {
        let event: GhosttySelectionGestureEvent
        switch phase {
        case .press: event = pressEvent
        case .drag: event = dragEvent
        case .release: event = releaseEvent
        }

        // Each event type accepts a different set of options, and setting one
        // it does not take is rejected outright: geometry belongs to drag
        // only, and a release carries neither a position nor geometry.
        var ref = try terminal.gridRef(column: column, row: row)
        try check(
            ghostty_selection_gesture_event_set(
                event, GHOSTTY_SELECTION_GESTURE_EVENT_OPT_REF, &ref
            ))

        if phase != .release {
            var surfacePosition = GhosttySurfacePosition(x: position.x, y: position.y)
            try check(
                ghostty_selection_gesture_event_set(
                    event, GHOSTTY_SELECTION_GESTURE_EVENT_OPT_POSITION, &surfacePosition
                ))
        }

        if phase == .drag {
            var cGeometry = geometry.cValue
            try check(
                ghostty_selection_gesture_event_set(
                    event, GHOSTTY_SELECTION_GESTURE_EVENT_OPT_GEOMETRY, &cGeometry
                ))
        }

        if phase == .press {
            // Without a timestamp a press is untimed, and only single-click
            // behaviour is available -- no double click, no triple click.
            var timestamp = time
            try check(
                ghostty_selection_gesture_event_set(
                    event, GHOSTTY_SELECTION_GESTURE_EVENT_OPT_TIME_NS, &timestamp
                ))

            var interval = repeatInterval
            try check(
                ghostty_selection_gesture_event_set(
                    event, GHOSTTY_SELECTION_GESTURE_EVENT_OPT_REPEAT_INTERVAL_NS, &interval
                ))

            var distance = repeatDistance
            try check(
                ghostty_selection_gesture_event_set(
                    event, GHOSTTY_SELECTION_GESTURE_EVENT_OPT_REPEAT_DISTANCE, &distance
                ))
        }

        var selection = GhosttySelection()
        selection.size = MemoryLayout<GhosttySelection>.size
        let status = ghostty_selection_gesture_event(
            gesture, terminal.handle, event, &selection
        )
        guard try checkOptional(status) else { return nil }
        return selection
    }

    /// How many clicks the current gesture is at: 1 for a plain click, 2 for a
    /// word selection, 3 for a line.
    public func clickCount(terminal: Terminal) -> Int {
        var value: UInt8 = 0
        guard
            ghostty_selection_gesture_get(
                gesture, terminal.handle,
                GHOSTTY_SELECTION_GESTURE_DATA_CLICK_COUNT, &value
            ) == GHOSTTY_SUCCESS
        else { return 0 }
        return Int(value)
    }

    /// Whether the pointer moved far enough since the press to count as a drag
    /// rather than a click.
    public func didDrag(terminal: Terminal) -> Bool {
        var value = false
        guard
            ghostty_selection_gesture_get(
                gesture, terminal.handle,
                GHOSTTY_SELECTION_GESTURE_DATA_DRAGGED, &value
            ) == GHOSTTY_SUCCESS
        else { return false }
        return value
    }

    /// Forgets the current gesture. Needed when the terminal is reset or a
    /// drag is interrupted, or the next click is treated as a continuation.
    public func reset(terminal: Terminal) {
        ghostty_selection_gesture_reset(gesture, terminal.handle)
    }
}

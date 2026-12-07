import GhosttyVt

extension Terminal {
    /// How much history to keep, in bytes of uncompressed grid: about a
    /// thousand lines a megabyte at 120 columns. An allowance, allocated as
    /// lines arrive, and pruned a page (about 400 KB) at a time.
    ///
    /// The library's own default is one page, which is a few hundred lines:
    /// right for an embedder that wants a screen, wrong for a terminal.
    public func setScrollbackLimit(bytes: Int) {
        var limit = max(0, bytes)
        _ = ghostty_terminal_set(handle, GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_BYTES, &limit)
    }

    /// A token that changes whenever there may be history to compress again.
    /// Only equality means anything.
    public var compressionActivity: UInt64 {
        var activity: UInt64 = 0
        _ = ghostty_terminal_compression_activity(handle, &activity)
        return activity
    }

    /// Compresses a bounded amount of history -- well under a millisecond --
    /// and says whether there is more to do. What is compressed is restored
    /// when read; only the memory it takes changes.
    public func compressScrollbackStep() -> Bool {
        var result = GHOSTTY_TERMINAL_COMPRESSION_RESULT_COMPLETE
        _ = ghostty_terminal_compress(handle, GHOSTTY_TERMINAL_COMPRESSION_MODE_INCREMENTAL, &result)
        return result == GHOSTTY_TERMINAL_COMPRESSION_RESULT_PENDING
    }

    /// What the screens and their history hold.
    public struct MemoryUsage: Sendable, Equatable {
        /// Physical memory, with compressed history at its compressed size.
        public var residentBytes: Int
        public var pages: Int
        public var compressedPages: Int
    }

    public var memoryUsage: MemoryUsage {
        var usage = GhosttyTerminalMemoryUsage.zeroed
        _ = ghostty_terminal_get(handle, GHOSTTY_TERMINAL_DATA_MEMORY_USAGE, &usage)
        return MemoryUsage(
            residentBytes: Int(usage.primary_resident_bytes + usage.alternate_resident_bytes),
            pages: Int(usage.primary_pages + usage.alternate_pages),
            compressedPages: Int(usage.primary_compressed_pages + usage.alternate_compressed_pages))
    }

    /// Rows in the scrollable area: history and the screen together.
    public var totalRows: Int {
        var bar = GhosttyTerminalScrollbar()
        _ = ghostty_terminal_get(handle, GHOSTTY_TERMINAL_DATA_SCROLLBAR, &bar)
        return Int(clamping: bar.total)
    }
}

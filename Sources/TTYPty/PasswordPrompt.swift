import Darwin

extension Pty {
    /// Whether the program in the foreground is reading a password, going by
    /// how it has set the tty. False once the tty is closed.
    public var isReadingPassword: Bool {
        withDescriptor { descriptor in
            var modes = termios()
            return tcgetattr(descriptor, &modes) == 0 && modes.readsPassword
        } ?? false
    }
}

extension PtyProcess {
    /// Whether whatever runs in this pty is reading a password.
    public var isReadingPassword: Bool { pty.isReadingPassword }
}

extension termios {
    /// A password is read with echo off and the tty still handing over whole
    /// lines: `read -s`, `getpass`, `ssh`, `sudo`. Every line editor and
    /// full-screen program has echo off too, but reads a key at a time.
    ///
    /// `sudo` set to show asterisks (`pwfeedback`) reads by the key as well.
    /// It turns off `IEXTEN` and leaves the translation of newlines alone,
    /// which no line editor does: zsh, readline and less keep `IEXTEN`, and
    /// libedit, which does not, sets `INLCR`.
    var readsPassword: Bool {
        func isSet(_ flags: tcflag_t, _ bit: Int32) -> Bool { flags & tcflag_t(bit) != 0 }
        guard !isSet(c_lflag, ECHO) else { return false }
        if isSet(c_lflag, ICANON) { return true }
        return isSet(c_lflag, ISIG) && !isSet(c_lflag, IEXTEN)
            && isSet(c_iflag, ICRNL) && !isSet(c_iflag, INLCR) && isSet(c_oflag, OPOST)
    }
}

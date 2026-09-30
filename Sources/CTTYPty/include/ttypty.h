/// Non-variadic wrappers for the pty ioctls.
///
/// `ioctl(2)` is declared variadic, and Swift cannot call C variadic
/// functions, so the window-size calls have to cross the language boundary
/// through a fixed-arity shim. Everything else a pty needs -- posix_openpt,
/// grantpt, unlockpt, ptsname, posix_spawn, tcsetattr -- is callable from
/// Swift directly and deliberately absent here.
#ifndef TTYPTY_H
#define TTYPTY_H

#include <stddef.h>
#include <sys/ioctl.h>
#include <termios.h>

/// Allocates a pty pair with its window size already set.
///
/// This wraps `openpty(3)`, which lives in <util.h> rather than anywhere the
/// Darwin module exposes, and which is the only way to establish the initial
/// window size: the window-size ioctls fail with ENOTTY on a master that has
/// no slave open yet, so the size cannot be set between allocating the pty and
/// handing it to a child.
///
/// `path` receives the slave device path and must have room for at least
/// PATH_MAX bytes.
///
/// Returns 0 on success, -1 with errno set on failure.
int ttypty_open(int *out_master,
                int *out_slave,
                char *path,
                size_t path_len,
                unsigned short rows,
                unsigned short cols,
                unsigned short width_px,
                unsigned short height_px);

/// Sets the tty window size. Writing it also delivers SIGWINCH to the
/// foreground process group, which is how programs learn to re-layout.
///
/// Pixel dimensions are what programs read for pixel-accurate drawing (sixel,
/// Kitty graphics, in-band size reports); pass the renderer's real cell
/// metrics multiplied out, not zeros.
///
/// Returns 0 on success, -1 with errno set on failure.
int ttypty_set_winsize(int fd,
                       unsigned short rows,
                       unsigned short cols,
                       unsigned short width_px,
                       unsigned short height_px);

/// Reads the tty window size into `out`. Returns 0 on success, -1 with errno
/// set on failure.
int ttypty_get_winsize(int fd, struct winsize *out);

#endif /* TTYPTY_H */

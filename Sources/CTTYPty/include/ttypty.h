/// What a pty needs that Swift cannot reach.
///
/// `ioctl(2)` is declared variadic, and Swift cannot call C variadic
/// functions, so the window-size calls cross the language boundary through a
/// fixed-arity shim. `fork(2)` is unavailable to Swift, and spawning a child
/// with a controlling terminal needs it (see `ttypty_spawn`). Everything else
/// -- grantpt, ptsname, posix_spawn's attributes, tcsetattr -- is callable
/// from Swift directly and deliberately absent here.
#ifndef TTYPTY_H
#define TTYPTY_H

#include <spawn.h>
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

/// Starts a program as a session leader whose controlling terminal is the
/// tty `tty_fd` refers to.
///
/// posix_spawn cannot do this on its own: XNU runs the file actions before
/// it applies POSIX_SPAWN_SETSID, so a child that opens the tty in a file
/// action is not yet a session leader and acquires nothing, and setsid then
/// leaves it with no terminal at all. So this forks, and the child calls
/// setsid() and TIOCSCTTY itself before handing over to `posix_spawnp` with
/// POSIX_SPAWN_SETEXEC -- an exec that still applies every attribute and
/// file action given. `attributes` must carry POSIX_SPAWN_SETEXEC and not
/// POSIX_SPAWN_SETSID. `tty_fd` may be close-on-exec, as it should be in the
/// parent; the child clears that on its own copy. Everything is built before the fork, because the
/// child of a multithreaded process may only make async-signal-safe calls.
///
/// Returns 0 with `*out_pid` set once the program is running, or an errno
/// value if it could not be started -- the child's own, if it failed there.
int ttypty_spawn(pid_t *out_pid,
                 const char *file,
                 const posix_spawn_file_actions_t *actions,
                 const posix_spawnattr_t *attributes,
                 char *const argv[],
                 char *const envp[],
                 int tty_fd);

#endif /* TTYPTY_H */

#include "include/ttypty.h"

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>
#include <util.h>

int ttypty_open(int *out_master,
                int *out_slave,
                char *path,
                size_t path_len,
                unsigned short rows,
                unsigned short cols,
                unsigned short width_px,
                unsigned short height_px) {
  struct winsize ws;
  ws.ws_row = rows;
  ws.ws_col = cols;
  ws.ws_xpixel = width_px;
  ws.ws_ypixel = height_px;

  // openpty writes the slave path into a caller buffer with no length bound,
  // so give it a local PATH_MAX buffer and range-check the copy out.
  char name[PATH_MAX];
  name[0] = '\0';
  if (openpty(out_master, out_slave, name, NULL, &ws) != 0) {
    return -1;
  }
  if (strlcpy(path, name, path_len) >= path_len) {
    return -1;
  }
  return 0;
}

int ttypty_set_winsize(int fd,
                       unsigned short rows,
                       unsigned short cols,
                       unsigned short width_px,
                       unsigned short height_px) {
  struct winsize ws;
  ws.ws_row = rows;
  ws.ws_col = cols;
  ws.ws_xpixel = width_px;
  ws.ws_ypixel = height_px;
  return ioctl(fd, TIOCSWINSZ, &ws);
}

int ttypty_get_winsize(int fd, struct winsize *out) {
  return ioctl(fd, TIOCGWINSZ, out);
}

int ttypty_spawn(pid_t *out_pid,
                 const char *file,
                 const posix_spawn_file_actions_t *actions,
                 const posix_spawnattr_t *attributes,
                 char *const argv[],
                 char *const envp[],
                 int tty_fd) {
  // The child reports a failure as its errno down this pipe. A successful
  // exec closes the write end (POSIX_SPAWN_CLOEXEC_DEFAULT, or the flag set
  // here), so the parent reads end-of-file and knows the program is running.
  int report[2];
  if (pipe(report) != 0) {
    return errno;
  }
  fcntl(report[0], F_SETFD, FD_CLOEXEC);
  fcntl(report[1], F_SETFD, FD_CLOEXEC);

  pid_t pid = fork();
  if (pid < 0) {
    int error = errno;
    close(report[0]);
    close(report[1]);
    return error;
  }

  if (pid == 0) {
    // Only async-signal-safe calls from here on: another thread of the
    // parent may have held a lock at the fork, and nothing will release it.
    int error = 0;
    // The tty is close-on-exec so that no other child inherits it, and an
    // exec closes such a descriptor before the file actions can dup it.
    // This child is the one meant to have it.
    if (setsid() < 0 || ioctl(tty_fd, TIOCSCTTY, 0) != 0 || fcntl(tty_fd, F_SETFD, 0) != 0) {
      error = errno;
    } else {
      // Returns only on failure, with the error rather than setting errno.
      error = posix_spawnp(NULL, file, actions, attributes, argv, envp);
    }
    while (write(report[1], &error, sizeof error) < 0 && errno == EINTR) {
    }
    _exit(127);
  }

  close(report[1]);
  int error = 0;
  ssize_t got;
  do {
    got = read(report[0], &error, sizeof error);
  } while (got < 0 && errno == EINTR);
  close(report[0]);

  if (got == (ssize_t)sizeof error) {
    // The child never became the program; reap it so it is not left a
    // zombie, since nobody else knows it existed.
    while (waitpid(pid, NULL, 0) < 0 && errno == EINTR) {
    }
    return error;
  }
  *out_pid = pid;
  return 0;
}

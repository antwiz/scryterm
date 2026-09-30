#include "include/ttypty.h"

#include <limits.h>
#include <string.h>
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

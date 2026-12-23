// misty-reseed: standard input goes into the kernel's random pool, and the
// kernel starts using it now rather than at its next timed reseed.
//
// A saved machine is a public file, random-number state included: without
// this, everybody who resumed it would start with the same "random" keys.
#include <fcntl.h>
#include <linux/random.h>
#include <sys/ioctl.h>
#include <unistd.h>

int main(void) {
  char buf[256];
  long n = 0, got;
  int fd = open("/dev/urandom", O_RDWR);
  if (fd < 0) return 1;
  while (n < (long)sizeof buf && (got = read(0, buf + n, sizeof buf - n)) > 0) n += got;
  if (n < 32 || write(fd, buf, n) != n) return 2;
  return ioctl(fd, RNDRESEEDCRNG) ? 3 : 0;
}

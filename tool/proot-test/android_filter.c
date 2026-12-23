// Runs a program under an approximation of the syscall filter Android puts on
// every app process (bionic's app seccomp policy): calls apps may not make
// raise SIGSYS instead of returning an error. PRoot has to cope with that on
// a phone, and nothing in an ordinary Linux container exercises it.
//   gcc -O2 -o android_filter android_filter.c -lseccomp
//   ./android_filter PROGRAM ARGS...
#include <seccomp.h>
#include <stdio.h>
#include <sys/prctl.h>
#include <unistd.h>

static const char *blocked[] = {
    // credentials and namespaces
    "setuid", "setgid", "setreuid", "setregid", "setresuid", "setresgid", "setfsuid", "setfsgid",
    "setgroups", "chroot", "mount", "umount2", "pivot_root", "setns", "sethostname",
    // System V IPC
    "shmget", "shmat", "shmctl", "shmdt", "semget", "semctl", "semop", "semtimedop",
    "msgget", "msgsnd", "msgrcv", "msgctl",
    // newer calls glibc tries first
    "clone3", "set_robust_list", "rseq", "openat2", "close_range", "faccessat2", "epoll_pwait2",
    // kernel facilities apps cannot reach
    "io_uring_setup", "io_uring_enter", "io_uring_register", "bpf", "keyctl", "add_key", "request_key",
    "name_to_handle_at", "open_by_handle_at", "fanotify_init", "fanotify_mark", "kcmp", "quotactl",
    "swapon", "swapoff", "reboot", "settimeofday", "clock_settime", "acct", "init_module",
    "finit_module", "delete_module", "landlock_create_ruleset", "mbind", "get_mempolicy", "set_mempolicy",
};

int main(int argc, char **argv) {
  if (argc < 2) return 2;
  prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0);
  scmp_filter_ctx ctx = seccomp_init(SCMP_ACT_ALLOW);
  int count = 0;
  for (unsigned i = 0; i < sizeof blocked / sizeof *blocked; i++) {
    int nr = seccomp_syscall_resolve_name(blocked[i]);
    if (nr >= 0 && seccomp_rule_add(ctx, SCMP_ACT_TRAP, nr, 0) == 0) count++;
  }
  if (seccomp_load(ctx) != 0) { perror("seccomp_load"); return 1; }
  fprintf(stderr, "[filter] %d syscalls blocked the Android way\n", count);
  execvp(argv[1], argv + 1);
  perror("exec");
  return 127;
}

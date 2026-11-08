// ramtop: fast RAM helper for the ram.widget bar widget.
//
//   ramtop mem    print "mem<TAB>percent<TAB>used_kb<TAB>total_kb"
//   ramtop list   print mem and clock lines, then one line per process of
//                 this user: "p<TAB>pid<TAB>cpu_ticks<TAB>rss_kb<TAB>protected<TAB>name"
//   ramtop kill   SIGKILL the process of this user with the largest RSS,
//                 skipping session-critical processes, then notify.
//
// Build: cc -O2 -o ~/.local/bin/ramtop ramtop.c

#define _GNU_SOURCE
#include <ctype.h>
#include <dirent.h>
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

// Killing one of these ends the session or the bar. Names are /proc comm
// values, which the kernel cuts to 15 characters.
static const char *PROTECTED[] = {
  "Hyprland", "quickshell", "Xwayland", "systemd", "uwsm", "dbus-daemon",
  "dbus-broker", "dbus-broker-lau", "pipewire", "pipewire-pulse", "wireplumber",
  "hypridle", "hyprlock", "gnome-keyring-d", "xdg-desktop-por", "polkit-gnome-au",
  "sddm", "sddm-helper", "login", "sshd", "ramtop", NULL
};

static int is_protected(const char *name) {
  for (int i = 0; PROTECTED[i]; i++)
    if (strcmp(name, PROTECTED[i]) == 0) return 1;
  return strncmp(name, "xdg-desktop-portal", 15) == 0 || strncmp(name, "uwsm", 4) == 0;
}

static ssize_t read_small(const char *path, char *buf, size_t size) {
  int fd = open(path, O_RDONLY | O_CLOEXEC);
  if (fd < 0) return -1;
  ssize_t n = read(fd, buf, size - 1);
  close(fd);
  if (n < 0) return -1;
  buf[n] = '\0';
  return n;
}

static int read_comm(const char *pid, char *out, size_t size) {
  char path[288];
  snprintf(path, sizeof path, "/proc/%s/comm", pid);
  ssize_t n = read_small(path, out, size);
  if (n <= 0) return -1;
  if (out[n - 1] == '\n') out[n - 1] = '\0';
  return 0;
}

static long rss_pages(const char *pid) {
  char path[288], buf[128];
  snprintf(path, sizeof path, "/proc/%s/statm", pid);
  if (read_small(path, buf, sizeof buf) <= 0) return 0;
  long size = 0, rss = 0;
  if (sscanf(buf, "%ld %ld", &size, &rss) != 2) return 0;
  return rss;
}

static int is_pid_name(const char *s) {
  if (!*s) return 0;
  for (; *s; s++) if (!isdigit((unsigned char)*s)) return 0;
  return 1;
}

static int owned_by_me(const char *pid, uid_t uid) {
  char path[288];
  struct stat st;
  snprintf(path, sizeof path, "/proc/%s", pid);
  return stat(path, &st) == 0 && st.st_uid == uid;
}

static int print_mem(void) {
  char buf[4096];
  if (read_small("/proc/meminfo", buf, sizeof buf) <= 0) return 1;
  long total = 0, avail = 0;
  char *p = strstr(buf, "MemTotal:");
  if (p) total = strtol(p + 9, NULL, 10);
  p = strstr(buf, "MemAvailable:");
  if (p) avail = strtol(p + 13, NULL, 10);
  if (total <= 0) return 1;
  long used = total - avail;
  printf("mem\t%.1f\t%ld\t%ld\n", used * 100.0 / total, used, total);
  return 0;
}

// The full program name: argv[0]'s base name when comm is a cut-off prefix
// of it ("Isolated Web Co" -> "Isolated Web Content"), else comm.
static void display_name(const char *pid, const char *comm, char *out, size_t size) {
  char path[288], buf[512];
  snprintf(path, sizeof path, "/proc/%s/cmdline", pid);
  snprintf(out, size, "%s", comm);
  if (strlen(comm) < 15 || read_small(path, buf, sizeof buf) <= 0) return;
  char *base = strrchr(buf, '/');
  base = base ? base + 1 : buf;
  if (strncmp(base, comm, strlen(comm)) == 0) snprintf(out, size, "%s", base);
}

static int print_list(void) {
  uid_t uid = getuid();
  long page_kb = sysconf(_SC_PAGESIZE) / 1024;
  if (print_mem() != 0) return 1;
  printf("clk\t%ld\t%ld\n", sysconf(_SC_CLK_TCK), sysconf(_SC_NPROCESSORS_ONLN));

  DIR *dir = opendir("/proc");
  if (!dir) return 1;
  struct dirent *ent;
  while ((ent = readdir(dir))) {
    if (!is_pid_name(ent->d_name) || !owned_by_me(ent->d_name, uid)) continue;
    long rss = rss_pages(ent->d_name);
    if (rss <= 0) continue;

    char path[288], stat[1024];
    snprintf(path, sizeof path, "/proc/%s/stat", ent->d_name);
    if (read_small(path, stat, sizeof stat) <= 0) continue;
    // Fields after the last ')' are safe to split: comm may hold spaces.
    char *rest = strrchr(stat, ')');
    if (!rest) continue;
    unsigned long utime = 0, stime = 0;
    // state ppid pgrp session tty tpgid flags minflt cminflt majflt cmajflt utime stime
    if (sscanf(rest + 2, "%*c %*d %*d %*d %*d %*d %*u %*u %*u %*u %*u %lu %lu", &utime, &stime) != 2) continue;

    char comm[64], name[512];
    if (read_comm(ent->d_name, comm, sizeof comm) != 0) continue;
    display_name(ent->d_name, comm, name, sizeof name);
    for (char *c = name; *c; c++) if (*c == '\t' || *c == '\n') *c = ' ';
    printf("p\t%s\t%lu\t%ld\t%d\t%s\n", ent->d_name, utime + stime, rss * page_kb,
           is_protected(comm), name);
  }
  closedir(dir);
  return 0;
}

static void notify(const char *title, const char *body) {
  char *argv[] = { "notify-send", "-u", "low", "-a", "RAM", "-i", "dialog-information",
                   (char *)title, (char *)body, NULL };
  pid_t child;
  if (posix_spawnp(&child, "notify-send", NULL, NULL, argv, environ) == 0)
    waitpid(child, NULL, 0);
}

static int kill_top(void) {
  uid_t uid = getuid();
  pid_t self = getpid(), parent = getppid();
  long page_kb = sysconf(_SC_PAGESIZE) / 1024;
  long best_rss = 0;
  pid_t best_pid = 0;
  char best_name[64] = "";

  DIR *dir = opendir("/proc");
  if (!dir) return 1;
  struct dirent *ent;
  while ((ent = readdir(dir))) {
    if (!is_pid_name(ent->d_name)) continue;
    pid_t pid = (pid_t)atoi(ent->d_name);
    if (pid <= 1 || pid == self || pid == parent) continue;
    long rss = rss_pages(ent->d_name);
    // Read the owner and name only for a new leader: most processes stop here.
    if (rss <= best_rss || !owned_by_me(ent->d_name, uid)) continue;
    char comm[64];
    if (read_comm(ent->d_name, comm, sizeof comm) != 0 || is_protected(comm)) continue;
    best_rss = rss;
    best_pid = pid;
    snprintf(best_name, sizeof best_name, "%s", comm);
  }
  closedir(dir);

  if (best_pid == 0) {
    notify("RAM", "No process to kill");
    return 1;
  }
  if (kill(best_pid, SIGKILL) != 0) {
    perror("kill");
    return 1;
  }

  char title[128], body[128];
  snprintf(title, sizeof title, "Killed %s", best_name);
  snprintf(body, sizeof body, "PID %d · %.0f MB freed", best_pid, best_rss * page_kb / 1024.0);
  printf("%s (%s)\n", title, body);
  fflush(stdout);
  notify(title, body);
  return 0;
}

int main(int argc, char **argv) {
  const char *cmd = argc > 1 ? argv[1] : "mem";
  if (strcmp(cmd, "mem") == 0) return print_mem();
  if (strcmp(cmd, "list") == 0) return print_list();
  if (strcmp(cmd, "kill") == 0) return kill_top();
  fprintf(stderr, "usage: ramtop mem|list|kill\n");
  return 2;
}

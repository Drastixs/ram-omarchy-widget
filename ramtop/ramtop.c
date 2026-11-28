// ramtop: fast system helper for the ram.widget bar widget.
//
//   ramtop mem    print "mem<TAB>percent<TAB>used_kb<TAB>total_kb"
//   ramtop list   print mem and clock lines, then one line per process of
//                 this user: "p<TAB>pid<TAB>cpu_ticks<TAB>rss_kb<TAB>protected<TAB>name"
//   ramtop stats  print system counters, one record a line (see print_stats)
//   ramtop snap   stats, then one "proc" line per process of every user
//   ramtop kill   SIGKILL the process of this user with the largest RSS,
//                 skipping session-critical processes, then notify.
//   ramtop killpid PID...  SIGKILL each PID that this user owns and that is
//                 not session-critical; print "killed<TAB>pid<TAB>rss_kb" or
//                 "refused<TAB>pid<TAB>reason" for each.
//
// Counters are raw totals (ticks, bytes); the widget turns them into rates.
//
// Build: cc -O2 -o ~/.local/bin/ramtop ramtop.c

#define _GNU_SOURCE
#include <arpa/inet.h>
#include <ctype.h>
#include <dirent.h>
#include <ifaddrs.h>
#include <netinet/in.h>
#include <pwd.h>
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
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

// Replace tabs and newlines so a value never breaks the line format.
static void clean(char *s) {
  for (; *s; s++) if (*s == '\t' || *s == '\n' || *s == '\r') *s = ' ';
}

static long meminfo_kb(const char *buf, const char *key) {
  const char *p = strstr(buf, key);
  return p ? strtol(p + strlen(key), NULL, 10) : 0;
}

// cpu<TAB>all|N<TAB>user<TAB>system<TAB>iowait<TAB>idle   (clock ticks)
static void print_cpu(void) {
  char buf[16384];
  if (read_small("/proc/stat", buf, sizeof buf) <= 0) return;
  char *line = buf;
  while (line && strncmp(line, "cpu", 3) == 0) {
    char id[16];
    unsigned long long u = 0, n = 0, sy = 0, idle = 0, io = 0, irq = 0, sirq = 0, steal = 0;
    if (sscanf(line, "%15s %llu %llu %llu %llu %llu %llu %llu %llu", id, &u, &n, &sy, &idle, &io, &irq, &sirq, &steal) >= 5)
      printf("cpu\t%s\t%llu\t%llu\t%llu\t%llu\n", strcmp(id, "cpu") == 0 ? "all" : id + 3,
             u + n, sy + irq + sirq + steal, io, idle);
    line = strchr(line, '\n');
    if (line) line++;
  }
}

// memx<TAB>total<TAB>available<TAB>cache<TAB>swap_total<TAB>swap_free   (kB)
static void print_memx(void) {
  char buf[8192];
  if (read_small("/proc/meminfo", buf, sizeof buf) <= 0) return;
  long cache = meminfo_kb(buf, "\nCached:") + meminfo_kb(buf, "\nBuffers:") + meminfo_kb(buf, "\nSReclaimable:");
  printf("memx\t%ld\t%ld\t%ld\t%ld\t%ld\n", meminfo_kb(buf, "MemTotal:"), meminfo_kb(buf, "MemAvailable:"),
         cache, meminfo_kb(buf, "SwapTotal:"), meminfo_kb(buf, "SwapFree:"));
}

static void print_load(void) {
  char buf[256];
  double a = 0, b = 0, c = 0;
  if (read_small("/proc/loadavg", buf, sizeof buf) > 0 && sscanf(buf, "%lf %lf %lf", &a, &b, &c) == 3)
    printf("load\t%.2f\t%.2f\t%.2f\n", a, b, c);
}

// freq<TAB>average MHz over the online cores
static void print_freq(long ncpu) {
  double sum = 0;
  int n = 0;
  for (long i = 0; i < ncpu && i < 1024; i++) {
    char path[128], buf[64];
    snprintf(path, sizeof path, "/sys/devices/system/cpu/cpu%ld/cpufreq/scaling_cur_freq", i);
    if (read_small(path, buf, sizeof buf) > 0) { sum += strtod(buf, NULL) / 1000.0; n++; }
  }
  if (n) printf("freq\t%.0f\n", sum / n);
}

// temp<TAB>degrees C of the CPU package, or the first thermal zone
static void print_temp(void) {
  char best[128] = "";
  for (int i = 0; i < 64; i++) {
    char path[128], type[64];
    snprintf(path, sizeof path, "/sys/class/thermal/thermal_zone%d/type", i);
    if (read_small(path, type, sizeof type) <= 0) break;
    snprintf(path, sizeof path, "/sys/class/thermal/thermal_zone%d/temp", i);
    if (!best[0] || strncmp(type, "x86_pkg_temp", 12) == 0 || strncmp(type, "k10temp", 7) == 0)
      snprintf(best, sizeof best, "%s", path);
    if (strncmp(type, "x86_pkg_temp", 12) == 0) break;
  }
  char buf[32];
  if (best[0] && read_small(best, buf, sizeof buf) > 0) printf("temp\t%.0f\n", strtod(buf, NULL) / 1000.0);
}

static int real_disk(const char *name) {
  if (!strncmp(name, "loop", 4) || !strncmp(name, "ram", 3) || !strncmp(name, "zram", 4) ||
      !strncmp(name, "dm-", 3) || !strncmp(name, "md", 2) || !strncmp(name, "sr", 2)) return 0;
  char path[300];
  struct stat st;
  snprintf(path, sizeof path, "/sys/block/%s", name);
  return stat(path, &st) == 0;
}

// disk<TAB>name<TAB>read_bytes<TAB>written_bytes<TAB>busy_ms   (whole disks only)
static void print_disks(void) {
  FILE *f = fopen("/proc/diskstats", "re");
  if (!f) return;
  char line[512];
  while (fgets(line, sizeof line, f)) {
    char name[64];
    unsigned long long rd_sec = 0, wr_sec = 0, busy = 0;
    if (sscanf(line, "%*u %*u %63s %*u %*u %llu %*u %*u %*u %llu %*u %*u %llu", name, &rd_sec, &wr_sec, &busy) == 4 && real_disk(name))
      printf("disk\t%s\t%llu\t%llu\t%llu\n", name, rd_sec * 512, wr_sec * 512, busy);
  }
  fclose(f);
}

// mount<TAB>path<TAB>fs<TAB>used_kb<TAB>total_kb   (one line per block device)
static void print_mounts(void) {
  FILE *f = fopen("/proc/self/mounts", "re");
  if (!f) return;
  char seen[16][256];
  int nseen = 0;
  char dev[256], dir[512], fs[64];
  while (nseen < 16 && fscanf(f, "%255s %511s %63s %*[^\n]", dev, dir, fs) == 3) {
    if (strncmp(dev, "/dev/", 5) != 0 || strncmp(dev, "/dev/loop", 9) == 0) continue;
    int dup = 0;
    for (int i = 0; i < nseen; i++) if (strcmp(seen[i], dev) == 0) dup = 1;
    if (dup) continue;
    struct statvfs v;
    if (statvfs(dir, &v) != 0 || v.f_blocks == 0) continue;
    snprintf(seen[nseen++], sizeof seen[0], "%s", dev);
    unsigned long long total = (unsigned long long)v.f_blocks * v.f_frsize / 1024;
    unsigned long long used = (unsigned long long)(v.f_blocks - v.f_bfree) * v.f_frsize / 1024;
    clean(dir);
    printf("mount\t%s\t%s\t%llu\t%llu\n", dir, fs, used, total);
  }
  fclose(f);
}

// net<TAB>iface<TAB>rx_bytes<TAB>tx_bytes, route<TAB>iface, addr<TAB>iface<TAB>ipv4
static void print_net(void) {
  FILE *f = fopen("/proc/net/dev", "re");
  if (f) {
    char line[512];
    while (fgets(line, sizeof line, f)) {
      char *colon = strchr(line, ':');
      if (!colon) continue;
      *colon = '\0';
      char *name = line;
      while (*name == ' ') name++;
      if (!strcmp(name, "lo") || !strncmp(name, "veth", 4)) continue;
      unsigned long long rx = 0, tx = 0;
      if (sscanf(colon + 1, "%llu %*u %*u %*u %*u %*u %*u %*u %llu", &rx, &tx) == 2)
        printf("net\t%s\t%llu\t%llu\n", name, rx, tx);
    }
    fclose(f);
  }
  f = fopen("/proc/net/route", "re");
  if (f) {
    char line[256], iface[64];
    unsigned long dest = 1;
    while (fgets(line, sizeof line, f))
      if (sscanf(line, "%63s %lx", iface, &dest) == 2 && dest == 0) { printf("route\t%s\n", iface); break; }
    fclose(f);
  }
  struct ifaddrs *list, *a;
  if (getifaddrs(&list) == 0) {
    for (a = list; a; a = a->ifa_next) {
      if (!a->ifa_addr || a->ifa_addr->sa_family != AF_INET || !strcmp(a->ifa_name, "lo")) continue;
      char ip[INET_ADDRSTRLEN];
      if (inet_ntop(AF_INET, &((struct sockaddr_in *)a->ifa_addr)->sin_addr, ip, sizeof ip))
        printf("addr\t%s\t%s\n", a->ifa_name, ip);
    }
    freeifaddrs(list);
  }
}

static int print_stats(void) {
  long ncpu = sysconf(_SC_NPROCESSORS_ONLN);
  if (print_mem() != 0) return 1;
  print_memx();
  printf("clk\t%ld\t%ld\n", sysconf(_SC_CLK_TCK), ncpu);
  print_cpu();
  print_load();
  print_freq(ncpu);
  print_temp();
  print_disks();
  print_mounts();
  print_net();
  return 0;
}

static const char *user_name(uid_t uid) {
  static uid_t uids[64];
  static char names[64][33];
  static int n = 0;
  for (int i = 0; i < n; i++) if (uids[i] == uid) return names[i];
  struct passwd *pw = getpwuid(uid);
  if (n < 64) {
    uids[n] = uid;
    if (pw) snprintf(names[n], sizeof names[0], "%s", pw->pw_name);
    else snprintf(names[n], sizeof names[0], "%u", (unsigned)uid);
    clean(names[n]);
    return names[n++];
  }
  return pw ? pw->pw_name : "?";
}

// Storage bytes read and written. Only readable for our own processes.
static void proc_io(const char *pid, long long *rd, long long *wr) {
  char path[288], buf[512];
  *rd = *wr = -1;
  snprintf(path, sizeof path, "/proc/%s/io", pid);
  if (read_small(path, buf, sizeof buf) <= 0) return;
  char *p = strstr(buf, "read_bytes:");
  if (p) *rd = strtoll(p + 11, NULL, 10);
  p = strstr(buf, "\nwrite_bytes:");
  if (p) *wr = strtoll(p + 13, NULL, 10);
}

// proc<TAB>pid<TAB>ppid<TAB>mine<TAB>protected<TAB>state<TAB>nice<TAB>threads
//     <TAB>cpu_ticks<TAB>rss_kb<TAB>read_bytes<TAB>write_bytes<TAB>user<TAB>name
// Kernel threads (no RSS) are left out. read/write are -1 for other users.
static int print_snap(void) {
  if (print_stats() != 0) return 1;
  uid_t me = getuid();
  long page_kb = sysconf(_SC_PAGESIZE) / 1024;
  DIR *dir = opendir("/proc");
  if (!dir) return 1;
  struct dirent *ent;
  while ((ent = readdir(dir))) {
    if (!is_pid_name(ent->d_name)) continue;
    long rss = rss_pages(ent->d_name);
    if (rss <= 0) continue;
    char path[288], stat_buf[1024];
    struct stat st;
    snprintf(path, sizeof path, "/proc/%s", ent->d_name);
    if (stat(path, &st) != 0) continue;
    snprintf(path, sizeof path, "/proc/%s/stat", ent->d_name);
    if (read_small(path, stat_buf, sizeof stat_buf) <= 0) continue;
    char *rest = strrchr(stat_buf, ')');
    if (!rest) continue;
    char state = '?';
    int ppid = 0, nice = 0, threads = 0;
    unsigned long utime = 0, stime = 0;
    if (sscanf(rest + 2, "%c %d %*d %*d %*d %*d %*u %*u %*u %*u %*u %lu %lu %*d %*d %*d %d %d",
               &state, &ppid, &utime, &stime, &nice, &threads) != 6) continue;
    char comm[64], name[512];
    if (read_comm(ent->d_name, comm, sizeof comm) != 0) continue;
    display_name(ent->d_name, comm, name, sizeof name);
    clean(name);
    int mine = st.st_uid == me;
    long long rd = -1, wr = -1;
    if (mine) proc_io(ent->d_name, &rd, &wr);
    printf("proc\t%s\t%d\t%d\t%d\t%c\t%d\t%d\t%lu\t%ld\t%lld\t%lld\t%s\t%s\n", ent->d_name, ppid, mine,
           is_protected(comm), state, nice, threads, utime + stime, rss * page_kb, rd, wr,
           user_name(st.st_uid), name);
  }
  closedir(dir);
  return 0;
}

// Checks every PID again at kill time: the widget's list may be seconds old.
static int kill_pids(int argc, char **argv) {
  uid_t uid = getuid();
  pid_t self = getpid(), parent = getppid();
  long page_kb = sysconf(_SC_PAGESIZE) / 1024;
  int failed = 0;
  for (int i = 0; i < argc; i++) {
    const char *arg = argv[i];
    char comm[64];
    pid_t pid = is_pid_name(arg) ? (pid_t)atoi(arg) : 0;
    const char *why = NULL;
    if (pid <= 1) why = "bad pid";
    else if (pid == self || pid == parent) why = "self";
    else if (read_comm(arg, comm, sizeof comm) != 0) why = "gone";
    else if (!owned_by_me(arg, uid)) why = "not yours";
    else if (is_protected(comm)) why = "protected";
    if (why) { printf("refused\t%s\t%s\n", arg, why); failed++; continue; }
    long rss = rss_pages(arg);
    if (kill(pid, SIGKILL) != 0) { printf("refused\t%s\tkill failed\n", arg); failed++; continue; }
    printf("killed\t%d\t%ld\n", pid, rss * page_kb);
  }
  return failed ? 1 : 0;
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
  if (strcmp(cmd, "stats") == 0) return print_stats();
  if (strcmp(cmd, "snap") == 0) return print_snap();
  if (strcmp(cmd, "kill") == 0) return kill_top();
  if (strcmp(cmd, "killpid") == 0) return kill_pids(argc - 2, argv + 2);
  fprintf(stderr, "usage: ramtop mem|list|stats|snap|kill|killpid PID...\n");
  return 2;
}

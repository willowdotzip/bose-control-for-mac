// Sample only the target process, with no polling between the two snapshots.
#include <errno.h>
#include <libproc.h>
#include <limits.h>
#include <mach/mach_time.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/resource.h>
#include <unistd.h>

static int parse_positive_int(const char *arg, int *out) {
    if (!arg || *arg == '\0') return 0;
    errno = 0;
    char *end = NULL;
    long val = strtol(arg, &end, 10);
    if (errno != 0 || end == arg || *end != '\0' || val <= 0 || val > INT_MAX) {
        return 0;
    }
    *out = (int)val;
    return 1;
}

static struct rusage_info_v6 sample(int pid) {
    struct rusage_info_v6 usage = {0};
    if (proc_pid_rusage(pid, RUSAGE_INFO_V6, (rusage_info_t *)&usage)) {
        perror("proc_pid_rusage");
        exit(1);
    }
    return usage;
}

int main(int argc, char **argv) {
    int pid = 0;
    int duration = 0;
    if (argc != 3 || !parse_positive_int(argv[1], &pid) || !parse_positive_int(argv[2], &duration)) {
        fprintf(stderr, "Usage: idle PID SECONDS\n");
        return 2;
    }
    mach_timebase_info_data_t timebase;
    if (mach_timebase_info(&timebase) != KERN_SUCCESS || timebase.denom == 0) {
        fprintf(stderr, "Failed to read mach timebase\n");
        return 1;
    }
    uint64_t start = mach_absolute_time();
    struct rusage_info_v6 a = sample(pid);
    sleep((unsigned int)duration);
    struct rusage_info_v6 b = sample(pid);
    if (a.ri_proc_start_abstime != b.ri_proc_start_abstime) return 1;
    uint64_t now = mach_absolute_time();
    if (now <= start) return 1;
    double elapsed = (double)(now - start);
    double seconds = elapsed * (double)timebase.numer / (double)timebase.denom / 1e9;
    uint64_t user_delta = b.ri_user_time >= a.ri_user_time ? (b.ri_user_time - a.ri_user_time) : 0;
    uint64_t sys_delta = b.ri_system_time >= a.ri_system_time ? (b.ri_system_time - a.ri_system_time) : 0;
    double cpu = (double)(user_delta + sys_delta);
    printf("%.1f s | %.4f%% CPU | %llu interrupt wakeups | %llu package idle wakeups | %.1f MiB footprint\n",
           seconds, cpu * 100.0 / elapsed,
           b.ri_interrupt_wkups - a.ri_interrupt_wkups,
           b.ri_pkg_idle_wkups - a.ri_pkg_idle_wkups,
           (double)b.ri_phys_footprint / 1048576.0);
    if (b.ri_energy_nj > a.ri_energy_nj) {
        printf("Process energy counter: %.3f mW average\n",
               (double)(b.ri_energy_nj - a.ri_energy_nj) / seconds / 1e6);
    }
    return 0;
}

// Sample only the target process, with no polling between the two snapshots.
#include <libproc.h>
#include <mach/mach_time.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/resource.h>
#include <unistd.h>

static struct rusage_info_v6 sample(int pid) {
    struct rusage_info_v6 usage = {0};
    if (proc_pid_rusage(pid, RUSAGE_INFO_V6, (rusage_info_t *)&usage)) {
        perror("proc_pid_rusage");
        exit(1);
    }
    return usage;
}

int main(int argc, char **argv) {
    if (argc != 3 || atoi(argv[1]) <= 0 || atoi(argv[2]) <= 0) {
        fprintf(stderr, "Usage: idle PID SECONDS\n");
        return 2;
    }
    int pid = atoi(argv[1]);
    mach_timebase_info_data_t timebase;
    mach_timebase_info(&timebase);
    uint64_t start = mach_absolute_time();
    struct rusage_info_v6 a = sample(pid);
    sleep(atoi(argv[2]));
    struct rusage_info_v6 b = sample(pid);
    if (a.ri_proc_start_abstime != b.ri_proc_start_abstime) return 1;
    double elapsed = mach_absolute_time() - start;
    double seconds = elapsed * timebase.numer / timebase.denom / 1e9;
    double cpu = (b.ri_user_time - a.ri_user_time) + (b.ri_system_time - a.ri_system_time);
    printf("%.1f s | %.4f%% CPU | %llu interrupt wakeups | %llu package idle wakeups | %.1f MiB footprint\n",
           seconds, cpu * 100 / elapsed, b.ri_interrupt_wkups - a.ri_interrupt_wkups,
           b.ri_pkg_idle_wkups - a.ri_pkg_idle_wkups, b.ri_phys_footprint / 1048576.);
    if (b.ri_energy_nj > a.ri_energy_nj)
        printf("Process energy counter: %.3f mW average\n", (b.ri_energy_nj - a.ri_energy_nj) / seconds / 1e6);
}

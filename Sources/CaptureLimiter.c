#include <errno.h>
#include <stdint.h>
#include <stdlib.h>
#include <sys/resource.h>
#include <unistd.h>

#define MIB ((rlim_t)1024 * 1024)
#define GIB (MIB * 1024)

static int set_limit(int resource, rlim_t value) {
    struct rlimit limit = { value, value };
    return setrlimit(resource, &limit);
}

int main(int argc, char *argv[]) {
    if (argc != 2 || argv[1][0] != '/') return 64;
    if (set_limit(RLIMIT_CORE, 0) != 0 ||
        set_limit(RLIMIT_CPU, 2) != 0 ||
        set_limit(RLIMIT_DATA, 192 * MIB) != 0 ||
        set_limit(RLIMIT_RSS, 192 * MIB) != 0 ||
        set_limit(RLIMIT_AS, 4 * GIB) != 0 ||
        set_limit(RLIMIT_NOFILE, 32) != 0) return errno == 0 ? 71 : errno;
    if (setenv("MallocNanoZone", "0", 1) != 0) return errno == 0 ? 71 : errno;
    execv(argv[1], &argv[1]);
    return errno == 0 ? 71 : errno;
}

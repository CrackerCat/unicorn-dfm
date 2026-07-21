/*
 * unicorn-dfm — example CoordDriverBridge stub
 *
 * Author  : laolanya
 * TG Group: @qihuaiCJ  (https://t.me/qihuaiCJ)
 * Repo    : https://github.com/laolanya123/unicorn-dfm
 *
 * Copy into your host project and wire to your memory/driver backend.
 * This file is NOT compiled into libcoord_decrypt.a.
 */

#include "jiemi/coord_driver_bridge.h"

#include <climits>
#include <cstdio>
#include <cstring>
#include <fcntl.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/syscall.h>

// TODO: replace with your process memory read / env APIs.
extern bool HostReadMemory(uint64_t address, void *buffer, size_t size);
extern std::vector<std::pair<uintptr_t, uintptr_t>> HostGetScanRegions();
extern bool HostGetGameThreadEnv(int &processId, uint64_t &tls, uint64_t &pacgaLo,
                                 uint64_t &pacgaHi, uint64_t &tid);

namespace CoordDriverBridge
{

bool Read(uint64_t address, void *buffer, size_t size)
{
    return HostReadMemory(address, buffer, size);
}

std::vector<std::pair<uintptr_t, uintptr_t>> GetScanRegions()
{
    return HostGetScanRegions();
}

bool GetFileDescriptorSize(int processId, uint64_t fileDescriptor, uint64_t &size)
{
    size = 0;
    if (processId <= 0 || fileDescriptor > static_cast<uint64_t>(INT_MAX))
        return false;

    const int pidFd = static_cast<int>(syscall(SYS_pidfd_open, processId, 0));
    if (pidFd < 0)
        return false;

    const int duplicateFd =
        static_cast<int>(syscall(SYS_pidfd_getfd, pidFd, static_cast<int>(fileDescriptor), 0));
    if (duplicateFd < 0)
    {
        close(pidFd);
        return false;
    }

    struct stat fileStatus{};
    const bool ok = fstat(duplicateFd, &fileStatus) == 0 && fileStatus.st_size >= 0;
    if (ok)
        size = static_cast<uint64_t>(fileStatus.st_size);
    close(duplicateFd);
    close(pidFd);
    return ok;
}

bool GetGameThreadEnvironment(Environment &environment)
{
    environment = {};
    return HostGetGameThreadEnv(environment.processId, environment.tls, environment.pacgaLo,
                                environment.pacgaHi, environment.tid);
}

} // namespace CoordDriverBridge

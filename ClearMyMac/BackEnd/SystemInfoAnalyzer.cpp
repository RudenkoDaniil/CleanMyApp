// SystemInfoAnalyzer.cpp
// Mach kernel + IOKit implementation for system metrics.

#include "SystemInfoAnalyzer.hpp"

// Mach
#include <mach/mach.h>
#include <mach/vm_statistics.h>
#include <mach/mach_types.h>
#include <mach/mach_init.h>
#include <mach/host_info.h>
#include <mach/processor_info.h>

// Sysctl (process list, CPU model)
#include <sys/sysctl.h>
#include <sys/types.h>
#include <sys/param.h>
#include <sys/proc_info.h>
#include <libproc.h>

// IOKit
#include <IOKit/IOKitLib.h>
#include <IOKit/ps/IOPSKeys.h>
#include <IOKit/ps/IOPowerSources.h>
#include <IOKit/IOBSD.h>
#include <IOKit/storage/IOBlockStorageDriver.h>

// Filesystem
#include <sys/mount.h>

#include <algorithm>
#include <cstring>
#include <stdexcept>
#include <unordered_map>

namespace MacAssistant {

// MARK: - Memory
MemorySnapshot SystemInfoAnalyzer::memorySnapshot() {
    MemorySnapshot snap{};

    // Page size
    vm_size_t pageSize = 0;
    host_page_size(mach_host_self(), &pageSize);

    // Total physical memory via sysctl
    uint64_t totalMem = 0;
    size_t size = sizeof(totalMem);
    sysctlbyname("hw.memsize", &totalMem, &size, nullptr, 0);
    snap.totalBytes = static_cast<int64_t>(totalMem);

    // VM statistics
    vm_statistics64_data_t vmStats;
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    if (host_statistics64(mach_host_self(), HOST_VM_INFO64,
                          reinterpret_cast<host_info64_t>(&vmStats), &count) == KERN_SUCCESS) {
        snap.freeBytes     = static_cast<int64_t>(vmStats.free_count)     * pageSize;
        snap.cachedBytes   = static_cast<int64_t>(vmStats.speculative_count) * pageSize;
        snap.inactiveBytes = static_cast<int64_t>(vmStats.inactive_count) * pageSize;
        snap.wiredBytes    = static_cast<int64_t>(vmStats.wire_count)     * pageSize;
        int64_t activeBytes = static_cast<int64_t>(vmStats.active_count)  * pageSize;

        snap.usedBytes = snap.totalBytes - snap.freeBytes - snap.cachedBytes;
    }

    // Memory pressure via sysctl
    uint32_t pressure = 0;
    size = sizeof(pressure);
    sysctlbyname("kern.memorystatus_vm_pressure_level", &pressure, &size, nullptr, 0);
    snap.pressureLevel = static_cast<int>(pressure);  // 4=normal, 8=warn, 12=critical

    return snap;
}

// MARK: - CPU
CPUSnapshot SystemInfoAnalyzer::cpuSnapshot() {
    CPUSnapshot snap{};

    // Core count
    int logicalCores = 0, physicalCores = 0;
    size_t sz = sizeof(logicalCores);
    sysctlbyname("hw.logicalcpu", &logicalCores, &sz, nullptr, 0);
    sz = sizeof(physicalCores);
    sysctlbyname("hw.physicalcpu", &physicalCores, &sz, nullptr, 0);
    snap.coreCount         = logicalCores;
    snap.physicalCoreCount = physicalCores;
    snap.modelName         = cpuModelName();
    snap.isAppleSilicon    = isAppleSilicon();

    // Host CPU load (total) — delta from last call
    host_cpu_load_info_data_t cpuLoad;
    mach_msg_type_number_t count = HOST_CPU_LOAD_INFO_COUNT;
    if (host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO,
                        reinterpret_cast<host_info_t>(&cpuLoad), &count) == KERN_SUCCESS) {
        uint64_t user   = cpuLoad.cpu_ticks[CPU_STATE_USER];
        uint64_t sys    = cpuLoad.cpu_ticks[CPU_STATE_SYSTEM];
        uint64_t idle   = cpuLoad.cpu_ticks[CPU_STATE_IDLE];
        uint64_t nice   = cpuLoad.cpu_ticks[CPU_STATE_NICE];

        uint64_t deltaUser   = user - prevUserTicks_;
        uint64_t deltaSys    = sys  - prevSystemTicks_;
        uint64_t deltaIdle   = idle - prevIdleTicks_;
        uint64_t totalDelta  = deltaUser + deltaSys + deltaIdle + nice;

        if (totalDelta > 0) {
            snap.totalUsagePercent = 100.0 * (1.0 - static_cast<double>(deltaIdle) / totalDelta);
        }

        prevUserTicks_   = user;
        prevSystemTicks_ = sys;
        prevIdleTicks_   = idle;
    }

    // Per-core stats via processor_info
    natural_t     processorCount = 0;
    processor_info_array_t processorInfo;
    mach_msg_type_number_t processorMsgCount;

    if (host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO,
                            &processorCount, &processorInfo, &processorMsgCount) == KERN_SUCCESS) {
        snap.perCorePercent.resize(processorCount);
        for (natural_t i = 0; i < processorCount; i++) {
            processor_cpu_load_info_t load =
                reinterpret_cast<processor_cpu_load_info_t>(processorInfo) + i;

            uint64_t u = load->cpu_ticks[CPU_STATE_USER];
            uint64_t s = load->cpu_ticks[CPU_STATE_SYSTEM];
            uint64_t id = load->cpu_ticks[CPU_STATE_IDLE];
            uint64_t total = u + s + id;
            snap.perCorePercent[i] = total > 0 ? 100.0 * (1.0 - static_cast<double>(id) / total) : 0.0;
        }
        vm_deallocate(mach_task_self(),
                      reinterpret_cast<vm_address_t>(processorInfo),
                      sizeof(processor_cpu_load_info_data_t) * processorMsgCount);
    }

    return snap;
}

// MARK: - Disk
std::vector<DiskSnapshot> SystemInfoAnalyzer::diskSnapshots() {
    std::vector<DiskSnapshot> result;

    struct statfs* mounts = nullptr;
    int count = getmntinfo(&mounts, MNT_NOWAIT);
    if (count <= 0) return result;

    for (int i = 0; i < count; i++) {
        const struct statfs& fs = mounts[i];

        // Skip pseudo-filesystems
        std::string fsType(fs.f_fstypename);
        if (fsType == "devfs" || fsType == "autofs" ||
            fsType == "synthfs" || fsType == "nullfs") continue;

        DiskSnapshot disk;
        disk.name        = std::string(fs.f_mntfromname);
        disk.mountPoint  = std::string(fs.f_mntonname);
        disk.fileSystem  = fsType;
        disk.totalBytes  = static_cast<int64_t>(fs.f_blocks) * fs.f_bsize;
        disk.freeBytes   = static_cast<int64_t>(fs.f_bfree)  * fs.f_bsize;
        disk.usedBytes   = disk.totalBytes - disk.freeBytes;

        disk.smartAvailable = false;
        disk.smartHealthy   = true;
        disk.temperature    = -1;
        disk.reallocatedSectors = 0;
        disk.powerOnHours   = 0;

        // Try S.M.A.R.T. for physical block devices
        if (disk.name.find("/dev/disk") != std::string::npos) {
            std::string bsdName = disk.name.substr(disk.name.rfind('/') + 1);
            readSMARTData(bsdName, disk);
        }

        result.push_back(std::move(disk));
    }

    return result;
}

void SystemInfoAnalyzer::readSMARTData(const std::string& bsdName, DiskSnapshot& disk) {
    // Open IOKit service for this BSD device
    CFMutableDictionaryRef matching = IOBSDNameMatching(kIOMasterPortDefault, 0, bsdName.c_str());
    if (!matching) return;

    io_service_t service = IOServiceGetMatchingService(kIOMasterPortDefault, matching);
    if (!service) return;

    // Traverse up to find IOBlockStorageDriver
    io_service_t parent = IO_OBJECT_NULL;
    IORegistryEntryGetParentEntry(service, kIOServicePlane, &parent);
    IOObjectRelease(service);
    if (!parent) return;

    CFMutableDictionaryRef props = nullptr;
    if (IORegistryEntryCreateCFProperties(parent, &props, kCFAllocatorDefault, 0) != KERN_SUCCESS) {
        IOObjectRelease(parent);
        return;
    }

    disk.smartAvailable = true;

    // Extract SMART data from properties dict
    if (CFDictionaryContainsKey(props, CFSTR("SMART"))) {
        CFDictionaryRef smart = static_cast<CFDictionaryRef>(
            CFDictionaryGetValue(props, CFSTR("SMART")));
        if (smart) {
            // Health
            CFBooleanRef healthy = static_cast<CFBooleanRef>(
                CFDictionaryGetValue(smart, CFSTR("Healthy")));
            if (healthy) disk.smartHealthy = CFBooleanGetValue(healthy);

            // Temperature
            CFNumberRef temp = static_cast<CFNumberRef>(
                CFDictionaryGetValue(smart, CFSTR("Temperature")));
            if (temp) CFNumberGetValue(temp, kCFNumberIntType, &disk.temperature);

            // Power on hours
            CFNumberRef hours = static_cast<CFNumberRef>(
                CFDictionaryGetValue(smart, CFSTR("Power On Hours")));
            if (hours) CFNumberGetValue(hours, kCFNumberSInt64Type, &disk.powerOnHours);
        }
    }

    CFRelease(props);
    IOObjectRelease(parent);
}

// MARK: - Battery
std::optional<BatterySnapshot> SystemInfoAnalyzer::batterySnapshot() {
    CFTypeRef psInfo = IOPSCopyPowerSourcesInfo();
    if (!psInfo) return std::nullopt;

    CFArrayRef psList = IOPSCopyPowerSourcesList(psInfo);
    if (!psList || CFArrayGetCount(psList) == 0) {
        CFRelease(psInfo);
        if (psList) CFRelease(psList);
        return std::nullopt;
    }

    // Get first battery
    CFDictionaryRef ps = IOPSGetPowerSourceDescription(
        psInfo,
        CFArrayGetValueAtIndex(psList, 0)
    );
    if (!ps) {
        CFRelease(psList);
        CFRelease(psInfo);
        return std::nullopt;
    }

    BatterySnapshot bat{};

    auto getInt = [&](CFStringRef key, int& out) {
        CFNumberRef n = static_cast<CFNumberRef>(CFDictionaryGetValue(ps, key));
        if (n) CFNumberGetValue(n, kCFNumberIntType, &out);
    };
    auto getBool = [&](CFStringRef key, bool& out) {
        CFBooleanRef b = static_cast<CFBooleanRef>(CFDictionaryGetValue(ps, key));
        if (b) out = CFBooleanGetValue(b);
    };

    getInt(CFSTR(kIOPSCurrentCapacityKey), bat.currentCapacity);
    getInt(CFSTR(kIOPSMaxCapacityKey),     bat.maximumCapacity);
    getInt(CFSTR(kIOPSDesignCapacityKey),  bat.designCapacity);
    //getInt(CFSTR(kIOPSCycleCountKey),      bat.cycleCount);
    getBool(CFSTR(kIOPSIsChargingKey),     bat.isCharging);
    getBool(CFSTR(kIOPSPowerSourceStateKey), bat.isPluggedIn); // simplified

    if (bat.designCapacity > 0) {
        bat.healthPercent = 100.0 * static_cast<double>(bat.maximumCapacity)
                          / static_cast<double>(bat.designCapacity);
    }

    CFRelease(psList);
    CFRelease(psInfo);
    return bat;
}

// MARK: - Processes
std::vector<ProcessSnapshot> SystemInfoAnalyzer::processSnapshots() {
    std::vector<ProcessSnapshot> result;

    int mib[] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0 };
    size_t size = 0;
    if (sysctl(mib, 4, nullptr, &size, nullptr, 0) != 0) return result;

    std::vector<kinfo_proc> procs(size / sizeof(kinfo_proc));
    if (sysctl(mib, 4, procs.data(), &size, nullptr, 0) != 0) return result;

    int count = static_cast<int>(size / sizeof(kinfo_proc));
    result.reserve(count);

    for (int i = 0; i < count; i++) {
        const kinfo_proc& p = procs[i];
        ProcessSnapshot snap;
        snap.pid         = p.kp_proc.p_pid;
        snap.name        = std::string(p.kp_proc.p_comm, strnlen(p.kp_proc.p_comm, MAXCOMLEN));
        snap.cpuPercent  = 0;   // Would need second sample + delta for accuracy
        snap.memoryBytes = 0;   // Needs task_info — see proc_taskinfo
        snap.isResponding = true;
        snap.startedAt   = p.kp_proc.p_starttime.tv_sec;
        snap.virtualBytes = 0;

        // proc_taskinfo for memory
        proc_taskinfo taskInfo;
        if (proc_pidinfo(snap.pid, PROC_PIDTASKINFO, 0, &taskInfo, sizeof(taskInfo)) > 0) {
            snap.memoryBytes  = static_cast<int64_t>(taskInfo.pti_resident_size);
            snap.virtualBytes = static_cast<int64_t>(taskInfo.pti_virtual_size);
            // CPU usage (fraction, needs normalization to %)
            snap.cpuPercent = taskInfo.pti_total_user / 1e7;
        }

        result.push_back(std::move(snap));
    }

    // Sort by memory descending
    std::sort(result.begin(), result.end(), [](const ProcessSnapshot& a, const ProcessSnapshot& b) {
        return a.memoryBytes > b.memoryBytes;
    });

    return result;
}

// MARK: - CPU model
std::string SystemInfoAnalyzer::cpuModelName() {
    char model[256] = {};
    size_t size = sizeof(model);
    sysctlbyname("machdep.cpu.brand_string", model, &size, nullptr, 0);
    if (strlen(model) == 0) {
        // Apple Silicon uses different key
        sysctlbyname("hw.model", model, &size, nullptr, 0);
    }
    return std::string(model);
}

bool SystemInfoAnalyzer::isAppleSilicon() {
    cpu_type_t type;
    size_t size = sizeof(type);
    sysctlbyname("hw.cputype", &type, &size, nullptr, 0);
    return type == CPU_TYPE_ARM64;
}

} // namespace MacAssistant

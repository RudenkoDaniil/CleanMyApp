#pragma once
// SystemInfoAnalyzer.hpp
// Збирає системну інформацію через Mach API і IOKit.
// Прямий доступ до host_statistics64 і IORegistry
// для максимально точних даних без накладних витрат NSObject.

#include <cstdint>
#include <string>
#include <vector>
#include <optional>

namespace MacAssistant {

// MARK: - MemorySnapshot
struct MemorySnapshot {
    int64_t totalBytes;
    int64_t usedBytes;
    int64_t freeBytes;
    int64_t cachedBytes;        // file cache (можна звільнити)
    int64_t inactiveBytes;
    int64_t wiredBytes;         // kernel — неможливо звільнити
    int     pressureLevel;      // 0=normal, 1=warning, 2=critical
};

// MARK: - CPUSnapshot
struct CPUSnapshot {
    double   totalUsagePercent;
    std::vector<double> perCorePercent;
    int      coreCount;
    int      physicalCoreCount;
    std::string modelName;
    bool     isAppleSilicon;
};

// MARK: - DiskSnapshot
struct DiskSnapshot {
    std::string name;
    std::string mountPoint;
    std::string fileSystem;
    int64_t totalBytes;
    int64_t freeBytes;
    int64_t usedBytes;

    // S.M.A.R.T. (тільки для фізичних дисків, не APFS volumes)
    bool    smartAvailable;
    bool    smartHealthy;
    int     temperature;           // Celsius, -1 if unavailable
    int64_t reallocatedSectors;
    int64_t powerOnHours;
};

// MARK: - BatterySnapshot
struct BatterySnapshot {
    int  currentCapacity;       // mAh
    int  maximumCapacity;       // mAh (degraded over time)
    int  designCapacity;        // mAh (original)
    int  cycleCount;
    bool isCharging;
    bool isPluggedIn;
    double temperature;         // Celsius, 0 if unavailable
    double healthPercent;
};

// MARK: - ProcessSnapshot
struct ProcessSnapshot {
    int32_t  pid;
    std::string name;
    double   cpuPercent;
    int64_t  memoryBytes;
    int64_t  virtualBytes;
    bool     isResponding;
    int64_t  startedAt;         // Unix timestamp
};

// MARK: - SystemInfoAnalyzer
class SystemInfoAnalyzer {
public:
    SystemInfoAnalyzer() = default;
    ~SystemInfoAnalyzer() = default;

    // Non-copyable
    SystemInfoAnalyzer(const SystemInfoAnalyzer&) = delete;
    SystemInfoAnalyzer& operator=(const SystemInfoAnalyzer&) = delete;

    // MARK: Memory
    // Reads vm_statistics64 from Mach kernel.
    MemorySnapshot memorySnapshot();

    // MARK: CPU
    // Reads host_cpu_load_info for overall % and per-core via processor_info.
    CPUSnapshot cpuSnapshot();

    // MARK: Disk
    // Reads mounted volumes + IOKit for S.M.A.R.T. data.
    std::vector<DiskSnapshot> diskSnapshots();

    // MARK: Battery
    // Reads IOPMPowerSource via IOKit IORegistry.
    // Returns empty optional if no battery (desktop Mac).
    std::optional<BatterySnapshot> batterySnapshot();

    // MARK: Processes
    // Uses sysctl KERN_PROC to enumerate all processes.
    std::vector<ProcessSnapshot> processSnapshots();

    // MARK: CPU model
    static std::string cpuModelName();
    static bool        isAppleSilicon();

private:
    // CPU previous ticks for delta calculation (load = delta used / delta total)
    uint64_t prevUserTicks_   = 0;
    uint64_t prevSystemTicks_ = 0;
    uint64_t prevIdleTicks_   = 0;

    void readSMARTData(const std::string& bsdName, DiskSnapshot& disk);
};

} // namespace MacAssistant

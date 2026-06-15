#pragma once
// FileSystemAnalyzer.hpp
// Низькорівневий C++ аналізатор файлової системи.
// Використовує POSIX API напряму для максимальної швидкості.
// Swift викликає його через Bridge (FileSystemBridge.swift).

#include <string>
#include <vector>
#include <functional>
#include <cstdint>

namespace MacAssistant {

// MARK: - FileEntry
// Represents a single file found during enumeration.
struct FileEntry {
    std::string path;
    std::string name;
    int64_t     sizeBytes;
    int64_t     createdAt;    // Unix timestamp
    int64_t     modifiedAt;   // Unix timestamp
    bool        isDirectory;
    bool        isSymlink;
    uint16_t    permissions;
    uint32_t    ownerUID;
};

// MARK: - ScanOptions
struct ScanOptions {
    int64_t minimumSizeBytes  = 0;
    int64_t olderThanSeconds  = 0;    // 0 = no filter
    int     maxDepth          = -1;   // -1 = unlimited
    bool    followSymlinks    = false;
    bool    skipHiddenFiles   = false;
};

// MARK: - ScanResult
struct ScanResult {
    std::vector<FileEntry> files;
    int64_t totalSizeBytes = 0;
    int64_t fileCount      = 0;
    double  durationSecs   = 0.0;
    bool    wasCancelled   = false;
    std::string errorMessage;
};

// MARK: - FileSystemAnalyzer
class FileSystemAnalyzer {
public:
    using ProgressCallback = std::function<void(double fraction, const std::string& currentPath, int64_t itemsFound)>;
    using CancellationToken = std::function<bool()>;  // returns true if should cancel

    FileSystemAnalyzer() = default;
    ~FileSystemAnalyzer() = default;

    // Non-copyable, movable
    FileSystemAnalyzer(const FileSystemAnalyzer&) = delete;
    FileSystemAnalyzer& operator=(const FileSystemAnalyzer&) = delete;
    FileSystemAnalyzer(FileSystemAnalyzer&&) = default;

    // MARK: Main scan
    // Scans the given root path recursively.
    // onProgress is called periodically on the calling thread.
    // shouldCancel is polled frequently — return true to stop scan.
    ScanResult scan(
        const std::string&     rootPath,
        const ScanOptions&     options,
        ProgressCallback       onProgress    = nullptr,
        CancellationToken      shouldCancel  = nullptr
    );

    // MARK: Junk paths
    // Returns known junk locations for the current user.
    static std::vector<std::string> junkPaths(const std::string& homeDir);

    // MARK: Duplicates
    // Given a list of files, returns groups of duplicates
    // (same size + same SHA-256 hash).
    static std::vector<std::vector<FileEntry>> findDuplicates(
        const std::vector<FileEntry>& files,
        ProgressCallback onProgress = nullptr
    );

    // MARK: Directory size
    static int64_t calculateDirectorySize(const std::string& path);

private:
    void scanDirectory(
        const std::string&     path,
        int                    currentDepth,
        const ScanOptions&     options,
        ScanResult&            result,
        int64_t                estimatedTotal,
        const ProgressCallback& onProgress,
        const CancellationToken& shouldCancel
    );

    static std::string sha256(const std::string& filePath);
    static int64_t estimateFileCount(const std::string& path, int maxDepth);
};

} // namespace MacAssistant

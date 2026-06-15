// FileSystemAnalyzer.cpp
// POSIX-based filesystem scanner implementation.
// Використовує opendir/readdir замість NSFileManager
// для прямого і швидкого доступу до inodes.

#include "FileSystemAnalyzer.hpp"

#include <dirent.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>
#include <CommonCrypto/CommonDigest.h>

#include <algorithm>
#include <chrono>
#include <fstream>
#include <unordered_map>
#include <stdexcept>
#include <cstring>

namespace MacAssistant {

// MARK: - scan
ScanResult FileSystemAnalyzer::scan(
    const std::string& rootPath,
    const ScanOptions& options,
    ProgressCallback   onProgress,
    CancellationToken  shouldCancel
) {
    ScanResult result;
    auto startTime = std::chrono::steady_clock::now();

    struct stat rootStat;
    if (stat(rootPath.c_str(), &rootStat) != 0) {
        result.errorMessage = "Cannot access path: " + rootPath + " (" + strerror(errno) + ")";
        return result;
    }
    if (!S_ISDIR(rootStat.st_mode)) {
        result.errorMessage = "Not a directory: " + rootPath;
        return result;
    }

    // Estimate total for progress reporting (shallow estimate, fast)
    int64_t estimated = estimateFileCount(rootPath, options.maxDepth);
    if (estimated < 1) estimated = 1;

    scanDirectory(rootPath, 0, options, result, estimated, onProgress, shouldCancel);

    auto endTime = std::chrono::steady_clock::now();
    result.durationSecs = std::chrono::duration<double>(endTime - startTime).count();
    result.fileCount    = static_cast<int64_t>(result.files.size());

    if (onProgress) onProgress(1.0, "", result.fileCount);

    return result;
}

// MARK: - scanDirectory (recursive)
void FileSystemAnalyzer::scanDirectory(
    const std::string&      path,
    int                     currentDepth,
    const ScanOptions&      options,
    ScanResult&             result,
    int64_t                 estimatedTotal,
    const ProgressCallback& onProgress,
    const CancellationToken& shouldCancel
) {
    // Depth guard
    if (options.maxDepth >= 0 && currentDepth > options.maxDepth) return;

    // Cancellation check
    if (shouldCancel && shouldCancel()) {
        result.wasCancelled = true;
        return;
    }

    DIR* dir = opendir(path.c_str());
    if (!dir) return;   // No access — skip silently (no FDA = many such dirs)

    struct dirent* entry;
    while ((entry = readdir(dir)) != nullptr) {
        if (result.wasCancelled) break;
        if (shouldCancel && shouldCancel()) { result.wasCancelled = true; break; }

        const std::string name(entry->d_name);

        // Skip . and ..
        if (name == "." || name == "..") continue;

        // Skip hidden files if requested
        if (options.skipHiddenFiles && name[0] == '.') continue;

        std::string fullPath = path + "/" + name;

        struct stat st;
        int statResult = options.followSymlinks
            ? stat(fullPath.c_str(), &st)
            : lstat(fullPath.c_str(), &st);

        if (statResult != 0) continue;

        bool isDir     = S_ISDIR(st.st_mode);
        bool isSymlink = S_ISLNK(st.st_mode);

        if (isDir && !isSymlink) {
            // Recurse into directory
            scanDirectory(fullPath, currentDepth + 1, options, result,
                          estimatedTotal, onProgress, shouldCancel);
        } else {
            // Apply filters
            int64_t size = static_cast<int64_t>(st.st_size);

            if (options.minimumSizeBytes > 0 && size < options.minimumSizeBytes) continue;

            if (options.olderThanSeconds > 0) {
                int64_t now = static_cast<int64_t>(time(nullptr));
                int64_t age = now - static_cast<int64_t>(st.st_mtime);
                if (age < options.olderThanSeconds) continue;
            }

            FileEntry fe;
            fe.path        = fullPath;
            fe.name        = name;
            fe.sizeBytes   = size;
            fe.createdAt   = static_cast<int64_t>(st.st_birthtime);
            fe.modifiedAt  = static_cast<int64_t>(st.st_mtime);
            fe.isDirectory = false;
            fe.isSymlink   = isSymlink;
            fe.permissions = static_cast<uint16_t>(st.st_mode & 0xFFFF);
            fe.ownerUID    = st.st_uid;

            result.files.push_back(std::move(fe));
            result.totalSizeBytes += size;

            // Report progress every 100 files
            if (onProgress && result.files.size() % 100 == 0) {
                double fraction = std::min(
                    0.99,
                    static_cast<double>(result.files.size()) / static_cast<double>(estimatedTotal)
                );
                onProgress(fraction, fullPath, static_cast<int64_t>(result.files.size()));
            }
        }
    }

    closedir(dir);
}

// MARK: - junkPaths
std::vector<std::string> FileSystemAnalyzer::junkPaths(const std::string& homeDir) {
    return {
        // User caches
        homeDir + "/Library/Caches",
        // User logs
        homeDir + "/Library/Logs",
        // App saved states
        homeDir + "/Library/Saved Application State",
        // Xcode derived data
        homeDir + "/Library/Developer/Xcode/DerivedData",
        // Xcode simulators (can be many GBs)
        homeDir + "/Library/Developer/CoreSimulator/Caches",
        // System temp
        "/private/tmp",
        "/private/var/folders",
        // System logs
        "/var/log",
        // Crash reports
        homeDir + "/Library/Logs/DiagnosticReports",
        "/Library/Logs/DiagnosticReports",
        // Homebrew cache
        homeDir + "/Library/Caches/Homebrew",
        // npm cache
        homeDir + "/.npm/_cacache",
        // Yarn cache
        homeDir + "/Library/Caches/Yarn",
        // pip cache
        homeDir + "/Library/Caches/pip",
        // Trash
        homeDir + "/.Trash",
    };
}

// MARK: - calculateDirectorySize
int64_t FileSystemAnalyzer::calculateDirectorySize(const std::string& path) {
    int64_t total = 0;
    DIR* dir = opendir(path.c_str());
    if (!dir) return 0;

    struct dirent* entry;
    while ((entry = readdir(dir)) != nullptr) {
        std::string name(entry->d_name);
        if (name == "." || name == "..") continue;

        std::string fullPath = path + "/" + name;
        struct stat st;
        if (lstat(fullPath.c_str(), &st) != 0) continue;

        if (S_ISDIR(st.st_mode) && !S_ISLNK(st.st_mode)) {
            total += calculateDirectorySize(fullPath);
        } else {
            total += st.st_size;
        }
    }
    closedir(dir);
    return total;
}

// MARK: - findDuplicates
std::vector<std::vector<FileEntry>> FileSystemAnalyzer::findDuplicates(
    const std::vector<FileEntry>& files,
    ProgressCallback onProgress
) {
    // Phase 1: group by size (fast, no I/O)
    std::unordered_map<int64_t, std::vector<const FileEntry*>> bySize;
    for (const auto& f : files) {
        if (f.sizeBytes > 0) bySize[f.sizeBytes].push_back(&f);
    }

    // Phase 2: among same-size groups, compare SHA-256
    std::vector<std::vector<FileEntry>> duplicateGroups;
    int64_t processed = 0;
    int64_t total = static_cast<int64_t>(files.size());

    for (const auto& [size, group] : bySize) {
        if (group.size() < 2) continue;

        std::unordered_map<std::string, std::vector<FileEntry>> byHash;
        for (const auto* fp : group) {
            std::string hash = sha256(fp->path);
            if (!hash.empty()) {
                byHash[hash].push_back(*fp);
            }
            processed++;
            if (onProgress && processed % 50 == 0) {
                onProgress(static_cast<double>(processed) / static_cast<double>(total),
                           fp->path, processed);
            }
        }

        for (auto& [hash, dupes] : byHash) {
            if (dupes.size() >= 2) {
                duplicateGroups.push_back(std::move(dupes));
            }
        }
    }

    return duplicateGroups;
}

// MARK: - sha256
std::string FileSystemAnalyzer::sha256(const std::string& filePath) {
    std::ifstream file(filePath, std::ios::binary);
    if (!file.is_open()) return "";

    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);

    constexpr size_t bufSize = 64 * 1024;  // 64KB chunks
    std::vector<char> buffer(bufSize);

    while (file.read(buffer.data(), bufSize) || file.gcount() > 0) {
        CC_SHA256_Update(&ctx, buffer.data(), static_cast<CC_LONG>(file.gcount()));
    }

    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &ctx);

    // Convert to hex string
    char hexStr[CC_SHA256_DIGEST_LENGTH * 2 + 1];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        snprintf(&hexStr[i * 2], 3, "%02x", digest[i]);
    }
    return std::string(hexStr);
}

// MARK: - estimateFileCount (shallow, for progress)
int64_t FileSystemAnalyzer::estimateFileCount(const std::string& path, int maxDepth) {
    if (maxDepth == 0) return 1;
    int64_t count = 0;
    DIR* dir = opendir(path.c_str());
    if (!dir) return 0;
    struct dirent* entry;
    while ((entry = readdir(dir)) != nullptr) {
        std::string name(entry->d_name);
        if (name == "." || name == "..") continue;
        count++;
    }
    closedir(dir);
    // Heuristic: multiply by average depth factor
    return count * 10;
}

} // namespace MacAssistant

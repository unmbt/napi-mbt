#include <moonbit.h>
#include <string.h>
#include <stdlib.h>
#include <errno.h>
#if defined(_WIN32)
#include <windows.h>
#else
#include <sys/file.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include <time.h>
#endif

typedef struct {
#if defined(_WIN32)
  HANDLE file;
#else
  int file;
#endif
} napi_mbt_file_lock;

static void napi_mbt_lock_close(void *ptr) {
  napi_mbt_file_lock *lock = (napi_mbt_file_lock *)ptr;
#if defined(_WIN32)
  if (lock->file != INVALID_HANDLE_VALUE) { CloseHandle(lock->file); lock->file = INVALID_HANDLE_VALUE; }
#else
  if (lock->file >= 0) { close(lock->file); lock->file = -1; }
#endif
}

/* Kernel locks are released even if the CLI crashes or is killed. The lock
 * file lives outside the cache tree so clean and build always lock one inode. */
MOONBIT_FFI_EXPORT void *napi_mbt_lock_file(const char *path, int32_t *status) {
  napi_mbt_file_lock *lock = (napi_mbt_file_lock *)moonbit_make_external_object(napi_mbt_lock_close, sizeof(napi_mbt_file_lock));
  *status = 0;
#if defined(_WIN32)
  lock->file = INVALID_HANDLE_VALUE;
  int length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, NULL, 0);
  if (!length) { *status = (int32_t)GetLastError(); return lock; }
  wchar_t *wide = (wchar_t *)malloc((size_t)length * sizeof(wchar_t));
  if (!wide) { *status = ERROR_NOT_ENOUGH_MEMORY; return lock; }
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, wide, length);
  lock->file = CreateFileW(wide, GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
  free(wide);
  if (lock->file == INVALID_HANDLE_VALUE) { *status = (int32_t)GetLastError(); return lock; }
  OVERLAPPED overlap = {0};
  if (!LockFileEx(lock->file, LOCKFILE_EXCLUSIVE_LOCK, 0, 1, 0, &overlap)) *status = (int32_t)GetLastError();
#else
  lock->file = open(path, O_CREAT | O_RDWR | O_CLOEXEC, 0600);
  if (lock->file < 0) { *status = errno; return lock; }
  int result;
  do { result = flock(lock->file, LOCK_EX); } while (result < 0 && errno == EINTR);
  if (result < 0) *status = errno;
#endif
  return lock;
}

MOONBIT_FFI_EXPORT void napi_mbt_unlock_file(void *lock) { napi_mbt_lock_close(lock); }
MOONBIT_FFI_EXPORT moonbit_bytes_t napi_mbt_host(void) {
#if defined(_WIN32)
  const char *os = "win32";
#elif defined(__APPLE__)
  const char *os = "darwin";
#else
  const char *os = "linux";
#endif
#if defined(_M_ARM64) || defined(__aarch64__)
  const char *arch = "arm64";
#elif defined(_M_X64) || defined(__x86_64__)
  const char *arch = "x64";
#else
  const char *arch = "unsupported";
#endif
#if defined(__linux__)
#if defined(__GLIBC__)
  const char *libc = "-gnu";
#else
  const char *libc = "-musl";
#endif
#else
  const char *libc = "";
#endif
  size_t a = strlen(os), b = strlen(arch);
  moonbit_bytes_t out = moonbit_make_bytes(a + b + 1 + strlen(libc), 0);
  memcpy(out, os, a); out[a] = '-'; memcpy(out + a + 1, arch, b);
  memcpy(out + a + b + 1, libc, strlen(libc));
  return out;
}

#if defined(_WIN32)
static void napi_mbt_filetime_to_unix(
    FILETIME ft_in, int64_t *sec_out, int64_t *nsec_out) {
  ULARGE_INTEGER ft;
  ft.LowPart = ft_in.dwLowDateTime;
  ft.HighPart = ft_in.dwHighDateTime;
  uint64_t ticks = ft.QuadPart >= 116444736000000000ULL ? (ft.QuadPart - 116444736000000000ULL) : 0ULL;
  *sec_out = (int64_t)(ticks / 10000000ULL);
  *nsec_out = (int64_t)((ticks % 10000000ULL) * 100ULL);
}
#endif

/* Returns: 0 = not found, 1 = regular file, 2 = directory,
 *          3 = symlink / reparse point / special file, -1 = OS error. */
MOONBIT_FFI_EXPORT int32_t napi_mbt_lstat_kind(const char *path) {
#if defined(_WIN32)
  int length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, NULL, 0);
  if (!length) return -1;
  wchar_t *wide = (wchar_t *)malloc((size_t)length * sizeof(wchar_t));
  if (!wide) return -1;
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, wide, length);
  DWORD attrs = GetFileAttributesW(wide);
  free(wide);
  if (attrs == INVALID_FILE_ATTRIBUTES) {
    DWORD err = GetLastError();
    if (err == ERROR_FILE_NOT_FOUND || err == ERROR_PATH_NOT_FOUND) return 0;
    return -1;
  }
  if (attrs & FILE_ATTRIBUTE_REPARSE_POINT) return 3;
  if (attrs & FILE_ATTRIBUTE_DIRECTORY) return 2;
  return 1;
#else
  struct stat st;
  if (lstat(path, &st) != 0) {
    if (errno == ENOENT || errno == ENOTDIR) return 0;
    return -1;
  }
  if (S_ISLNK(st.st_mode)) return 3;
  if (S_ISREG(st.st_mode)) return 1;
  if (S_ISDIR(st.st_mode)) return 2;
  return 3;
#endif
}

/* out[7]: [size, mtime_sec, mtime_nsec, ctime_sec, ctime_nsec, dev, ino] */
MOONBIT_FFI_EXPORT int32_t napi_mbt_file_stat(const char *path, int64_t *out) {
#if defined(_WIN32)
  int length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, NULL, 0);
  if (!length) return -1;
  wchar_t *wide = (wchar_t *)malloc((size_t)length * sizeof(wchar_t));
  if (!wide) return -1;
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, wide, length);
  HANDLE h = CreateFileW(
      wide, 0, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
      NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
  free(wide);
  if (h == INVALID_HANDLE_VALUE) return -1;
  if (GetFileType(h) != FILE_TYPE_DISK) {
    CloseHandle(h);
    return -1;
  }
  BY_HANDLE_FILE_INFORMATION info;
  BOOL info_ok = GetFileInformationByHandle(h, &info);
  CloseHandle(h);
  if (!info_ok || (info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)) return -1;
  ULARGE_INTEGER sz;
  sz.LowPart = info.nFileSizeLow;
  sz.HighPart = info.nFileSizeHigh;
  out[0] = (int64_t)sz.QuadPart;
  napi_mbt_filetime_to_unix(info.ftLastWriteTime, &out[1], &out[2]);
  napi_mbt_filetime_to_unix(info.ftCreationTime, &out[3], &out[4]);
  out[5] = (int64_t)(uint64_t)info.dwVolumeSerialNumber;
  out[6] = (int64_t)(((uint64_t)info.nFileIndexHigh << 32) | (uint64_t)info.nFileIndexLow);
  return 0;
#else
  struct stat st;
  if (stat(path, &st) != 0 || !S_ISREG(st.st_mode)) return -1;
  out[0] = (int64_t)st.st_size;
#if defined(__APPLE__)
  out[1] = (int64_t)st.st_mtimespec.tv_sec;
  out[2] = (int64_t)st.st_mtimespec.tv_nsec;
  out[3] = (int64_t)st.st_ctimespec.tv_sec;
  out[4] = (int64_t)st.st_ctimespec.tv_nsec;
#else
  out[1] = (int64_t)st.st_mtim.tv_sec;
  out[2] = (int64_t)st.st_mtim.tv_nsec;
  out[3] = (int64_t)st.st_ctim.tv_sec;
  out[4] = (int64_t)st.st_ctim.tv_nsec;
#endif
  out[5] = (int64_t)(uint64_t)st.st_dev;
  out[6] = (int64_t)(uint64_t)st.st_ino;
  return 0;
#endif
}

MOONBIT_FFI_EXPORT int64_t napi_mbt_wall_time_sec(void) {
#if defined(_WIN32)
  FILETIME ft;
  GetSystemTimeAsFileTime(&ft);
  ULARGE_INTEGER u;
  u.LowPart = ft.dwLowDateTime;
  u.HighPart = ft.dwHighDateTime;
  uint64_t ticks = u.QuadPart >= 116444736000000000ULL ? (u.QuadPart - 116444736000000000ULL) : 0ULL;
  return (int64_t)(ticks / 10000000ULL);
#else
  return (int64_t)time(NULL);
#endif
}

// PythonScript.macos — stdafx.h (macOS port)
//
// On Windows this header pulls in <windows.h> and friends. On macOS it is the
// single Win32 compatibility shim for the adapted upstream sources: narrow
// (UTF-8) TCHAR build, Win32 types mapped to POSIX/host-API equivalents, and
// SendMessage routed through nppMacSendMessage(), which releases the Python
// GIL around every host call (the host marshals plugin calls to the main
// thread; releasing the GIL first is what keeps a worker-thread script from
// deadlocking against a main-thread callback that needs the GIL).

#pragma once

#include <cstdint>
#include <cstring>
#include <cstdio>
#include <cstdlib>
#include <climits>
#include <cassert>
#include <unistd.h>
#include <pthread.h>
#include <sys/stat.h>
#include <sys/time.h>

#include <queue>
#include <string>
#include <map>
#include <set>
#include <list>
#include <vector>
#include <fstream>
#include <sstream>
#include <memory>
#include <exception>
#include <iterator>
#include <algorithm>
#include <iomanip>
#include <atomic>

// ── Win32 type shims (narrow build: TCHAR == char, strings are UTF-8) ──────
// NppPluginInterfaceMac.h (via PluginInterface.h below) supplies TCHAR, UINT,
// WPARAM, LPARAM, LRESULT, BOOL, TRUE/FALSE, TEXT().
typedef uint32_t        DWORD;
typedef unsigned char   BYTE;
typedef uint16_t        WORD;
typedef void*           HANDLE;
typedef uintptr_t       HWND;        // host handles & buffer ids are integers
typedef void*           HMENU;
typedef void*           HICON;
typedef void*           HBITMAP;
typedef void*           HINSTANCE;
typedef void*           HMODULE;
typedef void*           WNDPROC;
typedef intptr_t        INT_PTR;
typedef uintptr_t       UINT_PTR;
typedef intptr_t        LONG_PTR;
typedef uintptr_t       ULONG_PTR;
typedef char            CHAR;
typedef wchar_t         WCHAR;
typedef char*           LPSTR;
typedef const char*     LPCSTR;
typedef char*           LPTSTR;
typedef const char*     LPCTSTR;
typedef wchar_t*        LPWSTR;
typedef const wchar_t*  LPCWSTR;
typedef uint32_t        COLORREF;

#ifndef MAX_PATH
#define MAX_PATH 1024
#endif
#define CALLBACK
#define WINAPI
#define APIENTRY
#ifndef INFINITE
#define INFINITE 0xFFFFFFFFu
#endif

#define RGB(r,g,b) ((COLORREF)(((BYTE)(r)) | ((WORD)((BYTE)(g))<<8) | (((DWORD)(BYTE)(b))<<16)))
#define GetRValue(rgb) ((BYTE)(rgb))
#define GetGValue(rgb) ((BYTE)(((WORD)(rgb)) >> 8))
#define GetBValue(rgb) ((BYTE)((rgb) >> 16))

#define _T(x)  x
#define __T(x) x

// tchar / secure-CRT equivalents (narrow build)
#define _tcslen        strlen
#define _tcscmp        strcmp
#define _tcsicmp       strcasecmp
#define _tcsnicmp      strncasecmp
#define _tcsncmp       strncmp
#define _tcschr        strchr
#define _tcsrchr       strrchr
#define _tcsstr        strstr
#define _stricmp       strcasecmp
#define _strnicmp      strncasecmp
#define _tstoi         atoi
#define _ttoi          atoi
#define _wtoi(s)       (int)wcstol((s), nullptr, 10)

static inline int _mac_strcpy_s(char *dst, size_t n, const char *src)
{ if (!dst || !src || !n) return 22; size_t l = strlen(src); if (l + 1 > n) { dst[0] = 0; return 34; } memcpy(dst, src, l + 1); return 0; }
static inline int _mac_strcat_s(char *dst, size_t n, const char *src)
{ if (!dst || !src || !n) return 22; size_t d = strlen(dst), l = strlen(src); if (d + l + 1 > n) return 34; memcpy(dst + d, src, l + 1); return 0; }
#define strcpy_s   _mac_strcpy_s
#define strcat_s   _mac_strcat_s
#define _tcscpy_s  _mac_strcpy_s
#define _tcscat_s  _mac_strcat_s
#define sprintf_s(buf, size, ...)   snprintf((buf), (size), __VA_ARGS__)
#define _stprintf_s(buf, size, ...) snprintf((buf), (size), __VA_ARGS__)
#define _snprintf_s(buf, size, cnt, ...) snprintf((buf), (size), __VA_ARGS__)

#define ZeroMemory(p, n)   memset((p), 0, (n))
#define CopyMemory(d, s, n) memcpy((d), (s), (n))

// ── Win32 call shims ────────────────────────────────────────────────────────
// Implemented in mac/MacShimSupport.mm.
extern "C" {
    intptr_t nppMacSendMessage(uintptr_t handle, uint32_t msg, uintptr_t wParam, intptr_t lParam);
    int      nppMacMessageBox(const char *text, const char *caption, unsigned flags);
    void     nppMacGetKeyboardState(BYTE *state /* 256 bytes */);
    // Manual-reset / auto-reset event object (CreateEvent semantics subset).
    HANDLE   nppMacCreateEvent(int manualReset, int initiallySignalled);
    void     nppMacSetEvent(HANDLE h);
    void     nppMacResetEvent(HANDLE h);
    // Returns 0 (signalled) or 0x102 (timeout). timeoutMs 0xFFFFFFFF = forever.
    DWORD    nppMacWaitEvent(HANDLE h, DWORD timeoutMs);
    void     nppMacCloseEvent(HANDLE h);
    int      nppMacCreateDirectoryTree(const char *path);  // mkdir -p; 1 on success
}

#define SendMessage(h, m, w, l)  nppMacSendMessage((uintptr_t)(h), (uint32_t)(m), (uintptr_t)(w), (intptr_t)(l))
#define SendMessageW SendMessage
#define SendMessageA SendMessage

#define MB_OK           0x0000u
#define MB_OKCANCEL     0x0001u
#define MB_YESNO        0x0004u
#define MB_ICONERROR    0x0010u
#define MB_ICONWARNING  0x0030u
#define MB_ICONINFORMATION 0x0040u
#define MB_SETFOREGROUND 0u
#define IDOK     1
#define IDCANCEL 2
#define IDYES    6
#define IDNO     7
#define MessageBox(hwnd, text, caption, flags) nppMacMessageBox((text), (caption), (flags))
#define MessageBoxA MessageBox
#define MessageBoxW MessageBox

static inline DWORD GetTickCount(void)
{ struct timeval tv; gettimeofday(&tv, nullptr); return (DWORD)(tv.tv_sec * 1000ull + tv.tv_usec / 1000ull); }

static inline int PathFileExists(const char *p) { return p && access(p, F_OK) == 0; }
static inline DWORD GetCurrentThreadId(void)
{ uint64_t tid = 0; pthread_threadid_np(nullptr, &tid); return (DWORD)tid; }
static inline void OutputDebugString(const char *s) { if (s) fprintf(stderr, "%s", s); }
#define OutputDebugStringA OutputDebugString
static inline void OutputDebugStringW(const wchar_t *s) { if (s) fprintf(stderr, "%ls", s); }
static inline void Sleep(DWORD ms) { usleep(ms * 1000u); }
static inline int CreateDirectory(const char *path, void * /*sa*/)
{ return mkdir(path, 0755) == 0; }

#define GetKeyboardState(ks)  nppMacGetKeyboardState(ks)
#define VK_SHIFT    0x10
#define VK_CONTROL  0x11
#define VK_MENU     0x12

// Event shims (used by RunScriptArgs completedEvent and the console).
#define CreateEvent(sa, manual, initial, name) nppMacCreateEvent((manual), (initial))
#define SetEvent(h)        nppMacSetEvent(h)
#define ResetEvent(h)      nppMacResetEvent(h)
#define CloseHandle(h)     nppMacCloseEvent(h)
#define WaitForSingleObject(h, t) nppMacWaitEvent((h), (t))
#define WAIT_OBJECT_0 0u
#define WAIT_TIMEOUT  0x102u

// ── Boost ───────────────────────────────────────────────────────────────────
#include <boost/regex.hpp>
#include <boost/shared_ptr.hpp>
#include <boost/python.hpp>
#include <boost/python/raw_function.hpp>

typedef std::basic_string<char> tstring_base_check;   // narrow build sanity

#include <PluginInterface.h>
#include <Notepad_plus_msgs.h>

typedef std::basic_string<TCHAR> tstring;

#define NO_DEFAULT_CASE default: break

// Index type
typedef size_t idx_t;

// Offset type
typedef int    offset_t;

#define IDX_MAX SIZE_MAX
#define OFF_MIN INT_MIN
#define OFF_MAX INT_MAX

// Workaround to fix boost::python::len return type, ssize_t, which is a signed integer.
#define _len(x) ((size_t)len(x))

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

// NOTE: the SendMessage macro is defined AFTER the PluginInterface include
// below — the host header defines (and our Notepad_plus_msgs.h shim undefs)
// its own version first.

// MessageBox flags/results (Windows values — exposed to Python via the
// MESSAGEBOXFLAGS enum, so the numbers must match Windows exactly).
#define MB_OK                0x0000u
#define MB_OKCANCEL          0x0001u
#define MB_ABORTRETRYIGNORE  0x0002u
#define MB_YESNOCANCEL       0x0003u
#define MB_YESNO             0x0004u
#define MB_RETRYCANCEL       0x0005u
#define MB_CANCELTRYCONTINUE 0x0006u
#define MB_ICONHAND          0x0010u
#define MB_ICONERROR         0x0010u
#define MB_ICONSTOP          0x0010u
#define MB_ICONQUESTION      0x0020u
#define MB_ICONEXCLAMATION   0x0030u
#define MB_ICONWARNING       0x0030u
#define MB_ICONASTERISK      0x0040u
#define MB_ICONINFORMATION   0x0040u
#define MB_DEFBUTTON1        0x0000u
#define MB_DEFBUTTON2        0x0100u
#define MB_DEFBUTTON3        0x0200u
#define MB_DEFBUTTON4        0x0300u
#define MB_APPLMODAL         0x0000u
#define MB_SYSTEMMODAL       0x1000u
#define MB_TASKMODAL         0x2000u
#define MB_SETFOREGROUND     0x10000u
#define MB_TOPMOST           0x40000u
#define MB_RIGHT             0x80000u
#define MB_RTLREADING        0x100000u
#define IDOK       1
#define IDCANCEL   2
#define IDABORT    3
#define IDRETRY    4
#define IDIGNORE   5
#define IDYES      6
#define IDNO       7
#define IDCLOSE    8
#define IDHELP     9
#define IDTRYAGAIN 10
#define IDCONTINUE 11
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

// Event/mutex shims (RunScriptArgs completedEvent, console, callback mutex).
extern "C" {
    HANDLE nppMacCreateMutex(void);
    void   nppMacReleaseMutex(HANDLE h);
    void   nppMacRequestUserAttention(void);
}
#define CreateEvent(sa, manual, initial, name) nppMacCreateEvent((manual), (initial))
#define SetEvent(h)        nppMacSetEvent(h)
#define ResetEvent(h)      nppMacResetEvent(h)
#define CloseHandle(h)     nppMacCloseEvent(h)
#define WaitForSingleObject(h, t) nppMacWaitEvent((h), (t))
#define WaitForSingleObjectEx(h, t, alertable) nppMacWaitEvent((h), (t))
#define CreateMutex(sa, initialOwner, name) nppMacCreateMutex()
#define ReleaseMutex(h)    nppMacReleaseMutex(h)
#define WAIT_OBJECT_0 0u
#define WAIT_TIMEOUT  0x102u

#define HIWORD(l) ((WORD)((((uintptr_t)(l)) >> 16) & 0xffff))
#define LOWORD(l) ((WORD)(((uintptr_t)(l)) & 0xffff))
#ifndef WM_COMMAND
#define WM_COMMAND 0x0111
#endif
static inline DWORD GetLastError(void) { return 0; }
#define CP_UTF8 65001
// CT_CTYPE1 classification bits + LCMapString flags (Windows values; the
// implementations live in MacUnicode.cpp).
#define C1_UPPER   0x0001
#define C1_LOWER   0x0002
#define C1_DIGIT   0x0004
#define C1_SPACE   0x0008
#define C1_PUNCT   0x0010
#define C1_CNTRL   0x0020
#define C1_BLANK   0x0040
#define C1_XDIGIT  0x0080
#define C1_ALPHA   0x0100
#define C1_DEFINED 0x0200
#define LCMAP_LOWERCASE 0x00000100
#define LCMAP_UPPERCASE 0x00000200
#define LCMAP_SORTKEY   0x00000400
static inline unsigned int GetACP(void) { return CP_UTF8; }  // documents are always UTF-8 here
static inline int _itoa_s(int value, char *buf, size_t size, int radix)
{ (void)radix; return snprintf(buf, size, "%d", value) < 0 ? 22 : 0; }

// ── Boost ───────────────────────────────────────────────────────────────────
#include <boost/regex.hpp>
#include <boost/shared_ptr.hpp>
#include <boost/python.hpp>
#include <boost/python/raw_function.hpp>

typedef std::basic_string<char> tstring_base_check;   // narrow build sanity

#include <PluginInterface.h>
#include <Notepad_plus_msgs.h>

// All SendMessage calls route through the GIL-releasing shim (the host
// header's own nppData-based macro was #undef'd by Notepad_plus_msgs.h).
#define SendMessage(h, m, w, l)  nppMacSendMessage((uintptr_t)(h), (uint32_t)(m), (uintptr_t)(w), (intptr_t)(l))
#define SendMessageW SendMessage
#define SendMessageA SendMessage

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

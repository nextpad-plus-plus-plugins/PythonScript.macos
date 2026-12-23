// PythonScript.macos — MacShimSupport.mm
// Implements the Win32 shims declared in src/stdafx.h.
//
// nppMacSendMessage is THE threading linchpin of this port: scripts run on a
// worker thread holding the Python GIL, and every editor/notepad call lands
// here. The host marshals each call to the main thread (dispatch_sync inside
// _npp_run_on_main). If the main thread is meanwhile waiting for the GIL (a
// synchronous Python callback), a worker that kept the GIL across the call
// would deadlock — so the GIL is released for the duration of every host
// call, exactly the window Windows gives via cross-thread SendMessage
// message-pumping.

#import <Cocoa/Cocoa.h>
#include <Python.h>
#include "NppPluginInterfaceMac.h"
#include <condition_variable>
#include <mutex>
#include <cstring>
#include <sys/stat.h>
#include <string>
#include <vector>
#include <algorithm>

// The plugin's one true NppData, owned by mac/PluginMain.mm.
extern NppData g_nppData;

namespace {

// Release the GIL for the lifetime of this object — but only when Python is
// initialised and this thread actually holds it. Mirrors GILRelease
// (GILManager.h) without requiring Python headers in stdafx.h.
class ScopedGILDrop {
public:
    ScopedGILDrop() : m_saved(nullptr) {
        if (Py_IsInitialized()) {
            PyThreadState *ts = PyGILState_GetThisThreadState();
            if (ts && ts == PyThreadState_GetUnchecked())
                m_saved = PyEval_SaveThread();
        }
    }
    ~ScopedGILDrop() {
        if (m_saved)
            PyEval_RestoreThread(m_saved);
    }
private:
    PyThreadState *m_saved;
};

struct MacEvent {
    uint32_t tag;                 // 0xE117E117
    std::mutex              m;
    std::condition_variable cv;
    bool signalled;
    bool manualReset;
};

struct MacMutex {
    uint32_t tag;                 // 0x307E307E
    std::recursive_mutex m;
};

constexpr uint32_t kEventTag = 0xE117E117;
constexpr uint32_t kMutexTag = 0x307E307E;

} // namespace

// Plugin-owned ScintillaView registry: handles in this set dispatch straight
// to the view (console panes) instead of the host. A registry — not a
// respondsToSelector probe — because an unknown handle may be a STALE buffer
// id that must never be dereferenced (the host identity-checks those without
// touching the pointer).
static std::mutex sSciViewsLock;
static std::vector<void *> sSciViews;

extern "C" void nppMacRegisterSciView(void *view) {
    if (!view) return;
    std::lock_guard<std::mutex> lk(sSciViewsLock);
    sSciViews.push_back(view);
}

extern "C" void nppMacUnregisterSciView(void *view) {
    std::lock_guard<std::mutex> lk(sSciViewsLock);
    sSciViews.erase(std::remove(sSciViews.begin(), sSciViews.end(), view), sSciViews.end());
}

static bool isRegisteredSciView(uintptr_t handle) {
    std::lock_guard<std::mutex> lk(sSciViewsLock);
    for (void *v : sSciViews)
        if ((uintptr_t)v == handle) return true;
    return false;
}

@interface NSObject (PSNppSciViewMessage)
- (intptr_t)message:(unsigned int)msg wParam:(uintptr_t)wParam lParam:(intptr_t)lParam;
@end

extern "C" intptr_t nppMacSendMessage(uintptr_t handle, uint32_t msg,
                                      uintptr_t wParam, intptr_t lParam) {
#ifdef PS_DEBUG_PROPERTY
    if (msg == 4004 /*SETPROPERTY*/ || msg == 4008 /*GETPROPERTY*/ || msg == 4010 /*GETPROPERTYINT*/)
        NSLog(@"[PSdbg] msg=%u handle=%lx wParam='%s' lParam=%lx", msg, handle,
              wParam ? (const char *)wParam : "(null)", (unsigned long)lParam);
#endif
    ScopedGILDrop drop;
    if (handle && isRegisteredSciView(handle)) {
        // Plugin-owned ScintillaView: direct call, on the main thread.
        __block intptr_t result = 0;
        id view = (__bridge id)(void *)handle;
        void (^call)(void) = ^{ result = [view message:msg wParam:wParam lParam:lParam]; };
        if ([NSThread isMainThread]) call();
        else dispatch_sync(dispatch_get_main_queue(), call);
        return result;
    }
    if (!g_nppData._sendMessage) return 0;
    return g_nppData._sendMessage(handle, msg, wParam, lParam);
}

extern "C" int nppMacMessageBox(const char *text, const char *caption, unsigned flags) {
    ScopedGILDrop drop;   // an alert can sit open a long time
    __block NSModalResponse resp = NSAlertFirstButtonReturn;
    void (^show)(void) = ^{
        NSAlert *a = [NSAlert new];
        a.messageText = caption ? [NSString stringWithUTF8String:caption] : @"PythonScript";
        a.informativeText = text ? [NSString stringWithUTF8String:text] : @"";
        if ((flags & 0x000F) == 0x0004 /* MB_YESNO */) {
            [a addButtonWithTitle:@"Yes"];
            [a addButtonWithTitle:@"No"];
        } else if ((flags & 0x000F) == 0x0001 /* MB_OKCANCEL */) {
            [a addButtonWithTitle:@"OK"];
            [a addButtonWithTitle:@"Cancel"];
        } else {
            [a addButtonWithTitle:@"OK"];
        }
        if (flags & 0x0010) a.alertStyle = NSAlertStyleCritical;
        resp = [a runModal];
    };
    if ([NSThread isMainThread]) show();
    else dispatch_sync(dispatch_get_main_queue(), show);
    unsigned kind = flags & 0x000F;
    if (kind == 0x0004) return resp == NSAlertFirstButtonReturn ? 6 /*IDYES*/ : 7 /*IDNO*/;
    if (kind == 0x0001) return resp == NSAlertFirstButtonReturn ? 1 /*IDOK*/ : 2 /*IDCANCEL*/;
    return 1; /* IDOK */
}

extern "C" void nppMacGetKeyboardState(unsigned char *state) {
    if (!state) return;
    memset(state, 0, 256);
    NSEventModifierFlags f = [NSEvent modifierFlags];
    // Windows "Ctrl-click runs Edit Script": on the Mac keyboard both Control
    // and Command count as the modifier (Command is the native chord key).
    if (f & (NSEventModifierFlagControl | NSEventModifierFlagCommand)) state[0x11] |= 0x80; // VK_CONTROL
    if (f & NSEventModifierFlagShift)   state[0x10] |= 0x80; // VK_SHIFT
    if (f & NSEventModifierFlagOption)  state[0x12] |= 0x80; // VK_MENU
}

extern "C" void *nppMacCreateEvent(int manualReset, int initiallySignalled) {
    MacEvent *e = new MacEvent;
    e->tag = kEventTag;
    e->signalled = initiallySignalled != 0;
    e->manualReset = manualReset != 0;
    return e;
}

extern "C" void *nppMacCreateMutex(void) {
    MacMutex *mx = new MacMutex;
    mx->tag = kMutexTag;
    return mx;
}

extern "C" void nppMacReleaseMutex(void *h) {
    if (!h) return;
    MacMutex *mx = static_cast<MacMutex *>(h);
    if (mx->tag == kMutexTag) mx->m.unlock();
}

extern "C" void nppMacOpenURL(const char *url) {
    if (!url) return;
    NSString *s = [NSString stringWithUTF8String:url];
    dispatch_async(dispatch_get_main_queue(), ^{
        NSURL *u = [NSURL URLWithString:s] ?: [NSURL fileURLWithPath:s];
        if (u) [[NSWorkspace sharedWorkspace] openURL:u];
    });
}

extern "C" void nppMacRequestUserAttention(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSApp requestUserAttention:NSInformationalRequest];
    });
}

extern "C" void nppMacSetEvent(void *h) {
    if (!h) return;
    MacEvent *e = static_cast<MacEvent *>(h);
    {
        std::lock_guard<std::mutex> lk(e->m);
        e->signalled = true;
    }
    e->cv.notify_all();
}

extern "C" void nppMacResetEvent(void *h) {
    if (!h) return;
    MacEvent *e = static_cast<MacEvent *>(h);
    std::lock_guard<std::mutex> lk(e->m);
    e->signalled = false;
}

extern "C" uint32_t nppMacWaitEvent(void *h, uint32_t timeoutMs) {
    if (!h) return 0x102;
    // A mutex handle may arrive here via WaitForSingleObject(Ex) — the Win32
    // pattern MutexHolder uses. Dispatch on the tag.
    if (*static_cast<uint32_t *>(h) == kMutexTag) {
        static_cast<MacMutex *>(h)->m.lock();
        return 0;
    }
    MacEvent *e = static_cast<MacEvent *>(h);
    std::unique_lock<std::mutex> lk(e->m);
    auto consume = [&]() { if (!e->manualReset) e->signalled = false; };
    if (timeoutMs == 0xFFFFFFFFu) {
        e->cv.wait(lk, [&]{ return e->signalled; });
        consume();
        return 0;
    }
    if (!e->cv.wait_for(lk, std::chrono::milliseconds(timeoutMs), [&]{ return e->signalled; }))
        return 0x102;
    consume();
    return 0;
}

extern "C" void nppMacCloseEvent(void *h) {
    if (!h) return;
    if (*static_cast<uint32_t *>(h) == kMutexTag)
        delete static_cast<MacMutex *>(h);
    else
        delete static_cast<MacEvent *>(h);
}

extern "C" int nppMacCreateDirectoryTree(const char *path) {
    if (!path || !*path) return 0;
    std::string p(path);
    for (size_t i = 1; i < p.size(); ++i) {
        if (p[i] == '/') {
            p[i] = '\0';
            mkdir(p.c_str(), 0755);
            p[i] = '/';
        }
    }
    mkdir(p.c_str(), 0755);
    struct stat st;
    return stat(path, &st) == 0 && S_ISDIR(st.st_mode);
}

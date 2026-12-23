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
    std::mutex              m;
    std::condition_variable cv;
    bool signalled;
    bool manualReset;
};

} // namespace

extern "C" intptr_t nppMacSendMessage(uintptr_t handle, uint32_t msg,
                                      uintptr_t wParam, intptr_t lParam) {
    if (!g_nppData._sendMessage) return 0;
    ScopedGILDrop drop;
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
    e->signalled = initiallySignalled != 0;
    e->manualReset = manualReset != 0;
    return e;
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

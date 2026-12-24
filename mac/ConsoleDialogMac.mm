// PythonScript.macos — ConsoleDialogMac.mm
// The Python console panel (see ConsoleDialog.h). Output is a real
// ScintillaView created from the host's own class (NSClassFromString — the
// LuaScript.macos pattern), so scripts can drive it via `console.editor`.
// The view pointer is registered with nppMacRegisterSciView() so the
// SendMessage shim dispatches to it directly instead of asking the host.

#include "stdafx.h"

#import <Cocoa/Cocoa.h>

#include "ConsoleDialog.h"
#include "ConsoleInterface.h"
#include "ConfigFile.h"
#include "MenuManager.h"
#include "Scintilla.h"

extern "C" {
    void nppMacRegisterSciView(void *view);
    void nppMacUnregisterSciView(void *view);
}

extern NppData g_nppData;

namespace {

inline void runOnMain(void (^block)(void)) {
    if ([NSThread isMainThread]) block();
    else dispatch_sync(dispatch_get_main_queue(), block);
}

// Console output styles (on top of the default 0).
constexpr int kStyleCmd   = 36;   // echoed statements (grey)
constexpr int kStyleRun   = 37;   // colored output from console.run
constexpr int kStyleError = 38;   // tracebacks / stderr (red by default)

} // namespace

@interface NSObject (NppSciView)
- (sptr_t)message:(unsigned int)msg wParam:(uptr_t)wParam lParam:(sptr_t)lParam;
- (NSScrollView *)scrollView;
@end

@interface PSConsoleContainerView : NSView
@property (nonatomic, assign) NppPythonScript::ConsoleDialog *owner;  // unused for now
@end
@implementation PSConsoleContainerView {
    BOOL _lastVisible;
}
- (void)reportVisibility {
    BOOL vis = (self.window != nil) && !self.hiddenOrHasHiddenAncestor;
    if (vis != _lastVisible) {
        _lastVisible = vis;
        MenuManager *mm = MenuManager::getInstance();
        if (mm) mm->checkShowConsole(vis);
    }
}
- (void)viewDidHide { [super viewDidHide]; [self reportVisibility]; }
- (void)viewDidUnhide { [super viewDidUnhide]; [self reportVisibility]; }
- (void)viewDidMoveToWindow { [super viewDidMoveToWindow]; [self reportVisibility]; }
@end

@interface PSConsoleTarget : NSObject
@property (nonatomic, assign) NppPythonScript::ConsoleDialog *owner;
@end
@implementation PSConsoleTarget
- (void)runClicked:(id)sender {
    if (self.owner) self.owner->runStatement();
}
// ScintillaView delegate (informal): the input grows with its content.
- (void)notification:(SCNotification *)scn {
    if (!self.owner) return;
    if (scn->nmhdr.code == SCN_MODIFIED && scn->linesAdded != 0)
        self.owner->inputModified();
}
@end

namespace NppPythonScript
{

ConsoleDialog::ConsoleDialog()
    : m_console(NULL),
      m_standardPrompt(">>> "),
      m_continuePrompt("... "),
      m_currentPrompt(">>> "),
      m_created(false),
      m_runButtonIsRun(true),
      m_panelHandle(0),
      m_panelView(NULL),
      m_outputView(NULL),
      m_inputView(NULL),
      m_inputHeight(NULL),
      m_keyMonitor(NULL),
      m_promptLabel(NULL),
      m_runButton(NULL),
      m_objcTarget(NULL),
      m_historyPos(0),
      m_colorOutput(false),
      m_userColor(0x008000),      // green-ish default (BGR)
      m_customErrorColor(false),
      m_errorColor(0x0000FF)      // red (BGR)
{
    m_nppData = NppData();
}

ConsoleDialog::~ConsoleDialog()
{
    if (m_outputView) {
        nppMacUnregisterSciView(m_outputView);
    }
    // The host strong-retains the registered panel view for the lifetime of
    // the registration; our bridged retains are released here.
    runOnMain(^{
        if (m_panelHandle)
            SendMessage(m_nppData._nppHandle, NPPM_DMM_UNREGISTERPANEL, (WPARAM)m_panelHandle, 0);
        if (m_keyMonitor) {
            [NSEvent removeMonitor:(__bridge id)m_keyMonitor];
            CFBridgingRelease(m_keyMonitor);
        }
        if (m_outputView)  CFBridgingRelease(m_outputView);
        if (m_inputView)   CFBridgingRelease(m_inputView);
        if (m_inputHeight) CFBridgingRelease(m_inputHeight);
        if (m_promptLabel) CFBridgingRelease(m_promptLabel);
        if (m_runButton)   CFBridgingRelease(m_runButton);
        if (m_objcTarget)  CFBridgingRelease(m_objcTarget);
        if (m_panelView)   CFBridgingRelease(m_panelView);
    });
    m_panelView = m_outputView = m_inputView = m_inputHeight = m_keyMonitor = m_promptLabel = m_runButton = m_objcTarget = NULL;
    m_panelHandle = 0;
    m_created = false;
}

void ConsoleDialog::initDialog(HINSTANCE /*hInst*/, NppData& nppData, ConsoleInterface *console)
{
    m_nppData = nppData;
    m_console = console;

    ConfigFile *config = ConfigFile::getInstance();
    if (config) {
        const tstring &colorize = config->getSetting(_T("COLORIZEOUTPUT"));
        m_colorOutput = !colorize.empty() && colorize != _T("-1") && colorize != _T("0");
        if (m_colorOutput) m_userColor = atoi(colorize.c_str());
        const tstring &errCol = config->getSetting(_T("CUSTOMCONSOLEERRORCOLOR"));
        m_customErrorColor = !errCol.empty() && errCol != _T("-1");
        if (m_customErrorColor) m_errorColor = atoi(errCol.c_str());
    }

    runOnMain(^{ createPanel(); });
}

void ConsoleDialog::createPanel()
{
    // Main thread only; idempotent.
    if (m_created) return;

    Class sciClass = NSClassFromString(@"ScintillaView");
    if (!sciClass) return;

    id output = [[sciClass alloc] initWithFrame:NSMakeRect(0, 0, 600, 240)];
    [output setTranslatesAutoresizingMaskIntoConstraints:NO];

    PSConsoleTarget *target = [PSConsoleTarget new];
    target.owner = this;

    NSTextField *prompt = [NSTextField labelWithString:@">>>"];
    prompt.translatesAutoresizingMaskIntoConstraints = NO;
    prompt.font = [NSFont monospacedSystemFontOfSize:[NSFont smallSystemFontSize]
                                              weight:NSFontWeightRegular];
    prompt.textColor = [NSColor secondaryLabelColor];

    // Multi-line input: a real ScintillaView with python lexing. Return
    // runs, Shift+Return inserts a newline, Up/Down walk the history while
    // the input holds a single line. Grows with content up to 8 lines.
    id input = [[sciClass alloc] initWithFrame:NSMakeRect(0, 0, 400, 23)];
    [input setTranslatesAutoresizingMaskIntoConstraints:NO];

    NSButton *run = [NSButton buttonWithTitle:@"Run" target:target action:@selector(runClicked:)];
    run.translatesAutoresizingMaskIntoConstraints = NO;
    run.bezelStyle = NSBezelStyleRounded;
    run.controlSize = NSControlSizeSmall;
    run.keyEquivalent = @"";

    NSLayoutConstraint *inputHeight = nil;
    PSConsoleContainerView *panel = [[PSConsoleContainerView alloc] initWithFrame:NSMakeRect(0, 0, 600, 280)];
    panel.owner = this;
    [panel addSubview:output];
    [panel addSubview:prompt];
    [panel addSubview:input];
    [panel addSubview:run];
    [NSLayoutConstraint activateConstraints:@[
        [[output topAnchor] constraintEqualToAnchor:panel.topAnchor],
        [[output leadingAnchor] constraintEqualToAnchor:panel.leadingAnchor],
        [[output trailingAnchor] constraintEqualToAnchor:panel.trailingAnchor],
        [prompt.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor constant:6],
        [prompt.topAnchor constraintEqualToAnchor:[input topAnchor] constant:3],
        [[input topAnchor] constraintEqualToAnchor:[output bottomAnchor] constant:3],
        [[input leadingAnchor] constraintEqualToAnchor:prompt.trailingAnchor constant:4],
        [[input bottomAnchor] constraintEqualToAnchor:panel.bottomAnchor constant:-3],
        (inputHeight = [[input heightAnchor] constraintEqualToConstant:23]),
        [run.leadingAnchor constraintEqualToAnchor:[input trailingAnchor] constant:4],
        [run.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor constant:-4],
        [run.bottomAnchor constraintEqualToAnchor:[input bottomAnchor]],
        [run.widthAnchor constraintGreaterThanOrEqualToConstant:52],
    ]];

    // Output configuration: read-only, wrapped, monospaced, console styles.
    auto send = ^sptr_t(unsigned int m, uptr_t w, sptr_t l) {
        return [output message:m wParam:w lParam:l];
    };
    send(SCI_SETCODEPAGE, SC_CP_UTF8, 0);
    send(SCI_SETWRAPMODE, SC_WRAP_WORD, 0);
    send(SCI_SETHSCROLLBAR, 0, 0);
    send(SCI_SETMARGINWIDTHN, 0, 0);
    send(SCI_SETMARGINWIDTHN, 1, 0);
    send(SCI_SETMARGINWIDTHN, 2, 0);
    send(SCI_SETREADONLY, 1, 0);
    send(SCI_SETUNDOCOLLECTION, 0, 0);
    if ([output respondsToSelector:@selector(scrollView)]) {
        NSScrollView *sv = [output scrollView];
        sv.scrollerStyle = NSScrollerStyleLegacy;
        sv.autohidesScrollers = YES;
    }

    // Input configuration: python-lexed (host NPPM_CREATELEXER; 0 on hosts
    // without it — the input then stays plain), single-line look until the
    // content grows.
    auto sendIn = ^sptr_t(unsigned int m, uptr_t w, sptr_t l) {
        return [input message:m wParam:w lParam:l];
    };
    sendIn(SCI_SETCODEPAGE, SC_CP_UTF8, 0);
    sendIn(SCI_SETMARGINWIDTHN, 0, 0);
    sendIn(SCI_SETMARGINWIDTHN, 1, 0);
    sendIn(SCI_SETMARGINWIDTHN, 2, 0);
    sendIn(SCI_SETHSCROLLBAR, 0, 0);
    sendIn(SCI_SETVSCROLLBAR, 0, 0);
    intptr_t pyLexer = SendMessage(m_nppData._nppHandle, NPPM_CREATELEXER, 0, (LPARAM)"python");
    if (pyLexer) {
        sendIn(SCI_SETILEXER, 0, (sptr_t)pyLexer);
        sendIn(SCI_SETKEYWORDS, 0, (sptr_t)
            "False None True and as assert async await break class continue def del elif else "
            "except finally for from global if import in is lambda nonlocal not or pass raise "
            "return try while with yield match case");
    }
    if ([input respondsToSelector:@selector(scrollView)]) {
        NSScrollView *sv = [input scrollView];
        sv.scrollerStyle = NSScrollerStyleLegacy;
        sv.autohidesScrollers = YES;
    }
    if ([input respondsToSelector:@selector(setDelegate:)])
        [input performSelector:@selector(setDelegate:) withObject:target];

    // Return runs (Shift+Return inserts a newline); Up/Down recall history
    // while the input is a single line; the autocompletion list, when
    // active, keeps all three keys.
    id monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
                                                       handler:^NSEvent *(NSEvent *ev) {
        NSView *fr = (NSView *)[[input window] firstResponder];
        if (![fr isKindOfClass:[NSView class]] || ![fr isDescendantOf:(NSView *)input])
            return ev;
        if ([input message:SCI_AUTOCACTIVE wParam:0 lParam:0])
            return ev;
        switch (ev.keyCode) {
            case 36:   // Return
            case 76:   // keypad Enter
                if (ev.modifierFlags & NSEventModifierFlagShift) return ev;
                this->runStatement();
                return nil;
            case 126:  // Up
                return this->historyMove(-1) ? nil : ev;
            case 125:  // Down
                return this->historyMove(+1) ? nil : ev;
            default:
                return ev;
        }
    }];

    m_outputView  = (void *)CFBridgingRetain(output);
    m_inputView   = (void *)CFBridgingRetain(input);
    m_inputHeight = (void *)CFBridgingRetain(inputHeight);
    m_keyMonitor  = (void *)CFBridgingRetain(monitor);
    m_promptLabel = (void *)CFBridgingRetain(prompt);
    m_runButton   = (void *)CFBridgingRetain(run);
    m_objcTarget  = (void *)CFBridgingRetain(target);
    m_panelView   = (void *)CFBridgingRetain(panel);

    nppMacRegisterSciView(m_outputView);

    // Fleet-standard docking registration (same as Finder/LuaScript/
    // Markdown Panel): NPPM_DMM_REGISTERPANEL with the panel title, plus
    // NPPM_DMM_SETPANELINFO restore metadata (dlgID = "Show Console"
    // FuncItem). No dock-side hint — the host's remembered-side mechanism
    // owns the side (first run opens right, like every other plugin panel).
    intptr_t handle = SendMessage(m_nppData._nppHandle, NPPM_DMM_REGISTERPANEL,
                                  (WPARAM)(__bridge void *)panel, (LPARAM)"Python");
    if (handle > 0) {
        m_panelHandle = (uint64_t)handle;
        NppPanelInfo info;
        info.moduleName = "PythonScript";
        info.cmdIndex   = 1;              // FuncItem index of Show Console
        SendMessage(m_nppData._nppHandle, NPPM_DMM_SETPANELINFO,
                    (WPARAM)m_panelHandle, (LPARAM)&info);
    }

    m_created = (m_panelHandle != 0);
    NSLog(@"[PythonScript] console panel %s (handle %llu)",
          m_created ? "registered" : "REGISTRATION FAILED", (unsigned long long)m_panelHandle);

    // Style both views from the host's current editor theme (light/dark).
    applyTheme();

    // Flush anything written before the panel existed.
    for (auto &p : m_pending)
        appendWithStyle(p.first, p.second.size(), p.second.c_str());
    m_pending.clear();
}

void ConsoleDialog::applyTheme()
{
    if (!m_outputView || !m_inputView) return;
    runOnMain(^{
        // The host's editor default colors follow the active theme (and the
        // light/dark flip); chrome-level dark state picks the palettes.
        bool dark = SendMessage(m_nppData._nppHandle, NPPM_ISDARKMODEENABLED, 0, 0) != 0;
        int fore = (int)SendMessage(m_nppData._nppHandle, NPPM_GETEDITORDEFAULTFOREGROUNDCOLOR, 0, 0);
        int back = (int)SendMessage(m_nppData._nppHandle, NPPM_GETEDITORDEFAULTBACKGROUNDCOLOR, 0, 0);
        if (fore == 0 && back == 0) {
            // Pre-1.1.5 host: these messages are not dispatched there and
            // both return 0 (black-on-black). Read the live theme off the
            // host's own editor view instead — STYLE_DEFAULT carries the
            // same colors on every host version.
            fore = (int)SendMessage(m_nppData._scintillaMainHandle,
                                    SCI_STYLEGETFORE, STYLE_DEFAULT, 0);
            back = (int)SendMessage(m_nppData._scintillaMainHandle,
                                    SCI_STYLEGETBACK, STYLE_DEFAULT, 0);
            if (fore == 0 && back == 0) { fore = 0x000000; back = 0xFFFFFF; }
        }
        // Dark token palette whenever the text actually sits on a dark
        // background: covers old hosts where NPPM_ISDARKMODEENABLED is not
        // dispatched (returns 0) and dark editor themes in light app mode.
        if (!dark) {
            int luma = (back & 0xFF) * 299 + ((back >> 8) & 0xFF) * 587
                     + ((back >> 16) & 0xFF) * 114;   // BGR, 0..255000
            dark = luma < 128000;
        }

        id views[2] = { (__bridge id)m_outputView, (__bridge id)m_inputView };
        for (id v : views) {
            auto send = ^sptr_t(unsigned int m, uptr_t w, sptr_t l) {
                return [v message:m wParam:w lParam:l];
            };
            send(SCI_STYLESETFONT, STYLE_DEFAULT, (sptr_t)"Menlo");
            send(SCI_STYLESETSIZE, STYLE_DEFAULT, 11);
            send(SCI_STYLESETFORE, STYLE_DEFAULT, fore);
            send(SCI_STYLESETBACK, STYLE_DEFAULT, back);
            send(SCI_STYLECLEARALL, 0, 0);
            send(SCI_SETCARETFORE, (uptr_t)fore, 0);
            send(SCI_SETSELBACK, 1, dark ? 0x585858 : 0xE0E0E0);
        }

        // Output console styles.
        auto out = ^sptr_t(unsigned int m, uptr_t w, sptr_t l) {
            return [(__bridge id)m_outputView message:m wParam:w lParam:l];
        };
        out(SCI_STYLESETFORE, kStyleCmd, dark ? 0x9B9B9B : 0x808080);      // echo
        out(SCI_STYLESETFORE, kStyleRun, m_colorOutput ? m_userColor
                                                       : (dark ? 0xD0D0D0 : 0x000000));
        out(SCI_STYLESETFORE, kStyleError, m_customErrorColor ? m_errorColor
                                                              : (dark ? 0x5050FF : 0x0000FF));

        // Input python palette (BGR), light = classic N++, dark = VS-dark-ish.
        struct PS { int style; int light; int dark; int bold; };
        static const PS kPyStyles[] = {
            { 1,  0x008000, 0x55996A, 0 },  // comment
            { 12, 0x008000, 0x55996A, 0 },  // comment block
            { 2,  0x808000, 0xA8CEB5, 0 },  // number
            { 3,  0x808080, 0x7891CE, 0 },  // string
            { 4,  0x808080, 0x7891CE, 0 },  // character
            { 6,  0x808080, 0x7891CE, 0 },  // triple
            { 7,  0x808080, 0x7891CE, 0 },  // triple double
            { 5,  0xFF0000, 0xD69C56, 1 },  // keyword
            { 14, 0xFF0000, 0xD69C56, 1 },  // keyword 2
            { 15, 0x0080FF, 0xAADCDC, 0 },  // decorator
        };
        auto in = ^sptr_t(unsigned int m, uptr_t w, sptr_t l) {
            return [(__bridge id)m_inputView message:m wParam:w lParam:l];
        };
        for (const PS &st : kPyStyles) {
            in(SCI_STYLESETFONT, (uptr_t)st.style, (sptr_t)"Menlo");
            in(SCI_STYLESETSIZE, (uptr_t)st.style, 11);
            in(SCI_STYLESETFORE, (uptr_t)st.style, dark ? st.dark : st.light);
            in(SCI_STYLESETBACK, (uptr_t)st.style, back);
            if (st.bold) in(SCI_STYLESETBOLD, (uptr_t)st.style, 1);
        }

        // The container shows through in the small gaps between the views.
        NSView *panel = (__bridge NSView *)m_panelView;
        panel.wantsLayer = YES;
        panel.layer.backgroundColor = [NSColor colorWithSRGBRed:((back) & 0xFF) / 255.0
                                                          green:((back >> 8) & 0xFF) / 255.0
                                                           blue:((back >> 16) & 0xFF) / 255.0
                                                          alpha:1.0].CGColor;
    });
}


HWND ConsoleDialog::getScintillaHwnd()
{
    return (HWND)(uintptr_t)m_outputView;
}

void ConsoleDialog::doDialog()
{
    runOnMain(^{
        if (!m_created) createPanel();
        if (m_panelHandle)
            SendMessage(m_nppData._nppHandle, NPPM_DMM_SHOWPANEL, (WPARAM)m_panelHandle, 0);
    });
}

void ConsoleDialog::hide()
{
    runOnMain(^{
        if (m_panelHandle)
            SendMessage(m_nppData._nppHandle, NPPM_DMM_HIDEPANEL, (WPARAM)m_panelHandle, 0);
    });
}

void ConsoleDialog::appendWithStyle(int style, size_t length, const char *text)
{
    if (!length || !text) return;
    if (!m_outputView) {
        m_pending.emplace_back(style, std::string(text, length));
        fprintf(stderr, "[PythonScript] %.*s", (int)length, text);
        return;
    }
    std::string copy(text, length);
    runOnMain(^{
        id output = (__bridge id)m_outputView;
        [output message:SCI_SETREADONLY wParam:0 lParam:0];
        sptr_t start = [output message:SCI_GETLENGTH wParam:0 lParam:0];
        [output message:SCI_APPENDTEXT wParam:copy.size() lParam:(sptr_t)copy.data()];
        if (style != 0) {
            [output message:SCI_STARTSTYLING wParam:(uptr_t)start lParam:0];
            [output message:SCI_SETSTYLING wParam:copy.size() lParam:style];
        }
        [output message:SCI_SETREADONLY wParam:1 lParam:0];
        [output message:SCI_DOCUMENTEND wParam:0 lParam:0];
        [output message:SCI_SCROLLCARET wParam:0 lParam:0];
    });
}

void ConsoleDialog::writeCmdText(size_t length, const char *text)   { appendWithStyle(0, length, text); }
void ConsoleDialog::writeText(size_t length, const char *text)      { appendWithStyle(0, length, text); }
void ConsoleDialog::writeColoredText(size_t length, const char *text)
{ appendWithStyle(m_colorOutput ? kStyleRun : 0, length, text); }
void ConsoleDialog::writeError(size_t length, const char *text)     { appendWithStyle(kStyleError, length, text); }

void ConsoleDialog::clearText()
{
    m_pending.clear();
    if (!m_outputView) return;
    runOnMain(^{
        id output = (__bridge id)m_outputView;
        [output message:SCI_SETREADONLY wParam:0 lParam:0];
        [output message:SCI_CLEARALL wParam:0 lParam:0];
        [output message:SCI_SETREADONLY wParam:1 lParam:0];
    });
}

void ConsoleDialog::setPrompt(std::string prompt)
{
    m_currentPrompt = prompt;
    if (!m_promptLabel) return;
    std::string copy(prompt);
    // Trailing space looks wrong in a label.
    while (!copy.empty() && copy.back() == ' ') copy.pop_back();
    dispatch_async(dispatch_get_main_queue(), ^{
        ((__bridge NSTextField *)m_promptLabel).stringValue =
            [NSString stringWithUTF8String:copy.c_str()] ?: @">>>";
    });
}

void ConsoleDialog::giveInputFocus()
{
    if (!m_inputView) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSView *input = (__bridge NSView *)m_inputView;
        if (input.window) [input.window makeFirstResponder:input];
    });
}

void ConsoleDialog::runEnabled(bool enabled)
{
    m_runButtonIsRun = enabled;
    if (!m_runButton) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        ((__bridge NSButton *)m_runButton).title = enabled ? @"Run" : @"Stop";
    });
}

void ConsoleDialog::historyAdd(const char *line)
{
    if (!line || !*line) return;
    if (m_history.empty() || m_history.back() != line)
        m_history.push_back(line);
    if (m_history.size() > 50)
        m_history.erase(m_history.begin());
    m_historyPos = m_history.size();   // reset to "after the newest"
}

void ConsoleDialog::inputModified()
{
    // Main thread (Scintilla delegate). Grow/shrink between 1 and 8 lines.
    if (!m_inputView || !m_inputHeight) return;
    id input = (__bridge id)m_inputView;
    sptr_t lines = [input message:SCI_GETLINECOUNT wParam:0 lParam:0];
    if (lines > 8) lines = 8;
    if (lines < 1) lines = 1;
    sptr_t lineH = [input message:SCI_TEXTHEIGHT wParam:1 lParam:0];
    NSLayoutConstraint *c = (__bridge NSLayoutConstraint *)m_inputHeight;
    CGFloat wanted = lines * lineH + 6;
    if (c.constant != wanted) c.constant = wanted;
    [input message:SCI_SETVSCROLLBAR wParam:(lines >= 8) lParam:0];
}

bool ConsoleDialog::historyMove(int direction)
{
    // Main thread (key monitor). Only when the input holds a single line —
    // in a multi-line block the arrows must navigate the text.
    if (!m_inputView || m_history.empty()) return false;
    id input = (__bridge id)m_inputView;
    if ([input message:SCI_GETLINECOUNT wParam:0 lParam:0] > 1) return false;

    if (direction < 0) {
        if (m_historyPos == 0) return true;   // at the oldest: swallow the key
        --m_historyPos;
    } else {
        if (m_historyPos >= m_history.size()) return true;
        ++m_historyPos;
    }
    std::string text = (m_historyPos < m_history.size()) ? m_history[m_historyPos] : std::string();
    [input message:SCI_SETTEXT wParam:0 lParam:(sptr_t)text.c_str()];
    [input message:SCI_DOCUMENTEND wParam:0 lParam:0];
    [input message:SCI_EMPTYUNDOBUFFER wParam:0 lParam:0];
    inputModified();
    return true;
}

void ConsoleDialog::runStatement()
{
    // Main thread (UI action).
    if (!m_runButtonIsRun) { stopStatement(); return; }
    if (!m_inputView || !m_console) return;

    id input = (__bridge id)m_inputView;
    sptr_t length = [input message:SCI_GETLENGTH wParam:0 lParam:0];
    std::string statement((size_t)length, '\0');
    if (length)
        [input message:SCI_GETTEXT wParam:(uptr_t)(length + 1) lParam:(sptr_t)&statement[0]];
    // Normalize line endings.
    statement.erase(std::remove(statement.begin(), statement.end(), '\r'), statement.end());

    // Echo with per-line prompts, then feed the interpreter line by line —
    // exactly what typing the lines into the REPL would do, so compound
    // statements and pasted blocks behave identically.
    std::vector<std::string> lines;
    size_t start = 0;
    for (;;) {
        size_t nl = statement.find('\n', start);
        if (nl == std::string::npos) { lines.push_back(statement.substr(start)); break; }
        lines.push_back(statement.substr(start, nl - start));
        start = nl + 1;
    }

    std::string echo;
    for (size_t i = 0; i < lines.size(); ++i)
        echo += (i == 0 ? m_currentPrompt : m_continuePrompt) + lines[i] + "\n";
    writeCmdText(echo.size(), echo.c_str());

    if (!statement.empty())
        historyAdd(statement.c_str());

    [input message:SCI_CLEARALL wParam:0 lParam:0];
    [input message:SCI_EMPTYUNDOBUFFER wParam:0 lParam:0];
    inputModified();

    for (const std::string &line : lines)
        m_console->runStatement(line.c_str());
}

void ConsoleDialog::stopStatement()
{
    if (m_console) m_console->stopStatement();
}

}

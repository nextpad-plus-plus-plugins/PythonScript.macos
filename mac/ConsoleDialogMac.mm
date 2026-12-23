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

@interface PSConsoleTarget : NSObject <NSComboBoxDelegate, NSControlTextEditingDelegate>
@property (nonatomic, assign) NppPythonScript::ConsoleDialog *owner;
@end
@implementation PSConsoleTarget
- (void)runClicked:(id)sender {
    if (self.owner) self.owner->runStatement();
}
- (BOOL)control:(NSControl *)control textView:(NSTextView *)tv doCommandBySelector:(SEL)sel {
    if (sel == @selector(insertNewline:)) {
        if (self.owner) self.owner->runStatement();
        return YES;
    }
    return NO;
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
      m_inputCombo(NULL),
      m_promptLabel(NULL),
      m_runButton(NULL),
      m_objcTarget(NULL),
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
        if (m_outputView)  CFBridgingRelease(m_outputView);
        if (m_inputCombo)  CFBridgingRelease(m_inputCombo);
        if (m_promptLabel) CFBridgingRelease(m_promptLabel);
        if (m_runButton)   CFBridgingRelease(m_runButton);
        if (m_objcTarget)  CFBridgingRelease(m_objcTarget);
        if (m_panelView)   CFBridgingRelease(m_panelView);
    });
    m_panelView = m_outputView = m_inputCombo = m_promptLabel = m_runButton = m_objcTarget = NULL;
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

    NSComboBox *input = [[NSComboBox alloc] initWithFrame:NSMakeRect(0, 0, 400, 24)];
    input.translatesAutoresizingMaskIntoConstraints = NO;
    input.usesDataSource = NO;
    input.completes = NO;
    input.delegate = target;
    input.font = [NSFont monospacedSystemFontOfSize:[NSFont smallSystemFontSize]
                                             weight:NSFontWeightRegular];

    NSButton *run = [NSButton buttonWithTitle:@"Run" target:target action:@selector(runClicked:)];
    run.translatesAutoresizingMaskIntoConstraints = NO;
    run.bezelStyle = NSBezelStyleRounded;
    run.controlSize = NSControlSizeSmall;
    run.keyEquivalent = @"";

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
        [prompt.centerYAnchor constraintEqualToAnchor:input.centerYAnchor],
        [[input topAnchor] constraintEqualToAnchor:[output bottomAnchor] constant:3],
        [[input leadingAnchor] constraintEqualToAnchor:prompt.trailingAnchor constant:4],
        [[input bottomAnchor] constraintEqualToAnchor:panel.bottomAnchor constant:-3],
        [run.leadingAnchor constraintEqualToAnchor:[input trailingAnchor] constant:4],
        [run.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor constant:-4],
        [run.centerYAnchor constraintEqualToAnchor:input.centerYAnchor],
        [run.widthAnchor constraintGreaterThanOrEqualToConstant:52],
    ]];

    // Output configuration: read-only, wrapped, monospaced, console styles.
    auto send = ^sptr_t(unsigned int m, uptr_t w, sptr_t l) {
        return [output message:m wParam:w lParam:l];
    };
    send(SCI_SETCODEPAGE, SC_CP_UTF8, 0);
    send(SCI_STYLESETFONT, STYLE_DEFAULT, (sptr_t)"Menlo");
    send(SCI_STYLESETSIZE, STYLE_DEFAULT, 11);
    send(SCI_STYLECLEARALL, 0, 0);
    send(SCI_STYLESETFORE, kStyleCmd, 0x808080);                       // grey echo
    send(SCI_STYLESETFORE, kStyleRun, m_colorOutput ? m_userColor : 0x000000);
    send(SCI_STYLESETFORE, kStyleError, m_customErrorColor ? m_errorColor : 0x0000FF);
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

    m_outputView  = (void *)CFBridgingRetain(output);
    m_inputCombo  = (void *)CFBridgingRetain(input);
    m_promptLabel = (void *)CFBridgingRetain(prompt);
    m_runButton   = (void *)CFBridgingRetain(run);
    m_objcTarget  = (void *)CFBridgingRetain(target);
    m_panelView   = (void *)CFBridgingRetain(panel);

    nppMacRegisterSciView(m_outputView);

    // Windows-named docking registration: bottom by default, with
    // visible-at-quit restore metadata (dlgID = "Show Console" FuncItem).
    tTbData data{};
    data.hClient = (__bridge void *)panel;
    data.pszName = "Python";
    data.dlgID = 1;                       // FuncItem index of Show Console
    data.uMask = DWS_DF_CONT_BOTTOM;
    data.pszModuleName = "PythonScript";
    intptr_t handle = SendMessage(m_nppData._nppHandle, NPPM_DMMREGASDCKDLG, 0, (LPARAM)&data);
    if (handle > 0) m_panelHandle = (uint64_t)handle;

    m_created = (m_panelHandle != 0);
    NSLog(@"[PythonScript] console panel %s (handle %llu)",
          m_created ? "registered" : "REGISTRATION FAILED", (unsigned long long)m_panelHandle);

    // Flush anything written before the panel existed.
    for (auto &p : m_pending)
        appendWithStyle(p.first, p.second.size(), p.second.c_str());
    m_pending.clear();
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
    if (!m_inputCombo) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSComboBox *input = (__bridge NSComboBox *)m_inputCombo;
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
    if (!m_history.empty() && m_history.back() == line) return;
    m_history.push_back(line);
    if (!m_inputCombo) return;
    NSString *s = [NSString stringWithUTF8String:line] ?: @"";
    dispatch_async(dispatch_get_main_queue(), ^{
        NSComboBox *input = (__bridge NSComboBox *)m_inputCombo;
        // Newest first in the dropdown, no duplicates.
        [input removeItemWithObjectValue:s];
        [input insertItemWithObjectValue:s atIndex:0];
        while (input.numberOfItems > 50)
            [input removeItemAtIndex:input.numberOfItems - 1];
    });
}

void ConsoleDialog::runStatement()
{
    // Main thread (UI action).
    if (!m_runButtonIsRun) { stopStatement(); return; }
    if (!m_inputCombo || !m_console) return;

    NSComboBox *input = (__bridge NSComboBox *)m_inputCombo;
    std::string statement = input.stringValue.UTF8String ?: "";

    // Echo "<prompt><statement>\n" into the output, like the Windows console.
    std::string echo = m_currentPrompt + statement + "\n";
    writeCmdText(echo.size(), echo.c_str());

    historyAdd(statement.c_str());
    input.stringValue = @"";

    m_console->runStatement(statement.c_str());
}

void ConsoleDialog::stopStatement()
{
    if (m_console) m_console->stopStatement();
}

}

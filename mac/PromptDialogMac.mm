// PythonScript.macos — PromptDialogMac.mm
// notepad.prompt(): a modal NSAlert with a text field, replacing the Win32
// dialog resource. Always runs on the main thread; callers hold a GILRelease
// around showPrompt (NotepadPlusWrapper::prompt), so Python callbacks keep
// working while the sheet is up.

#include "stdafx.h"

#import <Cocoa/Cocoa.h>

#include "PromptDialog.h"

PromptDialog::PromptDialog(HINSTANCE hInst, HWND hNotepad)
    : m_hInst(hInst), m_hNotepad(hNotepad), m_result(RESULT_CANCEL), m_hSelf(0)
{
}

PromptDialog::~PromptDialog()
{
}

PromptDialog::PROMPT_RESULT PromptDialog::showPrompt(const char *prompt, const char *title, const char *initial)
{
    __block PROMPT_RESULT result = RESULT_CANCEL;
    __block std::string value;
    NSString *nsPrompt  = prompt  ? [NSString stringWithUTF8String:prompt]  : @"";
    NSString *nsTitle   = title   ? [NSString stringWithUTF8String:title]   : @"Python Script";
    NSString *nsInitial = initial ? [NSString stringWithUTF8String:initial] : @"";

    void (^show)(void) = ^{
        NSAlert *alert = [NSAlert new];
        alert.messageText = nsTitle;
        alert.informativeText = nsPrompt;
        [alert addButtonWithTitle:@"OK"];
        [alert addButtonWithTitle:@"Cancel"];

        NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 320, 24)];
        field.stringValue = nsInitial;
        alert.accessoryView = field;
        alert.window.initialFirstResponder = field;

        if ([alert runModal] == NSAlertFirstButtonReturn) {
            result = RESULT_OK;
            value = field.stringValue.UTF8String ?: "";
        }
    };
    if ([NSThread isMainThread]) show();
    else dispatch_sync(dispatch_get_main_queue(), show);

    m_result = result;
    m_value = value;
    return result;
}

// Win32 dialog-proc entry points: unused on macOS, kept for the header.
INT_PTR PromptDialog::dlgProc(HWND, UINT, WPARAM, LPARAM) { return 0; }
INT_PTR PromptDialog::runDlgProc(HWND, UINT, WPARAM, LPARAM) { return 0; }

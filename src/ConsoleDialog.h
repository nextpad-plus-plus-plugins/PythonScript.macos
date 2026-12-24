// PythonScript.macos — ConsoleDialog.h (macOS rewrite)
//
// The Python console panel: a docked view with a read-only Scintilla output
// (a real ScintillaView from the host's own class, so `console.editor`
// scripting works), a ">>>"/"..." prompt label, a combo-box input with
// history, and a Run/Stop button. Docking goes through the Windows-named
// tTbData surface (NPPM_DMMREGASDCKDLG), which also gives the panel
// visible-at-quit restore. Implementation: mac/ConsoleDialogMac.mm.
#ifndef _CONSOLEDIALOG_H
#define _CONSOLEDIALOG_H

struct SCNotification;
struct NppData;

namespace NppPythonScript
{

class ConsoleInterface;

class ConsoleDialog
{
public:
	ConsoleDialog();
	ConsoleDialog(const ConsoleDialog& other) = delete;
	ConsoleDialog& operator = (const ConsoleDialog&) = delete;
	~ConsoleDialog();

	void initDialog(HINSTANCE hInst, NppData& nppData, ConsoleInterface *console);

	void doDialog();
	void hide();
	bool isCreated() const { return m_created; }

	void writeCmdText(size_t length, const char *text);
	void writeText(size_t length, const char *text);
	void writeColoredText(size_t length, const char *text);
	void writeError(size_t length, const char *text);
	void clearText();
	void setPrompt(std::string prompt);
	std::string getStandardPrompt() { return m_standardPrompt; }
	std::string getContinuePrompt() { return m_continuePrompt; }
	HWND getScintillaHwnd();

	void giveInputFocus();

	void runEnabled(bool enabled);

	// Called by the input UI (mac layer).
	void runStatement();
	void stopStatement();
	void historyAdd(const char *line);
	void inputModified();            // grow/shrink the input (1..8 lines)
	bool historyMove(int direction); // -1 older, +1 newer; false = not applicable

	// Re-style output/input from the host's current editor theme (light or
	// dark). Called at creation and on NPPN_WORDSTYLESUPDATED /
	// NPPN_DARKMODECHANGED.
	void applyTheme();

	NppData m_nppData;

private:
	void createPanel();                   // main thread
	void appendWithStyle(int style, size_t length, const char *text);

	ConsoleInterface *m_console;
	std::string m_standardPrompt;
	std::string m_continuePrompt;
	std::string m_currentPrompt;

	bool m_created;
	bool m_runButtonIsRun;
	uint64_t m_panelHandle;               // docking handle

	// Objective-C pieces, type-erased (NSView*, ScintillaView*,
	// NSTextField*, NSButton*, target object).
	void *m_panelView;
	void *m_outputView;
	void *m_inputView;        // ScintillaView: multi-line, python-lexed
	void *m_inputHeight;      // NSLayoutConstraint, grows 1..8 lines
	void *m_keyMonitor;       // NSEvent local monitor (Return/Up/Down)
	void *m_promptLabel;
	void *m_runButton;
	void *m_objcTarget;

	std::vector<std::string> m_history;
	size_t m_historyPos;
	// Output written before the panel exists (buffered, flushed on create).
	std::vector<std::pair<int, std::string> > m_pending;

	bool m_colorOutput;                   // COLORIZEOUTPUT != -1
	int  m_userColor;                     // COLORREF (0xBBGGRR)
	bool m_customErrorColor;              // CUSTOMCONSOLEERRORCOLOR != -1
	int  m_errorColor;                    // COLORREF (0xBBGGRR)
};

enum ErrorLevel
{
	EL_UNSET,
	EL_INFO,
	EL_WARNING,
	EL_ERROR
};

}

#endif

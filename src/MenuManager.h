// PythonScript.macos — MenuManager.h (macOS rewrite)
//
// Same responsibilities as the upstream Win32 MenuManager (HMENU surgery,
// WM_COMMAND subclassing, dynamic command IDs), rebuilt on the host's real
// NSMenu: the plugin submenu's items carry tag == FuncItem._cmdID, so items
// are addressed by tag; the Scripts submenu is a plugin-owned NSMenu with a
// lazy NSMenuDelegate; dynamically added entries use plain target/action —
// no command-ID allocation and no window subclassing exist or are needed.
// Implementation: mac/MenuManagerMac.mm.
#ifndef _MENUMANAGER_H
#define _MENUMANAGER_H

#ifndef _PYTHONSCRIPT_H
#include "PythonScript.h"
#endif

struct ShortcutKey;
struct FuncItem;

class MenuManager
{
public:
	~MenuManager();

	typedef std::vector<std::pair<tstring, void (*)()> > ItemVectorTD;
	typedef void (*runScriptIDFunc)(idx_t);
	typedef void (*runScriptFunc)(const TCHAR *, bool, HANDLE, bool);

	static MenuManager* create(HWND hNotepad, HINSTANCE hInst, runScriptFunc runScript);
	static void destroyForTests() { delete s_menuManager; s_menuManager = NULL; }
	static MenuManager* getInstance();
	static void         deleteInstance();

	void stopScriptEnabled(bool enabled);

	FuncItem* getFuncItemArray(int *nbF, ItemVectorTD items, runScriptIDFunc runScript,
	                           idx_t dynamicStartIndex, idx_t scriptsMenuIndex,
	                           idx_t stopScriptIndex, idx_t runPreviousIndex);
	FuncItem* getFuncItems() { return m_funcItems; }

	bool populateScriptsMenu();
	void reconfigure();
	void refreshScriptsMenu();

	void configureToolbarIcons();

	// By-name command lookup for notepad.runMenuCommand/runPluginCommand.
	// Returns an opaque 1-based token; 0 = not found. performFoundCommand()
	// triggers the found item on the main thread.
	idx_t findPluginCommand(const TCHAR *pluginName, const TCHAR *menuOption, bool refreshCache);
	idx_t findMenuCommand(const TCHAR *menuName, const TCHAR *menuOption, bool refreshCache);
	void  performFoundCommand(idx_t token);

	void updatePreviousScript(const TCHAR *filename);
	void updateShortcut(UINT cmdID, ShortcutKey* key);   // dormant on macOS (NPPN_SHORTCUTREMAPPED never fires)
	void initPreviousScript();

	void idsInitialised();           // no dynamic command IDs on macOS: no-op

	BOOL processWmCommand(WPARAM wParam, LPARAM lParam); // never arrives on macOS
	idx_t getOriginalCommandID(idx_t scriptNumber);

	// Called from the Scripts-submenu / dynamic-item targets (mac layer).
	void runScriptNumber(idx_t number);
	void runToolbarScript(idx_t number);
	void runScriptPath(const TCHAR *path);

	const tstring& machineScriptsPath() const { return m_machineScriptsPath; }
	const tstring& userScriptsPath() const { return m_userScriptsPath; }

	static bool s_menuItemClicked;

	void checkShowConsole(bool checked);
	static bool s_menuItemConsoleChecked;

private:
	MenuManager() = delete;
	MenuManager(HWND hNotepad, HINSTANCE hInst, runScriptFunc runScript);

	// Finds this plugin's NSMenu under the Plugins menu (by tag lookup of our
	// first real FuncItem cmdID). Returns NULL until the host built it.
	void *ourMenu();                              // NSMenu*, bridged
	void *itemWithCmdID(int cmdID);               // NSMenuItem*, bridged
	void rebuildDynamicEntries();                 // reconfigure() worker

	runScriptFunc m_runScript;
	static runScriptIDFunc s_runScript;

	static MenuManager* s_menuManager;

	HWND        m_hNotepad;
	HINSTANCE   m_hInst;
	idx_t       m_dynamicStartIndex;     // FuncItem index of the first menu script
	size_t      m_originalDynamicCount;  // menu scripts present at startup (slots with FuncItems)
	size_t      m_originalToolbarCount;  // toolbar scripts present at startup
	idx_t       m_toolbarStartIndex;     // FuncItem index of the first toolbar script
	idx_t       m_scriptsMenuIndex;      // FuncItem index of the separator before Configuration
	idx_t       m_stopScriptIndex;
	idx_t       m_runPreviousIndex;
	idx_t       m_showConsoleIndex;
	FuncItem*   m_funcItems;
	int         m_funcItemCount;
	tstring     m_machineScriptsPath;
	tstring     m_userScriptsPath;
	tstring     m_previousRunFilename;

	// Opaque cache for find*Command tokens (NSMenuItem*, retained via bridge).
	std::vector<void*> m_foundCommands;
	std::map<std::pair<tstring, tstring>, idx_t> m_menuCommandCache;
	std::map<std::pair<tstring, tstring>, idx_t> m_pluginCommandCache;

	// Objective-C helpers (PSMenuTarget / scripts-menu delegate), type-erased.
	void *m_objcTarget;
	void *m_scriptsMenuItem;      // NSMenuItem* "Scripts"
	std::vector<void*> m_dynamicItems;  // NSMenuItems we added in reconfigure()
};

#endif // _MENUMANAGER_H

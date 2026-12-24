// PythonScript.macos — PluginMain.mm
// Plugin contract (setInfo/getName/getFuncsArray/beNotified/messageProc),
// ported from upstream PythonScript.cpp with the Win32 surfaces replaced:
// NSSavePanel for New Script, std::thread for the shutdown worker, NSAlert
// About box, and the mac MenuManager/ConsoleDialog/ConfigDialog.

#include "stdafx.h"

#import <Cocoa/Cocoa.h>

#include "Scintilla.h"
#include "WcharMbcsConverter.h"
#include "PythonHandler.h"
#include "PythonConsole.h"
#include "MenuManager.h"
#include "ConfigFile.h"
#include "HelpController.h"
#include "PythonScript.h"
#include "PythonScriptVersion.h"
#include "PythonScript/NppPythonScript.h"
#include "ReplacementContainer.h"
#include "GILManager.h"
#include "MainThread.h"
#include "ScintillaCallbackCounter.h"
#include "ConfigDialogMac.h"

#include <thread>

#define CHECK_INITIALISED()  if (!g_initialised) initialisePython()

/* Global data */
NppData g_nppData;                 // used by nppMacSendMessage (MacShimSupport.mm)
static FuncItem *funcItem = NULL;

static boost::shared_ptr<NppPythonScript::PythonConsole> g_console;
static bool g_bToggleConsoleFlag = false;

// Paths
static char g_pluginDir[MAX_PATH];     // plugins base dir
static char g_configDir[MAX_PATH];     // plugins/Config
static tstring g_previousScript;

static bool g_infoSet = false;
static bool g_initialised = false;
static bool previousScript_clicked = false;

static NppPythonScript::PythonHandler *pythonHandler = NULL;

static void doAbout();
static void newScript();
static void toggleConsole();
static void showConfigDlg();
static void stopScript();
static void runScriptNumber(idx_t number);
static void runScript(const TCHAR *script, bool synchronous, HANDLE completedEvent = NULL, bool allowQueuing = false);
static void runStatement(const TCHAR *statement, bool synchronous, HANDLE completedEvent = NULL, bool allowQueuing = false);
static void shutdownPlugin();
static void doHelp();
static void previousScript();

// ── Plugin contract ─────────────────────────────────────────────────────────

extern "C" NPP_EXPORT void setInfo(NppData notepadPlusData)
{
	g_nppData = notepadPlusData;
	g_mainThreadID = GetCurrentThreadId();

	::SendMessage(g_nppData._nppHandle, NPPM_GETPLUGINSCONFIGDIR, MAX_PATH, reinterpret_cast<LPARAM>(g_configDir));
	::SendMessage(g_nppData._nppHandle, NPPM_GETPLUGINHOMEPATH, MAX_PATH, reinterpret_cast<LPARAM>(g_pluginDir));

	ConfigFile::create(g_configDir, g_pluginDir, NULL);
	MenuManager::create(g_nppData._nppHandle, NULL, runScript);
	g_infoSet = true;
}

extern "C" NPP_EXPORT const TCHAR * getName()
{
	return PLUGIN_NAME;
}

static FuncItem *getGeneratedFuncItemArray(int *nbF)
{
	MenuManager *menuManager = MenuManager::getInstance();

	MenuManager::ItemVectorTD items;
	items.reserve(12);
	idx_t stopScriptIndex;
	idx_t dynamicStartIndex;
	idx_t scriptsMenuIndex;
	idx_t runPreviousIndex;

	items.push_back(std::pair<tstring, void(*)()>(_T("New Script"), newScript));
	items.push_back(std::pair<tstring, void(*)()>(_T("Show Console"), toggleConsole));
	items.push_back(std::pair<tstring, void(*)()>(_T("--"), reinterpret_cast<void(*)()>(NULL)));
	items.push_back(std::pair<tstring, void(*)()>(_T("Stop Script"), stopScript));
	stopScriptIndex = items.size() - 1;
	items.push_back(std::pair<tstring, void(*)()>(_T("--"), reinterpret_cast<void(*)()>(NULL)));
	items.push_back(std::pair<tstring, void(*)()>(_T("Run Previous Script"), previousScript));
	runPreviousIndex = items.size() - 1;
	items.push_back(std::pair<tstring, void(*)()>(_T("--"), reinterpret_cast<void(*)()>(NULL)));
	scriptsMenuIndex = items.size() - 1;
	items.push_back(std::pair<tstring, void(*)()>(_T("Configuration..."), showConfigDlg));
	// Dynamic scripts land above the Configuration option.
	dynamicStartIndex = items.size() - 1;
	items.push_back(std::pair<tstring, void(*)()>(_T("--"), reinterpret_cast<void(*)()>(NULL)));
	items.push_back(std::pair<tstring, void(*)()>(_T("Context-Help"), doHelp));
	items.push_back(std::pair<tstring, void(*)()>(_T("About"), doAbout));

	return menuManager->getFuncItemArray(nbF, items, runScriptNumber,
	                                     dynamicStartIndex, scriptsMenuIndex,
	                                     stopScriptIndex, runPreviousIndex);
}

extern "C" NPP_EXPORT FuncItem * getFuncsArray(int *nbF)
{
	if (g_infoSet)
	{
		funcItem = getGeneratedFuncItemArray(nbF);
	}
	else
	{
		funcItem = (FuncItem *)calloc(1, sizeof(FuncItem));
		if (funcItem)
		{
			strlcpy(funcItem[0]._itemName, "About - Python Script Disabled", NPP_MENU_ITEM_SIZE);
			funcItem[0]._pFunc = doAbout;
		}
		*nbF = 1;
	}
	return funcItem;
}

// ── Initialisation ──────────────────────────────────────────────────────────

static void initialise()
{
	NSLog(@"[PythonScript] initialise (NPPN_READY)");
	g_console.reset(new NppPythonScript::PythonConsole(g_nppData._nppHandle));

	char machineBase[MAX_PATH];
	strlcpy(machineBase, g_pluginDir, MAX_PATH);
	char userBase[MAX_PATH];
	strlcpy(userBase, g_configDir, MAX_PATH);

	pythonHandler = new NppPythonScript::PythonHandler(machineBase, userBase, NULL,
	                                                   g_nppData._nppHandle,
	                                                   g_nppData._scintillaMainHandle,
	                                                   g_nppData._scintillaSecondHandle,
	                                                   g_console);

	g_console->init(NULL, g_nppData);

	MenuManager *menuManager = MenuManager::getInstance();
	menuManager->populateScriptsMenu();
	menuManager->stopScriptEnabled(false);
	menuManager->initPreviousScript();
}

static void initialisePython()
{
	g_initialised = true;
	NSLog(@"[PythonScript] starting Python…");
	DWORD startTicks = GetTickCount();

	pythonHandler->initPython();
	g_console->initPython(pythonHandler);
	pythonHandler->runStartupScripts();

	DWORD endTicks = GetTickCount();
	g_console->message("Python ");
	g_console->message(Py_GetVersion());

	char result[200];
	snprintf(result, sizeof(result), "\nInitialisation took %ums\nReady.\n",
	         (unsigned)(endTicks - startTicks));
	g_console->message(result);
	NSLog(@"[PythonScript] %s ready in %ums", Py_GetVersion(), (unsigned)(endTicks - startTicks));
}

static void registerToolbarIcons()
{
	MenuManager *menuManager = MenuManager::getInstance();
	menuManager->idsInitialised();
	menuManager->configureToolbarIcons();
}

// ── Notifications ───────────────────────────────────────────────────────────

extern "C" NPP_EXPORT void beNotified(SCNotification *notifyCode)
{
	NppPythonScript::DepthLevel callbackCount;
	if (notifyCode->nmhdr.code >= SCN_FIRST_NOTIFICATION)
	{
		callbackCount = NppPythonScript::ScintillaCallbackCounter::inCallback();
	}

	switch (notifyCode->nmhdr.code)
	{
		case NPPN_READY:
		{
			initialise();

			if (g_bToggleConsoleFlag)
				toggleConsole();   // console requested before init (panel restore)

			ConfigFile *config = ConfigFile::getInstance();
			if (config->getSetting(_T("STARTUP")) == _T("ATSTARTUP"))
			{
				CHECK_INITIALISED();
			}
		}
		break;

		case NPPN_FILESAVED:
		{
			TCHAR filename[MAX_PATH]{};
			::SendMessage(g_nppData._nppHandle, NPPM_GETFULLPATHFROMBUFFERID, notifyCode->nmhdr.idFrom, reinterpret_cast<LPARAM>(filename));
			ConfigFile *configFile = ConfigFile::getInstance();
			const tstring machineScripts = configFile->getMachineScriptsDir();
			const tstring userScripts = configFile->getUserScriptsDir();

			if (_tcsnicmp(filename, machineScripts.c_str(), machineScripts.size()) == 0
				|| _tcsnicmp(filename, userScripts.c_str(), userScripts.size()) == 0)
			{
				MenuManager::getInstance()->refreshScriptsMenu();
			}
		}
		break;

		case NPPN_TBMODIFICATION:
			registerToolbarIcons();
			break;

		case NPPN_WORDSTYLESUPDATED:
		case NPPN_DARKMODECHANGED:
			// Keep the console on the host's current editor theme.
			if (g_console)
				g_console->applyTheme();
			break;

		default:
			break;
	}

	// Notify the scripts
	if (pythonHandler)
		pythonHandler->notify(notifyCode);

	// Post-notification handlers
	if (notifyCode->nmhdr.code == NPPN_SHUTDOWN)
	{
		// Same shape as upstream: tear down off the UI thread so a hung
		// script cannot wedge the quit.
		std::thread(shutdownPlugin).detach();
	}
}

extern "C" NPP_EXPORT LRESULT messageProc(UINT message, WPARAM /*wParam*/, LPARAM lParam)
{
	if (message == NPPM_MSGTOPLUGIN)
	{
		CommunicationInfo *ci = reinterpret_cast<CommunicationInfo *>(lParam);
		if (!ci) return TRUE;
		switch (ci->internalMsg)
		{
			case PYSCR_EXECSCRIPT:
			case PYSCR_EXECSTATEMENT:
			{
				CHECK_INITIALISED();
				PythonScript_Exec *pse = reinterpret_cast<PythonScript_Exec *>(ci->info);
				if (pse->structVersion != 1)
					return TRUE;

				std::shared_ptr<TCHAR> script = WcharMbcsConverter::tchar2tchar(pse->script);
				bool synchronous = (pse->flags & PYSCRF_SYNC) == PYSCRF_SYNC;

				if (PYSCR_EXECSCRIPT == ci->internalMsg)
					runScript(script.get(), synchronous, pse->completedEvent, true);
				else
					runStatement(script.get(), synchronous, pse->completedEvent, true);

				pse->deliverySuccess = TRUE;
				return FALSE;
			}

			case PYSCR_SHOWCONSOLE:
				if (g_console)
					g_console->showDialog();
				return FALSE;

			case PYSCR_RUNREPLACE:
			{
				NppPythonScript::ReplacementContainer *replacementContainer =
					reinterpret_cast<NppPythonScript::ReplacementContainer *>(ci->info);
				replacementContainer->runReplacements();
				return FALSE;
			}

			default:
				break;
		}
	}
	return TRUE;
}

// ── Menu commands ───────────────────────────────────────────────────────────

static void doAbout()
{
	dispatch_async(dispatch_get_main_queue(), ^{
		NSAlert *a = [NSAlert new];
		a.messageText = @"Python Script " @PYSCR_VERSION_STRING;
		a.informativeText = [NSString stringWithFormat:
			@"Python %s embedded in Nextpad++.\n\n"
			@"Original Windows plugin by Dave Brotherstone.\n"
			@"macOS port for Nextpad++, plugin v" @PYSCR_MAC_VERSION_STR @".\n\nLicense: GPL-2.0",
			g_initialised ? Py_GetVersion() : "3.14 (lazy — not started yet)"];
		[a addButtonWithTitle:@"OK"];
		[a addButtonWithTitle:@"Visit GitHub"];
		if ([a runModal] == NSAlertSecondButtonReturn)
			[[NSWorkspace sharedWorkspace] openURL:
				[NSURL URLWithString:@"https://github.com/bruderstein/PythonScript"]];
	});
}

static void stopScript()
{
	if (pythonHandler)
		pythonHandler->stopScript();
}

static bool shortcutKeyHasCtrl(idx_t number)
{
	bool retVal = false;
	idx_t cmdID = MenuManager::getInstance()->getOriginalCommandID(number);
	if (cmdID)
	{
		ShortcutKey key;
		BOOL hasShortcut = (BOOL)::SendMessage(g_nppData._nppHandle, NPPM_GETSHORTCUTBYCMDID, cmdID, reinterpret_cast<LPARAM>(&key));
		if (hasShortcut && 0 != key._key && key._isCtrl && !key._isAlt && !key._isShift)
			retVal = true;
	}
	return retVal;
}

static void runScriptNumber(idx_t number)
{
	if (!shortcutKeyHasCtrl(number))
	{
		MenuManager::s_menuItemClicked = true;
	}
	runScript(ConfigFile::getInstance()->getMenuScript(number).c_str(), false);
}

static void runStatement(const TCHAR *statement, bool synchronous, HANDLE completedEvent /* = NULL */, bool allowQueuing /* = false */)
{
	CHECK_INITIALISED();
	MenuManager::getInstance()->stopScriptEnabled(true);
	if (!pythonHandler->runScript(statement, synchronous, allowQueuing, completedEvent, true))
	{
		if (ConfigFile::getInstance()->getSetting(_T("DISABLEPOPUPWARNING")) == _T("0"))
		{
			MessageBox(NULL, _T("Another script is currently running.  Running two scripts at the same time could produce unpredicable results, and is therefore disabled."), PLUGIN_NAME, 0);
		}
	}
}

static void updatePreviousScript(const TCHAR *filename)
{
	if (g_previousScript == filename)
		return;
	g_previousScript = filename;
	MenuManager::getInstance()->updatePreviousScript(filename);
}

static void runScript(const TCHAR *filename, bool synchronous, HANDLE completedEvent /* = NULL */, bool allowQueuing /* = false */)
{
	BYTE keyState[256];

	if (!filename || (*filename) == _T('\0'))
	{
		MenuManager::s_menuItemClicked = false;
		return;
	}

	::GetKeyboardState(keyState);

	// Menu click with Control (or Command) held, and not Shift/Option:
	// edit the script instead of running it (Windows Ctrl-click parity).
	if ((MenuManager::s_menuItemClicked || previousScript_clicked)
		&& (keyState[VK_CONTROL] & 0x80)
		&& ((keyState[VK_SHIFT] & 0x80) == 0)
		&& ((keyState[VK_MENU] & 0x80) == 0))
	{
		if (!SendMessage(g_nppData._nppHandle, NPPM_SWITCHTOFILE, 0, reinterpret_cast<LPARAM>(filename)))
		{
			SendMessage(g_nppData._nppHandle, NPPM_DOOPEN, 0, reinterpret_cast<LPARAM>(filename));
		}
	}
	else
	{
		CHECK_INITIALISED();
		MenuManager::getInstance()->stopScriptEnabled(true);

		updatePreviousScript(filename);

		if (!pythonHandler->runScript(filename, synchronous, allowQueuing, completedEvent))
		{
			if (ConfigFile::getInstance()->getSetting(_T("DISABLEPOPUPWARNING")) == _T("0"))
			{
				MessageBox(NULL, _T("Another script is currently running.  Running two scripts at the same time could produce unpredicable results, and is therefore disabled."), PLUGIN_NAME, 0);
			}
		}
	}

	MenuManager::s_menuItemClicked = false;
}

static void showConfigDlg()
{
	psConfigDialogShow();
}

static void toggleConsole()
{
	if (g_console)
	{
		CHECK_INITIALISED();
		if (MenuManager::s_menuItemConsoleChecked)
		{
			g_console->hideDialog();
			g_bToggleConsoleFlag = false;
		}
		else
		{
			g_console->showDialog();
			g_bToggleConsoleFlag = true;
		}
	}
	else
	{
		// Console toggles requested before NPPN_READY (panel restore) are
		// remembered and replayed at initialise() — upstream parity.
		g_bToggleConsoleFlag = !g_bToggleConsoleFlag;
	}
}

static void newScript()
{
	ConfigFile *config = ConfigFile::getInstance();
	nppMacCreateDirectoryTree(config->getUserScriptsDir().c_str());
	NSString *dir = [NSString stringWithUTF8String:config->getUserScriptsDir().c_str()];

	dispatch_async(dispatch_get_main_queue(), ^{
		NSSavePanel *panel = [NSSavePanel savePanel];
		panel.title = @"New Python Script";
		panel.directoryURL = [NSURL fileURLWithPath:dir];
		panel.nameFieldStringValue = @"script.py";
		panel.allowedFileTypes = @[ @"py" ];
		panel.canCreateDirectories = YES;
		if ([panel runModal] != NSModalResponseOK || !panel.URL)
			return;
		NSString *path = panel.URL.path;
		[[NSFileManager defaultManager] createFileAtPath:path contents:[NSData data] attributes:nil];
		SendMessage(g_nppData._nppHandle, NPPM_DOOPEN, 0, (LPARAM)path.UTF8String);
		intptr_t bufferID = SendMessage(g_nppData._nppHandle, NPPM_GETCURRENTBUFFERID, 0, 0);
		SendMessage(g_nppData._nppHandle, NPPM_SETBUFFERLANGTYPE, bufferID, L_PYTHON);
	});
}

static void shutdownPlugin()
{
	if (pythonHandler)
	{
		delete pythonHandler;
		pythonHandler = NULL;
	}

	if (g_console.get())
	{
		g_console.reset();
	}

	MenuManager::deleteInstance();
}

static void doHelp()
{
	int which = 0;
	SendMessage(g_nppData._nppHandle, NPPM_GETCURRENTSCINTILLA, 0, reinterpret_cast<LPARAM>(&which));
	HelpController help(g_nppData._nppHandle,
	                    which ? g_nppData._scintillaSecondHandle : g_nppData._scintillaMainHandle);
	help.callHelp();
}

static void previousScript()
{
	previousScript_clicked = true;
	runScript(g_previousScript.c_str(), false);
	previousScript_clicked = false;
}

HWND getCurrScintilla()
{
	int which = -1;
	::SendMessage(g_nppData._nppHandle, NPPM_GETCURRENTSCINTILLA, 0, (LPARAM)&which);
	return (which == 0) ? g_nppData._scintillaMainHandle : g_nppData._scintillaSecondHandle;
}

// PythonScript.macos — MenuManagerMac.mm
// NSMenu-based implementation of MenuManager (see MenuManager.h). The host
// builds the "Plugins > Python Script" submenu from our FuncItem array and
// gives every item tag == FuncItem._cmdID, which makes items addressable
// without title or position guessing. Everything that touches AppKit menus
// runs on the main thread (callers may be on the Python worker thread).

#include "stdafx.h"

#import <Cocoa/Cocoa.h>

#include "MenuManager.h"
#include "ConfigFile.h"

namespace {

// Run a block on the main thread, synchronously, without deadlocking when
// already there.
inline void runOnMain(void (^block)(void)) {
    if ([NSThread isMainThread]) block();
    else dispatch_sync(dispatch_get_main_queue(), block);
}

NSString *utf8(const tstring &s) {
    return [NSString stringWithUTF8String:s.c_str()] ?: @"";
}

// "basename without extension" — the display name of a script.
tstring scriptDisplayName(const tstring &path) {
    size_t slash = path.find_last_of('/');
    tstring name = (slash == tstring::npos) ? path : path.substr(slash + 1);
    size_t dot = name.find_last_of('.');
    if (dot != tstring::npos && dot > 0) name.erase(dot);
    return name;
}

// Normalize a menu title for by-name lookup: strip the Windows mnemonic '&',
// a trailing ellipsis ("..." or U+2026), and anything after a tab.
NSString *normalizeTitle(NSString *title) {
    if (!title) return @"";
    NSMutableString *t = [title mutableCopy];
    [t replaceOccurrencesOfString:@"&" withString:@"" options:0 range:NSMakeRange(0, t.length)];
    NSRange tab = [t rangeOfString:@"\t"];
    if (tab.location != NSNotFound) [t deleteCharactersInRange:NSMakeRange(tab.location, t.length - tab.location)];
    while ([t hasSuffix:@"."] ) [t deleteCharactersInRange:NSMakeRange(t.length - 1, 1)];
    if ([t hasSuffix:@"…"]) [t deleteCharactersInRange:NSMakeRange(t.length - 1, 1)];
    return [[t stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] lowercaseString];
}

constexpr NSInteger kMenuTagPlugins = 9905;   // MenuBuilder.mm, localization-stable

// Static thunks: FuncItem slot i -> runScript(i). The number of thunks bounds
// the number of configurable menu/toolbar scripts (MAX_MENU_SCRIPTS each).
MenuManager::runScriptIDFunc sMenuRun = nullptr;

template <idx_t N> void menuThunk() { if (sMenuRun) sMenuRun(N); }
template <idx_t N> void toolbarThunk() {
    MenuManager *mm = MenuManager::getInstance();
    if (mm) mm->runToolbarScript(N);
}

template <idx_t... I>
constexpr std::array<PFUNCPLUGINCMD, sizeof...(I)> makeMenuThunks(std::integer_sequence<idx_t, I...>) {
    return { &menuThunk<I>... };
}
template <idx_t... I>
constexpr std::array<PFUNCPLUGINCMD, sizeof...(I)> makeToolbarThunks(std::integer_sequence<idx_t, I...>) {
    return { &toolbarThunk<I>... };
}
auto sMenuThunks    = makeMenuThunks(std::make_integer_sequence<idx_t, MAX_MENU_SCRIPTS>{});
auto sToolbarThunks = makeToolbarThunks(std::make_integer_sequence<idx_t, MAX_MENU_SCRIPTS>{});

} // namespace

// ── Objective-C glue ─────────────────────────────────────────────────────────

@interface PSMenuTarget : NSObject
@end
@implementation PSMenuTarget
- (void)runScriptItem:(NSMenuItem *)item {
    NSString *path = item.representedObject;
    if (![path isKindOfClass:[NSString class]]) return;
    MenuManager *mm = MenuManager::getInstance();
    if (mm) mm->runScriptPath(path.UTF8String);
}
- (void)runDynamicItem:(NSMenuItem *)item {
    NSNumber *num = item.representedObject;
    if (![num isKindOfClass:[NSNumber class]]) return;
    MenuManager *mm = MenuManager::getInstance();
    if (mm) {
        MenuManager::s_menuItemClicked = true;
        mm->runScriptNumber((idx_t)num.unsignedLongValue);
    }
}
@end

@interface PSScriptsMenuDelegate : NSObject <NSMenuDelegate>
@property (nonatomic, assign) MenuManager *owner;
@property (nonatomic, strong) PSMenuTarget *target;
@end

@implementation PSScriptsMenuDelegate

// Merge machine + user script trees into `menu`. User scripts win on equal
// relative paths (upstream semantics). Directories become submenus.
- (void)fillMenu:(NSMenu *)menu machineDir:(NSString *)machineDir userDir:(NSString *)userDir {
    [menu removeAllItems];
    NSFileManager *fm = [NSFileManager defaultManager];

    NSMutableSet<NSString *> *names = [NSMutableSet set];        // dirs ∪ scripts
    NSMutableSet<NSString *> *dirs = [NSMutableSet set];
    NSMutableDictionary<NSString *, NSString *> *fullPath = [NSMutableDictionary dictionary];

    for (NSString *base in @[ machineDir ?: @"", userDir ?: @"" ]) {    // user second: wins
        if (!base.length) continue;
        for (NSString *entry in [fm contentsOfDirectoryAtPath:base error:nil]) {
            if ([entry hasPrefix:@"."]) continue;
            NSString *full = [base stringByAppendingPathComponent:entry];
            BOOL isDir = NO;
            [fm fileExistsAtPath:full isDirectory:&isDir];
            if (isDir) {
                [dirs addObject:entry];
                [names addObject:entry];
            } else if ([entry.pathExtension.lowercaseString isEqualToString:@"py"]) {
                NSString *name = entry.stringByDeletingPathExtension;
                // startup.py is run automatically; keep it out of the tree?
                // Windows SHOWS it — keep parity and show it.
                [names addObject:name];
                fullPath[name] = full;
            }
        }
    }

    NSArray *sorted = [names.allObjects sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    // Directories first, like the Windows tree.
    for (BOOL dirPass = YES;; dirPass = NO) {
        for (NSString *name in sorted) {
            BOOL isDir = [dirs containsObject:name];
            if (isDir != dirPass) continue;
            if (isDir) {
                NSMenuItem *mi = [[NSMenuItem alloc] initWithTitle:name action:nil keyEquivalent:@""];
                NSMenu *sub = [[NSMenu alloc] initWithTitle:name];
                NSString *mSub = [machineDir stringByAppendingPathComponent:name];
                NSString *uSub = [userDir stringByAppendingPathComponent:name];
                BOOL mExists = machineDir.length && [fm fileExistsAtPath:mSub];
                BOOL uExists = userDir.length && [fm fileExistsAtPath:uSub];
                [self fillMenu:sub machineDir:mExists ? mSub : @"" userDir:uExists ? uSub : @""];
                if (sub.numberOfItems > 0) {
                    mi.submenu = sub;
                    [menu addItem:mi];
                }
            } else {
                NSMenuItem *mi = [[NSMenuItem alloc] initWithTitle:name
                                                            action:@selector(runScriptItem:)
                                                     keyEquivalent:@""];
                mi.target = self.target;
                mi.representedObject = fullPath[name];
                [menu addItem:mi];
            }
        }
        if (!dirPass) break;
    }
}

- (void)menuNeedsUpdate:(NSMenu *)menu {
    if (!self.owner) return;
    [self fillMenu:menu
        machineDir:utf8(self.owner->machineScriptsPath())
           userDir:utf8(self.owner->userScriptsPath())];
}
@end

// ── MenuManager ──────────────────────────────────────────────────────────────

MenuManager *MenuManager::s_menuManager = NULL;
bool MenuManager::s_menuItemClicked = false;
bool MenuManager::s_menuItemConsoleChecked = false;
MenuManager::runScriptIDFunc MenuManager::s_runScript = nullptr;

MenuManager *MenuManager::create(HWND hNotepad, HINSTANCE hInst, runScriptFunc runScript) {
    if (!s_menuManager)
        s_menuManager = new MenuManager(hNotepad, hInst, runScript);
    return s_menuManager;
}

MenuManager *MenuManager::getInstance() { return s_menuManager; }

void MenuManager::deleteInstance() {
    delete s_menuManager;
    s_menuManager = NULL;
}

MenuManager::MenuManager(HWND hNotepad, HINSTANCE hInst, runScriptFunc runScript)
    : m_runScript(runScript),
      m_hNotepad(hNotepad),
      m_hInst(hInst),
      m_dynamicStartIndex(0),
      m_originalDynamicCount(0),
      m_originalToolbarCount(0),
      m_toolbarStartIndex(0),
      m_scriptsMenuIndex(0),
      m_stopScriptIndex(0),
      m_runPreviousIndex(0),
      m_showConsoleIndex(0),
      m_funcItems(NULL),
      m_funcItemCount(0),
      m_objcTarget(NULL),
      m_scriptsMenuItem(NULL) {
    ConfigFile *config = ConfigFile::getInstance();
    if (config) {
        m_machineScriptsPath = config->getMachineScriptsDir();
        m_userScriptsPath = config->getUserScriptsDir();
    }
    PSMenuTarget *target = [PSMenuTarget new];
    m_objcTarget = (void *)CFBridgingRetain(target);
}

MenuManager::~MenuManager() {
    if (m_funcItems) { delete[] m_funcItems; m_funcItems = NULL; }
    for (void *p : m_foundCommands) CFBridgingRelease(p);
    m_foundCommands.clear();
    for (void *p : m_dynamicItems) CFBridgingRelease(p);
    m_dynamicItems.clear();
    if (m_scriptsMenuItem) { CFBridgingRelease(m_scriptsMenuItem); m_scriptsMenuItem = NULL; }
    if (m_objcTarget) { CFBridgingRelease(m_objcTarget); m_objcTarget = NULL; }
}

FuncItem *MenuManager::getFuncItemArray(int *nbF, ItemVectorTD items, runScriptIDFunc runScript,
                                        idx_t dynamicStartIndex, idx_t scriptsMenuIndex,
                                        idx_t stopScriptIndex, idx_t runPreviousIndex) {
    s_runScript = runScript;
    sMenuRun = runScript;

    ConfigFile *config = ConfigFile::getInstance();
    ConfigFile::MenuItemsTD menuScripts = config ? config->getMenuItems() : ConfigFile::MenuItemsTD();
    ConfigFile::ToolbarItemsTD toolbarScripts = config ? config->getToolbarItems() : ConfigFile::ToolbarItemsTD();
    if (menuScripts.size() > MAX_MENU_SCRIPTS) menuScripts.resize(MAX_MENU_SCRIPTS);
    if (toolbarScripts.size() > MAX_MENU_SCRIPTS) toolbarScripts.resize(MAX_MENU_SCRIPTS);

    m_originalDynamicCount = menuScripts.size();
    m_originalToolbarCount = toolbarScripts.size();
    m_scriptsMenuIndex = scriptsMenuIndex;
    m_stopScriptIndex = stopScriptIndex;
    m_runPreviousIndex = runPreviousIndex;
    m_dynamicStartIndex = dynamicStartIndex;

    size_t dynCount = menuScripts.size() + toolbarScripts.size();
    size_t total = items.size() + dynCount + (dynCount ? 1 : 0);

    m_funcItems = new FuncItem[total];
    memset(m_funcItems, 0, sizeof(FuncItem) * total);

    size_t out = 0;
    for (size_t i = 0; i < items.size(); ++i) {
        if (i == dynamicStartIndex) {
            // Dynamic block: configured menu scripts, then toolbar scripts,
            // then one separator (only when the block is non-empty).
            for (size_t s = 0; s < menuScripts.size(); ++s, ++out) {
                tstring name = scriptDisplayName(menuScripts[s]);
                strlcpy(m_funcItems[out]._itemName, name.c_str(), NPP_MENU_ITEM_SIZE);
                m_funcItems[out]._pFunc = sMenuThunks[s];
            }
            m_toolbarStartIndex = out;
            for (size_t s = 0; s < toolbarScripts.size(); ++s, ++out) {
                tstring name = scriptDisplayName(toolbarScripts[s].first);
                strlcpy(m_funcItems[out]._itemName, name.c_str(), NPP_MENU_ITEM_SIZE);
                m_funcItems[out]._pFunc = sToolbarThunks[s];
            }
            if (dynCount) {
                ++out;    // separator (zeroed entry: NULL _pFunc)
            }
            m_dynamicStartIndex = dynamicStartIndex;  // FuncItem index of first dynamic slot
        }
        if (items[i].first == _T("--")) {
            ++out;        // separator
        } else {
            strlcpy(m_funcItems[out]._itemName, items[i].first.c_str(), NPP_MENU_ITEM_SIZE);
            m_funcItems[out]._pFunc = items[i].second;
            if (items[i].first == _T("Show Console")) m_showConsoleIndex = out;
            if (i == stopScriptIndex) m_stopScriptIndex = out;
            if (i == runPreviousIndex) m_runPreviousIndex = out;
            ++out;
        }
    }

    m_funcItemCount = (int)out;
    *nbF = m_funcItemCount;
    return m_funcItems;
}

void *MenuManager::ourMenu() {
    // Called on the main thread only. Finds the plugin submenu whose items
    // carry our FuncItem cmdIDs as tags.
    int cmdID = 0;
    for (int i = 0; i < m_funcItemCount; ++i) {
        if (m_funcItems[i]._pFunc && m_funcItems[i]._cmdID) { cmdID = m_funcItems[i]._cmdID; break; }
    }
    if (!cmdID) return NULL;
    NSMenu *plugins = [[[NSApp mainMenu] itemWithTag:kMenuTagPlugins] submenu];
    for (NSMenuItem *item in plugins.itemArray) {
        if (item.submenu && [item.submenu itemWithTag:cmdID])
            return (__bridge void *)item.submenu;
    }
    return NULL;
}

void *MenuManager::itemWithCmdID(int cmdID) {
    NSMenu *menu = (__bridge NSMenu *)ourMenu();
    if (!menu || !cmdID) return NULL;
    return (__bridge void *)[menu itemWithTag:cmdID];
}

bool MenuManager::populateScriptsMenu() {
    __block bool ok = false;
    runOnMain(^{
        NSMenu *menu = (__bridge NSMenu *)ourMenu();
        if (!menu) return;
        menu.autoenablesItems = NO;

        if (!m_scriptsMenuItem) {
            PSScriptsMenuDelegate *delegate = [PSScriptsMenuDelegate new];
            delegate.owner = this;
            delegate.target = (__bridge PSMenuTarget *)m_objcTarget;

            NSMenuItem *scriptsItem = [[NSMenuItem alloc] initWithTitle:@"Scripts" action:nil keyEquivalent:@""];
            NSMenu *scriptsMenu = [[NSMenu alloc] initWithTitle:@"Scripts"];
            scriptsMenu.delegate = delegate;
            scriptsItem.submenu = scriptsMenu;
            scriptsItem.representedObject = delegate;   // keep the delegate alive

            NSInteger pos = (NSInteger)m_scriptsMenuIndex + 1;
            if (pos > menu.numberOfItems) pos = menu.numberOfItems;
            [menu insertItem:scriptsItem atIndex:pos];
            m_scriptsMenuItem = (void *)CFBridgingRetain(scriptsItem);
        }
        ok = true;
    });
    return ok;
}

void MenuManager::refreshScriptsMenu() {
    // The Scripts submenu is rebuilt by its delegate every time it opens;
    // nothing to invalidate.
}

void MenuManager::reconfigure() {
    runOnMain(^{ rebuildDynamicEntries(); });
}

void MenuManager::rebuildDynamicEntries() {
    // Main thread only.
    NSMenu *menu = (__bridge NSMenu *)ourMenu();
    if (!menu || !m_funcItems) return;

    ConfigFile *config = ConfigFile::getInstance();
    if (!config) return;
    ConfigFile::MenuItemsTD menuScripts = config->getMenuItems();

    // Slots that exist as host FuncItems: retitle to the new mapping, hide
    // the ones beyond the new count (runScript(i) reads the live config, so
    // a retitled item runs the right script).
    for (size_t i = 0; i < m_originalDynamicCount; ++i) {
        NSMenuItem *item = (__bridge NSMenuItem *)itemWithCmdID(m_funcItems[m_dynamicStartIndex + i]._cmdID);
        if (!item) continue;
        if (i < menuScripts.size()) {
            item.title = utf8(scriptDisplayName(menuScripts[i]));
            item.hidden = NO;
        } else {
            item.hidden = YES;
        }
    }

    // Our own extra entries (beyond the startup FuncItem count): rebuild.
    for (void *p : m_dynamicItems) {
        NSMenuItem *item = (NSMenuItem *)CFBridgingRelease(p);
        [item.menu removeItem:item];
    }
    m_dynamicItems.clear();

    if (menuScripts.size() > m_originalDynamicCount) {
        // Insert after the last original dynamic slot (or after the Scripts
        // separator when there were none), before the trailing separator.
        NSInteger insertAt;
        if (m_originalDynamicCount > 0) {
            NSMenuItem *last = (__bridge NSMenuItem *)itemWithCmdID(
                m_funcItems[m_dynamicStartIndex + m_originalDynamicCount - 1]._cmdID);
            insertAt = last ? [menu indexOfItem:last] + 1 : menu.numberOfItems;
        } else if (m_scriptsMenuItem) {
            insertAt = [menu indexOfItem:(__bridge NSMenuItem *)m_scriptsMenuItem] + 1;
        } else {
            insertAt = menu.numberOfItems;
        }
        size_t cap = menuScripts.size() < MAX_MENU_SCRIPTS ? menuScripts.size() : MAX_MENU_SCRIPTS;
        for (size_t i = m_originalDynamicCount; i < cap; ++i) {
            NSMenuItem *mi = [[NSMenuItem alloc] initWithTitle:utf8(scriptDisplayName(menuScripts[i]))
                                                        action:@selector(runDynamicItem:)
                                                 keyEquivalent:@""];
            mi.target = (__bridge PSMenuTarget *)m_objcTarget;
            mi.representedObject = @((unsigned long)i);
            [menu insertItem:mi atIndex:insertAt++];
            m_dynamicItems.push_back((void *)CFBridgingRetain(mi));
        }
    }
}

void MenuManager::stopScriptEnabled(bool enabled) {
    runOnMain(^{
        NSMenuItem *item = (__bridge NSMenuItem *)itemWithCmdID(m_funcItems ? m_funcItems[m_stopScriptIndex]._cmdID : 0);
        if (item) {
            item.menu.autoenablesItems = NO;
            item.enabled = enabled;
        }
    });
}

void MenuManager::initPreviousScript() {
    runOnMain(^{
        NSMenuItem *item = (__bridge NSMenuItem *)itemWithCmdID(m_funcItems ? m_funcItems[m_runPreviousIndex]._cmdID : 0);
        if (item) {
            item.menu.autoenablesItems = NO;
            item.enabled = NO;
        }
    });
}

void MenuManager::updatePreviousScript(const TCHAR *filename) {
    if (!filename || !*filename) return;
    m_previousRunFilename = filename;
    tstring title = _T("Run Previous Script (") + scriptDisplayName(filename) + _T(")");
    runOnMain(^{
        NSMenuItem *item = (__bridge NSMenuItem *)itemWithCmdID(m_funcItems ? m_funcItems[m_runPreviousIndex]._cmdID : 0);
        if (item) {
            item.title = utf8(title);
            item.enabled = YES;
        }
    });
}

void MenuManager::updateShortcut(UINT /*cmdID*/, ShortcutKey * /*key*/) {
    // NPPN_SHORTCUTREMAPPED is never emitted by the macOS host (dormant).
}

void MenuManager::idsInitialised() {
    // No dynamic command-ID allocation on macOS — NSMenu items use
    // target/action directly.
}

void MenuManager::configureToolbarIcons() {
    if (!m_funcItems) return;
    ConfigFile *config = ConfigFile::getInstance();
    if (!config) return;
    ConfigFile::ToolbarItemsTD toolbarScripts = config->getToolbarItems();
    size_t cap = toolbarScripts.size() < m_originalToolbarCount ? toolbarScripts.size() : m_originalToolbarCount;
    for (size_t i = 0; i < cap; ++i) {
        int cmdID = m_funcItems[m_toolbarStartIndex + i]._cmdID;
        if (!cmdID) continue;
        const tstring &iconPath = toolbarScripts[i].second.second;
        // lParam = png filename hint; NULL falls back to the plugin folder's
        // toolbar.png (shipped with the plugin).
        SendMessage(m_hNotepad, NPPM_ADDTOOLBARICON_FORDARKMODE, (WPARAM)cmdID,
                    iconPath.empty() ? (LPARAM)0 : (LPARAM)iconPath.c_str());
    }
}

// ── By-name command lookup (runMenuCommand / runPluginCommand) ──────────────

static NSMenuItem *findItemIn(NSMenu *menu, NSString *wanted) {
    for (NSMenuItem *item in menu.itemArray) {
        if ([normalizeTitle(item.title) isEqualToString:wanted])
            return item;
    }
    return nil;
}

idx_t MenuManager::findMenuCommand(const TCHAR *menuName, const TCHAR *menuOption, bool refreshCache) {
    auto key = std::make_pair(tstring(menuName), tstring(menuOption));
    if (!refreshCache) {
        auto it = m_menuCommandCache.find(key);
        if (it != m_menuCommandCache.end()) return it->second;
    }
    __block idx_t token = 0;
    NSString *wantedMenu = normalizeTitle(utf8(menuName));
    NSString *wantedOption = normalizeTitle(utf8(menuOption));
    runOnMain(^{
        NSMenuItem *top = findItemIn([NSApp mainMenu], wantedMenu);
        if (!top || !top.submenu) return;
        NSMenuItem *found = findItemIn(top.submenu, wantedOption);
        if (!found) {
            // One nested level (e.g. Edit > Line Operations > ...).
            for (NSMenuItem *sub in top.submenu.itemArray) {
                if (!sub.submenu) continue;
                found = findItemIn(sub.submenu, wantedOption);
                if (found) break;
            }
        }
        if (found) {
            m_foundCommands.push_back((void *)CFBridgingRetain(found));
            token = m_foundCommands.size();
        }
    });
    if (token) m_menuCommandCache[key] = token;
    return token;
}

idx_t MenuManager::findPluginCommand(const TCHAR *pluginName, const TCHAR *menuOption, bool refreshCache) {
    auto key = std::make_pair(tstring(pluginName), tstring(menuOption));
    if (!refreshCache) {
        auto it = m_pluginCommandCache.find(key);
        if (it != m_pluginCommandCache.end()) return it->second;
    }
    __block idx_t token = 0;
    NSString *wantedPlugin = normalizeTitle(utf8(pluginName));
    NSString *wantedOption = normalizeTitle(utf8(menuOption));
    runOnMain(^{
        NSMenu *plugins = [[[NSApp mainMenu] itemWithTag:kMenuTagPlugins] submenu];
        if (!plugins) return;
        NSMenuItem *pluginItem = findItemIn(plugins, wantedPlugin);
        if (!pluginItem || !pluginItem.submenu) return;
        NSMenuItem *found = findItemIn(pluginItem.submenu, wantedOption);
        if (found) {
            m_foundCommands.push_back((void *)CFBridgingRetain(found));
            token = m_foundCommands.size();
        }
    });
    if (token) m_pluginCommandCache[key] = token;
    return token;
}

void MenuManager::performFoundCommand(idx_t token) {
    if (token == 0 || token > m_foundCommands.size()) return;
    NSMenuItem *item = (__bridge NSMenuItem *)m_foundCommands[token - 1];
    runOnMain(^{
        NSMenu *menu = item.menu;
        if (!menu) return;
        NSInteger index = [menu indexOfItem:item];
        if (index >= 0) [menu performActionForItemAtIndex:index];
    });
}

// ── Dispatch helpers ─────────────────────────────────────────────────────────

void MenuManager::runScriptNumber(idx_t number) {
    if (s_runScript) s_runScript(number);
}

void MenuManager::runToolbarScript(idx_t number) {
    ConfigFile *config = ConfigFile::getInstance();
    if (!config || !m_runScript) return;
    ConfigFile::ToolbarItemsTD toolbarScripts = config->getToolbarItems();
    if (number >= toolbarScripts.size()) return;
    m_runScript(toolbarScripts[number].first.c_str(), false, NULL, false);
}

void MenuManager::runScriptPath(const TCHAR *path) {
    if (!m_runScript || !path) return;
    s_menuItemClicked = true;
    m_runScript(path, false, NULL, false);
}

BOOL MenuManager::processWmCommand(WPARAM /*wParam*/, LPARAM /*lParam*/) {
    return FALSE;    // WM_COMMAND does not exist on this host
}

idx_t MenuManager::getOriginalCommandID(idx_t scriptNumber) {
    if (!m_funcItems || scriptNumber >= m_originalDynamicCount) return 0;
    return (idx_t)m_funcItems[m_dynamicStartIndex + scriptNumber]._cmdID;
}

void MenuManager::checkShowConsole(bool checked) {
    s_menuItemConsoleChecked = checked;
    if (m_funcItems && m_funcItems[m_showConsoleIndex]._cmdID) {
        SendMessage(m_hNotepad, NPPM_SETMENUITEMCHECK,
                    (WPARAM)m_funcItems[m_showConsoleIndex]._cmdID, checked ? 1 : 0);
    }
}

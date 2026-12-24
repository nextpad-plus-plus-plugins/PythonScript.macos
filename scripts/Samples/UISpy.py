# -*- coding: utf-8 -*-
# UISpy.py — list every Nextpad++ menu item (and toolbar button) together with
# the command ID it answers to, in the spirit of the Windows "NppUISpy" plugin.
#
# What you get in the console:
#   cmdID   Menu path                                   Shortcut  Action
#   41001   File > New                                  Cmd+N     newDocument:
#   ...
# - cmdID is what notepad.menuCommand(<id>) / NPPM_MENUCOMMAND accepts. The
#   id<->action table below mirrors the host's NppCommandDispatch.mm; items
#   shown with "-" have no scriptable id (use the menu, or for plugin items
#   notepad.runPluginCommand('<Plugin>', '<Item>')).
# - Items under the Plugins menu show their FuncItem cmdID from the live menu
#   (tag) in the plugID column; run those with notepad.runPluginCommand.
#
# How it works: the live menu bar is walked through the Objective-C runtime
# (ctypes + libobjc). AppKit is only safe to touch from the main thread, and
# PythonScript scripts run on a background thread, so the walk is marshalled
# with dispatch_sync_f; nothing else (no editor/notepad/console call) happens
# on the main thread inside that window.

import ctypes
import ctypes.util

# ── Objective-C runtime helpers ─────────────────────────────────────────────

_objc = ctypes.CDLL(ctypes.util.find_library('objc'))
_objc.objc_getClass.restype = ctypes.c_void_p
_objc.objc_getClass.argtypes = [ctypes.c_char_p]
_objc.sel_registerName.restype = ctypes.c_void_p
_objc.sel_registerName.argtypes = [ctypes.c_char_p]
_objc.sel_getName.restype = ctypes.c_char_p
_objc.sel_getName.argtypes = [ctypes.c_void_p]

def _sel(name):
    return _objc.sel_registerName(name.encode('ascii'))

def _msg(receiver, selname, restype=ctypes.c_void_p, argtypes=(), *args):
    """objc_msgSend with an explicit per-call signature (required on arm64)."""
    proto = ctypes.CFUNCTYPE(restype, ctypes.c_void_p, ctypes.c_void_p,
                             *argtypes)
    fn = ctypes.cast(_objc.objc_msgSend, proto)
    return fn(receiver, _sel(selname), *args)

def _cls(name):
    return _objc.objc_getClass(name.encode('ascii'))

def _utf8(nsstring):
    if not nsstring:
        return ''
    p = _msg(nsstring, 'UTF8String', ctypes.c_char_p)
    return p.decode('utf-8') if p else ''

# ── Run a Python callable on the main thread (dispatch_sync_f) ─────────────

_libsys = ctypes.CDLL('/usr/lib/libSystem.B.dylib')
_DISPATCH_CB = ctypes.CFUNCTYPE(None, ctypes.c_void_p)
_libsys.dispatch_sync_f.restype = None
_libsys.dispatch_sync_f.argtypes = [ctypes.c_void_p, ctypes.c_void_p,
                                    _DISPATCH_CB]
_main_queue = ctypes.c_void_p(
    ctypes.addressof(ctypes.c_char.in_dll(_libsys, '_dispatch_main_q')))

def run_on_main(fn):
    if _msg(_cls('NSThread'), 'isMainThread', ctypes.c_bool):
        fn()
        return
    box = {}
    def trampoline(_ctx):
        try:
            fn()
        except BaseException as e:          # re-raise on the script thread
            box['err'] = e
    cb = _DISPATCH_CB(trampoline)            # keep a reference until done
    _libsys.dispatch_sync_f(_main_queue, None, cb)
    if 'err' in box:
        raise box['err']

# ── cmdID → action table (mirrors host src/NppCommandDispatch.mm) ──────────

CMD_TABLE = {
    10001: 'moveToOtherVerticalView:',
    10002: 'cloneToOtherVerticalView:',
    41001: 'newDocument:',
    41002: 'openDocument:',
    41003: 'closeCurrentTab:',
    41004: 'closeAllTabs:',
    41006: 'saveDocument:',
    41007: 'saveAllDocuments:',
    41008: 'saveDocumentAs:',
    41009: 'closeAllToLeft:',
    41010: 'printDocument:',
    41012: 'loadSession:',
    41013: 'saveSessionAs:',
    41014: 'reloadFromDisk:',
    41015: 'saveDocumentCopyAs:',
    41016: 'moveToTrash:',
    41017: 'renameDocument:',
    41018: 'closeAllToRight:',
    41022: 'openFolderAsWorkspace:',
    41023: 'openInDefaultViewer:',
    41024: 'closeAllUnchanged:',
    42001: 'cut:',
    42002: 'copy:',
    42003: 'undo:',
    42004: 'redo:',
    42005: 'paste:',
    42006: 'delete:',
    42007: 'selectAll:',
    42008: 'indentSelection:',
    42009: 'unindentSelection:',
    42010: 'duplicateLine:',
    42012: 'splitLines:',
    42013: 'joinLines:',
    42014: 'moveLineUp:',
    42015: 'moveLineDown:',
    42016: 'convertToUppercase:',
    42017: 'convertToLowercase:',
    42018: 'startMacroRecording:',
    42019: 'stopMacroRecording:',
    42020: 'beginEndSelect:',
    42021: 'runMacro:',
    42022: 'toggleLineComment:',
    42023: 'addBlockComment:',
    42024: 'trimTrailingWhitespace:',
    42026: 'setTextDirectionRTL:',
    42027: 'setTextDirectionLTR:',
    42032: 'runMacroMultipleTimes:',
    42034: 'showColumnEditor:',
    42035: 'addSingleLineComment:',
    42036: 'removeSingleLineComment:',
    42037: 'columnMode:',
    42038: 'pasteHTMLContent:',
    42039: 'pasteRTFContent:',
    42042: 'trimLeadingSpaces:',
    42043: 'trimLeadingAndTrailingSpaces:',
    42044: 'eolToSpace:',
    42045: 'trimBothAndEOLToSpace:',
    42046: 'tabsToSpaces:',
    42047: 'removeBlockComment:',
    42048: 'copyBinaryContent:',
    42050: 'pasteBinaryContent:',
    42051: 'characterPanel:',
    42052: 'showClipboardHistory:',
    42053: 'spacesToTabsLeading:',
    42054: 'spacesToTabsAll:',
    42057: 'insertBlankLineAbove:',
    42058: 'insertBlankLineBelow:',
    42068: 'convertToProperCaseBlend:',
    42070: 'convertToSentenceCaseBlend:',
    42071: 'convertToInvertedCase:',
    42072: 'convertToRandomCase:',
    42073: 'openSelectionAsFile:',
    42075: 'searchSelectionOnInternet:',
    42076: 'changeSearchEngine:',
    42077: 'removeConsecutiveDuplicateLines:',
    42079: 'removeDuplicateLines:',
    42087: 'copyAllFileNames:',
    42088: 'copyAllFilePaths:',
    42089: 'beginEndSelectColumnMode:',
    42098: 'undoLatestMultiSelect:',
    42099: 'skipCurrentAndGoToNextMultiSelect:',
    43001: 'showFindPanel:',
    43002: 'findNext:',
    43003: 'showReplacePanel:',
    43004: 'goToLine:',
    43005: 'toggleBookmark:',
    43006: 'nextBookmark:',
    43007: 'previousBookmark:',
    43008: 'clearAllBookmarks:',
    43009: 'goToMatchingBrace:',
    43010: 'findPrevious:',
    43011: 'showIncrementalSearch:',
    43013: 'showFindInFiles:',
    43014: 'findVolatileNext:',
    43015: 'findVolatilePrevious:',
    43018: 'cutBookmarkedLines:',
    43019: 'copyBookmarkedLines:',
    43020: 'pasteToBookmarkedLines:',
    43021: 'removeBookmarkedLines:',
    43032: 'clearAllMarkStyles:',
    43045: 'showSearchResultsWindow:',
    43046: 'nextSearchResult:',
    43047: 'previousSearchResult:',
    43048: 'selectAndFindNext:',
    43049: 'selectAndFindPrevious:',
    43051: 'removeNonBookmarkedLines:',
    43052: 'showFindCharsInRange:',
    43053: 'selectAllInBraces:',
    43054: 'showMarkDialog:',
    43067: 'goToNextChange:',
    43068: 'goToPreviousChange:',
    44009: 'togglePostItMode:',
    44010: 'foldAll:',
    44011: 'toggleDistractionFreeMode:',
    44019: 'toggleShowAllChars:',
    44020: 'toggleIndentGuides:',
    44022: 'toggleWordWrap:',
    44023: 'zoomIn:',
    44024: 'zoomOut:',
    44026: 'showEndOfLine:',
    44029: 'unfoldAll:',
    44030: 'foldCurrentLevel:',
    44031: 'unfoldCurrentLevel:',
    44032: 'toggleFullScreen:',
    44033: 'resetZoom:',
    44034: 'toggleAlwaysOnTop:',
    44041: 'toggleWrapSymbol:',
    44042: 'hideLinesInSelection:',
    44049: 'showSummary:',
    44070: 'showDocumentList:',
    44072: 'focusOnAnotherView:',
    44080: 'showDocumentMap:',
    44084: 'showFunctionList:',
    44095: 'selectNextTab:',
    44096: 'selectPreviousTab:',
    44097: 'toggleMonitoring:',
    44098: 'moveTabForward:',
    44099: 'moveTabBackward:',
    44110: 'removeTabColor:',
    44116: 'selectFirstTab:',
    44117: 'selectLastTab:',
    45001: 'setEOLCRLF:',
    45002: 'setEOLLF:',
    45003: 'setEOLCR:',
    45004: 'setEncodingANSI:',
    45009: 'convertToEncodingANSI:'
}
ACTION_TO_ID = {v: k for k, v in CMD_TABLE.items()}

# ── Shortcut pretty-printing ────────────────────────────────────────────────

_SPECIAL_KEYS = {
    0x0d: 'Return', 0x09: 'Tab', 0x1b: 'Esc', 0x20: 'Space',
    0x08: 'Backspace', 0x7f: 'Delete',
    0xf700: 'Up', 0xf701: 'Down', 0xf702: 'Left', 0xf703: 'Right',
    0xf727: 'Ins', 0xf728: 'Del', 0xf729: 'Home', 0xf72b: 'End',
    0xf72c: 'PgUp', 0xf72d: 'PgDn',
}
for _i in range(19):                         # F1..F19 (0xF704..)
    _SPECIAL_KEYS[0xf704 + _i] = 'F%d' % (_i + 1)

def _shortcut(key, mask):
    if not key:
        return ''
    parts = []
    if mask & (1 << 18): parts.append('Ctrl')
    if mask & (1 << 19): parts.append('Opt')
    if mask & (1 << 17): parts.append('Shift')
    if mask & (1 << 20): parts.append('Cmd')
    code = ord(key[0])
    parts.append(_SPECIAL_KEYS.get(code, key.upper()))
    return '+'.join(parts)

# ── The walk (runs on the main thread; collects plain Python data only) ────

def _collect(rows, toolbar_rows):
    app = _msg(_cls('NSApplication'), 'sharedApplication')
    menubar = _msg(app, 'mainMenu')

    def walk(menu, path, in_plugins):
        items = _msg(menu, 'itemArray')
        count = _msg(items, 'count', ctypes.c_long)
        for i in range(count):
            it = _msg(items, 'objectAtIndex:', ctypes.c_void_p,
                      (ctypes.c_long,), i)
            if _msg(it, 'isSeparatorItem', ctypes.c_bool):
                continue
            title = _utf8(_msg(it, 'title'))
            tag = _msg(it, 'tag', ctypes.c_long)
            action = _msg(it, 'action')
            selname = (_objc.sel_getName(action).decode('ascii')
                       if action else '')
            key = _utf8(_msg(it, 'keyEquivalent'))
            mask = _msg(it, 'keyEquivalentModifierMask', ctypes.c_ulong)
            sub = _msg(it, 'submenu')
            if sub:
                # AppKit displays the SUBMENU's title for items that carry
                # one (the host names top-level menus that way).
                stitle = _utf8(_msg(sub, 'title'))
                if stitle:
                    title = stitle
            here = (path + ' > ' + title) if path else title
            if sub:
                walk(sub, here, in_plugins or tag == 9905)
            else:
                rows.append((here, title, selname, tag,
                             _shortcut(key, mask), in_plugins))

    # Skip the application (apple) menu at index 0: not a command surface.
    top = _msg(menubar, 'itemArray')
    n = _msg(top, 'count', ctypes.c_long)
    for i in range(1, n):
        it = _msg(top, 'objectAtIndex:', ctypes.c_void_p, (ctypes.c_long,), i)
        tag = _msg(it, 'tag', ctypes.c_long)
        sub = _msg(it, 'submenu')
        if sub:
            title = _utf8(_msg(sub, 'title')) or _utf8(_msg(it, 'title'))
            walk(sub, title, tag == 9905)

    win = _msg(app, 'mainWindow') or _msg(app, 'keyWindow')
    tb = _msg(win, 'toolbar') if win else None
    if tb:
        items = _msg(tb, 'items')
        count = _msg(items, 'count', ctypes.c_long)
        for i in range(count):
            it = _msg(items, 'objectAtIndex:', ctypes.c_void_p,
                      (ctypes.c_long,), i)
            label = (_utf8(_msg(it, 'label'))
                     or _utf8(_msg(it, 'paletteLabel')) or '-')
            ident = _utf8(_msg(it, 'itemIdentifier'))
            action = _msg(it, 'action')
            selname = (_objc.sel_getName(action).decode('ascii')
                       if action else '-')
            toolbar_rows.append((label, ident, selname))

# ── Report ──────────────────────────────────────────────────────────────────

def build_report():
    rows, toolbar_rows = [], []
    run_on_main(lambda: _collect(rows, toolbar_rows))

    out = []
    out.append('Nextpad++ UI Spy — menu & toolbar command IDs')
    out.append('=' * 78)
    out.append('cmdID   : notepad.menuCommand(<id>)  (host NppCommandDispatch'
               ' table, %d ids)' % len(CMD_TABLE))
    out.append('plugID  : Plugins menu FuncItem id — use'
               " notepad.runPluginCommand('<Plugin>', '<Item>')")
    out.append('')
    out.append('%-7s %-52s %-14s %s' % ('cmdID', 'Menu path', 'Shortcut',
                                        'Action'))
    out.append('-' * 95)
    mapped = 0
    for path, title, selname, tag, shortcut, in_plugins in rows:
        cmd = ACTION_TO_ID.get(selname)
        if cmd is not None:
            idtxt = str(cmd)
            mapped += 1
        elif in_plugins and tag:
            idtxt = 'p%d' % tag
        else:
            idtxt = '-'
        out.append('%-7s %-52s %-14s %s' % (idtxt, path[:52], shortcut,
                                            selname))
    out.append('')
    if toolbar_rows:
        out.append('TOOLBAR (label | identifier | action) — informational:'
                   ' toolbar buttons are not scriptable; use the menu ids')
        out.append('-' * 95)
        for label, ident, selname in toolbar_rows:
            out.append('%-24s %-40s %s' % (label[:24], ident[:40], selname))
        out.append('')
    out.append('%d menu items listed; %d have a menuCommand id; p<N> ids are'
               ' plugin FuncItem commands.' % (len(rows), mapped))
    return '\n'.join(out) + '\n'

console.show()
console.write(build_report())

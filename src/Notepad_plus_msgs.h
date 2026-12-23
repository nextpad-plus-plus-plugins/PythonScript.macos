// PythonScript.macos — Notepad_plus_msgs.h (macOS port shim)
//
// The canonical plugin ABI on this platform is the host's
// NppPluginInterfaceMac.h (UTF-8 strings, uintptr_t handles, same NPPM_/NPPN_
// integer values as Windows). This header layers on top of it the parts of
// the Windows Notepad_plus_msgs.h that PythonScript's sources use but the
// host header does not define: the LangType enum, a few deprecated/unhandled
// message numbers (sent anyway; unknown messages return 0 on this host, the
// documented degradation), BUFFERENCODING values and session structs.
//
// ⚠ LangType divergence (host contract, see NppPluginInterfaceMac.h):
// this host's LangType table is FROZEN at L_ERRORLIST = 94 and L_EXTERNAL is
// 95 here, while current upstream Windows has L_ESCSEQ = 95 / L_EXTERNAL = 97.
// The enum below is the upstream order truncated accordingly. Do NOT paste a
// newer Windows enum over it.

#ifndef NPP_MSGS_MAC_SHIM_H
#define NPP_MSGS_MAC_SHIM_H

#include "NppPluginInterfaceMac.h"

// The host header defines SendMessage(h,m,w,l) in terms of a global nppData;
// PythonScript routes through nppMacSendMessage() instead (it releases the
// Python GIL around the call — see MacShimSupport.mm).
#ifdef SendMessage
#undef SendMessage
#undef SendMessageW
#undef SendMessageA
#endif

enum LangType {L_TEXT, L_PHP , L_C, L_CPP, L_CS, L_OBJC, L_JAVA, L_RC,
               L_HTML, L_XML, L_MAKEFILE, L_PASCAL, L_BATCH, L_INI, L_ASCII, L_USER,
               L_ASP, L_SQL, L_VB, L_JS_EMBEDDED, L_CSS, L_PERL, L_PYTHON, L_LUA,
               L_TEX, L_FORTRAN, L_BASH, L_FLASH, L_NSIS, L_TCL, L_LISP, L_SCHEME,
               L_ASM, L_DIFF, L_PROPS, L_PS, L_RUBY, L_SMALLTALK, L_VHDL, L_KIX, L_AU3,
               L_CAML, L_ADA, L_VERILOG, L_MATLAB, L_HASKELL, L_INNO, L_SEARCHRESULT,
               L_CMAKE, L_YAML, L_COBOL, L_GUI4CLI, L_D, L_POWERSHELL, L_R, L_JSP,
               L_COFFEESCRIPT, L_JSON, L_JAVASCRIPT, L_FORTRAN_77, L_BAANC, L_SREC,
               L_IHEX, L_TEHEX, L_SWIFT,
               L_ASN1, L_AVS, L_BLITZBASIC, L_PUREBASIC, L_FREEBASIC,
               L_CSOUND, L_ERLANG, L_ESCRIPT, L_FORTH, L_LATEX,
               L_MMIXAL, L_NIM, L_NNCRONTAB, L_OSCRIPT, L_REBOL,
               L_REGISTRY, L_RUST, L_SPICE, L_TXT2TAGS, L_VISUALPROLOG,
               L_TYPESCRIPT, L_JSON5, L_MSSQL, L_GDSCRIPT, L_HOLLYWOOD,
               L_GOLANG, L_RAKU, L_TOML, L_SAS, L_ERRORLIST,
               // Host table is frozen here; L_EXTERNAL = 95 on this platform.
               L_EXTERNAL};

enum class ExternalLexerAutoIndentMode { Standard, C_Like, Custom };
enum class MacroStatus { Idle, RecordInProgress, RecordingStopped, PlayingBack };
enum winVer { WV_UNKNOWN, WV_WIN32S, WV_95, WV_98, WV_ME, WV_NT, WV_W2K, WV_XP,
              WV_S2003, WV_XPX64, WV_VISTA, WV_WIN7, WV_WIN8, WV_WIN81, WV_WIN10, WV_WIN11 };
enum Platform { PF_UNKNOWN, PF_X86, PF_X64, PF_IA64, PF_ARM64 };

// UniMode — values of NPPM_GETBUFFERENCODING (same table as Windows).
enum UniMode { uni8Bit = 0, uniUTF8 = 1, uni16BE = 2, uni16LE = 3,
               uniCookie = 4, uni7Bit = 5, uni16BigEndian = 6, uni16LittleEndian = 7, uniEnd };

// ── Message numbers the host header leaves out ─────────────────────────────
// All take the Windows values. The host's dispatch answers 0 for the ones it
// does not implement — that "unknown message → 0" contract is what the
// NotepadPlusWrapper degradations rely on.
#define NPPM_GETNBSESSIONFILES_DEPRECATED       (NPPMSG + 13)
#define NPPM_GETSESSIONFILES_DEPRECATED         (NPPMSG + 14)
#define NPPM_SAVESESSION_DEPRECATED             (NPPMSG + 15)
#define NPPM_DESTROYSCINTILLAHANDLE_DEPRECATED  (NPPMSG + 21)
#define NPPM_ADDTOOLBARICON_DEPRECATED          (NPPMSG + 41)
#define NPPM_ALLOCATESUPPORTED_DEPRECATED       (NPPMSG + 80)
#define NPPM_GETOPENFILENAMESPRIMARY_DEPRECATED (NPPMSG + 17)
#define NPPM_GETOPENFILENAMESSECOND_DEPRECATED  (NPPMSG + 18)
#define NPPM_GETOPENFILENAMES_DEPRECATED        (NPPMSG + 8)
#define NPPM_GETENABLETHEMETEXTUREFUNC_DEPRECATED (NPPMSG + 45)
#define NPPM_SETSMOOTHFONT_DEPRECATED           (NPPMSG + 92)

// Session API (host implements LOADSESSION + SAVECURRENTSESSION only).
struct sessionInfo {
    TCHAR* sessionFilePathName;
    int nbFile;
    TCHAR** files;
};

// NPPM_ADDTOOLBARICON_FORDARKMODE on this host takes lParam = UTF-8 png
// filename (looked up in the plugin's folder), not this struct — kept only
// so adapted code compiles where it mentions the type.
struct toolbarIconsWithDarkMode {
    void* hToolbarBmp;
    void* hToolbarIcon;
    void* hToolbarIconDarkMode;
};

// NPPM_SETLINENUMBERWIDTHMODE values (Windows parity; message is a
// documented no-op on this host).
#define LINENUMWIDTH_DYNAMIC  0
#define LINENUMWIDTH_CONSTANT 1

#define VAR_NOT_RECOGNIZED 0
#define FULL_CURRENT_PATH 1
#define CURRENT_DIRECTORY 2
#define FILE_NAME 3
#define NAME_PART 4
#define EXT_PART 5
#define CURRENT_WORD 6
#define NPP_DIRECTORY 7
#define CURRENT_LINE 8
#define CURRENT_COLUMN 9
#define NPP_FULL_FILE_PATH 10
#define GETFILENAMEATCURSOR 11
#define CURRENT_LINESTR 12

#endif // NPP_MSGS_MAC_SHIM_H

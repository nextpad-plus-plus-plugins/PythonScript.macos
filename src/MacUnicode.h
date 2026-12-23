// PythonScript.macos — MacUnicode.h
// POSIX/CoreFoundation replacements for the Win32 Unicode services the
// u32_regex_traits engine uses (GetStringTypeExW, LCMapStringW case mapping,
// LCMAP_SORTKEY collation keys). Pure C/C++ interface — usable from the
// regex traits headers without Objective-C.
#ifndef MACUNICODE_H
#define MACUNICODE_H

#include <cstdint>
#include <string>

namespace MacUnicode
{
	// CT_CTYPE1 classification bits (Windows values — the regex class masks
	// in UTF8Iterator.cpp are built from these).
	unsigned classifyCtype1(uint32_t codepoint);

	uint32_t toLower(uint32_t codepoint);
	uint32_t toUpper(uint32_t codepoint);

	// Locale collation key for a UTF-32 string; primary level strips case
	// and combining marks first (approximation of the Windows sortkey's
	// primary level).
	std::basic_string<unsigned char> sortKey(const std::u32string &text, bool onlyPrimaryLevel);
}

#endif

// PythonScript.macos — MacUnicode.cpp (see MacUnicode.h)
#include "MacUnicode.h"

#include <wctype.h>
#include <wchar.h>
#include <xlocale.h>
#include <CoreFoundation/CoreFoundation.h>

namespace
{
	locale_t utf8Locale()
	{
		static locale_t loc = newlocale(LC_ALL_MASK, "en_US.UTF-8", NULL);
		return loc;   // NULL falls back to the C locale in the *_l calls
	}
}

namespace MacUnicode
{

unsigned classifyCtype1(uint32_t cp)
{
	// Windows CT_CTYPE1 bits.
	enum {
		C1_UPPER = 0x0001, C1_LOWER = 0x0002, C1_DIGIT = 0x0004,
		C1_SPACE = 0x0008, C1_PUNCT = 0x0010, C1_CNTRL = 0x0020,
		C1_BLANK = 0x0040, C1_XDIGIT = 0x0080, C1_ALPHA = 0x0100,
		C1_DEFINED = 0x0200
	};
	locale_t loc = utf8Locale();
	wint_t c = (wint_t)cp;
	unsigned mask = 0;
	if (iswupper_l(c, loc))  mask |= C1_UPPER;
	if (iswlower_l(c, loc))  mask |= C1_LOWER;
	if (iswdigit_l(c, loc))  mask |= C1_DIGIT;
	if (iswspace_l(c, loc))  mask |= C1_SPACE;
	if (iswpunct_l(c, loc))  mask |= C1_PUNCT;
	if (iswcntrl_l(c, loc))  mask |= C1_CNTRL;
	if (c == '\t' || iswblank_l(c, loc)) mask |= C1_BLANK;
	if (iswxdigit_l(c, loc)) mask |= C1_XDIGIT;
	if (iswalpha_l(c, loc))  mask |= C1_ALPHA;
	if (mask || iswprint_l(c, loc)) mask |= C1_DEFINED;
	return mask;
}

uint32_t toLower(uint32_t cp)
{
	return (uint32_t)towlower_l((wint_t)cp, utf8Locale());
}

uint32_t toUpper(uint32_t cp)
{
	return (uint32_t)towupper_l((wint_t)cp, utf8Locale());
}

std::basic_string<unsigned char> sortKey(const std::u32string &text, bool onlyPrimaryLevel)
{
	// UTF-32 -> CFString.
	CFStringRef raw = CFStringCreateWithBytes(kCFAllocatorDefault,
		(const UInt8 *)text.data(), (CFIndex)(text.size() * 4),
		kCFStringEncodingUTF32LE, false);
	if (!raw)
		return std::basic_string<unsigned char>();

	CFMutableStringRef work = CFStringCreateMutableCopy(kCFAllocatorDefault, 0, raw);
	CFRelease(raw);
	if (!work)
		return std::basic_string<unsigned char>();

	if (onlyPrimaryLevel)
	{
		// Primary collation level ~ case- and diacritic-insensitive.
		CFStringTransform(work, NULL, kCFStringTransformStripCombiningMarks, false);
		CFStringLowercase(work, NULL);
	}

	// wcsxfrm over the normalized text gives a byte-comparable locale key.
	CFIndex len = CFStringGetLength(work);
	std::u32string normalized((size_t)len * 2 + 1, 0);   // worst case
	CFIndex used = 0;
	CFStringGetBytes(work, CFRangeMake(0, len), kCFStringEncodingUTF32LE, '?', false,
	                 (UInt8 *)&normalized[0], (CFIndex)(normalized.size() * 4), &used);
	CFRelease(work);
	normalized.resize((size_t)used / 4);

	std::wstring wide(normalized.begin(), normalized.end());
	locale_t loc = utf8Locale();
	size_t needed = wcsxfrm_l(NULL, wide.c_str(), 0, loc);
	if (needed == (size_t)-1)
		return std::basic_string<unsigned char>();
	std::wstring key(needed + 1, L'\0');
	wcsxfrm_l(&key[0], wide.c_str(), needed + 1, loc);

	// Collapse the wchar key into bytes (values are small in practice; keep
	// 3 bytes per element so ordering is preserved for larger values).
	std::basic_string<unsigned char> bytes;
	bytes.reserve(needed * 3);
	for (size_t i = 0; i < needed; ++i)
	{
		uint32_t v = (uint32_t)key[i];
		bytes.push_back((unsigned char)((v >> 16) & 0xFF));
		bytes.push_back((unsigned char)((v >> 8) & 0xFF));
		bytes.push_back((unsigned char)(v & 0xFF));
	}
	return bytes;
}

}

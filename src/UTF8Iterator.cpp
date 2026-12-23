#include "stdafx.h"

#include "UTF8Iterator.h"

void UTF8Iterator::readCharacter()
{
	UtfConversion::Utf8Decoder decoder(_doc + _pos, bytesLeft());
	_character = decoder.decodedChar();
	_utf8Length = decoder.decodedLength();
}

typedef u32_regex_traits::charT charT;
typedef u32_regex_traits::string_type regex_string_type;
typedef u32_regex_traits::char_class_type char_class_type;

char_class_type u32_regex_traits::lookup_classname(const charT* p1, const charT* p2) {
	static const char_class_type masks[] = {
		C1_ALPHA|C1_DIGIT, // alnum
		C1_ALPHA, // alpha
		C1_BLANK, // blank
		C1_CNTRL, // cntrl
		C1_DIGIT, // d
		C1_DIGIT, // digit
		~(C1_CNTRL|C1_SPACE|C1_BLANK) & 0x1ff, // graph
		mask_horizontal, // h
		C1_LOWER, // l
		C1_LOWER, // lower
		~C1_CNTRL & 0x1ff, // print
		C1_PUNCT, // punct
		C1_SPACE, // s
		C1_SPACE, // space
		C1_UPPER, // u
		mask_unicode, // unicode
		C1_UPPER, // upper
		mask_vertical, // v
		C1_ALPHA|C1_DIGIT | mask_word, // w
		C1_ALPHA|C1_DIGIT | mask_word, // word
		C1_XDIGIT // xdigit
	};
	//NOTE: PEARL is case sensitive in class names, so we do case sensitive matches, but standard regex traits from Boost do case insensitive matches.
	std::size_t class_id = boost::BOOST_REGEX_DETAIL_NS::get_default_class_id(p1, p2);
	if (class_id < ARRAY_LENGTH(masks))
		return masks[class_id];
	if (p2 - p1 == 1) { // Support for negative "single character" character classes.
		charT c[1] = { tolower(*p1) };
		class_id = boost::BOOST_REGEX_DETAIL_NS::get_default_class_id(c, c+1);
		if (class_id < ARRAY_LENGTH(masks))
			return masks[class_id]; // The inversion is done by basic_regex_parser, if the character has class regex_constants::escape_type_not_class.
	}
	ConstString<charT> classname(p1, std::min((int)(p2-p1), 5));
	if (classname == "inval")
		return mask_invalid;
	return 0;
}

regex_string_type u32_regex_traits::lookup_collatename(const charT* p1, const charT* p2) {
	u8string name = UtfConversion::toUtf8(ConstString<charT>(p1, p2-p1));
	u8string result = boost::BOOST_REGEX_DETAIL_NS::lookup_default_collate_name(name);
	return UtfConversion::toUtf32(result);
}

charT u32_regex_traits::mapChar(charT c, DWORD mapFlags) {
	// macOS: direct code-point case mapping (MacUnicode.cpp).
	if (mapFlags & LCMAP_LOWERCASE)
		return (charT)MacUnicode::toLower((uint32_t)c);
	if (mapFlags & LCMAP_UPPERCASE)
		return (charT)MacUnicode::toUpper((uint32_t)c);
	return c;
}

regex_string_type u32_regex_traits::genSortkey(const charT* p1, const charT* p2, bool onlyPrimaryLevel) {
	std::wstring str = UtfConversion::toUtf16(ConstString<charT>(p1, p2-p1));
	std::basic_string<UCHAR> sortkey = genSortkey(str, onlyPrimaryLevel);
	return convertSortkeyToInts(sortkey);
}

std::basic_string<UCHAR> u32_regex_traits::genSortkey(const std::wstring& wstr, bool onlyPrimaryLevel) {
	// macOS: locale collation key via wcsxfrm (primary level approximated by
	// case folding + stripping combining marks first) — MacUnicode.cpp.
	std::u32string u32(wstr.begin(), wstr.end());
	return MacUnicode::sortKey(u32, onlyPrimaryLevel);
}
regex_string_type u32_regex_traits::convertSortkeyToInts(const std::basic_string<UCHAR>& sortkey) {
	size_t length_as_ints = (sortkey.length()+2) / 3; // We store 3 bytes per int, to be certain we do not generate a negative int.
	regex_string_type sortkey_ints;
	sortkey_ints.reserve(length_as_ints);
	size_t i = 0;
	for (i = 3; i < sortkey.length(); i += 3)
		sortkey_ints += (sortkey[i-3]<<16) | (sortkey[i-2]<<8) | sortkey[i-1];
	U32 last_value = 0;
	switch (sortkey.length() % 3) {
		case 2: last_value |= sortkey[i-2]<<8;
		case 1: last_value |= sortkey[i-3]<<16;
			sortkey_ints += last_value;
	}
	return sortkey_ints;
}

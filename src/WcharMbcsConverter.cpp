/*
This file is part of Plugin Manager Plugin for Notepad++

Copyright (C)2009-2010 Dave Brotherstone <davegb@pobox.com>

This program is free software; you can redistribute it and/or
modify it under the terms of the GNU General Public License
as published by the Free Software Foundation; either version 2
of the License, or (at your option) any later version.

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with this program; if not, write to the Free Software
Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA  02110-1301, USA.

macOS port: TCHAR is char and everything is UTF-8, so the tchar conversions
are plain copies; char2wchar/wchar2char convert UTF-8 <-> UTF-32 (wchar_t is
32-bit on macOS) by hand, replacing invalid sequences with U+FFFD.
*/
#include "stdafx.h"
#include "WcharMbcsConverter.h"

static std::shared_ptr<char> dupNarrow(const char *s)
{
	if (!s) s = "";
	size_t len = strlen(s) + 1;
	std::shared_ptr<char> out(new char[len], std::default_delete<char[]>());
	memcpy(out.get(), s, len);
	return out;
}

std::shared_ptr<wchar_t> WcharMbcsConverter::char2wchar(const char* mbStr)
{
	if (!mbStr) mbStr = "";
	size_t n = strlen(mbStr);
	std::shared_ptr<wchar_t> out(new wchar_t[n + 1], std::default_delete<wchar_t[]>());
	size_t o = 0;
	for (size_t i = 0; i < n; )
	{
		unsigned char c = (unsigned char)mbStr[i];
		uint32_t cp = 0xFFFD;
		size_t take = 1;
		if (c < 0x80) { cp = c; }
		else if ((c & 0xE0) == 0xC0 && i + 1 < n && (mbStr[i+1] & 0xC0) == 0x80)
		{ cp = ((c & 0x1F) << 6) | (mbStr[i+1] & 0x3F); take = 2; }
		else if ((c & 0xF0) == 0xE0 && i + 2 < n && (mbStr[i+1] & 0xC0) == 0x80 && (mbStr[i+2] & 0xC0) == 0x80)
		{ cp = ((c & 0x0F) << 12) | ((mbStr[i+1] & 0x3F) << 6) | (mbStr[i+2] & 0x3F); take = 3; }
		else if ((c & 0xF8) == 0xF0 && i + 3 < n && (mbStr[i+1] & 0xC0) == 0x80 && (mbStr[i+2] & 0xC0) == 0x80 && (mbStr[i+3] & 0xC0) == 0x80)
		{ cp = ((c & 0x07) << 18) | ((mbStr[i+1] & 0x3F) << 12) | ((mbStr[i+2] & 0x3F) << 6) | (mbStr[i+3] & 0x3F); take = 4; }
		out.get()[o++] = (wchar_t)cp;
		i += take;
	}
	out.get()[o] = L'\0';
	return out;
}

std::shared_ptr<char> WcharMbcsConverter::wchar2char(const wchar_t* wcStr)
{
	if (!wcStr) wcStr = L"";
	size_t n = wcslen(wcStr);
	// Worst case 4 bytes per code point.
	std::shared_ptr<char> out(new char[n * 4 + 1], std::default_delete<char[]>());
	size_t o = 0;
	for (size_t i = 0; i < n; ++i)
	{
		uint32_t cp = (uint32_t)wcStr[i];
		if (cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)) cp = 0xFFFD;
		char *d = out.get();
		if (cp < 0x80) d[o++] = (char)cp;
		else if (cp < 0x800)
		{ d[o++] = (char)(0xC0 | (cp >> 6)); d[o++] = (char)(0x80 | (cp & 0x3F)); }
		else if (cp < 0x10000)
		{ d[o++] = (char)(0xE0 | (cp >> 12)); d[o++] = (char)(0x80 | ((cp >> 6) & 0x3F)); d[o++] = (char)(0x80 | (cp & 0x3F)); }
		else
		{ d[o++] = (char)(0xF0 | (cp >> 18)); d[o++] = (char)(0x80 | ((cp >> 12) & 0x3F)); d[o++] = (char)(0x80 | ((cp >> 6) & 0x3F)); d[o++] = (char)(0x80 | (cp & 0x3F)); }
	}
	out.get()[o] = '\0';
	return out;
}

std::shared_ptr<TCHAR> WcharMbcsConverter::char2tchar(const char* mbStr)
{
	return dupNarrow(mbStr);
}

std::shared_ptr<char> WcharMbcsConverter::tchar2char(const TCHAR* tStr)
{
	return dupNarrow(tStr);
}

std::shared_ptr<TCHAR> WcharMbcsConverter::tchar2tchar(const TCHAR* tStr)
{
	return dupNarrow(tStr);
}

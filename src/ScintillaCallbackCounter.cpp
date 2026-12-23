#include "stdafx.h"
#include "ScintillaCallbackCounter.h"

namespace NppPythonScript 
{
	thread_local DepthCounter ScintillaCallbackCounter::s_depth;
}
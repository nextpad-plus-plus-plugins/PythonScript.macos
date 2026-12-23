#ifndef SCINTILLACALLBACKCOUNTER_20140315_H
#define SCINTILLACALLBACKCOUNTER_20140315_H

#include "DepthCounter.h"

namespace NppPythonScript
{
class ScintillaCallbackCounter
{
public:
	static DepthLevel inCallback() { return s_depth.increase(); }
	static bool isInCallback() { return s_depth.getDepth() != 0; }

private:
    // macOS: thread_local — a callback runs either on the main thread (host
    // notifications) or on the script thread (synthesized save-point
    // notifications); "am I inside a callback" is a per-thread question.
    static thread_local DepthCounter s_depth;
};

}
#endif // SCINTILLACALLBACKCOUNTER_20140315_H
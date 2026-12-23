// PythonScript.macos — SciCompat.h
// Scintilla messages the upstream-generated wrapper knows but the host's
// vendored Scintilla does not define yet. Values from the upstream
// Scintilla.h (docs-upstream/win-src-headers). Sending one to the host's
// Scintilla returns 0 — the standard unknown-message degradation.
#ifndef PS_SCICOMPAT_H
#define PS_SCICOMPAT_H

#ifndef SCI_SETSCALETECHNIQUE
#define SCI_SETSCALETECHNIQUE 2820
#ifndef SCTD_CONTROLCHAR
#define SCTD_CONTROLCHAR 2
#endif
#ifndef SC_STATUS_OUTSIDE_DOCUMENT
#define SC_STATUS_OUTSIDE_DOCUMENT 3
#endif
#ifndef SC_UPDATE_TEXT
#define SC_UPDATE_TEXT 0x10
#endif
#ifndef SC_UPDATE_LINE_COUNT
#define SC_UPDATE_LINE_COUNT 0x20
#endif
#ifndef SCALE_TECHNIQUE_DEFAULT
#define SCALE_TECHNIQUE_DEFAULT 0
#endif
#ifndef SCALE_TECHNIQUE_PIXEL_ALIGNED
#define SCALE_TECHNIQUE_PIXEL_ALIGNED 1
#endif

#endif
#ifndef SCI_GETSCALETECHNIQUE
#define SCI_GETSCALETECHNIQUE 2821
#endif

#ifndef SCTD_CONTROLCHAR
#define SCTD_CONTROLCHAR 2
#endif
#ifndef SC_STATUS_OUTSIDE_DOCUMENT
#define SC_STATUS_OUTSIDE_DOCUMENT 3
#endif
#ifndef SC_UPDATE_TEXT
#define SC_UPDATE_TEXT 0x10
#endif
#ifndef SC_UPDATE_LINE_COUNT
#define SC_UPDATE_LINE_COUNT 0x20
#endif
#ifndef SCALE_TECHNIQUE_DEFAULT
#define SCALE_TECHNIQUE_DEFAULT 0
#endif
#ifndef SCALE_TECHNIQUE_PIXEL_ALIGNED
#define SCALE_TECHNIQUE_PIXEL_ALIGNED 1
#endif

#endif

#!/bin/sh
# Older Siri-voice renderer. The shipped clips now come from scripts/make-cues-openai.sh;
# use this one only to go back to the system voice (run it with --all so voices don't mix).
# Re-render the pre-recorded cues (Shared/Cues) after changing any cue wording.
# Renders only phrases without a clip; pass --all to redo every clip.
# Uses the Mac's system voice: System Settings › Accessibility › Read & Speak.
set -e
cd "$(dirname "$0")/.."
bin="${TMPDIR:-/tmp}/c25k-make-cues"
swiftc -O -o "$bin" Shared/Plan.swift Shared/Timeline.swift Shared/Motivation.swift Shared/CueClips.swift scripts/make-cues/main.swift
"$bin" Shared/Cues "$@"

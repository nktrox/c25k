#!/bin/sh
# Re-render the pre-recorded cues (Shared/Cues) with OpenAI text-to-speech.
# Renders only phrases without a clip; pass --all to redo every clip, or
# --samples DIR [voices...] to hear a few lines in several voices first.
# Needs OPENAI_API_KEY, or the key in ~/.config/c25k/openai-key.
set -e
cd "$(dirname "$0")/.."
bin="${TMPDIR:-/tmp}/c25k-make-cues-openai"
swiftc -O -o "$bin" Shared/Plan.swift Shared/Timeline.swift Shared/Motivation.swift Shared/CueClips.swift scripts/make-cues-openai/main.swift
"$bin" Shared/Cues "$@"

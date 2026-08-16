#!/bin/bash
# Logic tests for the repair/learning layer. No Xcode required.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
xcrun swiftc -O \
  Murmur/Core/Refine/Phonetics.swift \
  Murmur/Core/Refine/Vocabulary.swift \
  Murmur/Core/Refine/PhraseRepair.swift \
  Murmur/Core/Refine/RefineMode.swift \
  Murmur/Core/Refine/DriftGuard.swift \
  Murmur/Core/Learning/CorrectionLearner.swift \
  Tests/main.swift \
  -o build/tests
./build/tests

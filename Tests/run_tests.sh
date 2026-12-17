#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "==> [1/3] Build-only check & codesign verification"
OUT_DIR="$TMP_DIR/out" "$ROOT_DIR/build.sh" --build-only
BIN="$TMP_DIR/out/StealthSleep.app/Contents/MacOS/StealthSleep"

echo "==> [2/3] CLI smoke checks (--version, help)"
"$BIN" --version | grep -q "StealthSleep"
"$BIN" help | grep -q "Usage:"

echo "==> [3/3] KeyTranslator unit tests"
cat <<'EOF' > "$TMP_DIR/main.swift"
import Foundation
import CoreGraphics

let t = KeyTranslator.shared

func expect(_ label: String, _ actual: KeyAction, matches predicate: (KeyAction) -> Bool) {
    guard predicate(actual) else {
        fputs("FAIL: \(label) -> got \(actual)\n", stderr)
        exit(1)
    }
    print("PASS: \(label) -> \(actual)")
}

expect("Return -> submit", t.translate(keyCode: 36, flags: [])) {
    if case .submit = $0 { return true }; return false
}
expect("Numpad Enter -> submit", t.translate(keyCode: 76, flags: [])) {
    if case .submit = $0 { return true }; return false
}
expect("Delete -> backspace", t.translate(keyCode: 51, flags: [])) {
    if case .backspace = $0 { return true }; return false
}
expect("Escape -> clear", t.translate(keyCode: 53, flags: [])) {
    if case .clear = $0 { return true }; return false
}
expect("Cmd+A -> ignore", t.translate(keyCode: 0, flags: .maskCommand)) {
    if case .ignore = $0 { return true }; return false
}
expect("Ctrl+A -> ignore", t.translate(keyCode: 0, flags: .maskControl)) {
    if case .ignore = $0 { return true }; return false
}
expect("Key 0 -> character(a)", t.translate(keyCode: 0, flags: [])) {
    if case .character(let s) = $0, s == "a" { return true }; return false
}
expect("Shift+Key 0 -> character(A)", t.translate(keyCode: 0, flags: .maskShift)) {
    if case .character(let s) = $0, s == "A" { return true }; return false
}
expect("Key 18 -> character(1)", t.translate(keyCode: 18, flags: [])) {
    if case .character(let s) = $0, s == "1" { return true }; return false
}
expect("Shift+Key 18 -> character(!)", t.translate(keyCode: 18, flags: .maskShift)) {
    if case .character(let s) = $0, s == "!" { return true }; return false
}
EOF

swiftc \
  -framework Carbon \
  -framework CoreGraphics \
  "$ROOT_DIR/Sources/StealthSleep/KeyTranslator.swift" \
  "$TMP_DIR/main.swift" \
  -o "$TMP_DIR/test_keytranslator"

"$TMP_DIR/test_keytranslator"

echo "==> All tests passed!"

#!/bin/bash

# Checks check_app_intents_types.py against probe apps built from a tiny Swift module named
# Annotate: missing slices (thin, zero-slice, and a universal header that mislabels a slice) and
# types that match by name but not by kind must fail; canonical spellings (word substitutions,
# nested types) must pass.
# Usage: ./scripts/ci/check_app_intents_types_test.sh (from anywhere; needs Xcode). VERBOSE=1 prints
# each probe's output.

set -euo pipefail

GUARD="$(cd "$(dirname "$0")" && pwd)/check_app_intents_types.py"
BOTH=(--require-arch arm64 --require-arch x86_64)

root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT

# -Onone keeps every type, like a Debug build, so each probe controls what is present.
cat >"$root/main.swift" <<'EOF'
struct SetColorIntent {}
struct AnnotateCommandIntent {}
struct Outer { enum Inner {} }
print("probe")
EOF
for arch in arm64 x86_64; do
	xcrun swiftc -Onone -module-name Annotate -target "$arch-apple-macos14.0" "$root/main.swift" -o "$root/$arch"
done
lipo -create "$root/arm64" "$root/x86_64" -output "$root/universal"

# A universal binary with zero slices.
printf '\xca\xfe\xba\xbe\x00\x00\x00\x00' >"$root/empty"

# Two arm64 slices, the second one's universal header entry claiming x86_64. The script must
# read each slice's own header, so this one has no x86_64 slice.
python3 - "$root" <<'EOF'
import struct, sys
root = sys.argv[1]
arm64 = open(f"{root}/arm64", "rb").read()
first = 0x4000
second = first + ((len(arm64) + 0x3FFF) & ~0x3FFF)
header = struct.pack(">II", 0xCAFEBABE, 2)
header += struct.pack(">iiIII", 0x0100000C, 0, first, len(arm64), 14)
header += struct.pack(">iiIII", 0x01000007, 3, second, len(arm64), 14)
data = bytearray(second + len(arm64))
data[: len(header)] = header
data[first : first + len(arm64)] = arm64
data[second:] = arm64
open(f"{root}/mislabeled", "wb").write(data)
EOF

failures=0

# Builds an app around a binary and metadata naming the given types, runs the guard, and
# asserts on its exit status.
# Arguments: expected result (pass or fail), description, binary, comma-separated mangled
# names, then any guard options.
check() {
	local expected="$1" description="$2" binary="$3" names="$4" output status
	shift 4
	local app="$root/Probe.app"
	rm -rf "$app"
	mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Metadata.appintents"
	cp "$root/$binary" "$app/Contents/MacOS/Annotate"
	plutil -create xml1 "$app/Contents/Info.plist"
	plutil -insert CFBundleExecutable -string Annotate "$app/Contents/Info.plist"
	python3 -c 'import json, sys; print(json.dumps({"actions": {n: {"mangledTypeName": n} for n in sys.argv[1].split(",")}}))' \
		"$names" >"$app/Contents/Resources/Metadata.appintents/extract.actionsdata"

	if output=$("$GUARD" "$@" "$app" 2>&1); then
		status=pass
	else
		status=fail
	fi

	if [ -n "${VERBOSE:-}" ]; then
		echo "$status: $description"
		echo "$output" | sed 's/^/    /'
	fi

	if [ "$status" != "$expected" ]; then
		echo "❌ expected $expected, got $status: $description" >&2
		echo "$output" | sed 's/^/    /' >&2
		failures=$((failures + 1))
	fi
}

intent=8Annotate14SetColorIntentV

check pass "universal binary with both slices" universal "$intent" "${BOTH[@]}"
check fail "arm64 only" arm64 "$intent" "${BOTH[@]}"
check fail "x86_64 only" x86_64 "$intent" "${BOTH[@]}"
check fail "universal header with zero slices" empty "$intent" "${BOTH[@]}"
check fail "zero slices, no slices required" empty "$intent"
check fail "header entry mislabels an arm64 slice as x86_64" mislabeled "$intent" "${BOTH[@]}"
check pass "thin binary, no slices required" arm64 "$intent"

check fail "enum wanted, struct present" universal 8Annotate14SetColorIntentO "${BOTH[@]}"
check fail "class wanted, struct present" universal 8Annotate14SetColorIntentC "${BOTH[@]}"
check fail "type missing" universal 8Annotate14SetBoardIntentV "${BOTH[@]}"
check pass "word substitution in the wanted name" universal 8Annotate0A13CommandIntentV "${BOTH[@]}"
check pass "nested enum" universal 8Annotate5OuterV5InnerO "${BOTH[@]}"
check fail "nested type with the wrong kind" universal 8Annotate5OuterV5InnerV "${BOTH[@]}"
check fail "one of several missing" universal "$intent,8Annotate14SetBoardIntentV" "${BOTH[@]}"

if [ "$failures" -gt 0 ]; then
	echo "❌ $failures App Intents check probe(s) failed" >&2
	exit 1
fi
echo "✅ App Intents check passes its probes"

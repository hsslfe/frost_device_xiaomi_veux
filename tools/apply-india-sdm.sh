#!/bin/bash
set -eu
device=$(cd "$(dirname "$0")/.." && pwd)
display="$device/../../../hardware/qcom-caf/sm8350/display"
patch="$device/patches/display/veux-india-sdm.patch"
cd "$display"
if git apply --reverse --check "$patch" 2>/dev/null; then
    echo "Veux India SDM layout already applied"
    exit 0
fi
git apply --check "$patch"
git apply "$patch"
echo "Applied veux India SDM layout"

#!/bin/sh
# Takes the screenshots integration_test/walkthrough_test.dart asks for (see its header):
#   tools/walkthrough.sh <simulator id> <out folder>
# Runs until the test asks for its last shot (10-receive), or 10 minutes.
set -u
DEV=$1
OUT=$2
mkdir -p "$OUT"
end=$(($(date +%s) + 600))
while [ "$(date +%s)" -lt "$end" ]; do
    DATA=$(xcrun simctl get_app_container "$DEV" com.spcmn.flacmn data 2>/dev/null)
    REQ="$DATA/Library/Caches/shot-request"   # getTemporaryDirectory is Library/Caches on iOS
    if [ -n "$DATA" ] && [ -f "$REQ" ]; then
        NAME=$(cat "$REQ")
        xcrun simctl io "$DEV" screenshot "$OUT/$NAME.png" >/dev/null 2>&1
        rm -f "$REQ"
        echo "took $NAME"
        [ "$NAME" = "10-receive" ] && exit 0
    fi
    sleep 0.3
done

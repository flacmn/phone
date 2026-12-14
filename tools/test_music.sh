#!/bin/sh
# Make the integration test's albums (tone FLACs, made with ffmpeg and tagged with metaflac) and copy them into the
# app's Documents folder on a simulator, which the app reads as On My iPhone > flacmn:
#   tools/test_music.sh [simulator id]      (default: the booted one)
# The app must be installed first, and `flutter test integration_test` uninstalls it when it finishes, so:
#   flutter build ios --simulator --debug && xcrun simctl install booted build/ios/iphonesimulator/Runner.app
#   tools/test_music.sh && flutter test integration_test -d <simulator id>
# Test Signals: two 16/44.1 tracks and a cover, for track-to-track playback, with ReplayGain tags (album −3 dB, each
# song −6 dB). Hi-res Test: one 24/96 track, untagged.
set -eu
DEV=${1:-booted}
OUT=$(mktemp -d)
A="$OUT/spcmn/Test Signals"
B="$OUT/spcmn/Hi-res Test"
mkdir -p "$A" "$B"
ffmpeg -loglevel error -f lavfi -i "sine=frequency=220:duration=12" -f lavfi -i "sine=frequency=330:duration=12" \
    -filter_complex "[0][1]amerge=inputs=2" -ar 44100 -sample_fmt s16 "$A/01 - Fifth.flac"
ffmpeg -loglevel error -f lavfi -i "aevalsrc=0.4*sin(2*PI*(110+20*t)*t)|0.4*sin(2*PI*(165+30*t)*t+0.9):s=44100:d=12" \
    -sample_fmt s16 "$A/02 - Glide.flac"
ffmpeg -loglevel error -f lavfi \
    -i "aevalsrc=0.3*sin(2*PI*261.6*t)+0.2*sin(2*PI*329.6*t)+0.2*sin(2*PI*392*t)|0.3*sin(2*PI*261.6*t+1)+0.2*sin(2*PI*329.6*t+2)+0.2*sin(2*PI*392*t+0.5):s=96000:d=12" \
    -sample_fmt s32 -bits_per_raw_sample 24 "$B/01 - Chord.flac"
ffmpeg -loglevel error -f lavfi -i "color=c=0x1F6F78:s=600x600:d=1" -frames:v 1 "$A/cover.png"
n=1
for f in "$A"/*.flac; do
    t=$(basename "$f" .flac | sed 's/^[0-9]* - //')
    metaflac --set-tag="ARTIST=spcmn" --set-tag="ALBUM=Test Signals" --set-tag="DATE=2026" --set-tag="TITLE=$t" \
        --set-tag="TRACKNUMBER=$n" --set-tag="REPLAYGAIN_TRACK_GAIN=-6.00 dB" --set-tag="REPLAYGAIN_TRACK_PEAK=0.40" \
        --set-tag="REPLAYGAIN_ALBUM_GAIN=-3.00 dB" --set-tag="REPLAYGAIN_ALBUM_PEAK=0.40" "$f"
    n=$((n + 1))
done
metaflac --set-tag="ARTIST=spcmn" --set-tag="ALBUM=Hi-res Test" --set-tag="TITLE=Chord" --set-tag="TRACKNUMBER=1" \
    "$B/01 - Chord.flac"
DOCS="$(xcrun simctl get_app_container "$DEV" com.spcmn.flacmn data)/Documents"
mkdir -p "$DOCS"
cp -R "$OUT/spcmn" "$DOCS/"
rm -rf "$OUT"
echo "Test albums copied to $DOCS/spcmn"

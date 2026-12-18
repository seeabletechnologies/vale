#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export VALE_ENGINE_WORK="${VALE_ENGINE_WORK:-$PWD/TVEngine/.build}"
W="$VALE_ENGINE_WORK"
export VALE_TEST_MOVIE="$PWD/Vale/Preview.mov"
python3 TVEngine/build.py macosx
tmpdir="$(mktemp -d)"
trap 'rm -rf "$tmpdir"' EXIT
export CFFIXED_USER_HOME="$tmpdir" HOME="$tmpdir" CLANG_MODULE_CACHE_PATH="$W/modules"
mkdir -p "$tmpdir/Library/Caches"
options=(-std=c++17 -O1 -target arm64-apple-macosx14.0 -DNDEBUG -DTORRENT_NO_DEPRECATE -DTORRENT_DISABLE_LOGGING -DTORRENT_USE_I2P=0 -DTORRENT_USE_COMMONCRYPTO=1 -DTORRENT_HAVE_MMAP=0 -DBOOST_ASIO_NO_DEPRECATED -DBOOST_ASIO_ENABLE_CANCELIO -I"$W/boost_1_88_0" -I"$W/libtorrent-rasterbar-2.0.16/include" -ITVEngine/include)
xcrun clang++ "${options[@]}" Tests/TorrentLoopback.cpp "$W/macosx/libValeTorrent.a" -framework SystemConfiguration -framework CoreFoundation -o "$tmpdir/looptest"
"$tmpdir/looptest" "$tmpdir/fixture" "$VALE_TEST_MOVIE"
xcrun clang++ "${options[@]}" -DVALE_RELAY_TEST -c Tests/TorrentLoopback.cpp -o "$tmpdir/fixture.o"
xcrun swiftc -I TVEngine/include -module-cache-path "$W/modules" Vale/{Media,Addons,Discovery,EpisodeTiming,PlaybackTuning,Buffer,Matroska}.swift TV/TVTorrent.swift Tests/TVStreamChecks.swift "$tmpdir/fixture.o" "$W/macosx/libValeTorrent.a" -lc++ -framework SystemConfiguration -o "$tmpdir/player"
"$tmpdir/player"

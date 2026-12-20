#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
builddir="$(mktemp -d)"
trap 'rm -rf "$builddir"' EXIT
swiftc -module-cache-path "$builddir/modules" Vale/Media.swift Vale/AudioPlayback.swift Vale/PlaybackTuning.swift Vale/Buffer.swift Tests/PlaybackChecks.swift Tests/AudioChecks.swift Vale/Matroska.swift Vale/Addons.swift Vale/VideoZoom.swift Vale/Discovery.swift Vale/HomeFeed.swift Tests/HomeChecks.swift Vale/EpisodeTiming.swift TV/TVModel.swift TV/TVProfiles.swift TopShelf/TVShelf.swift Tests/ProfileChecks.swift Tests/EpisodeChecks.swift Tests/TVChecks.swift Vale/Watchlists.swift Tests/WatchChecks.swift Vale/StremioImport.swift Tests/StremioChecks.swift Tests/main.swift -o "$builddir/test"
mkdir -p "$builddir/home/Library/Caches"
CFFIXED_USER_HOME="$builddir/home" HOME="$builddir/home" "$builddir/test"

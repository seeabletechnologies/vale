# Vale 1.6 for iPhone and iPad (build 8)

For Apple TV, open **ValeTV.xcodeproj** and follow [the Apple TV setup guide](APPLE-TV.md).

Vale is a native SwiftUI personal media client for iOS 26 and later. The Xcode project is the source of truth. The screens are functional SwiftUI views with artwork assets and system glass controls.

## Open and run

1. Unzip the whole project. Open **Vale.xcodeproj** in Xcode 26.6 or a compatible version. Keep the adjacent Engine directory in place. Swift Package Manager downloads the two binary frameworks the first time you open it.
2. Select the Vale scheme and an iOS 26 simulator. Press Command-R to run. To watch the interface update while editing, open **Vale/ContentView.swift**, choose Editor → Canvas, start Live and pin the preview. A normal build or Run can pause it. Click Refresh Canvas to resume.
3. To run on your iPhone, select the Vale target and set your own Team in Signing & Capabilities. The starter project's bundle identifier is com.seeableapps.Vale. Change it to your own unique identifier if needed. Select your connected device, enable Developer Mode if prompted and run.

Home, Discover, Series, Subtitles, Add-ons, Downloads and Player previews are defined in ContentView.swift, Browse.swift, Details.swift, Settings.swift and Cinema.swift. Unpin Home if you want the canvas to follow the active file.

## First watch

- Swipe left or right on **Recommended for you**. The card cycles every eight seconds when visible, unless Reduce Motion or VoiceOver is on. Play, My List and the artwork always refer to the displayed pick.
- Home mixes films and series from the visible catalogues using your history, My List and ratings. Titles rated one or two stars are excluded from recommendations. Returning from another tab, a title or the player keeps the same recommendations and carousel position. The mix refreshes every 30 minutes while the top of Home is visible. Pull down for a fresh mix sooner. Changing catalogue settings also refreshes Home. Continue Watching comes before My List, and both update independently of the timer.
- When no catalogue loads, Home features **Big Buck Bunny**. The sample films require an internet connection unless downloaded.
- The silent Vale opening runs once on launch while Home loads. Tap to skip it. Reduce Motion shows a brief still logo.
- The floating tab bar uses four outlined icons. Scroll down to compact the bar and scroll up to bring back its labels. Discover keeps the full labels while paging.
- Use **Library → Playback → Landscape Lock** or **••• → Landscape Lock** in the player. The switch is off initially. Vale remembers it for future videos and restores your previous orientation after playback. The separate Lock Controls command prevents accidental taps.
- Spread two fingers on the video to fill the screen, cropping the edges. Pinch inward to see the whole picture again. You can also choose **Fill Screen** or **Fit to Screen** in the player’s **•••** menu.
- Search stays at the top while you scroll. Submit your query to close the keyboard and bring back the tabs. Add a year to distinguish remakes. Search uses the enabled catalogues and may request up to four extra Cinemeta title records to rank close matches.
- Opening a series loads full episode metadata, with the catalogue preview as an offline fallback. **More Like This** uses genre, cast, story and title matches. When Cinemeta is enabled, Vale can load up to two additional genre lists to find related titles.
- Tap **My List** at the top of Home to open all your saved titles. Use the plus or checkmark on a title to add or remove it. Your saved row appears below the featured card when no filter is selected.
- Watch Now offers two Blender Foundation examples for testing streaming. Once a title is partially watched, that row becomes Continue Watching. Each tile shows the title below its artwork. Series include the season, episode number and episode name when available. Films show the minutes remaining. Long-press an item to restart it or remove its history.
- **Library → Add-ons → Import from Stremio** copies the add-ons you select. Vale uses the sign-in key once. Add-on links can contain private credentials.
- **Library → Simkl** displays your watchlists on Home and in My List. Imports start read-only. Enable two-way sync to send future My List changes to the private Simkl lists **Vale (Movies)** and **Vale (TV)**. Simkl requires PRO or VIP for these lists. Plan to Watch stays read-only. Turning sync off leaves remote lists intact. Trakt is still in development and is hidden in public builds.
- Library → Add-ons → Install from URL accepts HTTPS manifest.json and stremio:// links. Cinemeta provides catalogue metadata. OpenSubtitles provides subtitle results where available. Install your own trusted stream provider to play other catalogue titles. The app does not provide a paid service account, DRM keys or a Stremio account login. A configured add-on can supply debrid links directly.
- Library → My media accepts local files, HTTPS media URLs and BitTorrent v1 magnet links. Peer-to-peer is off initially. Library → Playback enables the embedded TorrServer engine. Peers see your IP and transfers may include uploads. Only use media you are authorised to access and share.
- Choose Sources to inspect available streams and override Automatic. Automatic ranks available quality labels and type preferences. Look at the release notes in the source row before downloading a large file. Quality preferences are not hard data caps.
- Library → Subtitles defaults to Forced Only in English. If no suitable forced track is identified it leaves normal captions off. The player lets you choose an episode-only mode, a series override or a new default. Subtitles embedded permanently into picture pixels cannot be hidden.

## Travel and offline use

For direct streams with byte-range support, Vale can reuse the final media URL after a redirect and start with one background request and gradually fetch up to three blocks concurrently as the buffer fills. If the media URL expires, Vale retries through the original link.

Tap the airplane in the player to toggle Travel Mode. Tap the buffer indicator for details and Save to Downloads. Defaults are 15 minutes on mobile, 30 on Wi-Fi and 45 in Travel Mode. Press and hold a buffer row for presets. The cap starts at 10 GB. The on-device range cache uses disposable 2 MiB blocks and can reuse cached bytes while making a permanent file. It prefetches a short opening segment for autoplay near the end of a series episode in Travel Mode.

For byte-range streams, the disk cache handles the long buffer while AVPlayer requests up to 15 seconds ahead. Short rewinds can reuse recent blocks. Rapid 10-second skips update the timeline immediately and combine pending jumps. The time until the picture changes depends on the source and decoder.

Buffered time for a byte-range file is estimated from its bitrate. Seeking, bitrate variation, limited free space, weak peers, expired links and slow networks can reduce it. The quota covers the playback cache, not the torrent engine's own buffers, saved downloads or system caches. For a journey, verify a checkmark in Downloads before going offline. Adaptive HLS uses native buffering and cannot be saved as a single file here.

Downloads supports compatible files, episode and season queues, Wi-Fi-only transfers, retry, pause, smart next episodes and optional removal after completion. Resuming depends on server support. Direct downloads use a background URL session. iOS can suspend the torrent engine, the temporary relay and cache export when playback stops or the app is backgrounded. External captions are saved if a matching SRT or WebVTT file can be fetched. Standalone embedded subtitle support depends on the playback engine.

## Episode controls

Open **Library → Playback → Episode controls**. Open **Vale/EpisodeButtons.swift** in Xcode’s Canvas to preview these controls and the Continue Watching row.

- **Skip Intro** and **Skip Recap** appear during known segments. Automatic skipping is off by default. Enable each type separately. Rewinding after an automatic skip lets you rewatch that segment.
- **Next Episode** appears at the credits when another released episode is available. Tap to advance immediately or choose **Watch Credits** to cancel autoplay for this episode. **Play next episode** keeps your existing preference and defaults to on. The countdown defaults to five seconds and can be set to 3–15 seconds.
- With no credits marker, the manual button appears during the last minute, or the final fifth of a shorter video. Autoplay waits for the end when timing is missing or uncertain, or a post-credits scene is flagged. Choose **Stay Here** to cancel after the video ends.
- **Use IntroDB** is on by default. Playing or downloading a supported episode sends its series IMDb ID, season and episode number to [IntroDB](https://introdb.app). Turn it off to use only markers supplied by your add-ons. Timing coverage varies and different edits may have different opening sequences. Vale stores available timings with downloads so the buttons can work offline. Offline playback offers the next episode only when it is available locally.

## Audio tracks

Open **Audio & Subtitles** in the player to see each track's format and channel count and to switch track.

- Vale picks a main track in your preferred language. In the same language it prefers a widely compatible track, such as AAC or AC-3, over E-AC-3, Dolby Atmos, TrueHD or DTS. Commentary and audio description are never picked automatically while a main track is available.
- If the picture plays for five seconds with no decoded sound, Vale tries the next suitable track and refills it from the current position. It tries each track once. Choosing a track yourself turns this off for that video.
- An MP4 with no audio track that iOS can play opens in the VLC engine instead.
- The bundled VLC engine has no TrueHD decoder. A file whose only audio track is TrueHD plays without sound. Choose another source for it.

## Technical notes

- AVPlayer handles compatible media and has AirPlay and picture-in-picture controls where available. MobileVLCKit handles MKV and fallback decoding. System routing, PiP and external subtitle overlays do not have full parity across playback engines. Direct trailers can autoplay muted in Discover. YouTube trailer links open externally.
- The add-on HTTP client implements catalogue, search, metadata, stream and subtitle resources. It does not run JavaScript plugins. Search availability, languages and metadata vary by provider. The client does not implement all optional Stremio resource extensions, token renewal, arbitrary proxy headers or a streaming service sign-in. Keep manifest URLs private. Configured links can contain credentials and are stored in the app's data-protected local profile. Add-ons you enable may receive title IDs and search queries.
- MKV track detection checks the first 2 MiB for Matroska track metadata and uses it if the number of subtitle entries matches VLC. Unknown or mislabelled streams can require a manual selection. Forced Only does not guess that an ordinary full track is forced.
- Optional CloudKit history sync requires an Apple Developer team supporting iCloud. In Signing & Capabilities add iCloud, enable CloudKit and select a private container. Add VALE_CLOUDKIT in Swift Active Compilation Conditions for that signed build. The Library switch then permits syncing up to 100 recent IMDb-based progress entries in the user's private database. This is a latest-position merge, with no cross-device deletion or download sync. Keep this option off until the entitlement and container are configured. No cloud account is required for local use.
- Source dependencies are pinned in Engine/Package.swift and the Xcode workspace Package.resolved. The archive excludes binary dependencies, build output, personal Xcode settings, profiles and credentials. [TorrServer](https://github.com/YouROK/TorrServer/releases/tag/MatriX.152) is GPL-3.0. [VLCKitSPM](https://github.com/tylerjonesio/vlckit-spm) supplies the VideoLAN framework. Review their source, licence and redistribution obligations before distributing any build. This project is intended for private use.
- Sample film credits belong to the Blender Foundation. [Sintel](https://durian.blender.org/) and [Big Buck Bunny](https://peach.blender.org/) are linked from their public hosting. Black Tide uses original generated artwork.

## Verification

Run `./Tests/check.sh` from this directory on a Mac with Swift. The standalone checks cover artwork selection, preferred and forced subtitles, Matroska track flags, SRT and WebVTT timing, add-on manifests, encoded paths, episode order, quality ranking, duplicate streams, URL filtering, pinch-to-fill, season merging, search ranking, recommendations, Continue Watching labels, segment timing, offline timing storage, post-credits scenes, countdown cancellation, audio track choice and silent-track recovery. They make no network requests.

Simulator playback tests with generated MKV and MOV files covered a track that stops producing sound, a TrueHD track beside a PCM track, manual switching, an unsupported first track and files with no supported track, with and without track grouping. Real Dolby and DTS films on an iPhone still need testing.

Simulator smoke tests covered live catalogue browsing, the Black Tide preview, landscape playback, source selection, subtitle preferences, direct HTTP playback, Travel Mode, cache export, watch progress and offline resume. Device signing, physical cellular transitions, a live torrent swarm, debrid credentials, iCloud, AirPlay and long-running background transfers still need testing. Torrent speed limits apply on opening a torrent and need verification on a real swarm. Thumbnail previews depend on AVFoundation frame extraction. Discover uses catalogue order rather than a personalised trailer recommendation service.


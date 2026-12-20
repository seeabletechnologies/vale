# Vale TV 1.8.1 for Apple TV

Build 11 targets tvOS 26 and later. The app includes a native tvOS interface, an embedded BitTorrent engine and an optional connection to TorrServer. The separate iPhone project continues to use its existing engine.

## Open the app

1. Extract the entire Vale folder and open **ValeTV.xcodeproj** in Xcode. The Apple TV libraries are under **TVEngine**. Swift Package Manager resolves [VLCKit 3.6.0](https://github.com/tylerjonesio/vlckit-spm) for additional media formats.
2. Choose the **ValeTV** scheme and an Apple TV 4K simulator. This build was tested with the third-generation Apple TV 4K simulator on tvOS 26.5. Install the runtime in Xcode → Settings → Components if needed.
3. Open **TV/TVCanvas.swift** and choose Editor → Canvas. Home, Episodes, Settings and Seasons render with local sample data. Seasons opens at Season 15 to demonstrate long lists. Select Refresh Canvas after a run if the preview is paused.
4. Press Command-R for the full app. In Simulator use the arrow keys to move, Return to select and Escape to go back.
5. To install on hardware, pair the TV with Xcode, set a team in Signing & Capabilities, select the TV and run. Use your own bundle identifier if needed. The separate arm64 device IPA requires signing and provisioning for tvOS, including signing the embedded TVVLCKit framework and the ValeShelf extension. See Top Shelf for the App Group that both need.

## Top Shelf

Move Vale’s icon to the top row of the Home Screen. When the icon is highlighted, the area above shows Continue Watching with a progress bar on each title. Press up to reach the tiles. Select or Play/Pause on a tile resumes that title.

- It shows up to ten titles from the profile that was open last, and names the profile when there is more than one. A tile opens that profile directly, without asking who’s watching.
- A profile with a PIN never appears there. Vale’s own picture is shown instead, as it is when there is nothing to continue.
- Progress updates when you leave Vale.
- Vale checks that a tile is still in the viewer’s Continue Watching row before changing profiles. A stale tile leaves the current profile and playback alone. When switching viewers, Vale saves the previous viewer’s position first, even if both are watching the same episode.

The **ValeShelf** extension supplies the tiles and reads them from an App Group shared with the app. Sign both with the group `group.com.seeableapps.ValeTV`. To use your own identifiers, change the `VALE_GROUP` build setting on the project and the bundle identifiers of both targets. The extension’s identifier must begin with the app’s. If a signing tool renames the group, Vale looks the new name up in the provisioning profile. If the tool drops the group or the extension, Vale still works and the Top Shelf shows its picture.

## Profiles

Up to five people can have their own profile, in the style of Netflix on Apple TV. The icons are original drawings.

- **Who’s watching?** appears once after installing or updating. After that it appears at launch when there are two or more profiles or the main one is locked. Vale asks again after 30 minutes in the background, unless something is still playing.
- **Switch** by pressing Back to reach the menu, then Left to the profile icon. Settings → General → Profiles opens the same screen. Back returns without changing profile.
- **Add** a profile with Add Profile. Choose a name of up to 20 characters, one of 15 icons, and whether it is a Kids profile.
- **Edit** a profile with the pencil below it to change its name, icon, languages, subtitles, autoplay or lock.
- **Delete** a profile from its pencil screen. Open that profile or the main one first. Its list, history and settings go with it. The main profile cannot be deleted.

| Separate for each profile | Shared by the Apple TV |
| --- | --- |
| My List, Continue Watching and history | Manually installed household add-ons |
| Imported Stremio add-ons, Trakt and Simkl accounts and sync preferences | |
| Recent searches | Maximum quality and buffer |
| Audio language, subtitles, episode skips and autoplay | Torrent playback and TorrServer |

Updating from 1.3 keeps everything. The existing list, history and settings become Profile 1.

**Profile Lock** asks for a 4-digit PIN before a profile opens or can be edited. Five wrong tries pause entry for 30 seconds. With a lock on the main profile, Require PIN to add profiles is also available, and the main PIN can remove a lock from any other profile through Forgot PIN?. If the main profile has no PIN, the only way past another profile’s forgotten PIN is to delete that profile. Vale has no account, so a forgotten main PIN can only be cleared by deleting and reinstalling the app, which removes every profile. The PIN keeps family members out of each other’s profiles. It does not encrypt anything.

**Kids** profiles show titles that the catalogue tags as family viewing, and hide thrillers, horror, crime, romance and similar genres. Search looks up each result and hides any it cannot confirm. Settings, add-ons and Open Magnet are hidden, and a Kids profile never asks to join a torrent swarm. The catalogue has no age ratings, so this is a genre filter and not a parental control: check what younger children watch. Lock the other profiles so that a child cannot switch to them. Kids can only be chosen when a profile is created.

## Imports and watchlists

From **Settings → General → Add-ons → Import from Stremio**, scan the code and select add-ons to import. Their links may include credentials. Imports stay in the current profile. Manual installs by URL are shared across the household.

**Settings → General → Trakt & Simkl** connects watchlists to the current adult profile. Imports start read-only. Enable two-way sync for each account separately to send future My List changes to Trakt Watchlist or to private Simkl lists **Vale (Movies)** and **Vale (TV)**. Simkl requires PRO or VIP for these lists. Plan to Watch stays read-only. Turning sync off leaves remote lists intact.

## Settings

Open the gear in the header. Move up and down to change categories. Press Select or move right to adjust the settings. A checkmark identifies the saved value and black text on white indicates remote focus.

- **General** lets you install providers under Add-ons. Enter the HTTPS or stremio:// manifest URL, then choose Install Add-on. Cinemeta supplies catalogue metadata and OpenSubtitles supplies subtitles. A playback provider is required for ordinary catalogue titles. Use trusted providers. Manifest URLs may contain tokens and are stored on this TV.
- Leave focus on the **Home** tab to cycle through **Recommended for you** every eight seconds. Move to the buttons to hold the current title. The right chevron advances manually. Reduce Motion and VoiceOver turn off automatic rotation.
- Home uses the active profile’s viewing history and My List to rank films and series in its visible catalogues. Kids recommendations stay inside the family catalogue. Returning to Home keeps the mix and current slide for that profile. Continue Watching appears above My List and both update as you watch or save titles. While the Home tab has focus, Vale checks for new catalogues every 30 minutes. Use Library → Refresh to check immediately.
- The silent Vale opening runs once at launch while the app loads. Reduce Motion shows a brief still logo.
- **Playback** includes maximum quality and buffer duration. The default is 15 minutes. Actual buffering depends on source, bandwidth and available storage.
- Direct streams start with one background request and can prefetch up to three cache blocks once playback has a head start. The long buffer belongs to the disk cache. Ten-second jumps update the timeline immediately, and short rewinds can reuse recent blocks. With Highest selected, the simulator favours streams up to 1080p when available. Physical Apple TVs keep the full quality selection.
- **Audio & Subtitles** defaults to Forced Only. Forced dialogue depends on accurate track metadata.
- **Episodes** controls intro and recap skips, autoplay and its five-second countdown. IntroDB receives the series IMDb ID, season and episode number for timing lookups when enabled. Turn off Use IntroDB to stop the lookups. Watch Credits cancels the countdown for one episode.

## Torrent playback

Select **Library → Open Magnet** to paste a BitTorrent v1 magnet. The Apple TV keyboard on an iPhone can make this easier. Vale chooses the largest supported video and omits pasted magnets from watch history. For individual episodes in a pack, choose a stream provider that supplies the zero-based file index. Vale honours it and reports an error for an invalid file.

**Settings → Torrents → Torrent playback** has four options.

| Choice | Behaviour |
| --- | --- |
| Ask before playing | The default. Vale prefers direct streams and asks before joining a swarm. Choose Play Once to leave this setting unchanged. |
| This Apple TV | Connect directly from the TV. No other computer or server is needed. |
| TorrServer | Enter an HTTPS or private network origin such as `http://media.local:8090`, then select Save server. The server receives the magnet and handles peers. Existing server configurations retain this mode. |
| Off | Play direct sources only. |

Direct BitTorrent connections expose your IP address to peers. The engine can send pieces while the player is open. Use media you have permission to share. This build uses DHT, peer exchange and UDP or HTTP trackers. It does not support HTTPS-only tracker discovery or v2-only magnets. Availability and playback speed depend on peers. Source selection is available through **Sources** or by holding Select on an episode.

The engine requests pieces near the playback position and verifies them before sending data to AVPlayer or TVVLCKit through a loopback-only URL. All torrent data is temporary. Disk use may grow with the amount watched. Closing the player stops the engine and removes its session folder. Launching the app clears abandoned playback caches. There is no permanent download library on TV.

## Audio tracks

Open **Audio & Subtitles** in the player to see each track's format and channel count and to switch track. Tracks that cannot play are marked Unavailable.

- Vale picks a main track in your preferred language and keeps surround formats it can decode, including E-AC-3 and DTS. It passes over TrueHD when another main track in the same language is available.
- If the picture plays for five seconds with no decoded sound, Vale tries the next suitable track and refills it from the current position. It tries each track once. Choosing a track yourself turns this off for that video.
- An MP4 with no audio track that tvOS can play opens in the VLC engine instead.
- The bundled VLC engine has no TrueHD decoder. A file whose only audio track is TrueHD plays without sound. Choose another source for it.

## Controls and storage

Select shows playback controls. They hide after five seconds, or when you press Back. Press Back again to leave the video. Left and right seek 10 seconds when the controls are hidden or 30 seconds with the timeline focused. Use Audio & Subtitles for individual tracks. Continue Watching shows one tile for the latest unfinished episode of a series. My List and up to 80 recent playback entries are saved locally for each profile. All profiles share the roughly 500 KB that tvOS lets an app keep, and Vale shows a message if that fills up.

Optional iCloud history covers the main profile only and requires a signed build with the CloudKit entitlement, a shared private container on both projects, and `VALE_CLOUDKIT` in Swift Active Compilation Conditions. The supplied IPA uses local history. Add-ons are configured per device.

## Build and test

The included static libraries cover arm64 Apple TV devices and arm64 Apple TV simulators. Rebuild with `python3 TVEngine/build.py` from this directory on an Apple silicon Mac with Xcode. The script verifies the upstream release hashes for [libtorrent 2.0.16](https://github.com/arvidn/libtorrent/releases/tag/v2.0.16) and [Boost 1.88.0](https://archives.boost.io/release/1.88.0/source/). Notices ship in TV/TorrentNotices.txt. The include directory exposes the C interface used by TV/TVTorrent.swift.

- Run `bash Tests/check.sh` to check shared logic, profiles, PIN locks, the Kids filter, migration from 1.3, the Top Shelf list and its links, magnet parsing, source selection and audio track choice.
- Run `bash Tests/stream.sh` for a private loopback transfer on Apple silicon. It compiles a separate Mac library, creates an isolated local seed from Preview.mov, tests file selection and seeking, checks every byte through the player relay and verifies that AVFoundation recognises the stream. This test disables DHT and external peers. Its seed and test adapter are excluded from the app.
- Profiles were tested with the remote in the simulator: upgrading from 1.3, adding, editing, locking, deleting and switching profiles, Kids browsing and search, and returning after a break.
- The Top Shelf was tested on the simulator’s Home Screen: opening a title with Vale closed, resuming a paused video, switching to another title, opening a second profile, hiding a locked one and opening a link to a removed title. The player’s show and hide animations were checked frame by frame in screen recordings.
- The simulator sends Back as the Escape key. The Back button of a physical Siri Remote uses a different path and has not been tested with this build.
- Simulator testing also included full-screen settings, remote navigation, focused episode text, and streaming and seeking from a local test seed. Audio recovery was tested in the simulator with generated MKV and MOV files and relabelled copies of an MP4. Real Dolby and DTS films still need testing. The release has not been tested with a public swarm or physical Apple TV.

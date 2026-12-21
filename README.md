<p align="center">
  <img src="docs/images/watch-your-way.webp" alt="Vale for iOS. Watch your way." width="100%">
</p>

# Vale

**Watch your way.** Vale brings your films and series together in one player. Stream at home or download for the road.

For iPhone, iPad and Apple TV, on iOS, iPadOS and tvOS 26 or later.

[Website](https://vale.seeabletechnologies.co.uk) · [Download](https://vale.seeabletechnologies.co.uk/#download) · [Support Vale on Ko-fi](https://ko-fi.com/seeable)

Vale is a native SwiftUI video player with a Netflix-style interface. Open your own files and stream links, or connect compatible Stremio add-ons for catalogues, sources and subtitles. You supply the media and any subscriptions it needs.

## iPhone and iPad

<p align="center">
  <img src="docs/images/travel-mode.webp" alt="Travel Mode in the Vale player on iPhone, with 15 minutes buffered" width="100%">
</p>

- **Pick up where you left off.** Your next episode is right there on Home, just above My List.
- **Recommendations for you.** Home mixes films and series from your catalogues using your history, My List and ratings.
- **Pick an episode.** Series show your progress on each episode, with download controls for episodes and whole seasons.
- **Turn to watch.** Lock playback in landscape, even with portrait lock on. Pinch to fill the screen.
- **Travel Mode.** Buffer more of a stream in advance when reception is patchy. For no signal at all, download a film or episode over Wi-Fi and find it in Library under Downloads.
- **Just the forced subtitles.** Choose Forced Only and Vale uses a forced track when the source provides one, leaving full captions off.
- **Skip Intro and Next Episode.** When episode timings are available, carry on without returning to the episode list.

## Apple TV

<table>
  <tr>
    <td width="50%"><img src="docs/images/apple-tv-home.webp" alt="Vale for Apple TV. A bigger screen."></td>
    <td width="50%"><img src="docs/images/apple-tv-profiles.webp" alt="Vale for Apple TV. Your own profile."></td>
  </tr>
</table>

- **A bigger screen.** Home, Discover, Search and Library, built for the Siri Remote.
- **Your own profile.** Everyone gets their own watch history, recommendations and saved titles. There's a Kids option, and any profile can be protected with a PIN.
- **Continue Watching on the Top Shelf.** Resume a film or episode straight from the Apple TV Home Screen.

## Good to know

**What can I watch with Vale?**
Vale is a video player. Open your own files and stream links, or connect compatible Stremio add-ons for catalogues, sources and subtitles.

**Do I need a Vale account?**
No. You can start with local files or add a source. Some providers have their own sign-in requirements.

**Can I share an Apple TV with my family?**
Yes. Create a profile for each viewer. Each one has its own list and history.

## Release notes

### [Vale 1.6 and Vale TV 1.9](https://vale.seeabletechnologies.co.uk/#release-notes) · 21 December 2026

- **Import Stremio add-ons.** Choose which add-ons to bring over. On Apple TV, imported add-ons stay with the profile that imported them.
- **See your Simkl Plan to Watch list** on Home and in My List. Imports are read-only. Simkl PRO and VIP members can turn on two-way sync for future My List changes through private **Vale (Movies)** and **Vale (TV)** lists. Vale leaves watch history and Plan to Watch untouched.
- **Open titles on iPhone and iPad** from My List, Downloads and New & Hot. This fixes taps that previously did nothing.

Trakt is still in development. The public downloads omit Trakt sign-in.

## Install

Test builds for each device are on the [website](https://vale.seeabletechnologies.co.uk/#download). They need iOS, iPadOS or tvOS 26 or later.

1. Download the IPA for your device.
2. Sign it with your Apple development identity.
3. Install it with your usual sideloading tool.

For Top Shelf on Apple TV, the app and its extension need the same App Group.

## Build from source

You need Xcode 26 or later. Swift Package Manager fetches the dependencies the first time you open a project.

| Project | Device | Version | Guide |
| --- | --- | --- | --- |
| `Vale.xcodeproj` | iPhone and iPad | 1.6 (build 8) | [IPHONE.md](IPHONE.md) |
| `ValeTV.xcodeproj` | Apple TV | 1.9 (build 12) | [APPLE-TV.md](APPLE-TV.md) |

1. Open the project, choose the **Vale** or **ValeTV** scheme and a simulator, and press Command-R.
2. To run on your own device, set your team and a unique bundle identifier in Signing & Capabilities.
3. Run `./Tests/check.sh` for the standalone checks. They make no network requests.
4. For local Debug builds, create `Watchlists.local.xcconfig` beside the two projects. Add a line for each service in the form `SETTING = public-client-id` using the setting names below. Both apps read this Git-ignored file. For Release builds, supply production IDs through Xcode build settings or a separate `-xcconfig` file. Each integration stays hidden when its ID is blank. Keep client secrets and user tokens out of the build.

| Build setting | How to register |
| --- | --- |
| `VALE_TRAKT_CLIENT_ID` | [Trakt developer apps](https://developer.trakt.tv/apps) with device sign-in. Use `https://vale.seeabletechnologies.co.uk/` as the redirect URI for Vale. Request production access before distributing to the public. |
| `VALE_SIMKL_CLIENT_ID` | [Simkl developer settings](https://simkl.com/settings/developer/) with OAuth V2 and the Mobile, desktop & browser apps type. |

Stremio uses a one-time device link and needs no developer key. The tests use simulated accounts. Before release, verify a real device-code sign-in and first refresh on both platforms. Test opt-in edits with a dedicated test account.

The Apple TV streaming library is included prebuilt in `TVEngine`. To rebuild it from the upstream libtorrent and Boost sources, run `python3 TVEngine/build.py`.

### Repository layout

| Folder | Contents |
| --- | --- |
| `Vale/` | The iPhone and iPad app, including the playback, add-on and buffering code the Apple TV app shares |
| `TV/` | The Apple TV app |
| `TopShelf/` | The Top Shelf extension for Apple TV |
| `Engine/` | The Swift package that pins the iPhone's TorrServer framework |
| `TVEngine/` | The Apple TV streaming library and its build script |
| `Tests/` | Standalone checks |
| `docs/` | Images for this page |

## Credits

- Playback of additional formats uses [VLCKit](https://github.com/tylerjonesio/vlckit-spm) from VideoLAN. The iPhone app embeds [TorrServer](https://github.com/YouROK/TorrServer) (GPL-3.0), and the Apple TV library is built from [libtorrent](https://github.com/arvidn/libtorrent) and [Boost](https://www.boost.org). Their notices are in [TV/TorrentNotices.txt](TV/TorrentNotices.txt). Review each licence before distributing a build.
- Catalogue data comes from Cinemeta, with artwork from MetaHub. Episode timings come from [IntroDB](https://introdb.app).
- The sample films are by the Blender Foundation: [Sintel](https://durian.blender.org/) and [Big Buck Bunny](https://peach.blender.org/).
- The titles in the screenshots are examples and aren't bundled with Vale.

Vale is intended for personal use. Only play media you're authorised to access.

If you enjoy Vale, you can [support it on Ko-fi](https://ko-fi.com/seeable).

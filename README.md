<h1 align="center">MacFlix</h1>

A native Netflix app for the Mac - the one Netflix never made - for Apple Silicon
and Intel, using the Netflix account you already have

IT IS NOT the website in a window, and it doesn't get you Netflix for free... MacFlix
asks Netflix for its rows, titles and artwork, and draws everything itself in
SwiftUI. The video plays in Apple's own WebKit, copy protection and all, with
native controls on top.

<p align="center">
  <img src="docs/macflix.png" width="820" alt="The Movies tab in MacFlix, with Ray Gunn in the large banner and rows of movies under it">
</p>

**Before you use it -** this is unofficial, and not made or approved by Netflix.
Their terms may not allow using your account through another app, and they could
act on it. Use only your own account, at your own risk.

## What works

- **Browsing -** Watch Instantly, TV Shows, Movies and My List, with genres for
  shows and movies.
- **Search -** titles, people and genres.
- **Info cards -** seasons, episodes, cast, genres and similar titles, plus the last
  day to watch anything that's about to leave Netflix.
- **My List and ratings -** add, remove, dislike, like and love, all saved to your
  Netflix profile.
- **Picking up where you left off -** Resume starts at the episode and minute
  Netflix has saved for you.
- **Mini player -** shrinks the video to a corner of the window, so you can keep
  browsing. Drag its top left corner to resize it.
- **Audio, subtitles and speed -** pick a track, or play at 0.5x to 1.5x.
- **Skip buttons -** for intros and recaps, whenever Netflix offers one.
- **Profiles -** pick one each time, or have MacFlix always choose the same one.

### Hiding things

Netflix likes to fill the screen, so Settings can turn off

- **Hero section -** the large banner at the top.
- **Banner images -** the big pictures behind titles.
- **Live events row -** WWE and the like.
- **Watch progress -** the red bars on cards and episodes.
- **Any row you're sick of -** press the bin next to its title and it's gone. Add
  or remove titles under Custom Hiding.

It can also blur the pictures of episodes you haven't started, stop the next
episode from starting by itself, and make captions all lowercase or all uppercase

And if you'd rather add something, there's an animated bokeh background: soft red
lights drifting behind the rows. It's off until you turn it on.

### Player keys

| Key | What it does |
|---|---|
| Space or K | play and pause |
| Left and right | back and forward 10 seconds |
| Up and down | volume |
| M | mute |
| F | full screen |
| S | skip the intro or recap |
| Esc | leave full screen, then the player |

## Installing

Get the zip from the [releases page](https://github.com/sawyerthemiller/MacFlix/releases),
unzip it and move MacFlix to Applications. One download covers both kinds of Mac.

It isn't signed by a registered developer, so macOS blocks it the first time - go
to System Settings, Privacy & Security, and choose Open Anyway (or run
`xattr -dr com.apple.quarantine MacFlix.app`)

Then sign in on Netflix's own page, and pick a profile

## What you need

- A Mac with macOS 12 or later, Apple Silicon or Intel.
- A **Netflix account with a plan**. MacFlix doesn't come with one, and doesn't get
  around paying for one.

## How it works

- **Signing in -** happens on Netflix's own page, shown inside the app. MacFlix
  never sees or stores your password.
- **Browsing -** a hidden, signed-in Netflix page makes every request, the same way
  the website does. MacFlix reads the answers and draws them itself.
- **Playing -** Netflix's own player runs in WebKit, which handles the copy
  protection (FairPlay). Its controls are made invisible, and MacFlix's drive it
  instead.
- **Pictures -** posters and banners are kept on your Mac so they load straight away,
  and trimmed to 1 GB each time it opens. Settings shows how much, and clears it.

MacFlix has no server of its own, and talks only to Netflix

### When Netflix changes something

MacFlix depends on how Netflix's website talks to its servers, and that can change
any day. When it does, you'll see "Server sided changes happened, and this request
now fails" - open an issue with the `WARN` and `FAIL` lines from
`~/Library/Logs/MacFlix/MacFlix.log`

## Building

<details>
<summary>Build the app</summary>

Needs Xcode

```bash
./build.sh            # builds build/MacFlix.app for your Mac
./build.sh universal  # Apple Silicon and Intel in one, zipped, in build/universal
```

</details>

## Not yet

- Profiles locked with a PIN - they're left out of the profile picker.
- Downloads for watching offline.
- Updating itself - get new versions from the releases page.
- The Intel half has only been opened through Rosetta, not on a real Intel Mac. If
  you have one, tell me how it goes.
- macOS 12 and 13 are new in 1.1, and haven't been tried on a real Mac running them.
  If you have one, tell me how that goes too.

## Uninstalling

<details>
<summary>Take it all off</summary>

1. Choose Sign Out from the Account menu, then quit MacFlix.
2. Move it to the Trash.
3. Delete what it kept, all in your Library folder

```
~/Library/Application Support/Macflix
~/Library/Caches/MacFlix
~/Library/Caches/app.macflix.client
~/Library/Logs/MacFlix
~/Library/WebKit/app.macflix.client
~/Library/HTTPStorages/app.macflix.client
~/Library/HTTPStorages/app.macflix.client.binarycookies
~/Library/Preferences/app.macflix.client.plist
```

</details>

<details>
<summary>Under the hood</summary>

```
Sources/Macflix/Bridge.swift        the hidden Netflix page every request goes through
Sources/Macflix/NetflixAPI.swift    the requests: rows, titles, search, My List, ratings
Sources/Macflix/Falcor.swift        reads the format Netflix answers in
Sources/Macflix/AppModel.swift      what the app is showing, and what it does next
Sources/Macflix/BrowseView.swift    the header, the banner and the rows
Sources/Macflix/NavPill.swift       the header's pills and their moving icons
Sources/Macflix/Bokeh.swift         the optional drifting lights behind the rows
Sources/Macflix/DetailView.swift    a title's info card
Sources/Macflix/WebOverlay.swift    runs Netflix's player
Sources/Macflix/PlayerChrome.swift  the native controls on top of it
Sources/Macflix/PageStyle.swift     every style rule laid over Netflix's own pages
Sources/Macflix/ImageStore.swift    the picture cache
Sources/Macflix/Components.swift    buttons, cards, switches and shared styles
Sources/Macflix/Compat.swift        stand-ins for what macOS 12 and 13 don't have
Tools/makeicon.swift                draws the app icon
```

</details>

## Credit

The requests are based on the ones made by
[CastagnaIT/plugin.video.netflix](https://github.com/CastagnaIT/plugin.video.netflix),
the Netflix plugin for Kodi, and on fixes from its issues and pull requests. The app
itself is written in Swift.

The lettering is [Roboto](https://github.com/googlefonts/roboto-classic), under the
[SIL Open Font License](https://openfontlicense.org).

Netflix, its shows and its artwork are not part of MacFlix - you bring your own account

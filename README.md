# ZioCast Free TV Guide

A cable-style grid guide for your Roku that combines the free live channels from
**Pluto TV**, **Samsung TV Plus**, **Vizio WatchFree+**, **LG Channels** and **Plex**: about 930
channels, with movies first (100s), then comedy (200s), then everything else. Old classic-TV,
western, Spanish-language, local-news and background-ambiance channels are left out.

Every build opens each channel's stream and leaves out anything the Roku can't play:
copy-protected (DRM) channels, HEVC-only channels (set `allowHevc` in config.json on a 4K Roku),
region-locked and dead channels. What was left out is listed in `site/unplayable.json`.

```
GitHub Action (every 3 h)            Roku stick
builder/build.mjs  ──► guide.json ──► Free TV Guide app (sideloaded)
  merges + sorts        (GitHub Pages)    grid guide + player
```

## Remote controls
| Key | In the guide | While watching |
|---|---|---|
| OK | Watch the channel (or go back to full screen on the one playing) | Show/hide the info banner |
| Up / Down | Move through channels | Channel up / down |
| Play/Pause | Back to the channel in the preview box | Pause / resume |
| Left / Right | Move through time | Left = last channel, Right = info banner |
| `*` | Add/remove a favorite (favorites get their own block at the top) | Favorite the channel you are watching |
| `<<` / `>>` | Previous / next category | First channel of previous / next category |
| Replay | Jump back to the current time | Last channel |
| Back | Stops the preview, then press twice to exit | Guide (the channel keeps playing in the preview box) |

## Change what's in the guide
Edit `builder/config.json`:
- **blocks**: categories, their order and starting channel numbers, and which channels go first (`priority`).
- **excludeGroups / dropNames**: what gets left out. **keepAnyway** rescues specific channels.

Test a change locally with `node builder/build.mjs`, then check `site/index.html`.

## Setup
1. **Test mode (this PC):** run `.\serve-local.ps1` in one window and
   `.\install-to-roku.ps1 -Local -RokuIP <your-roku-ip>` in another.
2. **Cloud mode (no PC needed):**
   1. Create a GitHub repo called `free-tv-guide` and push this folder to it.
   2. In the repo, go to **Settings → Pages** and set **Source: GitHub Actions**.
   3. In the **Actions** tab, run **Build guide** once. The guide is now at
      `https://YOURNAME.github.io/free-tv-guide/guide.json` and rebuilds every 3 hours.
   4. Run `.\install-to-roku.ps1 -GuideUrl https://YOURNAME.github.io/free-tv-guide/guide.json -RokuIP <your-roku-ip>`

The same lineup is also published as `channels.m3u` + `epg.xml`, which works in any IPTV player (VLC, TiviMate, Jellyfin).

## Notes
- The streams come from the services themselves, so their ads stay in.
- Channel stream links go through `jmp2.uk` and guide data comes from `i.mjh.nz`, both community services. If they change something, update `SOURCES` in `builder/build.mjs`.
- Developer-mode apps are for your own use. Only one sideloaded app can be installed at a time.

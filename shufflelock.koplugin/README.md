# ShuffleLock 1.2.0 — Wallpaper Expansion Update

Rotate a private, offline collection on the 2024 Kindle Colorsoft while KOReader controls sleep. Designed for KOReader v2026.07.1. Amazon Special Offers and sleep outside KOReader are unsupported. No account or API key is required.

## Install or upgrade by USB

1. Download [ShuffleLock.zip](https://github.com/Tintprxy/ShuffleLock/releases/download/v1.2.0/ShuffleLock.zip) and [ShuffleLock.zip.sha256](https://github.com/Tintprxy/ShuffleLock/releases/download/v1.2.0/ShuffleLock.zip.sha256). In the download directory run `sha256sum -c ShuffleLock.zip.sha256` or compare the ZIP's SHA-256 with the file.
2. Quit KOReader. Back up any old plugin folder. Extract the ZIP into KOReader's `plugins` folder so you have `plugins/shufflelock.koplugin/main.lua`. Leave the settings directory in place.
3. Eject, restart KOReader, then open **Tools → ShuffleLock**. Check Plugin management if missing. Enable ShuffleLock, connect Wi-Fi for Picsum or set up local folders below. New installations start disabled.
4. Check **Collection management** for progress. Sleep can use the first validated image while the rest download. With only one image, native sleep alternates with it.

### Kindle terminal

Quit KOReader first. Requires curl with trusted HTTPS certificates, sha256sum and unzip. Back up the old folder before overwriting.

```sh
(
  set -eu
  base=/mnt/us/koreader
  [ -d "$base/plugins" ] || base=/mnt/us/extensions/koreader
  test -d "$base/plugins"
  work=$(mktemp -d /tmp/shufflelock.XXXXXX)
  trap 'rm -f "$work/ShuffleLock.zip" "$work/ShuffleLock.zip.sha256"; rmdir "$work"' EXIT
  cd "$work"
  for f in ShuffleLock.zip ShuffleLock.zip.sha256; do
    curl -fL "https://github.com/Tintprxy/ShuffleLock/releases/download/v1.2.0/$f" -o "$f"
  done
  sha256sum -c ShuffleLock.zip.sha256
  unzip -o ShuffleLock.zip -d "$base/plugins"
)
```

Restart KOReader after extraction. Use USB if any command fails.

## Tools → ShuffleLock

- **Enable ShuffleLock** installs a temporary hook for ordinary sleep. Native KOReader handles messages, gesture lock, wake, cleanup, poweroff and restart. Avoid other plugins that replace Screensaver.setup.
- **Wallpaper sources** toggles each provider. Only Picsum starts selected. To use local files offline, enter absolute paths such as `/mnt/us/Wallpapers`, one folder per line. Enable Local wallpaper folders and select Random or Local wallpapers. Disable online sources for local-only use. Folders are scanned directly, without recursion or symlinks to individual files. Originals stay in place. Use a separate folder outside the plugin and its private cache.
- **Image categories** allows multiple choices in Photography, Space, Artwork and Other. Select all includes Random. Clear selections stops new imports until you pick a category. Edit custom search keywords saves a single query and selects it. Keywords go to compatible online sources. Avoid personal data.
- **Wallpaper preferences** defaults to portrait, color, center crop, 50 images, seven days, Wi-Fi only and duplicate prevention. Choose landscape or square, fit with white borders or stretch. Color accepts color-encoded images, which may still look monochrome. Either also accepts single-channel originals. Grayscale converts on import. KOReader's final stretch and auto-rotate options still apply. Disable both to keep the prepared aspect ratio.
- **Collection management** shows counts and last completion, starts or resumes a refresh immediately, clears cached copies, or restores a previous plugin backup. Choose 1, 5, 10, 20 or 50 images. Use a target no larger than your eligible local library. Automatic refresh intervals are 1, 3, 7, 14 or 30 days from completion. Manual only waits for your request.
- **Current wallpaper information** shows the last selected cached wallpaper's title, creator, source, credit and processing preferences where available. Older cached images have limited metadata.
- **Check for updates** reads GitHub's latest stable release, presents notes and asks before downloading. **Installed version** shows the loaded plugin. The updater checks size, GitHub SHA-256 digest or release hash, and the checksum asset when present. On KindleHF, LuaSec verifies the CA chain and LibreSSL checks the hostname. Certificate or checksum errors stop installation.
- **Restore previous screensaver settings** disables rotation and removes the hook. ShuffleLock does not write native screensaver settings.

### Collections and recovery

The deck shuffles without replacement and avoids consecutive repeats. A change to content, size or rendering starts a new batch and discards pending copies. A full replacement must pass validation before replacing the active collection. Offline or failed downloads leave it available. No usable image means native sleep. Duplicate checks use provider IDs and SHA-256 of original bytes. Local files may be reused across batches. Narrow searches can run out of new results. Try more categories or a smaller collection.

Downloads and image processing run in a child process while awake. Sleep and authentication make no network calls through ShuffleLock. Wi-Fi only checks KOReader's radio and address status. Turning it off permits other routes. Automatic downloads never turn on Wi-Fi. Requests are sequential with pauses, per-source cooldowns and backoff. Busy, throttled or malformed responses can delay completion. Each input is limited to 6 MiB, 12 megapixels and 8192 pixels per side. Local JPEG and PNG are supported. Files must decode and match dimensions. Cached files are checked by size and modification time. Allow space for two collections, up to 100 files by default.

Keep `settings/shufflelock.lua` and `settings/shufflelock/` private. The former stores preferences, paths, queries, attribution and collection state. The latter holds disposable copies. Upgrades retain v1.1 preferences and photos. Legacy rotating caches migrate to a first 50-image collection.

The updater validates a staged archive, renames the installed directory to `shufflelock.koplugin.backup-<number>` and swaps in the new directory. A failed swap attempts immediate restoration. Accept the restart prompt after success. For USB recovery, quit KOReader, move a broken installation aside and rename the latest intact backup to `shufflelock.koplugin`. Keep space for backups.

## Sources and reuse

Selection is random among compatible enabled sources, then among their selected terms. Random adds unfiltered Picsum, local files and a random supported topic for search providers. For strict topic searches, deselect Random. Results depend on provider metadata and may be unsuitable for public display.

| Source | Queries and rights |
| --- | --- |
| [Lorem Picsum](https://picsum.photos/) | Random only. Screen-size JPEG or list and ID endpoints. [Unsplash license](https://unsplash.com/license) permits personal downloading and modification. Credit photographers when possible. Do not compile a competing service. |
| [Wikimedia Commons](https://commons.wikimedia.org/wiki/Commons:Reusing_content_outside_Wikimedia) | Photography, Space, Artwork and keywords via MediaWiki search and imageinfo. Only JPEGs labeled public domain, CC0, or supported CC BY / BY-SA with artist. Keep the artist, title, source and license link and note edits if sharing. Share adaptations under the applicable ShareAlike license. [API usage rules](https://foundation.wikimedia.org/wiki/Policy:Wikimedia_Foundation_API_Usage_Guidelines). |
| [NASA Image and Video Library](https://images.nasa.gov/) | Space and keywords via image search. For personal, noncommercial informational use. Only selected NASA and NASA/JPL credit lines, with copyright and branding exclusions. Retain NASA or Courtesy NASA/JPL-Caltech credit. No endorsement implied. Check [NASA guidance](https://www.nasa.gov/nasa-brand-center/images-and-media/) and [JPL policy](https://www.jpl.nasa.gov/jpl-image-use-policy/) before reuse. |
| [Art Institute of Chicago](https://github.com/art-institute-of-chicago/data-aggregator/blob/master/docs/.sections/preface.md) | Artwork and keywords via public-domain search and 843-pixel IIIF images. CC0 works only. Anonymous API limit of 60 requests per minute. Search batches are reused. Cloud checks received HTTP 403 on both endpoints. Opt in only where accessible. |
| [The Met Open Access](https://www.metmuseum.org/policies/image-resources) | Artwork and keywords via [v1.1 search and v1 object records](https://metmuseum.github.io/). Only public-domain records with museum image URLs. CC0. Credit the artist and museum when possible. |
| Local folders | Random or Local wallpapers. No online search or upload. Use images you have permission to display. Clearing the cache removes copies only. |

Use downloaded images for your own offline display. No wallpapers are bundled. Metadata can be incomplete. Check the original record for third-party rights, privacy and trademarks before sharing. Online services see your IP, request details and search terms. The updater contacts GitHub only on request.

## Verification and development

Live cloud probes retrieved Picsum photos and metadata, Commons search and thumbnails, NASA search and images, and Met search, object and image responses. Commons also returned temporary busy errors. Chicago was tested with simulated responses after the HTTP 403 challenge. Availability varies by network.

Run on Linux with Python, Pillow, lupa, libcrypto.so.3 and libarchive.so.13. Set `KOREADER_BASE` to a checkout of [koreader-base at 6e4bc81](https://github.com/koreader/koreader-base/tree/6e4bc81af4e04f78d81677a323a780a71b29702a), then run `python test.py`. Set `PACKAGE` to test a specific release ZIP. The suite uses LuaJIT, KOReader's archive reader and BlitBuffer, real files and simulated UI, HTTP, JPEG codec, process scheduling, lock and wake behavior.

**No physical Kindle test performed.** On a Colorsoft, verify password entry, failed unlock, offline rotation, sleep during a download, image rendering, verified TLS, restart and rollback before relying on this build. The [v2026.07.1 screensaver](https://github.com/koreader/koreader/blob/v2026.07.1/frontend/ui/screensaver.lua) hook uses internal APIs.

Updater and installer adapted from [Tintprxy/CustomKoCharms](https://github.com/Tintprxy/CustomKoCharms/tree/892625c) under AGPL-3.0-only. See the included [license](https://github.com/Tintprxy/ShuffleLock/blob/main/shufflelock.koplugin/LICENSE) and [source](https://github.com/Tintprxy/ShuffleLock).

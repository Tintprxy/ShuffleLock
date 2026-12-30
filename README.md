# ShuffleLock 1.1.0

A KOReader plugin for the 2024 Kindle Colorsoft. Requires a Kindle where KOReader controls the sleep screen. Amazon Special Offers and sleeping outside KOReader are unsupported. No server, account or Kindle system changes are needed.

## Install

1. Quit KOReader. Connect the Kindle by USB and find the KOReader folder containing `plugins` (often `koreader` or `extensions/koreader`).
2. Extract the ZIP into that plugins folder. Check that `plugins/shufflelock.koplugin/main.lua` exists with no extra enclosing directory.
3. Eject, start KOReader and open Tools → ShuffleLock. Check Plugin management if missing. Enable ShuffleLock (off by default).
4. Connect Wi-Fi. The first collection starts automatically. Open **Tools → ShuffleLock** to check the photo count or choose **Download or resume collection**. You can sleep while it fills.

### Kindle terminal

Quit KOReader first. This requires curl with working HTTPS certificates and unzip. The command checks both common Kindle paths.

```sh
(
  set -e
  base=/mnt/us/koreader
  [ -d "$base/plugins" ] || base=/mnt/us/extensions/koreader
  cd "$base/plugins"
  tmp=$(mktemp /tmp/shufflelock.XXXXXX)
  trap 'rm -f "$tmp"' EXIT
  curl -fL https://github.com/Tintprxy/ShuffleLock/releases/latest/download/ShuffleLock.zip -o "$tmp"
  unzip -o "$tmp"
)
```

Restart KOReader after a successful extraction. If the path or HTTPS check fails, use USB and the release asset named **ShuffleLock.zip**.

## Update

Quit KOReader and back up the old plugin folder outside plugins. Repeat the terminal installation or replace the plugin folder by USB with the latest release. Keep the settings folder in place to preserve preferences and cached photos. Restart KOReader and check Tools → ShuffleLock.

## Settings and behavior

- Lorem Picsum is the sole provider. Requests send the image size and a random query value over HTTPS to Picsum and its CDN. Photos are random and may be unsuitable for public display.
- **50 photos per week** is the default, including on upgrade from 1.0. Existing cache entries count toward the first collection. The seven-day clock starts when the collection is complete. Wi-Fi connections during that period leave a complete set unchanged. A missing or damaged file can be replaced early.
- After 168 hours, ShuffleLock starts a replacement while awake and connected. If offline, the current collection keeps working. Each replacement ID must differ from all current and incoming IDs. Downloads resume after interruption. The old collection is removed only after the new one is complete. Allow temporary space for up to 100 JPEGs (6 MiB limit each).
- ShuffleLock draws without replacement and reshuffles after each pass. The last photo cannot start the next pass. The first collection is available as it fills. With only one photo, native sleep alternates with it. With none, native sleep is used.
- Download or resume collection respects the seven-day interval. Manual only disables automatic updates. Smaller collections are optional. Changing the size cancels a staged refresh. Clear the cache to start fresh on the next wake or manual request.
- Wi-Fi only checks KOReader's interface and address status. ShuffleLock never switches Wi-Fi on. It checks again after wake and listens for NetworkConnected. Turning the option off allows a request on any available route, including a failed attempt when offline.
- Portrait asks Picsum to crop and scale to the physical screen aspect using KOReader's short and long pixel dimensions. Landscape swaps dimensions. Square uses the short side. Changes affect future downloads. KOReader's sleep screen stretch and auto-rotate settings govern final fit. Disable both for letterboxing. The original color JPEG bytes are retained. Single-channel grayscale JPEGs are rejected. Some three-channel photos may still look monochrome. Enable color rendering in KOReader if needed.
- Download and decoder checks run in a child process. Sleep never waits for a download. Late results may be used on a later sleep. Only complete, size-bounded baseline or progressive JPEGs that pass decoder and dimension checks are admitted. Cache hits are checked against saved file size and modification time. Treat the cache as private, since this cannot detect every form of corruption. Native KOReader still decodes and paints the selected file at sleep.
- Clear wallpaper cache removes ShuffleLock photos. Restore previous screensaver settings disables the plugin and removes its runtime hook. It never writes KOReader's screensaver or book settings. Native message and gesture lock behavior remains in effect. Avoid other plugins replacing Screensaver.setup.

## Compatibility and testing

Reviewed [Kindle sleep handling](https://github.com/koreader/koreader/blob/v2026.07.1/frontend/device/kindle/device.lua), [screensaver](https://github.com/koreader/koreader/blob/v2026.07.1/frontend/ui/screensaver.lua), [network manager](https://github.com/koreader/koreader/blob/v2026.07.1/frontend/ui/network/manager.lua), [KOSync menu and events](https://github.com/koreader/koreader/blob/v2026.07.1/plugins/kosync.koplugin/main.lua) and Wallabag HTTP usage for v2026.07.1. Kindle sets up the screen before suspend, so a temporary Lua wrapper supplies image fields during ordinary sleep. Recheck this internal API on upgrades.

Host tests use LuaJIT with mocked KOReader, worker scheduling and HTTP, real temporary files and Pillow JPEG decoding. No hardware or live Picsum verification. The build network blocked Picsum. To rerun, put test.py and test.lua beside the plugin directory, install lupa and Pillow, then run `python test.py`.

On Kindle, record the current sleep mode and book position. Wait for 50 photos. Verify color, orientation and wake responsiveness. Wake repeatedly offline and check for distinct images. Reconnect Wi-Fi before seven days and verify that the completed collection stays unchanged. Try sleeping immediately after fetch and with Wi-Fi connected without internet. Check that sleep still works. Clear the cache offline and confirm normal sleep. Restore settings, reopen the book and verify progress and the original sleep mode. Search KOReader's crash.log for ShuffleLock on errors. If startup fails, quit KOReader and remove the plugin directory.

## Uninstall

Restore settings and clear the cache, quit KOReader and remove `plugins/shufflelock.koplugin`. Optionally remove only `settings/shufflelock/`, `settings/shufflelock.lua` and its backup, if present, under KOReader's data folder.

## Adding providers

Register a module in main.lua's providers table and add its key and label to the provider menu. Implement fetch(width, height, nonce) returning a stable numeric ID string and a bounded JPEG byte string. Handle authentication, attribution, redirect policies and licensing for each service before enabling it. Extend stale-file cleanup for its filename prefix.

<p align="center"><img src="assets/icon.png" width="128" alt="PoE2 Boost icon"></p>

# PoE2 Mac Boost — Standalone

Run [**poe2-mac-boost**](https://github.com/Hoipang/poe2-mac-boost) with the **standalone** Path of Exile 2 client
for macOS, not only the Steam build. It comes with a small native app, so you don't need the Terminal to play.

> [!WARNING]
> **Unofficial, use at your own risk.** The boost loads a library into the game client. Grinding Gear Games'
> terms forbid modifying the client, so using it **may put your account at risk**. It does not read game memory,
> automate input or touch the network. It only changes how the game submits GPU work through Metal. Still, decide
> for yourself before you install it.

## What it does

poe2-mac-boost (by its own authors, MIT) speeds up PoE 2's native Metal renderer on Apple Silicon:
concurrent compute, small passes as compute dispatches, and render-pass merging. Upstream only supports the
**Steam** build. On the **standalone** client the boost loads but never actually starts. This repo fixes that:

| Problem on the standalone client | Fix (`patches/standalone.py`) |
|---|---|
| The client **re-execs itself on the same PID** right after launch. Upstream removes itself from `DYLD_INSERT_LIBRARIES` and sets `POE2_BOOST_ACTIVE`, so after the exec it never loads again. | The library stays in the environment, guards against a double load per image instead, and only activates in the game executable (not helpers such as `PackCheck`). |
| Safety net: the Metal hooks start from a block on the GCD main queue. | If that block hasn't run after 8 s, the Metal hooks start from a background queue instead (they are safe to install while the game runs). With the exec fix the main queue does run, so this normally never fires. |
| — | **Optional CPU experiment**, off by default (see below). |

If the standalone build has a different bundle ID than the Steam one, the library is built for that ID too.

The exec fix has also been proposed upstream, so standalone support may eventually land in poe2-mac-boost itself.

## Requirements

- Apple Silicon Mac that runs PoE 2 natively (M1 Pro / M2 or newer)
- The **standalone** Path of Exile 2 client (for Steam, use [upstream](https://github.com/Hoipang/poe2-mac-boost) directly)
- Command Line Tools: `xcode-select --install` (full Xcode is **not** needed)

Everything is built from source on your Mac: upstream at a pinned, reviewed commit (v0.1.1), plus the patch in this repo.

## Install

```bash
git clone https://github.com/dorw123/poe2-mac-boost-standalone.git
cd poe2-mac-boost-standalone
./app/build.sh
```

This builds **PoE2 Boost.app**, installs it into `/Applications` and opens it. In the app:

1. Click **Install boost**. It finds the game, checks that it can load the library, and builds it (about a minute).
2. Click **Play Path of Exile 2**.
3. Play in **fullscreen** (⌘+Enter). Fullscreen enables macOS Game Mode, and it makes a big difference.

The app shows the average FPS and GPU load of each session, read from the boost's own log, so you can compare settings.

### Terminal only (no app)

```bash
./poe2-boost-standalone.sh setup     # build + install, creates "PoE2 Boost Launcher" in ~/Applications
./poe2-boost-standalone.sh play      # start the game with boost
./poe2-boost-standalone.sh check     # did it load? FPS health lines
./poe2-boost-standalone.sh off|on    # disable / enable boost
```

If the game isn't found automatically: `GAME="/path/to/Path of Exile 2.app" ./poe2-boost-standalone.sh setup`

## Checking that it works

After a minute in game, **Open log** in the app (or run `./poe2-boost-standalone.sh check`) should show something like:

```
poe2-mac-boost 0.1.1 loaded (standalone, pid 5542)
poe2-mac-boost 0.1.1 loaded (standalone, pid 5542)   ← same PID again: the client re-exec'd itself
boost: starting Metal hooks (main queue)
boost: concurrent compute on (…)
boost: small passes as compute on
boost: pass merging on (split at 64)
boost: health (5.0 min): … fps, GPU …% busy …
```

If the setup prints a red ✗ about hardened runtime or library validation, your client build does not allow
loading the library. Please open an issue with the setup output.

## CPU boost (experimental, off by default)

Turn it on with the **CPU boost** switch in the app, or with `./poe2-boost-standalone.sh cpu-on`. It interposes
`pthread_create` so that game threads start at `QOS_CLASS_USER_INTERACTIVE`. That keeps them on the performance
cores during heavy fights, which are usually CPU-bound.

It has been tried on a single Mac (M2 Pro, 16 GB). In fullscreen, fights felt smoother. In the one windowed
session, FPS was clearly worse. There is no clean A/B measurement yet, so treat it as unproven. If you try it, compare a few sessions with it on and off in the app's
**Recent sessions** list, and please share your numbers in an issue.

## Other tips for low FPS

- Use **fullscreen** (Game Mode), and check the in-game frame-rate limit (it may be capped at 50).
- If the GPU load in the app is well below 100% while FPS is low, you are CPU-bound. Close browsers and IDEs,
  and stop local LLMs (Ollama, MLX): they share the same unified memory.
- With GPU headroom, MetalFX **Balanced** looks much better than *Ultra Performance* at almost no cost.

## Uninstall

To play without boost, turn **Boost** off in the app. To remove everything:

```bash
rm -rf "/Applications/PoE2 Boost.app" "$HOME/Applications/PoE2 Boost Launcher.app" \
       "$HOME/Library/Application Support/poe2-mac-boost" "$HOME/Library/Logs/poe2-mac-boost.log"
```

The game itself is never modified. Starting it normally always runs it without boost.

## Credits and license

- [poe2-mac-boost](https://github.com/Hoipang/poe2-mac-boost) by its contributors (MIT). All rendering work is theirs.
- This repo (standalone support, app, CPU experiment): MIT, see [LICENSE](LICENSE) and [NOTICE.md](NOTICE.md).

Path of Exile is a trademark of Grinding Gear Games. Mac, macOS, Metal and MetalFX are trademarks of Apple Inc.
Not affiliated with or endorsed by either.

<p align="center"><img src="docs/icon.png" alt="oMLX Bar icon" width="128"></p>

<h1 align="center">oMLX Bar</h1>

<p align="center">See what your local LLM is doing, and who is using it, from the Mac menu bar.</p>

<p align="center">
  <a href="https://github.com/markhaines/omlx-bar/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/markhaines/omlx-bar/ci.yml" alt="Build"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/markhaines/omlx-bar" alt="License"></a>
</p>

<p align="center"><img src="docs/widget.png" alt="Desktop widget showing a model generating at 72 tokens per second" width="364"></p>

## What It Does

[oMLX](https://github.com/jundot/omlx) serves local models on Apple silicon. oMLX Bar sits beside it and shows the live
speed, the loaded model, memory in use and today's tokens. When something wakes the model up, it names the project,
script or container that called.

## Features

- Live tokens per second in the menu bar, next to the name of the caller
- Prompt-reading and model-loading progress
- A 30-day history of callers, stored on your Mac with no prompts in it
- Small and medium desktop widgets, with a button that unloads the model to free its memory
- One click to the oMLX dashboard, already logged in
- Optional wall power reading from a Home Assistant smart plug

<p align="center"><img src="docs/popover.png" alt="Popover with the speed dial, power, memory, tokens and average speed" width="360"></p>

## Install

You need a Mac with Apple silicon, macOS 14 or later, and oMLX on its default port (8000) on the same Mac.

1. Download the zip from the [latest release](https://github.com/markhaines/omlx-bar/releases/latest) and unzip it.
2. Move `oMLX Bar.app` to Applications and open it. macOS blocks it the first time, because the app is not notarised
   by Apple.
3. Open System Settings > Privacy & Security, scroll down and click "Open Anyway".

If you prefer the terminal, this does the same as step 3:

```bash
xattr -dr com.apple.quarantine "/Applications/oMLX Bar.app"
```

### Build It Yourself

You need Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```bash
brew install xcodegen
git clone https://github.com/markhaines/omlx-bar.git
cd omlx-bar
./build.sh --install
```

This installs `/Applications/oMLX Bar.app` and opens it. To sign with your own certificate, copy `local.env.example` to
`local.env` and add your team ID first. A free Apple developer account is enough. Try this if the widget is missing
from Edit Widgets.

If Xcode says the bundle ID is taken, replace `com.hainesy` in `project.yml` and
`Resources/` with your own.

## Configuration

The app works with no configuration. For the extras, copy the example and edit it, then reopen the app:

```bash
mkdir -p ~/Library/Application\ Support/oMLX\ Bar
curl -fsSL https://raw.githubusercontent.com/markhaines/omlx-bar/main/config.example.json \
  -o ~/Library/Application\ Support/oMLX\ Bar/config.json
```

Every setting is optional, so delete the ones you don't need.

| Setting | What it does |
|---|---|
| `name` | What to call this Mac in the caller list |
| `launchdLabel` | Your oMLX launchd job. Adds a "Restart server" button |
| `homeAssistant` | URL, power sensor, and the keychain item that holds a long-lived token |
| `machines` | Other machines that call oMLX, by IP address |

A machine of kind `mac` or `docker` is asked over SSH which process or container is calling, so it needs key login.
On a `docker` host that login must be root. `named` shows a name without connecting, and `proxy` marks your reverse proxy.

To store the Home Assistant token, run this and paste the token when asked:

```bash
security add-generic-password -a "$USER" -s omlx-bar-home-assistant -T /usr/bin/security -w
```

[How it works](docs/how-it-works.md) covers the polling, the caller tracing and its limits, and what the app stores.

## License

MIT, see [LICENSE](LICENSE). The look is adapted from [Bambu Bar](https://github.com/rolottr/bambu-bar), also MIT:
see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). This project is not affiliated with oMLX.

Dev tier: 3 (public)

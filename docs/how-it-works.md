# How oMLX Bar Works

```
oMLX :8000 ───────┐                       ┌─> menu bar + popover
                  ├─> OMLXBar.app (poll) ─┤
Home Assistant ───┘                       └─> 127.0.0.1:47823 ──> widget
```

- The app polls `http://127.0.0.1:8000/admin/api/activity` every 2 seconds (every second while requests run) and
  today's usage every 30 seconds. It always polls locally. The dashboard URL in the preferences only sets what your
  browser opens, so a hostname behind a login page works there.
- The API key is the one saved in the preferences (kept in the keychain), else the one in `~/.omlx/settings.json`.
- The widget is sandboxed and a free developer team cannot use app groups, so it reads the app's snapshot from a
  loopback-only listener on port 47823. Its unload button posts to `/unload` there.
- Any local process can read that snapshot. It holds the model, the figures and the current callers, never the history or the API key.
  The listener refuses any `Host` other than `127.0.0.1:47823` or `localhost:47823`, and `/unload` needs a
  per-launch token.
- macOS rations widget reloads. The app asks for one when the state changes, and at most once a minute when only the
  numbers move.

## Who Is Using the Model

oMLX does not record who calls it, so the app works it out:

1. `nettop` gives the bytes in and out of each client connection. A request with no reply yet, or a reply being
   streamed, marks the busy one.
2. The app asks the machine that connection comes from which process or container owns it, with a read-only script.
   It runs locally for this Mac and over SSH for machines in `config.json`. Any other address is shown as is and never
   contacted.
3. When the caller is an Open WebUI container, the app reads the user's display name, the model and the times from its
   database. It never reads the messages.
4. Requests less than 3 minutes apart from the same caller to the same model become one run, kept for 30 days in
   `~/Library/Application Support/oMLX Bar/callers.json`.

Only labels are kept: no prompts, keys or command-line arguments.

Known limits:

- Open WebUI does not save temporary chats or calls made with its API key, so those show as "open-webui" or as
  someone else whose reply is running at that moment.
- One Open WebUI message can count as four requests, because it also asks for a title, tags and follow-up questions.
- A request that starts and ends between two polls goes to the last caller seen, or to "Too quick to trace".
- An open oMLX dashboard polls all the time, so browser tabs and the proxy are ignored unless nothing else is connected.

## Development

```
swift build && .build/debug/OMLXBar --self-check
.build/debug/OMLXBar --render DIR   # PNGs of the popover, widgets and menu bar icon in each state
swift scripts/make-icon.swift       # redraws the app icon
```

chronod logs `Requested to add extension, but purging instead` for this widget even when it works. Check Edit Widgets
before debugging further, and keep one copy of the app installed.

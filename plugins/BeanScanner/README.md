# Bean Scanner

**Photograph the coffee bag. Claude or GPT reads the label and fills DYE's next shot after you confirm.**
Version 0.14.1 · a plugin for the Decent DE1app · by Blastize

![The camera page: shutter circle, flash, flip camera, trash and Send](docs/camera.jpg)

**Scan the bag.** The screen becomes a camera. Tap the shutter (bottom left) for every printed side of the bag (the roast date is often on the back), then Send (bottom right). Flash, camera flip and a trash circle to start over. New in 0.10.0: the camera sets its exposure for what the screen shows, so a label no longer blows out until the bag fills the whole view.

![The settings page: scan buttons, AI provider and model, camera and capture size](docs/settings-page.png)

**Settings.** Scan, reuse the latest photo (shown first, sent only when you tap Send) or reopen the last result. Choose Claude or GPT and the model (for Claude: "Latest Opus", which follows Anthropic's newest Opus by itself, or one of the current models from Anthropic's own list), set your API key, pick the camera and capture size. Light and dark palette; every caption, label and value in both meets WCAG AA contrast. New in 0.11.0: text at its full design size, every button darkens the moment your finger lands, and the main action on a page (Scan Bean Bag, Accept) is green.

## Recommended: the Lumen skin

![Lumen's Next Shot strip: the bag's roaster, name and notes, grind, dose and yield, with the Scan bag button](docs/lumen_next_shot.png)

Bean Scanner is designed around the [Lumen skin](https://github.com/Blastize/de1app-skin-Lumen). Lumen's home screen has a **Scan bag** button on its Next Shot strip that opens the camera straight away, and Cancel brings you back home. Once you accept a scan, the strip shows the new bag at once: roaster, bean, origin and tasting notes, ready for the next shot. Without Lumen the plugin still works, but you reach the camera through the app's Settings, Extensions and the plugin's settings page, and the result lives in DYE's editor.

Both are in the [de1app-toolkit](https://github.com/Blastize/de1app-toolkit) download.

## Install

Copy the folder to `de1plus/plugins/BeanScanner/`, restart the app, enable **Bean Scanner** under Extensions. Needs the DYE plugin and your own API key (Anthropic or OpenAI, pay-as-you-go; one scan costs a fraction of a cent).

## Safety

Nothing is written until you press Accept, and then only DYE's next-shot description. The shot database and history files are never touched. Your API key stays on the tablet.

<details>
<summary><b>Full reference and version notes</b></summary>

## Reference

A plugin for the [Decent Espresso DE1app](https://github.com/decentespresso/de1app).
Photograph a bag of coffee with the tablet camera, an AI vision model reads
the label, and — after you confirm what it read — the roaster, bean, roast
date, roast level and notes go into DYE's next shot. No more typing bag
details on a tablet keyboard.

*The settings page, adopting the active skin's palette.*

Since v0.5.0 a sun/moon button in the settings page's top-right corner
switches the plugin between a light and a dark palette instantly (the
choice persists). Until you first tap it, the plugin keeps its classic
behavior: the stock light look, adopting the active skin's palette when
the skin publishes one.

## How it works

1. **Scan Bean Bag** — the screen becomes a full-screen camera. Tap the
   white **shutter circle** (bottom left) to take a picture; repeat for
   every side of the bag that has printing on it — the roast date is often
   on the back — then tap **Send** (bottom right; up to 6 photos per scan;
   the trash circle next to it starts the set over, the ✕ cancels).
2. All the photos go to Claude or GPT in one request; the model is told they
   show the same bag, to combine what is printed across them, and never to
   guess.
3. A **review page** shows what came back. **Accept** writes it into DYE's
   next shot; **Rescan** takes new photos; **Cancel** throws it away.

Scanning in dim light? The **lightning icon** (top right) is the flash:
white slashed bolt = off, yellow bolt = on, yellow bolt-A = auto (back
camera only). On the back camera the real flash runs as a steady light so
the preview shows exactly what will be captured; the front camera — which
has no flash — turns the whole screen white at maximum brightness for the
moment of capture, then restores both. The screen never flashes for the
back camera, and a camera with no flash at all shows the icon dimmed.

The **sun icon** left of the flash chooses how the camera judges
brightness. Yellow (the default): only on what the screen shows. The
full-screen preview crops the camera's view — on the Tab A9 almost half of
the front camera's view is off screen — and a camera metering its whole
view would brighten for the dark surroundings you can't see and blow out
the label. White: the camera's own metering of its whole view, exactly as
before 0.10.0. The choice persists and is meant for the photos as much as
the preview: Camera1 exposure settings carry into the still capture.

The **two-arrow loop icon** right of the shutter flips between the front
and back camera without leaving the page. Photos already taken are kept,
and the flash adapts to whatever the new camera supports.

Nothing is written anywhere until you press Accept.

## Before you use it

Three things you should know, because this plugin sends data off your tablet
and spends your money:

1. **Your photo is uploaded to a third party** — Anthropic or OpenAI,
   whichever provider you select. That includes whatever else is in frame.
   The camera on a mounted tablet often catches you and the room behind you,
   so point it at the bag and check the preview before capturing.
2. **You pay for each scan** on your own API key. A scan is a few small
   images plus a short reply — still a fraction of a cent — but each photo
   you add makes the request a little larger, and it is billed to you.
3. **The API key is stored in plaintext on the tablet**, either in a text file
   in the plugin's data folder or in the plugin's settings file (Tcl has no
   key store; the app keeps its Visualizer password the same way). The plugin
   never writes the key to the log, a toast or the Diagnostics page, and it
   redacts API error text in case a server echoes a key back. A DE1 tablet is usually a
   shared kitchen or café appliance. Treat the key accordingly, and use a key
   scoped to just this purpose if your provider supports it.

## Requirements

* The **DYE** (Describe Your Espresso) plugin, enabled in
  Settings → App → Extensions. DYE owns the next-shot definition and persists
  it into shot history; Bean Scanner only fills it in.
* An **API key** for Anthropic or OpenAI.
* A tablet camera. If the app can't reach it, there's a fallback — see
  [If the camera won't start](#if-the-camera-wont-start).

### About the API key

A ChatGPT Plus or Claude Pro **subscription is not API access**. Create a key
with pay-as-you-go credit at
[platform.openai.com](https://platform.openai.com) or
[console.anthropic.com](https://console.anthropic.com).

Two ways to supply it:

1. **A file in the plugin's data folder** (recommended): on Android
   `de1plus/plugins/BeanScanner/api_key_anthropic.txt` or
   `api_key_openai.txt`. Far easier than typing 100+ characters on a tablet.
   The plugin looks in the folder the app keeps the plugin's settings in
   (`[data_directory]/plugins/BeanScanner` on current app versions,
   `[homedir]/plugins/BeanScanner` on 1.46.x; on Android both are the same
   folder as the plugin's code). **Diagnostics** shows the exact path.
2. **Settings → API key**, and type it in. The entry sits in the top half of
   the screen so the Android keyboard doesn't cover it.

The settings entry wins when both exist. Key files are gitignored and are
never uploaded anywhere except to the provider you selected. Since 0.12.3
the plugin's status line, its error messages (log, toast and screen), the
stored API reply and the Diagnostics page are redacted before they are shown
or logged, and since 0.13.2 the redaction runs before any text is shortened:
a configured key becomes `<key>`, and anything shaped like an API key
(`sk-` plus 12 or more key characters, which includes the masked fragment
OpenAI echoes back on a wrong key) becomes `sk-<redacted>`. That can also
blank a hyphenated word, such as a roaster called "Whisk-and-Kettle-Roasters"
("Whisk-<redacted>"), in an error message: better too much than a missed key.
A key file saved with a BOM (Windows Notepad) or with stray spaces around the
key, including Unicode spaces copied from a web page, works; an empty or
unreadable one shows as "File empty" in Settings.

## Install

Clone into the app's plugin folder on the tablet:

```bash
cd /sdcard/de1plus/plugins
git clone https://github.com/Blastize/de1app-plugin-BeanScanner.git BeanScanner
```

Or download the ZIP and extract it so the files land in
`de1plus/plugins/BeanScanner/` — **not** in a nested
`BeanScanner/BeanScanner/`.

Then restart the app and enable **Bean Scanner** in
Settings → App → Extensions.

## Settings

| Setting | What it does |
|---|---|
| Provider | Anthropic or OpenAI. Each keeps its own model name and key. |
| Model | The model sent to the provider. For Anthropic, Change cycles **Latest Opus** (auto, the default on a new install) and then the current Claude models that read images: the newest two each of Opus, Sonnet, Haiku and Fable, as Anthropic lists them. Latest Opus always sends the newest Opus in that list, so a new Opus is used without a plugin update; Diagnostics shows the exact model id. The list is fetched from Anthropic with your key when you open Settings or a scan page (at most every 10 minutes from Settings, once a day otherwise) and is kept on the tablet, so it works offline; until the first fetch the choices are Opus 5.5, Sonnet 5.5 and Haiku 4.5, and Latest Opus means Opus 5.5. **Updating from 0.13.x:** your saved model (Opus 5.5 unless you changed it) is kept; tap Change until the row reads Latest Opus to follow new models. If Anthropic refuses the newest model for your account (for example an organisation with zero data retention), pick a specific model instead. GPT uses gpt-4o. |
| API key | Opens the key entry page for the selected provider. |
| Camera | Front / Back / Auto. Front is the default (the tablet faces you). |
| Capture size | 640x480 up to 2048x1536. Bigger reads small print better but uploads slower. |
| Flash (capture page) | Cycles off / on / auto and persists. Back camera: real flash (steady torch for "on", the camera's auto mode for "auto"). Front camera: the screen flashes white at maximum brightness while the picture is taken (no auto). The screen never flashes for the back camera. |
| Exposure (capture page) | Sun icon, persists. Yellow (default): the camera meters only the part of its view the screen shows. White: the camera's factory metering of its whole view. |
| Include bag notes | Whether origin / process / varietal / tasting notes are written to `bean_notes`. |
| Overwrite existing | **On (default):** the scan replaces the whole bean identity — fields the bag doesn't state are **cleared**. **Off:** only currently-empty fields are filled in, and nothing is ever cleared. |

### Why blank fields are cleared

A scan describes **one bag**. If a bag prints no roaster name and the blank
were simply skipped, the previous bag's roaster would sit next to the new
bag's bean name — and that combination gets saved into your shot history as a
record of a bag that never existed.

So with "Overwrite existing" on, every enabled field is written, blanks
included. The review page marks each field that is about to be cleared, and
nothing is written at all if the scan recognized nothing — a failed read
can't wipe your next shot. If you'd rather keep what's there and only fill
gaps, turn "Overwrite existing" off.

## Known camera quirk

Pointing either camera straight at a bright LED or lamp in a dark room can
make the live preview stutter about once a second. This was chased to the
ground (see the CHANGELOG's v0.9.x saga): it happens on a completely clean
camera configuration, on both cameras, and no Camera1 parameter prevents
it — it is the tablet camera firmware's own behavior when a glowing light
source dominates the frame. Captured photos are unaffected, and scanning a
bag in normal light never triggers it.

## If the camera won't start

Open **Diagnostics** and tap **Probe Camera**. It reports the camera count,
the camera state, and whether `android.permission.CAMERA` is declared in this
build of the app.

Runtime permission requests cannot add a permission the APK's manifest
doesn't declare. If Diagnostics says the permission is **not declared**, this
build can't drive the camera directly. Use the fallback instead:

* Take the photo with the tablet's own camera app.
* Back in Bean Scanner, tap **Use Latest Photo** — it picks the newest JPEG
  from the import folder (default `/sdcard/DCIM/Camera`) and shows it, with
  its file name, time and size. Nothing is uploaded until you tap **Send**
  there, and what is sent is exactly the photo shown; **Cancel** sends
  nothing. **Send** only becomes active once the photo is on screen, and a
  photo that can't be shown can't be sent from this page. If the newest
  photo isn't the bag, take the bag photo again first.

## For skin authors

* **Palette adoption** — if your skin publishes a colour array, Bean Scanner
  maps it onto its own tokens so its pages follow your skin instead of the
  stock light grey. Expose an array of `#RRGGBB` values with the keys
  `bg glass glass_2 glass_brd ink ink_3 crema warn`. Every lookup is guarded:
  no palette, or a partial one, falls back cleanly.
* **Deep links** — call
  `::plugins::BeanScanner::set_return_page <your_page>` before jumping
  straight to a Bean Scanner sub-page, and Cancel/Done will return to your
  page instead of the plugin's settings page. It returns 0 if it refuses the
  page (empty, transient, or a `BeanScanner_*` page).

## What it writes

Only DYE's next-shot definition, through DYE's own
`::plugins::DYE::shots::source_next_from`, and only these fields:

`bean_brand` (roaster), `bean_type` (bean), `roast_date`, `roast_level`,
`bean_notes` (origin / process / varietal plus tasting notes).

## Safety

* No SQL of any kind. The shot database is never opened.
* `history/` and `history_v2/` are never read, written, moved or deleted.
* No raw sensor data (pressure, flow, temperature, weight, series) is read,
  displayed or modified.
* `::settings` is never written directly — the app-level bean fields are set
  by DYE as a consequence of the next-shot update, exactly as they are when
  you type the same values into DYE by hand.
* The camera is released whenever the capture page goes away, including when
  a flush, rinse or steam screen interrupts it.
* The photos are sent only to the provider you selected, and only when you
  press Send: on the camera page, or on the Use Latest Photo page, which
  shows the photo first (since 0.13.0). The plugin holds them in memory just
  until the scan succeeds and never writes them to disk.
* Network: Bean Scanner connects only to `api.anthropic.com` or
  `api.openai.com`, over its own private URL scheme (`bsapi://`). Each
  connection checks the server's certificate chain against the app's own
  certificate list (`allcerts.pem`, the same check the app uses for its
  https), names the host it wants (SNI) and accepts TLS 1.2 or newer only.
  When the secure connection fails, the error names the reason (for
  example "certificate verify failed"). Since 0.12.2 the plugin never
  registers, changes or removes the app's https handler and never changes
  the tls package's defaults, so other plugins' https requests are not
  affected. If the certificate list is missing, nothing is sent.
* Since 0.14.0 the plugin also asks Anthropic which models exist
  (`GET /v1/models` on `api.anthropic.com`, same connection rules, your key
  in a request header). That request carries no photo and no bean or shot
  data. It is only made while Anthropic is the selected provider and a key
  is set, and a failed request changes nothing.

## Tested on

DE1PRO, app v1.46.1.1, DSx2 skin v3.30 / Lumen skin, Samsung Galaxy Tab A9
(SM-X110), 1340x800.

v0.9.13 is verified on that hardware end to end: a real bag scanned with
multiple photos through the full-screen camera UI, sent, reviewed, and
accepted into DYE. Earlier milestones (capture pipeline, both providers,
palette adoption, the v0.3.0 deep link from the Lumen skin's "Scan bag"
button) were each tablet-verified in their day — see
[CHANGELOG.md](CHANGELOG.md).

## License

GPLv3 — see [LICENSE](LICENSE). Same license as the DE1app and DYE.

## Not affiliated

This is an independent community plugin. It is not affiliated with, endorsed
by, or supported by Decent Espresso, Anthropic, or OpenAI.

</details>

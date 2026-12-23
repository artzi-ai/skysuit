# skins/ — user and agent authored skins

Drop one directory per skin: `skins/<id>/skin.json` (schema: `skysuit/packages/contracts/src/skin.ts`).
Shipped examples: `hal-9000` — a red eye on black, `cylon` — the Cylon: a dark helmet visor
with one red scanner bar sweeping back and forth, `b13` — an old CRT monitor for a head with a
girly-computerized voice, `notch-pod` — the connected-to-notch cap: a charcoal pod that
continues the notch down to a recessed pill visor with two inward-canted cyan eye bars and a
cyan chin rim light, `notch-drop` — the connected-to-notch agent, compact at rest (a shallow
tab continuing the notch, two glowing eyes) and a teardrop pod with an inset glass visor,
capsule eyes and a glowing mouth when awake, `notch-drop-compact` — its compact variant,
`notch-wings` — the connected-to-notch sky-wings design: a matte shield pod with two
white-cyan almond eyes and a camera lens, flanked by two swept mirror-chrome wing blades
running out to needle tips at the top edge, `te-lcd` — the Teenage-Engineering device avatar:
a wide-short matte off-white pocket-radio shell with a dot-matrix LCD screen (glowing amber
LED dots), speaker grille, mic slit and orange key, `te-paper` — the same TE device in its
ePaper treatment: a matte putty shell and a paper-white 1-bit screen with crisp ink pixels, no
glow. More in `skysuit/packages/skins/examples/` — the zero-config `default` skin lives in
`skysuit/packages/skins/examples/default/`.

Set `identity.skin` in `skysuit.config.json` to the id, or to a mix list joined by `+`
(`"hal-9000+ring-dot"` — later layers override palette keys, states by key, actions and
behaviours by id). The Mac app reads this directory (`SkinController.swift`), resolves the mix
and **hot-swaps on a file edit** (FSEvents, no rebuild); `SkinRegistry.watchDir("./skins")` is
the same valve on the TS side. Your own skins live in `~/.skysuit/skins/` and load after the
bundled pool (later layers win).

The app draws each skin's **face** from its behaviours + state look tokens (`SkinGlyph.swift`):
`lens-glow` → a lens with a centre glow (HAL 9000's skin is a red eye inside a ring),
`ring-dot` → a thin ring with a centre dot, `reticle` → a ring with four ticks (`default`),
`crt-face` → an old CRT monitor head (`b13`: beige casing, phosphor screen with scanlines,
eyes, waveform mouth, pink power LED), `cylon-eye` → the Cylon visor (`cylon`: dark helmet
disc, rounded visor slit, a red scanner bar sweeping left ↔ right), `spark-face` → a
four-point spark turning inside a thin ring (also what the agent's small avatar beside the
lens wears), `notch-pod` → the connected-to-notch pod (`notch-pod`: charcoal cap flush with
the notch above, chamfered shoulders, a recessed pill visor with two inward-canted cyan eye
bars, cyan chin rim light), `notch-face` → the connected-to-notch agent (`notch-drop`:
compact tab at rest, teardrop pod with a glass visor and a glowing mouth when awake),
`notch-wings` → the connected-to-notch sky-wings face (`notch-wings`: a matte shield pod from
the notch with two white-cyan almond eyes + camera lens, flanked by two swept mirror-chrome
wing blades to needle tips, a hairline cyan under-edge), `te-lcd` → the Teenage-Engineering
dot-matrix LCD device (`te-lcd`: a wide-short matte off-white shell, a round-dot LED matrix in
glowing amber — two dot eyes / waveform / spinner ring / bracket reticle — plus a speaker
grille, mic slit and orange key on the right strip), `te-paper` → the TE ePaper device
(`te-paper`: the same wide-short shell in matte putty, a paper-white 1-bit screen with sharp
ink pixels and no glow — pixel eyes with eyebrows / waveform bars / twelve-dot spinner /
bracket-crosshair reticle — a top-edge roller, orange key and pinhole grille), `wheatley-orb` →
the floating sphere (`wheatley`: a white shell with one bright blue eye and a chrome bail,
spinning about its vertical axis and bobbing up and down — the eye rides the front longitude and
turns away behind the shell for half the turn; lid half-closed idle, open wide listening with a
dilating pupil, glancing with a spinner arc thinking, squint + focus reticle acting). The state's
`bar` token is the motion — `wave` shows the audio level as waveform bars, `pulse`/`spin`
turn the ring — and every face reacts to the live audio level (0…1) and the animation phase:
the ring swells / wobbles and the centre glow flickers.

A skin may also carry a **`voice`** — `{ "say": "Samantha", "rate": 205, "pitch": 50 }` — the
macOS `say` voice · rate (wpm) · pitch base (`[[pbas N]]`) the host's `voice.speak` speaks in
when the skin is active (`skysuit/packages/host/src/skin-voice.ts`; `b13` uses it for its
girly-computerized voice). A mix takes the last layer's voice; a skin with no `voice` (or
only `engine: "say"` with no `say` voice name) speaks through the installed local Piper
voice — `engine: "piper"`, `en_US-amy-medium`, `he_IL-noa-medium` automatically for Hebrew
text — when the audio stack's Piper voices are installed (`audio.tts`), and falls back to
plain `say` when none is. An explicit `say` voice name (b13's Samantha, wheatley's Daniel)
still wins over Piper. `engine: "chatterbox"` (+ optional `url`, default
`http://127.0.0.1:10301`) makes the Mac app speak through a local Chatterbox TTS instead of
`say` (slow: ~8× real time on CPU). `engine: "bridge"` (+ `url`, default
`http://127.0.0.1:8991`, + `voice`, default `en_US-ryan-high`) speaks through a local voice
bridge — `POST /say {text, voice}`, Piper / Kokoro, sub-second.

A skin may also size its own **avatar slot** — the square its face is drawn in at the
top-centre of the screen (`MuteBubblePanel.lensFrame`): `"slot": { "width": 220 }` (points) or
`"slot": { "width": "notch" }` (the screen's full notch width, device-independent — what the
connected-to-notch skins `notch-pod` · `notch-drop` · `notch-wings` and the TE devices
`te-lcd` · `te-paper` declare, so the face hangs flush from the notch's underside). A skin
with no `slot` keeps the default lens: half the notch width, else 88 pt. A mix takes the last
layer that names one. `skysuit --lens` prints the active skin's slot width beside the
lens/notch.

```bash
# the app's shell probe (no window):
skysuit/apps/skysuit-mac/build/Skysuit.app/Contents/MacOS/skysuit --skins
skysuit/apps/skysuit-mac/build/Skysuit.app/Contents/MacOS/skysuit --skin hal-9000+ring-dot
```

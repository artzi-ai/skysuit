# skysuit-cli — the developer CLI

`yarn skysuit <command>` is the one front door for the repo's build, dev and code-signing
commands. It lives here (`skysuit/apps/skysuit-cli/src/cli.ts`), has **no dependencies** (node
built-ins only), runs from source through tsx, and the root `postinstall` compiles it to
`dist/` on `yarn install` — so after `yarn install`, `yarn skysuit …` just works.

```bash
yarn skysuit --help        # every command
yarn skysuit <command> --dry-run   # print the exact commands without running them
```

## Commands

| command | what it runs |
|---|---|
| `build [--ts-only, --mac-only]` | `yarn run build` (turbo: tsc every package) and `Scripts/build-app.sh` → `skysuit/apps/skysuit-mac/build/Skysuit.app` |
| `dev [--no-ts] [--no-launch]` | workspace build + Mac app build, then quit the running Skysuit.app and `open` the new one |
| `test` · `typecheck` · `lint` · `clean` | the root yarn scripts (`turbo run test/typecheck/clean`, `eslint packages`) |
| `mac:build` | `skysuit/apps/skysuit-mac/Scripts/build-app.sh` — `swift build -c release`, writes the bundle + Info.plist, bumps `build.txt` |
| `mac:open` | `open <app>` |
| `mac:sign [--identity <name>] [--app <path>] [--identifier <id>]` | `codesign` the bundle (see below) |
| `sign mac …` | same as `mac:sign` |
| `turn` · `listen` · `wire` · `door` · `code` · `voiceprint` | the package CLIs, args passed through (`yarn skysuit wire state`, `yarn skysuit turn "…"`) |

## Code signing

`yarn skysuit sign mac` (what `Scripts/build-app.sh` calls after building the bundle) runs:

- **default** — ad-hoc `codesign --force --sign - -r '=designated => identifier "app.skysuit.mac"'`.
  The explicit identifier-only designated requirement is stable across rebuilds; a plain ad-hoc
  signature's requirement is its cdhash, which changes on every build and makes macOS drop the
  Screen Recording / Accessibility grants (TCC) each time the app is rebuilt.
- **`--identity "<name>"`** — a real signing cert (`Developer ID Application: …` /
  `Apple Development: …`): `codesign --force --options runtime --timestamp --identifier … --sign …`
  (hardened runtime + secure timestamp, the shape a Developer ID / notarized build needs).

Every sign prints `codesign --verify --deep --strict` and `codesign -dv --verbose=2` so the
signed identity, flags and requirement are visible in the receipt.

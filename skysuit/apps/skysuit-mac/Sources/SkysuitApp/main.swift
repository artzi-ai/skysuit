import AppKit

let args = CommandLine.arguments
if args.contains("--version") {
  print("skysuit \(BuildInfo.display())")
  exit(0)
}
if args.contains("--help") || args.contains("-h") {
  print("""
  skysuit — the macOS app (menu-bar item + in-process overlay panel).

  usage:
    skysuit                 run the menu-bar app (use the status item to show the overlay)
    skysuit --version       print the version + build this binary carries
    skysuit --skins         list the installed skins and the active one
    skysuit --skin [mix]    print the resolved skin (e.g. --skin hal-9000+cylon)
    skysuit --glyph [mix] [--state idle|listening|thinking|acting] [--level 0..1] [--phase 0..1] [--focus 0..1] [--size N] [--out file.png]
                              render the skin's face to a PNG and print pixel probes
    skysuit --transcript    print the live transcript feed the bubble reads ([ACT] = will act)
    skysuit --drawing       print the drawing-layer feed the panel reads (lifetimes + interactions)
    skysuit --debug [--last N] [--json]
                              print the agent's ticks and turns from <data>/session.jsonl
    skysuit --status        print the agent's live status the bubble paints (<data>/status.json)
    skysuit --permissions   print the four macOS permissions the app checks (microphone, screenRecording,
                              camera, accessibility) as JSON — preflight only, never prompts (a shell-run
                              binary may be attributed to the terminal by TCC; the app's own screen is the truth)
    skysuit --settings      print the settings screen's saved state as JSON (model provider/model, config
                              and keys paths, whether each API key is set — never a key value)
    skysuit --agents        print the agent roster (<data>/agents.json) as JSON: the agents, the one
                              active id, and whether the first-run wizard still owes an agent
    skysuit --nodes         print the Node.js runtimes detected on this Mac (path, source, version,
                              works) and what the first-startup check would do, as JSON
    skysuit --telemetry     print the opt-in telemetry state + counters (<data>/telemetry.json) as JSON
    skysuit --chat-history  print the whole chat history the chat window shows (all transcript days,
                              the live ring, the agent's rows) — one line per row, oldest first
    skysuit --lens          print the lens the app draws (diameter, notch width, focus)
    skysuit --timings       print the TIMINGS HUD the top-left panel draws (<data>/timings.json)
    skysuit --agentview     print the WHAT-THE-AGENT-SEES PiP: newest shot, age, heat blobs, frame
    skysuit --webcam        print the WEBCAM PiP: the frame's age + the camera's focus reading (heat map)
    skysuit --stop          write the STOP signal (<data>/stop.json) — same as Escape twice / the menu item
    skysuit --agent [on|off]  enable/disable the suit's own agent (small avatar beside
                              the lens · chat in his own name · his own voice); no arg prints state
    skysuit --capture       print the audio spool the capture backend writes (while unmuted)
    skysuit --wire <method> [json-params]
                              call the running app's wire socket (<data>/wire.sock) —
                              ping · state · hello · bye · ledger · say · agent ·
                              clean · avatar · disable · draw · observe · act · focus · mark-handled · watch
                              (clean {"enabled":true} hides every panel but the
                              avatar + the working box — same as the ⌥⌘H hotkey;
                              avatar {"visible":false} hides the avatar itself —
                              ⌥⌘A; disable {"enabled":true} turns all of skysuit
                              off — ⌥⌘X)
    skysuit --capture-replay <file>
                              replay an audio file through the capture converter + spool writer
    skysuit --capture-selftest [seconds]
                              capture the microphone into the spool for N s, then report
    skysuit --help          this text

  The app is a scaffold: the mute bubble, skins, drawing layer, live transcript
  and the hear-the-room capture (mic + system audio → the spool) are wired;
  the screen driver (ScreenCaptureKit frames + AX) and the agent host are the
  next legs.
  """)
  exit(0)
}
if let code = AudioCaptureCLI.run(args) {
  exit(code)
}
if let code = SkinCLI.run(args) {
  exit(code)
}
if let code = SkinGlyphCLI.run(args) {
  exit(code)
}
if let code = LensCLI.run(args) {
  exit(code)
}
if let code = TranscriptCLI.run(args) {
  exit(code)
}
if let code = TimingsCLI.run(args) {
  exit(code)
}
if let code = AgentViewCLI.run(args) {
  exit(code)
}
if let code = CameraViewCLI.run(args) {
  exit(code)
}
if let code = DrawingCLI.run(args) {
  exit(code)
}
if let code = DebugCLI.run(args) {
  exit(code)
}
if let code = AgentStatusCLI.run(args) {
  exit(code)
}
if let code = AgentCLI.run(args) {
  exit(code)
}
if let code = WireCLI.run(args) {
  exit(code)
}
if let code = PermissionsCLI.run(args) {
  exit(code)
}
if let code = SettingsCLI.run(args) {
  exit(code)
}
if let code = AgentsCLI.run(args) {
  exit(code)
}
if let code = NodeCLI.run(args) {
  exit(code)
}
if let code = TelemetryCLI.run(args) {
  exit(code)
}
if let code = ChatCLI.run(args) {
  exit(code)
}

let app = NSApplication.shared
let controller = AppController()
app.delegate = controller
app.run()

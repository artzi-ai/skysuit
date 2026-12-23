# Decisions

The design decisions this baseline implements, as a short record.

| Topic | Decision |
|---|---|
| Deliverable | the whole Mac app first |
| Model providers | plug-and-play swappable; work with local models and cloud models — OpenRouter and Gemini as the two baseline examples |
| Inputs | multiparty from v1 — several people, audio from inside the computer, a video playing, music; diarization in v1 |
| Shape | a new companion-app-style project: SwiftPM + build script |
| Name | Skysuit |
| Licence | MIT |
| Domain | skysuit.app for now; web presence / landing page on skysuit.artzi.ai |
| Developer CLI | one CLI (`yarn skysuit`): build · dev · mac · ios · code signing; built on `yarn install` |
| First demos | live video capture with interaction; assist a user with a real task (e.g. a kitchen drawer insert) |
| Screen driver | a thin `ScreenDriver` seam over an open driver — do not rebuild the driver first |
| Agent | the suit comes with an agent of its own; zero requirements on the user |
| Process | in-process `NSPanel` first; a separate helper can come later |
| Skins | programmable — palette + states + actions + behaviours; users and agents can author, swap, mix and match in real time |
| Components | freehand too, and user/agent can define on-the-fly additional components |
| Annotations | every annotation carries `pass-through` · `callback` · `ui` |
| Repo | a clean modular turbo-shaped monorepo; plugin spots for drivers and otherwise; self-contained |
| Brand | icon M2·2·2·2 twin wings, fused seam · wordmark Federo 500 lowercase (`assets/brand/`) |
| Time | the agent has a sense of time: clock injected at every wake, dated state, ticks/sleep, age policy, capped dated memory |

Still open: remote repo URL, user-code transport, agent process (in-process vs sidecar), context
budget, memory scope, safety posture, first driver adapter, default persona/skin.

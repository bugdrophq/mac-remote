# Mac Remote

View and control one awake Mac from an iPhone on the same local network. Pair with a QR code, see the desktop, tap, scroll and type.

**Planning stage.** This repository contains the development plan and testing workflow. There is no installable app yet.

| Change | What the phone should do |
| --- | --- |
| 1. Pair | Scan a fresh invitation, verify both ends and reconnect with saved approval. |
| 2. See | Display live changes from one Mac display. |
| 3. Control | Operate Calculator, TextEdit and a browser through the streamed image. |
| 4. Recover | Reconnect after interruption and work from another room without USB. |

The [MVP plan](docs/mvp.md) covers desk setup, permission checks, acceptance tests and later performance work. The [experiment log](docs/experiment.md) tracks results, including failed attempts.

## Kickoff prompt

Open this checkout in Codex on the Mac connected to the test iPhone. Mount the phone with its rear camera facing the display and connect it over USB. Paste the following into one session.

> Use $autonomous-work for Mac Remote. Read AGENTS.md, docs/mvp.md and docs/experiment.md. Start with read-only checks of the checkout, Mac, Xcode, signing readiness and connected physical iPhone 11. Summarize gaps and ask once for any missing scope decisions in section 2, including the test window and GitHub permissions. Use one operator for both devices. Build the actual pairing flow first. Prove independent Mac and phone control, three fresh camera scans, a supervised pairing, authenticated reconnect and rejection after revocation. Record failures and retries. Continue through approved changes in order, with independent review before publication. Stop for my handheld trial before optimization.

See [agent instructions](AGENTS.md), the [autonomous workflow](.agents/skills/autonomous-work/SKILL.md) and the [handoff checklist](.agents/skills/autonomous-work/handoff-checklist.md).

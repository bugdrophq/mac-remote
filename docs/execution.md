# Mac Remote execution checklist

**Goal** — From another room, use an unplugged iPhone over the LAN to navigate the Mac, read a page, follow a link, edit text and disconnect. Stop for owner feedback before performance work.

Use this checklist with the [MVP specification](mvp.md), [test procedures](../README.md), [experiment log](experiment.md) and [handoff checklist](../.agents/skills/autonomous-work/handoff-checklist.md). The original four changes describe the implementation. Phases 0–6 below track delivery and acceptance of that implementation.

**Resume at Phase 1.** Start with a fresh saved reconnect and a full-display TextEdit correction. Keep the last Safari failure open. See the log for tested revisions. Check boxes only against recorded evidence, and reopen cases invalidated by later changes.

## How to run each phase

- One implementation session operates both devices. Use [AGENTS.md](../AGENTS.md) for scope, setup and stop conditions. Keep standing permissions and device details local. The checklist grants no access.
- Before physical work verify the exact wired iPhone, unlocked Mac, safe visible content, signing and the session scope. Use saved trust first. Only a fresh pairing needs the rear camera aligned with the display.
- Handle routine preparation and cleanup using Computer Use with sharing off. During measurement, drive the actual product through the physical phone UI. Independently observe the Mac, then check returned phone pixels. Keep automated, replay, simulated and human results distinct.
- Use the smallest change that resolves a demonstrated gap. Test the positive case and a credible failure. After two unexplained physical failures of the same case, pause that case, report the reproduction and continue independent work. Keep failures and interventions in the log.
- At each checkpoint, build affected targets, run relevant checks, review the entire diff and obtain independent read-only review. Fix findings and rerun affected cases. Prepare focused draft PRs at meaningful boundaries within publication authority. Include tested revision, evidence, open gaps and rollback. Verify required checks and merge authority separately. Keep dependent work local if needed.
- End every run with held input released, sharing and control off, trust preserved unless testing revocation, and disposable content cleaned up. Record the next action. Keep a known-compatible host and client pair. If display or switching safeguards fail, stop sharing, restore both verified builds and return to single-window operation. Preserve the failing revision and evidence.

## Phase 0 — Foundation

- [x] Physical baseline established for three optical scans, cancellation, pairing, reconnect, revocation rejection, Calculator streaming and taps, TextEdit correction, scrolling, window movement and Stop. See the [run history](experiment.md) for limitations.
- [x] Verify the pairing, view and control branches are ancestors of recovery and compare integration with main.
- [x] Rebuild the signed host, phone and UI runner in separate build directories. All 40 local tests passed with private fixtures at `61479a9`.
- [x] Review the foundation diff against main. Remove obsolete diagnostics that no longer help reproduce a failure. Keep private artifacts out of commits.

**Done when** the integrated baseline is reproducible and reviewed, with unresolved hardware cases visible. Prepare foundation PRs in pairing, viewing, control and recovery order where practical.

## Phase 1 — Full desktop

- [ ] Confirm a cleared test desktop and authorized display scope. Verify a fresh saved reconnect, explicit sharing, view-only denial and a separate named grant.
- [ ] Run the cleared-display keyboard case with a new private, local blank editor. Compare the draft and correction exactly on both devices with the phone keyboard hidden. Require both fresh visible changes.
- [ ] Verify a new Calculator result, including an accurate zoomed tap. Scroll the local article, follow **Cross the bay** and verify the arrival fragment on the Mac and **Juniper Harbor** on the phone.
- [ ] Exercise unexpected focus loss, both across applications and between two disposable windows in one app. Leave the same-app check pending if the second window cannot be isolated. Check cancellation, rejection of old input and fresh approval on recovery. Verify Stop clears the image and disables input.

**Done when** the full display supports these real interactions and safe termination. Separate sessions are acceptable here. Window-only passes do not establish desktop coverage. Checkpoint the desktop PR.

## Phase 2 — Applications and Spaces

Start transfer work only after physical Phase 1 focus-loss and fresh-grant recovery checks pass.

- [ ] Require explicit approval for each destination within the live session. On a phone-requested switch, release held input, invalidate the prior grant and reject queued actions. Keep the unexpected-focus stop rule.
- [ ] Prepare two cleared Spaces off-stream. Start with approved apps on different desktops. Suspend input and video during transitions. Require no unrelated frames during switching. Verify the exact destination, a fresh displayed frame and a valid new grant before accepting input. Abort safely on ambiguity.
- [ ] From the phone, calculate on desktop A, switch to B, type the result and return to A. Independently verify the original result, the edit and absence of input on the wrong desktop. Clean up only test Spaces.

**Done when** the phone completes the round trip without local focus assistance and no stale action crosses targets. Checkpoint the navigation PR.

## Phase 3 — Essential interaction

- [ ] Prove single-click, double-click, right-click, precision targeting, drag and drop, and moving, minimizing and restoring a disposable window.
- [ ] Verify pinch, two-finger pan, fit-to-screen and orientation changes. Check tap accuracy after each transformation. A margin swipe is separate from a two-finger pan.
- [ ] Verify Return, Escape, Tab, deletion, arrow keys, modifier release, Select All and Undo in disposable content. Keep the toolbar compact.

**Done when** an everyday editing and navigation task succeeds entirely from the phone. Log any nonessential deferral with its reason. Reserve gestures unavailable to public automation for supervised physical proof. Checkpoint the interaction PR.

## Phase 4 — Recovery

- [ ] On the integrated build, verify backgrounding, reopening, explicit saved reconnect and host restart. Preserve the earlier three physical restart passes.
- [ ] Interrupt a drag and typing. Verify release, image clearing, no replay and no inherited grant. Check revocation rejection against existing evidence and repeat only if affected and authorized.
- [ ] Track supervised phone-only LAN interruption separately until authorized. Leave USB and the Mac network alone.

**Done when** routine interruptions recover safely and deferred cases are explicitly identified. Saved trust authenticates the phone. Unattended control after reconnect requires a separate design and authorization. Checkpoint the recovery PR.

## Phase 5 — Integrated acceptance

Run with fresh content each time. Connect, verify the desktop, calculate, browse and follow a link, switch to the editor, type and correct a sentence containing the result, select and undo, move a window, switch Spaces and return, disconnect and reconnect. After reconnect, verify authenticated state, sharing off, no inherited grant and no replay. End the run there. Record the initial Mac grant as setup. Any later grant starts a separate session. Record each run in the log.

- [ ] Run 1
- [ ] Run 2
- [ ] Run 3

**Done when** three consecutive runs pass without local assistance during the measured actions. Record independent Mac and phone evidence, any interventions and cleanup. Restart the count after a failed run. Checkpoint integration fixes and acceptance documentation.

## Phase 6 — Handheld owner trial

- [ ] Confirm the current session model. If Mac-side approval is required, establish the session before walking away and explicitly record independent remote reconnect as unproven.
- [ ] Unplug USB. From another room, navigate apps and Spaces, read and follow a link, edit text, check any pending physical gestures and disconnect.
- [ ] Record the first awkward interaction, tasks completed, assistance needed and owner feedback.

**Stop here.** The owner evaluates usability. Report the result of a preauthorized handheld session separately from an independent reconnect in another room. Do not claim complete MVP acceptance while required checks such as LAN interruption remain deferred. Keep optimization, extra services and distribution out of these phases.

# Handoff: Animation Studio ⭐ to a local Mac session

- **Prepared:** 23 December 2026.
- **Prepared by:** the cloud session “Animation Studio ⭐ first working version”.
- **For:** a dedicated local Claude Code session on the founder's MacBook Pro.

This document contains no credentials. It also contains no private data beyond repository names and public paths.

---

## 1. Identity: read this first

**Animation Studio ⭐ is its own application, separate from Animation Center. It already lives in the Animation Center repository, next to Animation Center - macOS.** The two products share one package format and one embeddable player.

There are two implementations. Only the first one is the established project.

| | **Established project (canonical)** | Parallel duplicate (frozen reference) |
| --- | --- | --- |
| Repository | `F1r3srp3nt/animation-centre` | `F1r3srp3nt/Animation-Studio` |
| Branch | `claude/animation-studio-center-macos` | `claude/eager-pasteur-7eteg9` |
| Commit | `34979c1` (verification evidence). The tested code is `7b398cb`. | `d88d8a2`, plus the commit that adds this file |
| Built by | Cloud session “Animation Center and Studio architecture”, 28–29 Nov | This session, 29 Nov. It started 30 minutes later, without knowing about the other one. |
| App path | `Apps/AnimationStudio` | `Sources/AnimationStudio` |
| Display name / bundle ID | “Animation Studio ⭐” / `com.hakmicapitalgroup.animationstudio` | “Animation Studio ⭐” / `com.hcg.animationstudio.app` |
| Projects | `.hcgstudio` | `.animstudio` |
| Packages | `.hcganim`, format `com.hakmicapitalgroup.animation-package` v1 | `.hcganim`, format `hcg.animation.package` v1. **Incompatible.** |
| Renderer | SceneKit adapter (one file; RealityKit can replace it later) | Custom Metal |
| Verified on macOS | Yes. CI run `46207471963`, all five jobs green on macOS 26 VMs: Studio self-test 12/12, Center self-test 19/19 on the package Studio exported, embed demo 13/13. | **No.** It has never been compiled on a Mac. The Linux engine tests pass (73). |

The rules for both:

- **Work only on the established project.** Keep its name, bundle ID, formats and paths exactly as they are.
- **Freeze the duplicate.**
  - Do not build it for release, install it, register it in HCG Launcher, rename it or delete it.
  - Never adopt its package format. Two different `.hcganim` formats must not both reach users.
  - What happens to the repository in the end (archive it, or keep it as a reference) is **the founder's decision, and it is still open**.
- **Related code that must stay unchanged:**
  - The Animation Center iOS project is `F1r3srp3nt/HCG-Jailbreak-Research`, folder `HCGAnimationCenter`, branch `claude/stoic-gates-07elp7`. The established project reads it and vendors its C rules (`HCGBackgroundCore.c`, with checksums enforced). It must not be modified.

### Animation Center - macOS has moved on separately

Animation Center - macOS 0.2.0 was developed on `claude/hcg-animation-center-macos-j103uc` (head `4aca4e7`, 4 Dec). That branch is owned by the cloud session “HCG Animation Center macOS app”, which is waiting on the founder's lock-screen and AirPods tests.

Both branches started from `5382265`. A trial merge (`git merge-tree`) **conflicts in 6 files**:

- `.github/workflows/ci.yml`
- `Apps/HCGAnimationCenter/Sources/HCGAnimationCenter/AppModel.swift`
- `Apps/HCGAnimationCenter/Sources/HCGAnimationCenter/MediaImporter.swift`
- `Packages/HCGAnimationKit/Package.swift`
- `README.md`
- `scripts/build-app.sh`

Do **not** reconcile them on your own. That needs the founder's go-ahead and coordination with that session (see §9).

## 2. Source state

| Repository / branch | Head | Uncommitted work | PR / merge / release |
| --- | --- | --- | --- |
| `animation-centre` / `claude/animation-studio-center-macos` | `34979c1` | none | none |
| `animation-centre` / `claude/hcg-animation-center-macos-j103uc` | `4aca4e7` | not this session's branch | none |
| `animation-centre` / `main` | README only | — | — |
| `Animation-Studio` / `claude/eager-pasteur-7eteg9` | this commit | none (verified clean and pushed) | none |
| `Animation-Studio` / `main` | `c8ed3a8` (initial commit) | — | — |

**Nothing exists only in this cloud session.** All source and assets are on GitHub. The only session-local items are a Linux Swift toolchain, scratch exports and a read-only clone of HCG-Server. None of them are needed on the Mac, and all of them can be regenerated.

## 3. Local workspace

HCG repositories on this Mac live under:

```
~/Documents/HCG Ecosystem/Local files/Workspace/<repository>
```

Examples are `Workspace/HCG-Launcher` and `Workspace/HCG-Vanguard`. The established project's place is therefore `Workspace/animation-centre`.

1. Check whether it is already there. **Never overwrite or reset an existing checkout:**

   ```bash
   cd ~/Documents/"HCG Ecosystem"/"Local files"/Workspace && ls -d animation-centre Animation-Studio 2>/dev/null
   ```

   If `animation-centre` exists:

   ```bash
   cd animation-centre && git remote -v && git status -sb && git stash list
   ```

   If it has local changes or commits that are not on GitHub, stop and report them to the founder before going further.

2. If it does not exist, clone it:

   ```bash
   git clone https://github.com/F1r3srp3nt/animation-centre.git && cd animation-centre
   ```

3. Check out the established branch at the handed-over commit:

   ```bash
   git fetch origin claude/animation-studio-center-macos && git switch claude/animation-studio-center-macos && git log --oneline -1
   ```

   The expected output is `34979c1 Verification evidence for the animation pipeline (reports, screenshots)`, or a newer commit if the founder has pushed since.

4. Clone the duplicate only if you need it as a reference for porting (§7). Put it at `Workspace/Animation-Studio`, branch `claude/eager-pasteur-7eteg9`. Treat it as read-only.

## 4. Build, run and dependencies

The requirements:

- macOS 14 or later.
- Xcode or the Command Line Tools, with Swift 5.9 or later.
- `python3`, for the CI helper scripts only.

There are no third-party Swift packages, no Git LFS and no network access needed to build.

Run the portable tests (Linux and macOS):

```bash
cd Packages/HCGAnimationKit && swift test && cd ../..
```

Build the three apps (ad-hoc signed, not notarised, not installed):

```bash
scripts/build-mac-apps.sh all
```

```bash
open "build/Animation Studio ⭐.app"
```

Run the Studio self-test in an isolated home, so it never touches real libraries:

```bash
ANIMATION_STUDIO_HOME="$(mktemp -d)" "build/Animation Studio ⭐.app/Contents/MacOS/AnimationStudio" --self-test --out "$(mktemp -d)" --media Samples/OrbitalCommand.hcgpack/media.mp4 --report /tmp/studio-self-test.json
```

The Animation Center self-tests and the embed demo are in `.github/workflows/ci.yml`, in the `pipeline` job. That job is the reference for every command line.

## 5. Assets

The following are in the established repository. None are in LFS; `Samples/` is about 3.6 MB and `docs/evidence/` about 0.8 MB.

| Asset | Path | Notes |
| --- | --- | --- |
| Procedural 3D sample package “HCG Orbit” | `Samples/HCGOrbit.hcganim` | It can be rebuilt byte-for-byte with `hcganim`. |
| Video pack “HCG Orbital Command” | `Samples/OrbitalCommand.hcgpack` | **A generated STAND-IN 4K clip.** |
| Embed demo host app | `Samples/EmbedDemo` | Starts a package from a button. |
| Executable Maker demo | `Samples/MakerDemo` | — |
| Catalogs | `catalog/`, `Samples/catalog.local.json` | — |
| JSON Schemas | `schema/` | — |
| CI evidence and screenshots | `docs/evidence/` | — |

Some kinds of asset do not exist yet. There are no rigs, skeletal animation, separate texture libraries or saved Studio projects beyond the sample. The scene model covers primitives, cameras, lights, image/video planes, clips and transform keyframes.

**One asset must be transferred separately: the real 4K “HCG Orbital Command” master clip.** It was never given to any session. When the founder supplies it, rebuild the sample with:

```bash
scripts/make-sample-pack.sh --clip /path/to/HCG-Orbital-Command-4K.mp4
```

## 6. Status and known limitations (established project)

**Verified** on macOS CI (`docs/VERIFICATION-ANIMATION.md`):

- 60 portable tests, plus the macOS kit tests.
- The Studio self-test: create, animate, preview, video on a plane, save, reopen, compatibility, export, and re-export with a version bump.
- The Center self-test on the package Studio exported: preview, desktop, lock suspension, Reduce Motion, one display, Stop, video wallpaper and the capability report.
- Screenshots taken from outside the app showing the desktop restored after quit.
- The embed demo, including a real button click.
- The HCG Server transfer client, end to end against a real agent (HCG-Server `d36efba`, on Linux).

**Not verified yet.** These need the physical Mac:

- Using Studio by hand: viewport clicks, dragging the playhead, inspector fields, and the export and HCG Server sheets.
- Several displays and hot-plug; real sleep, wake and lock; Low Power Mode; ProMotion; macOS 27.
- The Studio HCG Server panel against an agent running on the Mac.
- The iOS player adapter on a simulator or a device.

**Known limitations:**

- SceneKit is soft-deprecated.
- Studio has **no undo/redo** and no on-canvas move/rotate handles.
- The HCG Server panel uses the agent's full admin token (local Mac only). Folder-scoped tokens are a proposal.
- There is no render-job API.
- macOS has no public Lock Screen drawing API, and none is claimed. The screen-saver module is on the 0.2.0 branch, not on the Studio branch.
- No Developer ID signing, notarisation or release.

## 7. Work in the duplicate that may be worth porting (only with the founder's approval)

The established Studio does not yet have the following. The duplicate implements and tests them on Linux; the paths below are in `F1r3srp3nt/Animation-Studio`.

| Feature | Where in the duplicate |
| --- | --- |
| Snapshot undo/redo with coalescing, and dirty state compared with the saved document | `Sources/HCGAnimationCore/Editing/EditorSession.swift` |
| Automatic keyframing rule (Auto Key) | `EditorSession.swift`, `setTransform` |
| `project.backup.json` and automatic recovery from a damaged main file | `Sources/HCGAnimationCore/Storage/ProjectStore.swift` |
| Failed-save fault injection tests | `Tests/HCGAnimationCoreTests/EditorAndStoreTests.swift` |
| Timeline keyframe drag, per-key easing menu, frame snapping | `Sources/AnimationStudio/TimelineView.swift` (not compiled) |

Port ideas and tests into the established modules (`HCGStudioCore`, `Apps/AnimationStudio`). Do not copy the duplicate's types or formats wholesale.

## 8. Decisions, approvals and constraints

These decisions are accepted and in force:

- **Names and identifiers:**
  - The product names are exactly “Animation Studio ⭐” and “Animation Center - macOS”.
  - The executables have ASCII names.
  - Animation Center keeps its existing bundle ID and data folder.
- **Stack:** Swift and SwiftUI/AppKit on macOS 14+. SceneKit stays behind a single adapter.
- **Architecture:**
  - One shared format (package v1) and one embeddable player (HCGAnimationPlayer).
  - The engine is separate from every UI.
  - Packages are declarative only and never execute anything.
- **Offline first.** HCG Connect and the central ERP own identity, roles, licensing and App Access; there is no separate account system. No endpoints are invented, and no fake connected states are shown.
- **The iOS Animation Center project is not modified.**

**Approvals:** none have been given. No PR, merge, release, notarisation, HCG Store upload, installation into `/Applications`, HCG Launcher registration, or change to central security settings is approved.

**Constraint for the handoff itself:** keep installed applications and HCG Launcher registrations unchanged.

## 9. HCG integration contracts and shared references

- **HCG Server** (`F1r3srp3nt/HCG-Server`; the version inspected was `d36efba`; `main` has since moved to `e2775d6`, according to the HCG Server session):
  - `GET /healthz` on loopback `127.0.0.1:7600`.
  - The v1 file contract: chunked upload with `X-HCG-Chunk-SHA256`, commit with the whole-file SHA-256, and verified download.
  - Folders approved by the owner, resolved by `logicalName`.
  - Device Link (`hcg.devicelink/1`) admits only Sentinel, Terminal and Nexus, and has no file access.
  - There is no render-job contract.
  - The handoff of needs is in the established repository at `docs/HCG-SERVER-INTEGRATION.md`: scoped storage tokens, Device Link file permissions, OAuth clients and ERP App Access keys for both apps, and a proposed render-job contract.
- **HCG Connect:** an adapter boundary only. No issuer, client ID or App Access keys have been issued for either animation product.
- **HCG Executable Maker:** the `hcg-app-packaging/1` contract (`Samples/MakerDemo/AppPackaging.json`, `docs/MAKER-INTEGRATION.md`).
- **Shared code from iOS:** `HCGBackgroundCore.c`, vendored with checksums that `scripts/check-vendored.sh` enforces.

## 10. Next concrete task

**Native qualification of Animation Studio ⭐ at `34979c1` on the physical Mac.** This step reads and builds only; it pushes nothing.

1. Set up the workspace (§3) and run the portable tests (§4).
2. Run `scripts/build-mac-apps.sh all`, then the Studio self-test in an isolated `ANIMATION_STUDIO_HOME`.
3. By hand, in Studio:
   1. Make a new project.
   2. Add a box, a sphere and a plane.
   3. Select each one by clicking in the viewport.
   4. Edit transforms in the inspector.
   5. Add keyframes and drag the playhead.
   6. Play, pause and loop.
   7. Save, quit and reopen.
   8. Export a package.
   9. Open that package in Animation Center - macOS and in HCG Embed Demo.
   10. Click the demo's play button.
4. Write the results to a verification note on the Mac. Report to the founder what passed and what failed, with screenshots.

After that, the founder decides three things. Each needs approval before any push:

- Port undo/redo and backup recovery (§7).
- Reconcile the Studio branch with Animation Center 0.2.0, together with the “HCG Animation Center macOS app” session.
- Decide what happens to the duplicate repository.

## 11. Ownership protocol

1. Once the local session confirms it has this document, a working checkout at the expected commit, and the build tools, **it becomes the only implementation owner** of Animation Studio ⭐.
2. From then on, the cloud session “Animation Studio ⭐ first working version” makes no further edits. It does not push to either repository.
3. `claude/hcg-animation-center-macos-j103uc` stays owned by the “HCG Animation Center macOS app” session until the founder reassigns it. Do not push to it in parallel.
4. Do not change installed apps or HCG Launcher registrations.

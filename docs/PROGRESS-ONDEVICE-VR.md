# On-device PCVR Progress Log

Last updated: 2026-12-11
Working branch: `work/ondevice-openxr-foundation`
Target: iPhone standalone execution of Windows/OpenXR VR software. PC streaming is out of the critical path.

## Current milestone

**Milestone 1 — Make the existing OpenXR shim compile cleanly and define a valid session lifecycle.**

Status: Milestone 1 compile gate passed. The OpenXR shim compiled successfully as a Windows x86-64 DLL, and CI retained the artifact. Strategy updated: reuse the already-working Madeira Windows execution host; FEX/Wine/DXMT are not to be rebuilt from scratch. Current critical path is host integration, Wine-native OpenXR calls, and DXMT-to-Metal frame presentation.

## Baseline audit

### Reuse candidates already present
- `xrcore/`: Swift XRCore and C ABI; includes head pose, projection, hand-derived controller state, scene primitives, and diagnostics.
- `windows/host-bridge/ios_bridge.h`: C vtable contract for head/controller poses, swapchain allocation/acquire/release, frame submission, exit request, and eye render size.
- `windows/openxr-shim/openxr_loader.c`: OpenXR entry points for instance/system/session, spaces, actions, frame loop, event polling, and a preliminary swapchain path.
- `windows/openxr-shim/build.sh` and `.github/workflows/windows-layer.yml`: shim build path using llvm-mingw.
- `windows/vendor/` submodule declarations: FEX iOS fork, Wine Madeira fork, DXMT iOS fork, and Khronos OpenXR-SDK.
- `docs/ONDEVICE-STEAM.md`: intended FEX + Wine + DXMT + OpenXR architecture.

### Confirmed blockers / inconsistencies
1. `openxr_loader.c` references `SESSION_IDLE_PENDING` and `SESSION_VISIBLE` in `to_xr_state()`, but neither value exists in `ShimSessionState`. This is a compile blocker.
2. The state machine skips the OpenXR VISIBLE state; `xrEndSession` moves directly to EXIT_PENDING rather than STOPPING.
3. Swapchain image enumeration returns placeholder D3D11 texture pointers. This is not a usable DXMT-to-Metal interop implementation.
4. The shim's host bridge is only a header contract in the inspected paths. The declared host callbacks need a real exported implementation in the iOS app.
5. `windows/build-layer.sh layer` currently prints instructions/placeholders for FEX, Wine, and DXMT rather than building those components.
6. `project.yml` does not include a Windows host implementation target/source path, and the previously documented `app/WindowsHost.swift` path was not found.
7. `xrcore/XRCAPI.swift` currently ignores `predicted_time_s` for head pose and ignores the requested space in `xrc_get_space_from_head`; this is a later timing/space correctness task.

## Work log

### 2026-12-11 — Initial audit
- Created isolated working branch `work/ondevice-openxr-foundation` from `main`.
- Read: `README.md`, `project.yml`, `windows/openxr-shim/openxr_loader.c`, `windows/openxr-shim/build.sh`, `windows/host-bridge/ios_bridge.h`, `windows/build-layer.sh`, `.github/workflows/windows-layer.yml`, `.gitmodules`, `docs/ONDEVICE-STEAM.md`, `docs/SIDELOADING.md`, `docs/BUILDING.md`, `docs/LIMITATIONS.md`, `xrcore/XRCAPI.swift`, and `xrcore/include/xrc.h`.
- Fixed the shim's invalid internal state references and non-standard EXIT_PENDING mapping; added VISIBLE, STOPPING, and EXITING states with ordered event progression.
- Made STOPPING event emission one-shot and required xrEndSession to follow STOPPING.
- Added `.github/workflows/openxr-shim-check.yml` to cross-compile the shim with MinGW-w64 on pushes to this work branch and relevant pull requests.
- The first focused CI run failed before invoking the compiler because `windows/openxr-shim/build.sh` lacks executable permission. Both the workflow and `windows/build-layer.sh` now invoke it through `bash`.
- The next CI run reached the compiler and found two concrete source issues: D3D11 platform types were used before including their headers, and the host bridge include path pointed one directory too high.
- Fixed include order to load Windows/D3D11/DXGI headers before `openxr_platform.h`, and corrected the bridge path to `../host-bridge/ios_bridge.h`.
- The next compiler pass exposed: an invalid graphics-property field, a macro that could not accept comma-containing blocks, an incorrect action-set count field, and a non-existent action-handle error constant.
- Updated the graphics properties to max image width/height, made host-call macros variadic, removed the bogus no-op binding-count loop, and replaced the invalid action-handle error with `XR_ERROR_HANDLE_INVALID`.
- A later compiler pass found one remaining occurrence of the invalid error constant and a bare return inside `xrEndFrame`; both were corrected.
- CI run `48704510604` completed successfully: the shim compile step and DLL output verification both passed.
- CI run `48704621484` completed successfully and uploaded artifact `iios-openxr-shim-ed95ba3c1748fee0295a8829ac6f707016e8e822` (37,410 bytes; expires 2027-01-10).
- Corrected normal session shutdown: after STOPPING and xrEndSession, the shim emits EXITING rather than incorrectly transitioning to LOSS_PENDING.
- CI run `48704863297` passed with the EXITING correction and uploaded artifact `iios-openxr-shim-a8f84afb6bc549291239ae82884d7e235d10d1f6` (37,399 bytes; expires 2027-01-10).
- Confirmed `steam/madeira` is already a submodule pinned at `fbad430410b4075192166172447c859714726de9`. Its FEX/Wine/DXMT gitlinks exactly match the separate `windows/vendor/{FEX,wine,dxmt}` pins, so the existing Madeira build recipes can be reused without changing those dependency revisions.
- Madeira's `docs/BUILDING.md` records substantial build inputs outside the repository (llvm-mingw toolchain, iOS LLVM host/target builds, and optional licensed/third-party inputs). The recipes are available in the submodule, but `windows/build-layer.sh layer` does not invoke them yet.
- The host implementation is `xrcore/WindowsHost.swift` (not `app/WindowsHost.swift`). It is a real Swift shell, but `exportVTable()` is empty, `ios_host_get_vtable()` returns nil, and game launch is still an `IOS_LAYER_TODO`. The C bridge header exists; its callbacks are not wired to XRCore yet.
- Restricted the full Xcode IPA workflow to pushes on `main` (relevant source paths) or manual dispatch. Previously it ran on every branch commit and would waste time on each incremental change.
- No successful C compilation or iPhone device test has been confirmed yet.

## 2026-12-11 strategy correction
- User correctly noted that FEX/Wine are mature existing projects. Audit confirmed the pinned `steam/madeira` submodule contains an existing iOS Windows-game runtime and build recipes; Madeira 0.2.0 also has a published 186 MB iOS IPA and local Windows-game execution. Verified the submodule SHA `fbad430410b4075192166172447c859714726de9` exactly matches Madeira upstream `main` HEAD on 2026-12-11 and is newer than the v0.2.0 release tag.
- Production launch path is Madeira's `WineProcessBridge.m` calling `__wine_main(argc, argv)` through `wine_process_start(prefix_path)`. Do not confuse it with `FEXBridge.mm`, which includes a minimal FEXCore/ELF smoke-test harness.
- The previous estimate of 1–3 months for FEX/Wine startup was too pessimistic. Revised estimates: existing Windows app launch hours–days if toolchain/artifacts are accessible; OpenXR lifecycle + pose smoke test several days–2 weeks; first real stereo frame 2–6 weeks; first playable Windows VR title roughly 1–3 months or more. These are estimates, not guarantees.
- New plan: use Madeira as the execution host and integrate iios XRCore/OpenXR into that host, instead of recreating its launch/runtime pipeline in the minimal iios XcodeGen target.
- Detailed plan: [FAST-PATH-MADEIRA.md](FAST-PATH-MADEIRA.md).

## Current review
- Draft PR: https://github.com/yanyantukebo1224/iiosNEOALPHA/pull/1
- Integration design: [ONDEVICE-OPENXR-INTEGRATION.md](ONDEVICE-OPENXR-INTEGRATION.md). This records the confirmed GetProcAddress/native-Mach-O mismatch and the proposed Wine Unix-call bridge direction.

## Next actions
1. Audit the exact pinned Madeira Xcode target and process launch pipeline; identify the smallest safe integration point for XRCore.
2. Replace iios' placeholder layer build/status detection with real Madeira build outputs and caching.
3. Implement the OpenXR-to-native XRCore bridge using Wine's builtin/Unix-call mechanism, not guest PE GetProcAddress.
4. Validate OpenXR instance/system/session and pose query before implementing real DXMT-to-Metal swapchain sharing.

## Definition of done for the first usable milestone
- The shim builds as a Windows x86-64 DLL in CI.
- Khronos OpenXR loader/runtime negotiation succeeds.
- Session state events follow valid OpenXR progression.
- `xrLocateViews` returns distinct left/right eye poses and valid FOV.
- Swapchain images are real renderable textures, not placeholder pointers.
- A minimal OpenXR test app reaches frame submission on iPhone hardware.


## 2026-12-11 — iios Link dual-device transport bootstrap
- User confirmed Madeira has already been tried and chose an original iPhone↔iPad communication path with automatic nearby-device discovery.
- Added `link/LinkDiscovery.swift`: Bonjour service discovery using `_iios-link._tcp`, HMD/compute role labels, HMD-only deterministic connection initiation, TCP connection establishment, and protocol-v1 newline-delimited hello validation.
- Added `link` to the XcodeGen source list and declared `NSLocalNetworkUsageDescription` plus `NSBonjourServices` in `project.yml`.
- Wired discovery into `ContentView`: iPhone selects the HMD role, iPad selects compute, both start browsing/advertising on app appearance, and the home screen displays connection status.
- Added `docs/LINK-TRANSPORT.md` defining the split traffic design: TCP control, UDP tracking, separate low-latency video transport, and dedicated audio.
- Added `.github/workflows/ios-compile-check.yml` for focused unsigned iOS compilation on PRs, and included `link/**` in the main IPA workflow path filter.
- Important limitations: discovery class is not yet connected to the UI; no signed build or device-to-device test has run; initial hello is not encrypted/authenticated and must not carry secrets or privileged commands. Secure identity/trust and transport encryption are required before general use.
- Next: validate XcodeGen/Swift compilation, then install on iPhone 16e and iPad Air M2 to verify Bonjour discovery and hello handshake before implementing tracking/video. Add reconnect/backoff and authenticated encryption before sending privileged commands.

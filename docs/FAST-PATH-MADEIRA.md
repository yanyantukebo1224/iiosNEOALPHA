# Fast path: reuse Madeira as the Windows execution host

Updated: 2026-12-11

## Decision

Do not rebuild FEX, Wine, or DXMT from scratch and do not treat their maturity as the main schedule risk. Use the already-pinned `steam/madeira` source as the execution host and integrate iios XRCore/OpenXR into that working runtime.

Madeira 0.2.0 has a published iOS IPA and already runs Windows PC games locally on iPhone. Its release notes describe x86-64 to ARM64 translation, Wine ARM64EC, DXMT for Direct3D 11, and native D3D12. The IPA is 186 MB and requires iOS 26 or later. The iios submodule pin `fbad430410b4075192166172447c859714726de9` is also the current Madeira `main` HEAD (2026-12-11 check), and is newer than the v0.2.0 release tag. This is a concrete, current runtime dependency, not a speculative dependency.

## Correct code-path distinction

- `steam/madeira/app/Madeira/WineProcessBridge.m` is the production Wine bootstrap path. It calls `__wine_main(argc, argv)`, and `wine_process_start(prefix_path)` is its native entry point.
- Madeira's `docs/BUILDING.md` contains the actual iOS build recipes for FEXCore, Wine's Unix and PE sides, DXMT, and the Xcode app. Several native/PE stages are marked verified on its development machine; a clean checkout still needs external toolchains and generated inputs.
- `FEXBridge.mm` contains a custom FEXCore/JIT initialization and ELF smoke-test harness. Its own comments describe a minimal Linux syscall handler for trivial x86 code. Do not mistake that test harness for the complete Windows-game launch path or duplicate it blindly.
- iios currently has a placeholder `WindowsHost.swift` and a placeholder `windows/build-layer.sh layer`; those are the integration gaps to remove.
- iios' existing `XRCore.swift`, `Compositor.swift`, and C ABI can be retained as the VR runtime. The work is to connect them to the already-running Wine game process and present actual game frames.

## Fastest integration strategy

1. Treat the pinned Madeira app/runtime as the base host rather than transplanting all of Wine/FEX into the current minimal iios XcodeGen target.
2. Add iios XRCore/ARKit/Vision/Metal sources and required assets to a dedicated VR target or a controlled Madeira app fork. Keep the game launch, prefix, JIT, memory, Wine, and graphics boot path intact.
3. Register the OpenXR runtime inside the Wine prefix and expose the native XR host through a Wine builtin/Unix-call bridge. Do not use Win32 GetProcAddress on the guest PE main module to discover native Mach-O symbols.
4. Start with a non-rendering OpenXR lifecycle smoke test (instance/system/session and pose query). This validates the game-to-runtime call path without pretending the swapchain works.
5. Connect DXMT's D3D11 image path to Metal compositor textures. Only after real swapchain frames arrive should a graphics title be attempted.
6. Cache and retain outputs by pinned Madeira commit + toolchain + script hash. Reuse existing CI artifacts where available; avoid rebuilding LLVM/FEX/Wine/DXMT on every source edit.

## Revised schedule (engineering estimate, not a promise)

- Reuse/build the existing Madeira runtime and launch a simple Windows executable: hours to a few days if the existing toolchain/artifacts are accessible; longer if CI must recreate missing toolchains.
- First OpenXR instance/system/session and pose-query smoke test: several days to roughly 2 weeks, depending on the Wine builtin bridge.
- First real stereo OpenXR frame on iPhone: roughly 2–6 weeks; DXMT/Metal synchronization is the main unknown.
- First playable Windows VR title: roughly 1–3 months or more, depending on the title's OpenXR, graphics API, DRM, and controller requirements.

The critical path is now host integration and VR presentation, not implementing FEX/Wine themselves. These estimates must be revised after the first successful launch and device logs.

## Immediate next actions

- Audit Madeira's Xcode target, build scripts, launch path, and artifact outputs at the exact pinned commit.
- Decide whether the iios VR target should be added to the Madeira Xcode project or whether a reproducible controlled fork is cleaner. Prefer the option that preserves Madeira's existing launch pipeline with the least code duplication.
- Replace iios' placeholder layer build and status detection with actual pinned Madeira build outputs.
- Implement the Wine-native OpenXR host bridge, then validate with a minimal OpenXR app.

# On-device OpenXR integration plan

Updated: 2026-12-11
Scope: Windows x64 OpenXR applications running locally on iPhone. PC streaming is not part of this critical path.

## Existing pieces to reuse

- `xrcore/XRCore.swift`: ARKit session, head pose history/prediction, controller snapshots, and render loop.
- `xrcore/Compositor.swift`: existing Metal stereo render targets and final distortion/timewarp pass.
- `xrcore/WindowsHost.swift`: app-side host shell and layer detection, but launch and host export are still placeholders.
- `windows/openxr-shim/openxr_loader.c`: compiles as a Windows x64 DLL; basic OpenXR instance/system/session/action/frame entry points exist.
- `windows/host-bridge/ios_bridge.h`: proposed C ABI for poses, controllers, swapchain allocation, frame submission, and exit.
- `steam/madeira`: already pinned submodule containing the FEX/Wine/DXMT iOS build recipes and native bridge examples.
- `windows/vendor/{FEX,wine,dxmt}`: pins exactly match the FEX/Wine/DXMT gitlinks in the pinned Madeira submodule. Do not bump these independently.

## Verified build result

The OpenXR shim cross-compiles to a Windows x86-64 DLL using MinGW-w64. The focused CI job verifies the DLL exists and uploads it as a 30-day artifact. This verifies compilation only, not OpenXR loader negotiation or runtime operation on iPhone.

## Critical integration gap: host callback discovery

The current shim's `load_host_vtable()` calls:

```c
HMODULE exe = GetModuleHandleW(NULL);
GetProcAddress(exe, "ios_host_get_vtable");
```

In the Madeira model, the Windows game executable is the guest PE main module. The iOS app's Swift/C symbols are in the native Mach-O process image, not in that guest PE export table. Therefore this lookup cannot be relied on to discover the native app's `ios_host_get_vtable` symbol.

**Do not simply fill in the Swift vtable and assume this lookup will work.** The transport between the guest OpenXR DLL and native iOS host must be implemented first.

### Preferred bridge direction to investigate

Use the Wine native Unix-call bridge already used by Madeira rather than resolving an iOS symbol with Win32 `GetProcAddress`:

1. Add an iOS XR host service on the native side, backed by `XRCore.shared`.
2. Expose a small, versioned POD request/response interface through a Wine builtin DLL / Unix-call entry.
3. Have the OpenXR shim call that guest-visible builtin interface for head pose, controller state, frame timing, exit requests, and swapchain operations.
4. Keep native-only objects (ARKit, `MTLTexture`, `MTLCommandBuffer`) on the iOS side. Pass opaque handles or shared IOSurface-backed resources across the bridge; do not pass Swift object references into x86-64 guest code.
5. Add explicit ABI/version checks and fail cleanly when the host service or graphics interop is unavailable.

The precise Unix-call registration point and calling convention must be confirmed against the pinned Madeira/Wine source before implementation.

## Critical graphics gap

The shim currently contains placeholder swapchain image handles and TODOs for D3D11/DXMT interop. The iOS compositor owns Metal render targets, but no verified path currently connects DXMT's D3D11 swapchain textures to those targets.

Required work:
- Choose a resource-sharing representation supported by the pinned DXMT fork and iOS Metal.
- Implement create/acquire/wait/release and frame-submit semantics, including synchronization.
- Preserve left/right eye separation and per-eye pose/FOV.
- Reject unsupported graphics bindings rather than returning fake swapchain success.
- Verify a minimal OpenXR app submits real frames before trying a full Windows game.

## FEX/Wine/DXMT build reuse

The existing `windows/build-layer.sh layer` is still a placeholder and does not invoke the Madeira build chain. The recipes are present in `steam/madeira`, but a reproducible build requires additional toolchains and staged outputs documented in `steam/madeira/docs/BUILDING.md`.

Next implementation should:
- Reuse the existing pinned submodules (no duplicate revision changes).
- Add a preflight that checks required toolchains and cached outputs.
- Build only the minimum FEX/Wine/DXMT components for a first x64 OpenXR smoke test.
- Upload/cache outputs by source commit and build-script hash so later runs do not rebuild everything.

## Next milestone

**Milestone 2 — Native host bridge design and first runtime boot**

Definition of done:
- The guest shim reaches the native XR host through a real Wine/FEX bridge.
- Head pose and controller state can be queried without fake data.
- A minimal OpenXR test app can create an instance/system/session on iPhone.
- Swapchain graphics remain explicitly unsupported until real DXMT-to-Metal sharing is ready.

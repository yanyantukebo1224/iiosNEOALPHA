# iios Link — Two-device VR transport

Status: initial Bonjour/TCP discovery bootstrap added; not yet wired into the app UI and not yet device-tested.

## Goal

Run the Windows/OpenXR game on the iPad (Madeira host) while the iPhone acts as the HMD:
- iPhone: ARKit head tracking, Vision hand tracking, final stereo display and decode.
- iPad: Madeira/FEX/Wine/DXMT game execution, OpenXR host and stereo encode.
- Neither device requires a manually entered IP address. Nearby compatible peers are discovered automatically.

This is a second execution mode, not a replacement for the iPhone standalone mode.

## Discovery and pairing

- Bonjour service: `_iios-link._tcp`.
- Instance names encode role and a short random peer ID: `iios-hmd-<id>` and `iios-compute-<id>`.
- HMD is the deterministic connection initiator; compute host advertises and accepts. This avoids simultaneous cross-connect races.
- TCP control channel begins with a newline-delimited JSON hello containing protocol version, role, ephemeral peer ID and device name.
- Reject a peer with the wrong protocol version, same role, or same peer ID.
- iOS local-network usage text and Bonjour service declaration are registered in `project.yml`.

The initial bootstrap currently reports a successful protocol handshake only. It is not yet a secure authenticated pairing system. Do not send credentials, private data, or privileged game-control commands over it. Before general use, add authenticated encryption and explicit trust policy (e.g. short one-time confirmation code on first pairing, then a stored device identity). Bonjour discovery itself is not authentication.

## Separate traffic classes

| Channel | Transport | Data |
|---|---|---|
| Discovery | Bonjour | Service and role announcement |
| Control | TCP initially | Session negotiation, capabilities, start/stop, health |
| Tracking | UDP | Timestamped head pose, hands, fingers, controller state |
| Video | UDP packetization or a separately evaluated low-latency transport | Encoded stereo frames, frame IDs, timestamps |
| Audio | Dedicated stream | Game audio and optional microphone |

Do not multiplex high-rate tracking behind large video payloads on the same ordered TCP stream. A lost or delayed video segment must not block fresh head-pose updates.

## Wire protocol principles

- Every message carries protocol major/minor version and session ID.
- All pose packets carry monotonic timestamps and sequence numbers.
- Coordinates, units, quaternion order and reference-space origin are explicitly versioned.
- Video packets carry frame ID, eye index, fragment index/count, codec, dimensions and presentation timestamp.
- Reject malformed lengths, stale sequence numbers, unsupported codecs and out-of-range payloads.
- Keep ARKit, Vision, Metal textures and command buffers native to the iPhone. Only POD data and encoded media cross the link.
- Negotiate bitrate, resolution and frame rate from measured link quality rather than assuming Wi-Fi performance.

## Implementation milestones

1. Bonjour discovery + role-aware TCP hello (current code).
2. Small in-app connection state UI and reconnect/timeout handling.
3. Authenticated encrypted session establishment.
4. Tracking UDP channel; verify pose freshness and jitter on real devices.
5. iPad OpenXR host adapter consuming remote HMD/controller state.
6. iPad stereo encoder + iPhone VideoToolbox decoder and Metal presentation.
7. Audio and adaptive bitrate.
8. End-to-end Windows VR title test.

## Current code

- `link/LinkDiscovery.swift`: Bonjour listener/browser, deterministic HMD-initiated connection and protocol-v1 hello.
- `project.yml`: adds the `link` source directory and iOS local-network/Bonjour declarations.

The discovery class is not instantiated by the SwiftUI shell yet. No claim is made that the devices currently discover or connect until a signed build is installed and tested on both devices.

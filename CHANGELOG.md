# Changelog

## v1.0.0 — Initial Public Release

### Core Simulation & Rendering
- Direct3D 11 + DXGI + `d3dcompiler_47.dll` integration directly from AutoHotkey v2 x64 (`D3D11Core.ahk`), with `.cso` bytecode caching in `cache/`.
- `Sim.hlsl` GPU compute pipeline (`25k`–`200k` particles): multi-layer planet generator (`CSInitPlanet`), 262,144-bucket spatial hash grid (`CSClearGrid` + `CSBuildGrid`), and `120 Hz` fixed-timestep physics (`CSPhysics`) with 3×3×3 neighbor collision traversal (up to 16 candidates/bucket) and optional Paczyński–Wiita potential.
- `Render.hlsl` pipeline: Schwarzschild geodesic black-hole raymarching, heuristic Kerr spin twist, accretion disk with Doppler/gravitational shift, starfield/background star lensing, polar jets, `66%–96%` analytic-to-particle surface crossfade, quarter-res bloom, and ACES tone mapping.

### Persistence & Reliability
- Atomic scene + GPU particle snapshots (`SaveScene` / `LoadScene`) using `"BHSP"` v2 binary headers, `ntdll\RtlComputeCrc32` verification, unique `<base>.<snapshotId>.particles.bin` files linked via `"snapshotFile"`, and full parse-before-mutate validation.
- Periodic in-memory checkpoints (`_SaveCheckpoint`) and bounded `DEVICE_REMOVED` / `DEVICE_RESET` / `Present` recovery (`<= 3` attempts per 15 s) with null-`dx` safe telemetry (`_UpdateTelemetry`).
- Accidental `F3` particle-reset confirmation (`3.5 s` window when >50 particles are broken) and CLI scene loading (`BlackHole.ahk <scene.json>`).

### Verification & Release Packaging
- `VerifyTZ.ahk`: `18/18` automated checks covering DLL audit, shader failure diagnostics, orbital/tidal conservation, spatial collisions, D3D11 fault injection, multi-process E2E save/load parity, corrupt/malformed JSON/binary guards, cold no-`cache/` launch, presets/controls, and dual-GPU validation (`NVIDIA GeForce RTX 4060 Laptop GPU` + `Intel(R) UHD Graphics`).
- `Soak60m.ahk`: long-duration 100k-particle soak runner updated for x64 `PROCESS_MEMORY_COUNTERS_EX` (`PrivateUsage` at offset `72`, `PeakPagefileUsage` at offset `64`, and measured wall-clock elapsed duration).
- Added MIT `LICENSE`, updated `THIRD_PARTY_NOTICES.md`, `.gitignore`, `scenes/*.json` presets, and animated demo `media/blackhole_promo.gif`.

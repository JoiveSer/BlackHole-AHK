# BLACK HOLE.ahk

An interactive 3D black hole and planetary tidal-disruption sandbox written in AutoHotkey v2 (x64) driving Direct3D 11 and HLSL Shader Model 5.0 directly through Windows system DLLs.

![Tidal disruption demo](media/blackhole_promo.gif)

## Why AutoHotkey?

AutoHotkey v2 has no built-in 3D engine, GPU bindings, or linear algebra library. Here, the AutoHotkey host orchestrates the Win32 window, UI controls, input, and fixed-timestep camera/sandbox state while dispatching all particle physics and black-hole raymarching directly to the GPU via `DllCall` and `ComCall` against `d3d11.dll`, `dxgi.dll`, and `d3dcompiler_47.dll`.

## Features

- **GPU Particle Simulation (`25k`–`200k` particles, `F3`):** Multi-layer planet (core, mantle, crust, ocean, atmosphere) with smooth analytic-to-particle crossfade across `66%–96%` intactness and an accidental-reset guard (`F3` requires confirmation within `3.5s` once >50 particles are broken).
- **Fixed-Timestep Accumulator (`120 Hz`):** Physics advances in `1/120 s` substeps (capped at `6` substeps/frame) on both the CPU planet center and `Sim.hlsl` compute kernels, using identical Paczyński–Wiita potential parameters when enabled (`F2`). Below `20 FPS`, simulation time slows gracefully instead of spiraling.
- **Spatial-Hash Debris Collisions:** `CSClearGrid` + `CSBuildGrid` over `262,144` buckets with 3×3×3 neighbor cell traversal (up to 16 candidates per bucket) in `Sim.hlsl`.
- **Raymarched Black Hole Optics (`Render.hlsl`):** Schwarzschild geodesic leapfrog integration, photon ring, swirling accretion disk with Doppler beaming and gravitational redshift, polar jets, starlight lensing (`5 Solar Eclipse Lens`), quarter-res bloom, and ACES tone mapping.
- **Atomic Snapshot Saves & D3D11 Recovery:**
  - Two-phase `.tmp` writes producing `<scene>.json` + unique `<scene>.<snapshotId>.particles.bin` (`"BHSP"` v2 header, 64-bit `snapshotId`, `ntdll\RtlComputeCrc32`), staged parse-before-mutate validation in `LoadScene`, and preserved prior saves on mid-write failure. Legacy presets under `scenes/` without `.particles.bin` load as initial states.
  - Periodic in-memory checkpoints (`_SaveCheckpoint`) and bounded device-loss recovery (`DXGI_ERROR_DEVICE_REMOVED` / `DXGI_ERROR_DEVICE_RESET` / `Present` errors, capped at 3 retries in 15 s before pausing cleanly).

## Requirements

- **Target OS:** Windows 10 / Windows 11 (x64)
- **Runtime:** [AutoHotkey v2.0+](https://www.autohotkey.com/) (`AutoHotkey64.exe`, x64)
- **Graphics:** Direct3D 11 Feature Level `11.0` GPU and standard Windows system libraries (`d3d11.dll`, `dxgi.dll`, `d3dcompiler_47.dll`, `ntdll.dll`, `dwmapi.dll`, `uxtheme.dll`, `gdiplus.dll`)
- **Locally Tested Hardware & OS:**
  - OS: Windows 11 x64 (`10.0.26200`), AutoHotkey `2.0.26`
  - GPUs verified in `VerifyTZ.ahk`: `NVIDIA GeForce RTX 4060 Laptop GPU` (7956 MB VRAM, `FL 0xB000`) and `Intel(R) UHD Graphics` (`FL 0xB000`)
  - *Windows 10 was not tested in this release cycle.*

## Quick Start

1. Install **AutoHotkey v2 (64-bit)**.
2. Clone or download this repository (or the release source archive).
3. Launch [`BlackHole.ahk`](BlackHole.ahk) with `AutoHotkey64.exe`, or pass a preset scene path via CLI:
   ```powershell
   AutoHotkey64.exe BlackHole.ahk scenes\earth_and_hole.json
   ```
4. On the first cold start without `cache/`, HLSL shaders compile to `cache/*.cso` (~2–4 s depending on GPU/CPU). Subsequent launches load the cached bytecode directly.

## Controls

| Action | Input |
|---|---|
| Orbit / Pan camera | `LMB` / `RMB` drag |
| Zoom / Dolly | `Mouse Wheel` |
| Adjust Black Hole mass | `Shift + Mouse Wheel` or slider |
| Sandbox tools (`Black Hole`, `Star`, `Impulse`, `New Planet`) | `B`, `G`, `V`, `N` |
| Pause / Free-fly camera | `Space` / `W A S D Q E` |
| Scenarios `1–5` / Reset | `1` Grazing, `2` Calm Earth, `3` Plunge, `4` Binary BH, `5` Eclipse Lens / `R` |
| Toggle `Cinematic / Paczyński–Wiita` gravity | `F2` |
| Cycle particle count (`25k`–`200k`, resets planet) | `F3` (tap twice within `3.5s` when disrupted) |
| Simulation time scale | `[` / `]` |
| Save screenshot (`screenshots/*.png`) | `P` |
| Toggle sidebar UI | `H` |
| Save / Load scene + GPU snapshot | `Ctrl+S` / `Ctrl+O` |
| Center camera / Quit | `C` / `Esc` |

## How It Works

```text
BlackHole.ahk        Win32 GUI, fixed 120 Hz loop, input, camera, JSON + "BHSP" v2 snapshots
   │
   ▼ ComCall / DllCall (zero third-party DLLs)
D3D11Core.ahk        DXGI swapchain, device/query ring, d3dcompiler_47 shader cache, GDI+ PNG capture
   ├── Sim.hlsl      CSInitPlanet -> CSClearGrid -> CSBuildGrid -> CSPhysics (100k particles)
   ├── Render.hlsl   VSFullscreen + PSBlackHole -> VSParticleRock/Gas -> PSBloom -> PSComposite
   └── Common.hlsli  Shared cbuffer layout, Particle struct, grid hash, CIE blackbody chromaticity
```

Compute particle integration, neighbor spatial hashing, and geodesic raymarching execute entirely on the GPU in HLSL SM 5.0 compute and pixel shaders; the AutoHotkey script strictly manages host state, GPU buffer uploads/dispatch calls, and telemetry.

## Physics and Limitations

`BLACK HOLE.ahk` is an **interactive GPU physics sandbox**, not a scientifically validated N-body or SPH astrophysics solver:

- **Planet Cohesion:** Intact particles are bound to local rest offsets via spring-to-rest forces; full `O(N^2)` mutual particle self-gravity is not simulated.
- **Debris Collisions:** Approximate spatial-hash repulsion and damping (`<= 16` candidates per grid cell, 3×3×3 neighborhood) rather than an exact rigid-body impulse solver.
- **Kerr Spin Visuals:** Heuristic frame-dragging twist added on top of the Schwarzschild geodesic integrator rather than exact numerical Kerr–Newman geodesics.

## Tests

Run the automated verification suite on Windows (requires `AutoHotkey64.exe` and a D3D11 `FL 11.0` GPU):

```powershell
AutoHotkey64.exe VerifyTZ.ahk
```

- **Automated verification ([`VerifyTZ.ahk`](VerifyTZ.ahk)):** `18/18 PASS` — covers DLL/Win32 purity audit, HLSL compile error diagnostics, circular orbit energy/angular-momentum conservation, horizon swallow, escape trajectory, Roche tidal disruption scaling, mass conservation, spatial-hash cross-cell collisions, 120 Hz + `25k–200k` buffer scaling, D3D11 `DEVICE_REMOVED`/`OCCLUDED`/null-DX fault recovery, E2E save/restart parity across Cyrillic/space paths and separate OS processes, corrupt/out-of-range JSON rejection, cold start without `cache/`, all 5 presets + core controls, and multi-GPU execution (`NVIDIA GeForce RTX 4060 Laptop GPU` + `Intel(R) UHD Graphics`).
- **Soak runner ([`Soak60m.ahk`](Soak60m.ahk)):**
  - *Baseline 60-minute pre-release run (prior harness revision on `RTX 4060 Laptop GPU`, `100k` particles):* `3600.0 s`, `1,164,477` frames rendered continuously across `10` disruption rollovers with `0` recovery errors and `WorkingSet` stabilizing at `97.71–97.85 MB` after minute 5. Note on measurement accuracy: that pre-release run labeled x64 `PROCESS_MEMORY_COUNTERS_EX` offset `64` (`PeakPagefileUsage`, flat at `126.39 MB` from minute 6–60) as `Priv` and reported target duration in its summary line.
  - `Soak60m.ahk` in this release has since been corrected to read true `PrivateUsage` (offset `72`) alongside `PeakPagefileUsage` (offset `64`) and actual elapsed wall-clock time (`QueryPerformanceCounter`), verified on a short smoke test; a fresh 60-minute wall-clock run on the updated `Soak60m.ahk` is `NOT RUN`.

## Troubleshooting

- **Slow first launch:** Initial HLSL shader compilation writes `.cso` bytecode into `cache/`. If `cache/` is read-only, shaders still compile in memory and run without caching.
- **Startup failure (`d3d11.dll` / `d3dcompiler_47.dll`):** Ensure you are running **64-bit** AutoHotkey v2 (`AutoHotkey64.exe`) on Windows 10/11 x64 with Direct3D 11 `FL 11.0` drivers. On dual-GPU laptops, preferring the discrete GPU improves high-particle frame rates.
- **`Load Failed` when opening saves:** Keep `<scene>.json` and its matching `<scene>.<snapshotId>.particles.bin` in the same folder; `snapshotId` and `CRC32` must match.

## Credits and License

- Release history: [CHANGELOG.md](CHANGELOG.md)
- Project license: [MIT License](LICENSE)
- Third-party references & license review notes: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)

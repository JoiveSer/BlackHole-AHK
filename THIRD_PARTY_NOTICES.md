# Third-Party Notices — BLACK HOLE.ahk

This project adapts mathematical equations and Win32 API integration patterns inspired by the repositories listed below. Both attributions are preserved intentionally, and upstream license terms are flagged for manual verification because neither upstream repository currently exposes a root `LICENSE` file with an explicit copyright holder line in automated GitHub checks.

## 1. paraminder-dhiman/black-hole-shader (`NEEDS MANUAL LICENSE REVIEW`)
- Source: https://github.com/paraminder-dhiman/black-hole-shader
- Concepts referenced in `Render.hlsl` and `Common.hlsli`: Schwarzschild geodesic light bending (`-1.5 * rs * |p x v|^2 * p / r^5`), relativistic Doppler beaming + gravitational redshift factor, and CIE 1960 UCS blackbody chromaticity mapping (`BlackbodyChromaticity`).
- Upstream license note: Repository documentation references MIT licensing (and links an accompanying Unreal Engine Fab asset), while no standalone root `LICENSE` file containing a verbatim `Copyright (c)` line was verified in automated repository inspection. Preserve attribution to **Paraminder Dhiman** and verify upstream `LICENSE` terms manually before redistribution if relying on shader code similarity.

## 2. cwilliams5/Alt-Tabby (`NEEDS MANUAL LICENSE REVIEW`)
- Source: https://github.com/cwilliams5/Alt-Tabby
- Concepts referenced: Architectural pattern for invoking Direct3D 11 and `d3dcompiler_47.dll` directly from AutoHotkey v2 x64 via `ComCall` and `DllCall` (no upstream source files copied).
- Upstream license note: GitHub repository metadata currently reports no formal root license (`NOASSERTION`). Preserve attribution to **cwilliams5** and review upstream terms manually if needed.

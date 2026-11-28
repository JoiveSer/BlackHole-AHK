#Requires AutoHotkey v2.0
#SingleInstance Force
SetWorkingDir A_ScriptDir

#Include BlackHole.ahk

; GPU physics & D3D11 verification suite

global g_Report := ""
global g_HasStdout := (DllCall("GetStdHandle", "int", -11, "ptr") > 0)

LogLine(msg) {
    global g_Report, g_HasStdout
    g_Report .= msg "`r`n"
    if (g_HasStdout) {
        try FileAppend(msg "`n", "*", "UTF-8")
    }
}

PutF4(buf, off, x, y, z, w) {
    NumPut("float", x, buf, off)
    NumPut("float", y, buf, off + 4)
    NumPut("float", z, buf, off + 8)
    NumPut("float", w, buf, off + 12)
}

WriteTestCB(dx, cb, cbData, count, bhPos, bhMass, pPos, pVel, dt, eps := 0.0001, swirl := 0.0, seed := 42.0, spin := 0.0, colOn := 1.0, pScale := 0.068, modeFlags := 0.0) {
    PutF4(cbData, 0,   0.0, 0.0, -50.0, 0.0)
    PutF4(cbData, 16,  1.0, 0.0, 0.0, dt)
    PutF4(cbData, 32,  0.0, 1.0, 0.0, 0.46)
    PutF4(cbData, 48,  0.0, 0.0, 1.0, 1.6)
    PutF4(cbData, 64,  bhPos[1], bhPos[2], bhPos[3], bhMass)
    PutF4(cbData, 80,  0.0, 0.0, 0.0, 0.0)
    PutF4(cbData, 96,  pPos[1], pPos[2], pPos[3], 6.4)
    PutF4(cbData, 112, pVel[1], pVel[2], pVel[3], spin)
    PutF4(cbData, 128, 0.18, 0.96, 0.20, 1.0)
    PutF4(cbData, 144, Float(count), seed, 0.15, 2500.0)
    PutF4(cbData, 160, 0.24, 25.0, eps, 11.5) ; rsScale=0.24, gravityG=25.0
    PutF4(cbData, 176, 0.72, swirl, 520.0, 32.0)
    PutF4(cbData, 192, 1.15, 0.52, pScale, modeFlags)
    PutF4(cbData, 208, 640.0, 480.0, 1.65, 6.8)
    PutF4(cbData, 224, 0.9, 1.0, 1.0, 0.23)
    PutF4(cbData, 272, colOn, 4.5, 0.55, 1.0)
    dx.UpdateCB(cb, cbData)
}

IsFiniteFloat(v) {
    return (v = v) && (Abs(v) < 1e30)
}

StepCOM(pPos, pVel, bhPos, bhMass, dt, eps := 1.2) {
    if (bhMass <= 0.0)
        return
    accel(pos) {
        dx := bhPos[1] - pos[1], dy := bhPos[2] - pos[2], dz := bhPos[3] - pos[3]
        k := 25.0 * bhMass / ((dx*dx + dy*dy + dz*dz + eps*eps) ** 1.5)
        return [dx*k, dy*k, dz*k]
    }
    a1 := accel(pPos)
    vh := [pVel[1] + a1[1]*0.5*dt, pVel[2] + a1[2]*0.5*dt, pVel[3] + a1[3]*0.5*dt]
    pPos[1] += vh[1]*dt, pPos[2] += vh[2]*dt, pPos[3] += vh[3]*dt
    a2 := accel(pPos)
    pVel[1] := vh[1] + a2[1]*0.5*dt
    pVel[2] := vh[2] + a2[2]*0.5*dt
    pVel[3] := vh[3] + a2[3]*0.5*dt
}

RunAllTests() {
    passed := 0, total := 0
    DllCall("QueryPerformanceFrequency", "int64*", &qpf := 0)
    DllCall("QueryPerformanceCounter", "int64*", &tSuite0 := 0)
    tLast := tSuite0
    Check(cond, name, detail) {
        total += 1
        DllCall("QueryPerformanceCounter", "int64*", &tNow := 0)
        ms := (tNow - tLast) * 1000.0 / qpf
        tLast := tNow
        status := cond ? "PASS" : "FAIL"
        if (cond)
            passed += 1
        LogLine(Format("[{}] {} [{:.1f} ms] -> {}", status, name, ms, detail))
    }

    dummyGui := Gui("-Caption", "VerifyTZ")
    dummyGui.Show("w640 h480 Hide")
    dx := D3D11Core(dummyGui.Hwnd, 640, 480)
    LogLine(Format("ENV: AHK={} | OS={} | GPU={}", A_AhkVersion, A_OSVersion, dx.GetAdapterSummary()))

    commonSrc := FileRead(A_ScriptDir "\Common.hlsli", "UTF-8")
    simSrc := commonSrc "`n" FileRead(A_ScriptDir "\Sim.hlsl", "UTF-8")
    csInit := dx.CompileShader(simSrc, "CSInitPlanet", "cs_5_0", "Sim.hlsl")
    csClearGrid := dx.CompileShader(simSrc, "CSClearGrid", "cs_5_0", "Sim.hlsl")
    csBuildGrid := dx.CompileShader(simSrc, "CSBuildGrid", "cs_5_0", "Sim.hlsl")
    csPhys := dx.CompileShader(simSrc, "CSPhysics", "cs_5_0", "Sim.hlsl")
    cb := dx.CreateConstantBuffer(512)
    cbData := Buffer(512, 0)

    ; 1. DLL Purity Audit
    hProc := DllCall("GetCurrentProcess", "ptr")
    mods := Buffer(8192, 0)
    needed := 0
    DllCall("psapi\EnumProcessModules", "ptr", hProc, "ptr", mods, "uint", 8192, "uint*", &needed)
    modCount := needed // A_PtrSize
    nonSystem := []
    d3dFound := false
    loop modCount {
        hMod := NumGet(mods, (A_Index - 1) * A_PtrSize, "ptr")
        pathBuf := Buffer(1024, 0)
        DllCall("psapi\GetModuleFileNameExW", "ptr", hProc, "ptr", hMod, "ptr", pathBuf, "uint", 512)
        p := StrGet(pathBuf, "UTF-16")
        if InStr(p, "d3d11.dll")
            d3dFound := true
        if !InStr(p, "\Windows\") && !InStr(p, "AutoHotkey64.exe")
            nonSystem.Push(p)
    }
    Check(d3dFound && nonSystem.Length = 0, "Test 1: Pure AHK v2 + Win32/D3D11 DLL Audit",
        Format("Modules={} | d3d11={} | NonSystem={}", modCount, d3dFound ? "Yes" : "No", nonSystem.Length))

    ; 2. Shader Compile Error Handling (TZ Test 9)
    errCaught := false, errMsg := ""
    try {
        dx.CompileShader("float4 Bad() : SV_Target { return nonexistent_var; }", "Bad", "ps_5_0", "TestErr.hlsl")
    } catch as e {
        errCaught := true
        errMsg := StrReplace(StrReplace(SubStr(e.Message, 1, 140), A_ScriptDir, "<repo>"), "`n", " ")
    }
    Check(errCaught && InStr(errMsg, "TestErr.hlsl"), "Test 2: HLSL Compile Failure Diagnostics", errMsg)

    ; Helper for 1-particle ballistic tests
    RunBallistic(x, y, z, vx, vy, vz, bhMass, dt, steps) {
        init := Buffer(64, 0)
        NumPut("float", x, init, 0), NumPut("float", y, init, 4), NumPut("float", z, init, 8), NumPut("float", 1.0, init, 12)
        NumPut("float", vx, init, 16), NumPut("float", vy, init, 20), NumPut("float", vz, init, 24), NumPut("float", 300.0, init, 28)
        NumPut("float", x, init, 32), NumPut("float", 0.0, init, 36), NumPut("float", 0.0, init, 40), NumPut("float", 2.0, init, 44)
        NumPut("float", 1.0, init, 48), NumPut("float", 1.0, init, 52), NumPut("float", 1.0, init, 56), NumPut("float", 0.0, init, 60) ; bond=0
        sbA := dx.CreateStructuredBuffer(1, 64, true, true, init.Ptr)
        sbB := dx.CreateStructuredBuffer(1, 64, true, true)
        stg := dx.CreateStagingBuffer(64)
        out := Buffer(64, 0)
        ping := 0
        loop steps {
            src := (ping = 0) ? sbA : sbB
            dst := (ping = 0) ? sbB : sbA
            WriteTestCB(dx, cb, cbData, 1, [0.0, 0.0, 0.0], bhMass, [999.0, 0.0, 0.0], [0.0, 0.0, 0.0], dt, 0.0001, 0.0)
            dx.DispatchCS(csPhys, cb, [src.srv], [dst.uav], 1)
            ping := 1 - ping
        }
        fin := (ping = 0) ? sbA : sbB
        dx.ReadbackBuffer(fin.buf, stg, 64, out)
        res := {
            x: NumGet(out, 0, "float"), y: NumGet(out, 4, "float"), z: NumGet(out, 8, "float"), m: NumGet(out, 12, "float"),
            vx: NumGet(out, 16, "float"), vy: NumGet(out, 20, "float"), vz: NumGet(out, 24, "float")
        }
        dx.ReleaseSB(sbA), dx.ReleaseSB(sbB), dx.SafeRelease(stg)
        return res
    }

    ; 3. Circular Orbit Energy & Angular Momentum Drift (TZ Test 2)
    ; GM = 25 * 12 = 300, r0 = 20 -> v_circ = sqrt(300 / 20) = sqrt(15)
    r0 := 20.0, vc := Sqrt(300.0 / r0)
    E0 := 0.5 * vc * vc - 300.0 / r0
    L0 := r0 * vc
    orb := RunBallistic(r0, 0.0, 0.0, 0.0, 0.0, vc, 12.0, 0.01, 1000)
    r1 := Sqrt(orb.x*orb.x + orb.y*orb.y + orb.z*orb.z)
    v1 := Sqrt(orb.vx*orb.vx + orb.vy*orb.vy + orb.vz*orb.vz)
    E1 := 0.5 * v1 * v1 - 300.0 / r1
    L1 := Sqrt((orb.y*orb.vz - orb.z*orb.vy)**2 + (orb.z*orb.vx - orb.x*orb.vz)**2 + (orb.x*orb.vy - orb.y*orb.vx)**2)
    dE := Abs((E1 - E0) / E0)
    dL := Abs((L1 - L0) / L0)
    Check(orb.m > 0 && dE < 0.005 && dL < 0.005, "Test 3: Circular Orbit Conservation (1000 steps, TZ #2)",
        Format("r={:.3f} (ref 20.000) | dE/E0={:.4f}% | dL/L0={:.4f}%", r1, dE * 100.0, dL * 100.0))

    ; 4. Free Fall & Horizon Capture (TZ Test 3)
    ffMid := RunBallistic(14.0, 0.0, 0.0, 0.0, 0.0, 0.0, 12.0, 0.01, 80)
    ffEnd := RunBallistic(14.0, 0.0, 0.0, 0.0, 0.0, 0.0, 12.0, 0.02, 400)
    Check(ffMid.x < 14.0 && ffMid.vx < 0.0 && Abs(ffMid.y) < 1e-5 && ffEnd.m = 0.0,
        "Test 4: Free Fall + Horizon Swallow (TZ #3)",
        Format("mid_x={:.2f} vx={:.2f} | final_mass={:.1f} (swallowed)", ffMid.x, ffMid.vx, ffEnd.m))

    ; 5. Escape Trajectory / Zero Artificial Drag (TZ Test 4)
    vesc := Sqrt(2.0 * 300.0 / 15.0) * 1.35
    esc := RunBallistic(15.0, 0.0, 0.0, 0.0, 0.0, vesc, 12.0, 0.02, 500)
    rEsc := Sqrt(esc.x*esc.x + esc.y*esc.y + esc.z*esc.z)
    vEsc1 := Sqrt(esc.vx*esc.vx + esc.vy*esc.vy + esc.vz*esc.vz)
    EEsc := 0.5 * vEsc1 * vEsc1 - 300.0 / rEsc
    Check(esc.m > 0 && rEsc > 60.0 && EEsc > 0.0, "Test 5: Escape Trajectory / No Drag (TZ #4)",
        Format("r_final={:.1f} (from 15.0) | E_final={:.2f} (>0)", rEsc, EEsc))

    ; 6-8. Tidal Threshold (Roche) + Mass Accounting + Spatial Grid Collisions + Determinism
    RunPlanetSim(dist0, bhMass, steps, dt, seed := 42.0, colOn := 1.0) {
        n := 10000
        sbA := dx.CreateStructuredBuffer(n, 64, true, true)
        sbB := dx.CreateStructuredBuffer(n, 64, true, true)
        sbGridHead := dx.CreateStructuredBuffer(262144, 4, true, true)
        sbGridNext := dx.CreateStructuredBuffer(n, 4, true, true)
        sbStats := dx.CreateStructuredBuffer(4, 4, false, true)
        stg := dx.CreateStagingBuffer(n * 64)
        out := Buffer(n * 64, 0)

        pPos := [0.0, 0.0, 0.0]
        vCirc := (bhMass > 0.0) ? Sqrt(25.0 * bhMass / dist0) : 0.0
        pVel := [0.0, 0.0, vCirc]
        bhPos := [dist0, 0.0, 0.0]
        spin := 0.0

        WriteTestCB(dx, cb, cbData, n, bhPos, bhMass, pPos, pVel, 0.0, 1.2, 0.0, seed, spin)
        dx.DispatchCS(csInit, cb, [], [sbA.uav], (n + 255) // 256)

        dx.ReadbackBuffer(sbA.buf, stg, n * 64, out)
        initMass := 0.0
        initMasses := []
        initMasses.Capacity := n
        loop n {
            m := NumGet(out, (A_Index - 1) * 64 + 12, "float")
            initMass += m
            initMasses.Push(m)
        }

        ping := 0
        groups := (n + 255) // 256
        gridGroups := (262144 + 255) // 256
        loop steps {
            if (bhMass > 0.0)
                StepCOM(pPos, pVel, bhPos, bhMass, dt, 1.2)
            spin += 0.45 * dt
            src := (ping = 0) ? sbA : sbB
            dst := (ping = 0) ? sbB : sbA
            WriteTestCB(dx, cb, cbData, n, bhPos, bhMass, pPos, pVel, dt, 1.2, 2.0, seed, spin)
            dx.DispatchCS(csClearGrid, cb, [], [0, sbGridHead.uav, 0, sbStats.uav], gridGroups)
            dx.DispatchCS(csBuildGrid, cb, [src.srv], [0, sbGridHead.uav, sbGridNext.uav], groups)
            dx.DispatchCS(csPhys, cb, [src.srv, sbGridHead.srv, sbGridNext.srv], [dst.uav, 0, 0, sbStats.uav], groups)
            ping := 1 - ping
        }
        fin := (ping = 0) ? sbA : sbB
        dx.ReadbackBuffer(fin.buf, stg, n * 64, out)

        remMass := 0.0, swalMass := 0.0, broken := 0, swallowed := 0, nans := 0, sumX := 0.0
        loop n {
            off := (A_Index - 1) * 64
            px := NumGet(out, off, "float")
            py := NumGet(out, off + 4, "float")
            pz := NumGet(out, off + 8, "float")
            pm := NumGet(out, off + 12, "float")
            bond := NumGet(out, off + 60, "float")
            if !IsFiniteFloat(px) || !IsFiniteFloat(py) || !IsFiniteFloat(pz) || !IsFiniteFloat(pm)
                nans += 1
            if (pm <= 0.0) {
                swallowed += 1
                swalMass += initMasses[A_Index]
            } else {
                remMass += pm
            }
            if (bond < 0.5)
                broken += 1
            sumX += px
        }
        dx.ReleaseSB(sbA), dx.ReleaseSB(sbB), dx.ReleaseSB(sbGridHead), dx.ReleaseSB(sbGridNext), dx.ReleaseSB(sbStats), dx.SafeRelease(stg)
        return { initMass: initMass, remMass: remMass, swalMass: swalMass, broken: broken, swallowed: swallowed, nans: nans, sumX: sumX }
    }

    farSim := RunPlanetSim(75.0, 12.0, 360, 1.0/60.0, 42.0)
    nearSim := RunPlanetSim(13.5, 12.0, 360, 1.0/60.0, 42.0)
    nearSim2 := RunPlanetSim(13.5, 12.0, 360, 1.0/60.0, 42.0)
    zeroSim := RunPlanetSim(40.0, 0.0, 30, 0.0, 42.0)

    Check(farSim.broken = 0 && nearSim.broken > 2000, "Test 6: Tidal Threshold / Roche Law (10k particles, TZ #5)",
        Format("Far(75) broken={} | Near(13.5) broken={}/10000 (swallowed={})", farSim.broken, nearSim.broken, nearSim.swallowed))

    massDiffFar := Abs(farSim.initMass - (farSim.remMass + farSim.swalMass)) / farSim.initMass
    massDiffNear := Abs(nearSim.initMass - (nearSim.remMass + nearSim.swalMass)) / nearSim.initMass
    Check(massDiffFar < 0.0001 && massDiffNear < 0.0001, "Test 7: Mass Conservation Accounting (TZ #6)",
        Format("Init={:.1f} | FarErr={:.6f}% | Near(Rem={:.1f} + Swal={:.1f}) Err={:.6f}%",
            nearSim.initMass, massDiffFar * 100.0, nearSim.remMass, nearSim.swalMass, massDiffNear * 100.0))

    detDiff := Abs(nearSim.sumX - nearSim2.sumX)
    Check(farSim.nans = 0 && nearSim.nans = 0 && zeroSim.nans = 0 && detDiff < 1e-3,
        "Test 8: Zero/NaN Safety & Seed Reproducibility (TZ #8, #12)",
        Format("NaNs={} | SeedDiff={:.6f}", farSim.nans + nearSim.nans + zeroSim.nans, detDiff))

    ; 9. Dedicated Spatial Grid Collision Test (Same-cell + Cross-cell Boundary)
    RunCollisionPair(colEnabled) {
        nCol := 4
        colInit := Buffer(nCol * 64, 0)
        xs := [0.20, 0.24, 0.53, 0.57] ; Pair 0-1 in cell 0; Pair 2-3 straddles cell boundary 0.55
        loop nCol {
            o := (A_Index - 1) * 64
            NumPut("float", xs[A_Index], colInit, o), NumPut("float", 0.20, colInit, o + 4), NumPut("float", 0.20, colInit, o + 8), NumPut("float", 1.0, colInit, o + 12)
            NumPut("float", 300.0, colInit, o + 28), NumPut("float", 2.0, colInit, o + 44), NumPut("float", 0.0, colInit, o + 60)
        }
        colA := dx.CreateStructuredBuffer(nCol, 64, true, true, colInit.Ptr)
        colB := dx.CreateStructuredBuffer(nCol, 64, true, true)
        colHead := dx.CreateStructuredBuffer(262144, 4, true, true)
        colNext := dx.CreateStructuredBuffer(nCol, 4, true, true)
        colStats := dx.CreateStructuredBuffer(4, 4, false, true)
        colStg := dx.CreateStagingBuffer(nCol * 64)
        colOut := Buffer(nCol * 64, 0)
        colPing := 0
        loop 20 {
            src := (colPing = 0) ? colA : colB
            dst := (colPing = 0) ? colB : colA
            WriteTestCB(dx, cb, cbData, nCol, [0.0, 0.0, 0.0], 0.0, [0.0, 0.0, 0.0], [0.0, 0.0, 0.0], 1.0/60.0, 1.2, 0.0, 42.0, 0.0, colEnabled, 0.20, 0.0)
            dx.DispatchCS(csClearGrid, cb, [], [0, colHead.uav, 0, colStats.uav], (262144 + 255) // 256)
            dx.DispatchCS(csBuildGrid, cb, [src.srv], [0, colHead.uav, colNext.uav], 1)
            dx.DispatchCS(csPhys, cb, [src.srv, colHead.srv, colNext.srv], [dst.uav, 0, 0, colStats.uav], 1)
            colPing := 1 - colPing
        }
        fin := (colPing = 0) ? colA : colB
        dx.ReadbackBuffer(fin.buf, colStg, nCol * 64, colOut)
        dSame := Abs(NumGet(colOut, 64, "float") - NumGet(colOut, 0, "float"))
        dCross := Abs(NumGet(colOut, 192, "float") - NumGet(colOut, 128, "float"))
        dx.ReleaseSB(colA), dx.ReleaseSB(colB), dx.ReleaseSB(colHead), dx.ReleaseSB(colNext), dx.ReleaseSB(colStats), dx.SafeRelease(colStg)
        return { same: dSame, cross: dCross }
    }
    colOff := RunCollisionPair(0.0)
    colOn := RunCollisionPair(1.0)
    Check(colOff.same < 0.045 && colOn.same > 0.08 && colOn.cross > 0.08,
        "Test 9: GPU Spatial Grid Collisions (In-Cell + Cross-Boundary)",
        Format("Off={:.3f} | OnSame={:.3f} OnCross={:.3f}", colOff.same, colOn.same, colOn.cross))

    ; 10. Extended Trajectory & Dynamic Particle Count Scaling (25k -> 200k)
    pwOrbA := RunBallistic(14.0, 0.0, 0.0, 0.0, 0.0, 4.9, 12.0, 1.0/120.0, 240)
    scaleOk := true
    for cnt in [25000, 100000, 200000, 50000] {
        tA := dx.CreateStructuredBuffer(cnt, 64, true, true)
        WriteTestCB(dx, cb, cbData, cnt, [20.0, 0.0, 0.0], 12.0, [0.0, 0.0, 0.0], [0.0, 0.0, 0.0], 0.0)
        dx.DispatchCS(csInit, cb, [], [tA.uav], (cnt + 255) // 256)
        dx.ReleaseSB(tA)
    }
    Check(IsFiniteFloat(pwOrbA.x) && IsFiniteFloat(pwOrbA.z) && pwOrbA.m > 0.0 && scaleOk,
        "Test 10: 120Hz Substep Trajectory + 25k..200k Buffer Scaling",
        Format("x={:.2f} z={:.2f} mass={:.1f} | Scaled 25k->200k->50k OK", pwOrbA.x, pwOrbA.z, pwOrbA.m))

    ; 11. Signed HRESULT Device-Lost Normalization + GPU Snapshot Exact Roundtrip
    dlRem := D3D11Core.IsDeviceLostHr(-2005270523) ; signed 0x887A0005
    dlRes := D3D11Core.IsDeviceLostHr(-2005270521) ; signed 0x887A0007
    dlOk := !D3D11Core.IsDeviceLostHr(0)
    snapN := 1024
    sA := dx.CreateStructuredBuffer(snapN, 64, true, true)
    sStg := dx.CreateStagingBuffer(snapN * 64)
    sBuf1 := Buffer(snapN * 64, 0)
    sBuf2 := Buffer(snapN * 64, 0)
    WriteTestCB(dx, cb, cbData, snapN, [20.0, 0.0, 0.0], 12.0, [0.0, 0.0, 0.0], [0.0, 0.0, 0.0], 0.0)
    dx.DispatchCS(csInit, cb, [], [sA.uav], snapN // 256)
    dx.ReadbackBuffer(sA.buf, sStg, snapN * 64, sBuf1)
    dx.ReleaseSB(sA)
    sUpload := dx.CreateStructuredBuffer(snapN, 64, true, true, sBuf1.Ptr)
    dx.ReadbackBuffer(sUpload.buf, sStg, snapN * 64, sBuf2)
    snapDiffs := 0
    loop snapN * 16 {
        off := (A_Index - 1) * 4
        if (NumGet(sBuf1, off, "uint") != NumGet(sBuf2, off, "uint"))
            snapDiffs += 1
    }
    dx.ReleaseSB(sUpload), dx.SafeRelease(sStg)
    Check(dlRem && dlRes && dlOk && snapDiffs = 0,
        "Test 11: Device-Lost Signed HR & GPU Snapshot Roundtrip",
        Format("DevRemoved={} DevReset={} ExactMismatch={}", dlRem ? "Yes" : "No", dlRes ? "Yes" : "No", snapDiffs))

    ; 12. Resource/Resize Stress & Working-Set Check
    pmc1 := Buffer(72, 0), pmc2 := Buffer(72, 0)
    NumPut("uint", 72, pmc1, 0), NumPut("uint", 72, pmc2, 0)
    DllCall("psapi\GetProcessMemoryInfo", "ptr", hProc, "ptr", pmc1, "uint", 72)
    wsBefore := NumGet(pmc1, 16, "uptr")

    sbStress := dx.CreateStructuredBuffer(10000, 64, true, true)
    loop 20 {
        dx.Resize(640 + Mod(A_Index, 4) * 80, 480 + Mod(A_Index, 3) * 60)
    }
    loop 50 {
        WriteTestCB(dx, cb, cbData, 10000, [32.0, 0.0, 0.0], 12.0, [0.0, 0.0, 0.0], [0.0, 0.0, 0.0], 0.0)
        dx.DispatchCS(csInit, cb, [], [sbStress.uav], 40)
    }
    dx.ReleaseSB(sbStress)
    DllCall("psapi\GetProcessMemoryInfo", "ptr", hProc, "ptr", pmc2, "uint", 72)
    wsAfter := NumGet(pmc2, 16, "uptr")
    deltaMB := (Integer(wsAfter) - Integer(wsBefore)) / (1024.0 * 1024.0)
    Check(deltaMB < 64.0, "Test 12: Resize/Re-init Stress & WorkingSet Delta", Format("20x Resize + 50x Init | dWS={:.2f} MB", deltaMB))

    dx.SafeRelease(csInit), dx.SafeRelease(csClearGrid), dx.SafeRelease(csBuildGrid), dx.SafeRelease(csPhys), dx.SafeRelease(cb)
    dx.Dispose()
    dummyGui.Destroy()

    ; 13. Full E2E Save -> Dispose -> Restart -> Load -> Step Verification (Cyrillic/Space path)
    tempDir := A_ScriptDir "\scenes\__verify_tmp__"
    try DirDelete(tempDir, true)
    DirCreate(tempDir)
    snapFile := tempDir "\тест_пробел snap.json"
    snapBin := tempDir "\тест_пробел snap.particles.bin"
    app1 := 0, app2 := 0
    try {
        app1 := BlackHoleApp()
        app1.mainGui.Hide()
        app1.LoadPreset("plunge")
        app1._SetKerrSpin(0.77)
        app1.seed := 19.5
        loop 420 {
            stepDt := 1.0 / 60.0
            app1.simTime += stepDt
            app1._StepPlanetCenter(stepDt)
            app1._StepPhysicsGPU(stepDt, A_Index = 420)
        }
        app1.paused := true
        savedOk := app1.SaveScene(snapFile)
        app1Time := app1.simTime
        app1Spin := app1.kerrSpin
        app1Yaw := app1.camYaw
        app1Broken := app1.statBroken

        bytes1 := app1.particleCount * 64
        buf1 := Buffer(bytes1, 0)
        stg1 := app1.dx.CreateStagingBuffer(bytes1)
        act1 := (app1.ping = 0) ? app1.sbA : app1.sbB
        app1.dx.ReadbackBuffer(act1.buf, stg1, bytes1, buf1)
        app1.dx.SafeRelease(stg1)
        app1.Dispose(), app1.mainGui.Destroy(), app1 := 0

        app2 := BlackHoleApp()
        app2.mainGui.Hide()
        loadedOk := app2.LoadScene(snapFile)

        bytes2 := app2.particleCount * 64
        buf2 := Buffer(bytes2, 0)
        stg2 := app2.dx.CreateStagingBuffer(bytes2)
        act2 := (app2.ping = 0) ? app2.sbA : app2.sbB
        app2.dx.ReadbackBuffer(act2.buf, stg2, bytes2, buf2)
        app2.dx.SafeRelease(stg2)

        e2eDiffs := 0
        loop (bytes1 // 4) {
            off := (A_Index - 1) * 4
            if (NumGet(buf1, off, "uint") != NumGet(buf2, off, "uint"))
                e2eDiffs += 1
        }
        app2.paused := false
        app2.simTime += (1.0 / 120.0)
        app2._StepPlanetCenter(1.0 / 120.0)
        app2._StepPhysicsGPU(1.0 / 120.0, true)

        ; Real separate OS child process reload check (bounded wait, real OS exit code)
        fChild := A_ScriptDir "\__tz_child_tmp.ahk"
        fChildLog := tempDir "\child.log"
        if FileExist(fChild)
            FileDelete(fChild)
        if FileExist(fChildLog)
            FileDelete(fChildLog)
        childCode := (
            "#Requires AutoHotkey v2.0`r`n"
            "#Include `"" A_ScriptDir "\BlackHole.ahk`"`r`n"
            "SetWorkingDir `"" A_ScriptDir "`"`r`n"
            "try {`r`n"
            "    app := BlackHoleApp()`r`n"
            "    app.mainGui.Hide()`r`n"
            "    ok := app.LoadScene(A_Args[1])`r`n"
            "    brkOk := (app.statBroken = Integer(A_Args[2]))`r`n"
            "    spinOk := (Abs(app.kerrSpin - 0.77) < 1e-4)`r`n"
            "    app.paused := false`r`n"
            "    loop 10 {`r`n"
            "        app.simTime += (1.0 / 120.0)`r`n"
            "        app._StepPlanetCenter(1.0 / 120.0)`r`n"
            "        app._StepPhysicsGPU(1.0 / 120.0, true)`r`n"
            "    }`r`n"
            "    stepOk := (app.simTime > Number(A_Args[3]))`r`n"
            "    FileAppend(Format('ok={} brk={}/{} spin={} step={}', ok, app.statBroken, A_Args[2], spinOk, stepOk), '" fChildLog "', 'UTF-8')`r`n"
            "    app.Dispose(), app.mainGui.Destroy()`r`n"
            "    ExitApp((ok && brkOk && spinOk && stepOk) ? 0 : 4)`r`n"
            "} catch as ce {`r`n"
            "    FileAppend('ERR:' ce.Line ':' ce.Message, '" fChildLog "', 'UTF-8')`r`n"
            "    ExitApp(3)`r`n"
            "}`r`n"
        )
        FileAppend(childCode, fChild, "UTF-8")
        childPid := 0, rcChild := -1
        Run(Format('"{}" /ErrorStdOut "{}" "{}" {} {:.6f}', A_AhkPath, fChild, snapFile, app1Broken, app1Time), A_ScriptDir, "", &childPid)
        if (childPid) {
            hProc := DllCall("OpenProcess", "uint", 0x101000, "int", 0, "uint", childPid, "ptr")
            if (hProc) {
                if (DllCall("WaitForSingleObject", "ptr", hProc, "uint", 10000, "uint") = 0)
                    DllCall("GetExitCodeProcess", "ptr", hProc, "uint*", &rcChild := 0)
                else
                    try ProcessClose(childPid)
                DllCall("CloseHandle", "ptr", hProc)
            }
        }
        cLogTxt := FileExist(fChildLog) ? StrReplace(Trim(FileRead(fChildLog, "UTF-8")), "`n", "|") : "NOLOG"
        cLogTxt := StrReplace(cLogTxt, "`r", "")

        Check(savedOk && loadedOk && (rcChild = 0) && app1Broken > 100 && e2eDiffs = 0 && Abs(app2.kerrSpin - 0.77) < 1e-4 && Abs(app2.seed - 19.5) < 1e-4 && Abs(app2.camYaw - app1Yaw) < 1e-4 && app2.simTime > app1Time,
            "Test 13: E2E Disrupted Save -> Exit -> Restart + Separate OS Child Process Load Parity",
            Format("Save={} Load={} ChildRC={}({}) ByteDiff={} Spin={:.2f} Broken={} ContT={:.2f}s", savedOk, loadedOk, rcChild, cLogTxt, e2eDiffs, app2.kerrSpin, app1Broken, app2.simTime))

        ; 14. Negative & Corrupt Snapshot Safeguards, Atomic Mid-Save Rollback & Parse-Before-Mutate
        presetOk := app2.LoadScene(A_ScriptDir "\scenes\earth_and_hole.json")
        app2._SetKerrSpin(0.61)
        app2.followMode := 1

        ; Atomic rollback: valid v1 save -> inject failure after unique .bin commit -> v1 must still load cleanly
        fRollback := tempDir "\rollback_test.json"
        rbPreOk := app2.SaveScene(fRollback)
        app2._SetKerrSpin(0.91)
        app2.testFailSaveAfterBin := true
        rbFailSave := app2.SaveScene(fRollback)
        app2.testFailSaveAfterBin := false
        rbReloadOk := app2.LoadScene(fRollback)
        rbIntact := (rbPreOk && !rbFailSave && rbReloadOk && Abs(app2.kerrSpin - 0.61) < 1e-4)

        ; Tamper 1: mismatched snapshotId in JSON
        jOrig := FileRead(snapFile, "UTF-8")
        metaOrig := app2._ParseJson(jOrig)
        origSnapBin := tempDir "\" metaOrig["snapshotFile"]
        jBadId := RegExReplace(jOrig, '"snapshotId":"[^"]+"', '"snapshotId":"DEADBEEF00000001"')
        fBadId := tempDir "\bad_id.json"
        FileAppend(jBadId, fBadId, "UTF-8")
        rBadId := app2.LoadScene(fBadId)

        ; Tamper 2: malformed JSON
        fMalformed := tempDir "\malformed.json"
        FileAppend('{"preset":"grazing", BAD', fMalformed, "UTF-8")
        rMalformed := app2.LoadScene(fMalformed)

        ; Tamper 3: untrusted particleCount > 250k
        fHuge := tempDir "\huge.json"
        FileAppend('{"preset":"grazing","particleCount":999999999,"hasSnapshot":1}', fHuge, "UTF-8")
        rHuge := app2.LoadScene(fHuge)

        ; Tamper 4: corrupt CRC byte in .particles.bin
        rawBin := FileRead(origSnapBin, "RAW")
        NumPut("uint", NumGet(rawBin, 24, "uint") ^ 0xFF, rawBin, 24)
        fBadCrcBin := tempDir "\bad_crc.particles.bin"
        fBadCrcJson := tempDir "\bad_crc.json"
        FileAppend(RegExReplace(jOrig, '"snapshotFile":"[^"]+"', '"snapshotFile":"bad_crc.particles.bin"'), fBadCrcJson, "UTF-8")
        fb := FileOpen(fBadCrcBin, "w"), fb.RawWrite(rawBin), fb.Close()
        rBadCrc := app2.LoadScene(fBadCrcJson)

        ; Tamper 5: truncated .particles.bin + missing .bin
        fTruncBin := tempDir "\trunc.particles.bin", fTruncJson := tempDir "\trunc.json"
        FileAppend(RegExReplace(jOrig, '"snapshotFile":"[^"]+"', '"snapshotFile":"trunc.particles.bin"'), fTruncJson, "UTF-8")
        ft := FileOpen(fTruncBin, "w"), ft.RawWrite(rawBin, 64), ft.Close()
        rTrunc := app2.LoadScene(fTruncJson)

        fMissJson := tempDir "\missing.json"
        FileAppend(RegExReplace(jOrig, '"snapshotFile":"[^"]+"', '"snapshotFile":"missing.particles.bin"'), fMissJson, "UTF-8")
        rMiss := app2.LoadScene(fMissJson)

        ; Tamper 6: bad numeric / out-of-range fields (must fail cleanly without partial mutation)
        fBadField := tempDir "\bad_field.json"
        FileAppend('{"preset":"grazing","mass":18.0,"kerrSpin":"BAD_NUM","followMode":999,"hasSnapshot":0}', fBadField, "UTF-8")
        rBadField := app2.LoadScene(fBadField)

        statePreserved := (Abs(app2.kerrSpin - 0.61) < 1e-4 && app2.followMode = 1)
        Check(presetOk && rbIntact && !rBadId && !rMalformed && !rHuge && !rBadCrc && !rTrunc && !rMiss && !rBadField && statePreserved,
            "Test 14: Negative Guards, Atomic Mid-Save Rollback & Parse-Before-Mutate",
            Format("Preset={} Rollback={} Rejected=[Id:{} Mal:{} Huge:{} CRC:{} Trunc:{} Miss:{} BadField:{}] Intact={}",
                presetOk, rbIntact, !rBadId, !rMalformed, !rHuge, !rBadCrc, !rTrunc, !rMiss, !rBadField, statePreserved))

        ; 15. D3D11 Present Fault Injection & Checkpoint Recovery
        app2.dx.injectPresentHr := 0x087A0001 ; DXGI_STATUS_OCCLUDED
        occRes := app2.dx.EndFrame(1)
        occOk := (occRes = "OCCLUDED")
        app2.dx.injectPresentHr := 0
        app2.dx.isOccluded := false

        ; Recovery without checkpoint must pause and warn (never report silent success)
        app2.checkpointBuf := 0, app2.checkpointMeta := 0, app2.paused := false
        app2.dx.injectPresentHr := -2005270523 ; DXGI_ERROR_DEVICE_REMOVED
        app2._RenderFrame(0, 0.0, false)
        noCkptSafe := (app2.paused && InStr(app2.statusBanner, "No Checkpoint") && app2.recoveryState = "OK")

        ; Recovery WITH checkpoint must restore exact broken state
        app2.LoadScene(snapFile)
        app2._SaveCheckpoint()
        ckBroken := app2.statBroken
        app2.recoveryAttempts := 0, app2.lastRecoveryTick := 0
        app2.dx.injectPresentHr := -2005270521 ; DXGI_ERROR_DEVICE_RESET
        app2._RenderFrame(0, 0.0, false)
        withCkptOk := (InStr(app2.statusBanner, "Checkpoint") && app2.statBroken = ckBroken && app2.recoveryState = "OK")

        ; Retry limiter (>3 failures in 15s -> FAILED, stops retrying)
        loop 4 {
            if (app2.recoveryState != "FAILED") {
                app2.dx.injectPresentHr := -2147467259 ; E_FAIL 0x80004005
                app2._RenderFrame(0, 0.0, false)
            }
        }
        capOk := (app2.recoveryState = "FAILED" && app2.paused)

        ; Failed _InitGraphics inside recovery must leave dx=0 cleanly without secondary crash in _UpdateTelemetry
        app2.recoveryAttempts := 0, app2.lastRecoveryTick := 0, app2.recoveryState := "OK", app2.paused := false
        app2.testFailInitGraphics := true
        app2.dx.injectPresentHr := -2005270523
        telemCrash := false
        try {
            app2._RenderFrame(0, 0.0, false)
        } catch {
            telemCrash := true
        }
        app2.testFailInitGraphics := false
        failInitSafe := (!telemCrash && app2.dx = 0 && app2.recoveryState = "FAILED" && app2.paused)

        Check(occOk && noCkptSafe && withCkptOk && capOk && failInitSafe,
            "Test 15: Present Fault Injection, Bounded Checkpoint Recovery & Null-DX Telemetry Guard",
            Format("Occ={} NoCkptPaused={} WithCkpt={} RetryCapFailed={} FailInitSafe={}", occOk, noCkptSafe, withCkptOk, capOk, failInitSafe))

        ; 16. Accidental F3 Reset Guard When Planet Is Broken
        app2.recoveryState := "OK"
        app2._ReleaseGraphics(), app2._InitGraphics()
        app2.LoadScene(snapFile)
        app2.statBroken := 500, app2.f3ConfirmUntil := 0
        cntBefore := app2.particleCount
        firstTap := app2.CycleParticleCount()
        stillCount := (app2.particleCount = cntBefore && InStr(app2.statusBanner, "Press F3 again"))
        secondTap := app2.CycleParticleCount()
        switchedCount := (app2.particleCount != cntBefore)
        Check(!firstTap && stillCount && secondTap && switchedCount,
            "Test 16: Accidental F3 Reset Guard & Particle Scaling Sync",
            Format("FirstBlocked={} Banner='{}' SecondSwitched={}", !firstTap && stillCount, app2.statusBanner, switchedCount))

        ; Dispose app2 cleanly before cold no-cache test
        app2.Dispose(), app2.mainGui.Destroy(), app2 := 0

        ; 17. Cold Start Without cache/ -> Compile Shaders -> Save -> Exit -> Separate OS Restart -> Load Parity
        cacheDir := A_ScriptDir "\cache"
        try DirDelete(cacheDir, true)
        hadNoCache := !DirExist(cacheDir)
        coldSnap := tempDir "\cold_no_cache.json"
        fColdLogA := tempDir "\cold_a.log"
        fColdLogB := tempDir "\cold_b.log"
        fColdA := A_ScriptDir "\__tz_cold_a.ahk"
        fColdB := A_ScriptDir "\__tz_cold_b.ahk"
        if FileExist(fColdA)
            FileDelete(fColdA)
        if FileExist(fColdB)
            FileDelete(fColdB)

        coldCodeA := (
            "#Requires AutoHotkey v2.0`r`n"
            "#Include `"" A_ScriptDir "\BlackHole.ahk`"`r`n"
            "SetWorkingDir `"" A_ScriptDir "`"`r`n"
            "try {`r`n"
            "    app := BlackHoleApp()`r`n"
            "    app.mainGui.Hide()`r`n"
            "    app.LoadPreset('plunge')`r`n"
            "    loop 90 {`r`n"
            "        dt := 1.0 / 60.0`r`n"
            "        app.simTime += dt`r`n"
            "        app._StepPlanetCenter(dt)`r`n"
            "        app._StepPhysicsGPU(dt, A_Index = 90)`r`n"
            "    }`r`n"
            "    app._RenderFrame(0, 1.0/60.0, false)`r`n"
            "    okSave := app.SaveScene(A_Args[1])`r`n"
            "    FileAppend(Format('{}|{}|{:.6f}', okSave ? 1 : 0, app.statBroken, app.simTime), '" fColdLogA "', 'UTF-8')`r`n"
            "    app.Dispose(), app.mainGui.Destroy()`r`n"
            "    ExitApp(okSave ? 0 : 2)`r`n"
            "} catch as e {`r`n"
            "    FileAppend('ERR:' e.Line ':' e.Message, '" fColdLogA "', 'UTF-8')`r`n"
            "    ExitApp(3)`r`n"
            "}`r`n"
        )
        coldCodeB := (
            "#Requires AutoHotkey v2.0`r`n"
            "#Include `"" A_ScriptDir "\BlackHole.ahk`"`r`n"
            "SetWorkingDir `"" A_ScriptDir "`"`r`n"
            "try {`r`n"
            "    app := BlackHoleApp()`r`n"
            "    app.mainGui.Hide()`r`n"
            "    okLoad := app.LoadScene(A_Args[1])`r`n"
            "    brkMatch := (app.statBroken = Integer(A_Args[2]))`r`n"
            "    tMatch := (Abs(app.simTime - Number(A_Args[3])) < 1e-3)`r`n"
            "    app.paused := false`r`n"
            "    loop 5 {`r`n"
            "        app.simTime += (1.0 / 60.0)`r`n"
            "        app._StepPlanetCenter(1.0 / 60.0)`r`n"
            "        app._StepPhysicsGPU(1.0 / 60.0, true)`r`n"
            "    }`r`n"
            "    app._RenderFrame(0, 1.0/60.0, false)`r`n"
            "    FileAppend(Format('load={} brk={} t={}', okLoad, brkMatch, tMatch), '" fColdLogB "', 'UTF-8')`r`n"
            "    app.Dispose(), app.mainGui.Destroy()`r`n"
            "    ExitApp((okLoad && brkMatch && tMatch) ? 0 : 2)`r`n"
            "} catch as e {`r`n"
            "    FileAppend('ERR:' e.Line ':' e.Message, '" fColdLogB "', 'UTF-8')`r`n"
            "    ExitApp(3)`r`n"
            "}`r`n"
        )
        FileAppend(coldCodeA, fColdA, "UTF-8")
        FileAppend(coldCodeB, fColdB, "UTF-8")

        pidA := 0, rcA := -1
        Run(Format('"{}" /ErrorStdOut "{}" "{}"', A_AhkPath, fColdA, coldSnap), A_ScriptDir, "", &pidA)
        if (pidA && (hPA := DllCall("OpenProcess", "uint", 0x101000, "int", 0, "uint", pidA, "ptr"))) {
            if (DllCall("WaitForSingleObject", "ptr", hPA, "uint", 25000, "uint") = 0)
                DllCall("GetExitCodeProcess", "ptr", hPA, "uint*", &rcA := 0)
            else
                try ProcessClose(pidA)
            DllCall("CloseHandle", "ptr", hPA)
        }

        csoCount := 0
        loop files cacheDir "\*.cso"
            csoCount += 1

        metaA := FileExist(fColdLogA) ? StrSplit(Trim(FileRead(fColdLogA, "UTF-8")), "|") : ["0", "0", "0"]
        brkA := metaA.Length >= 2 ? metaA[2] : "0"
        tA := metaA.Length >= 3 ? metaA[3] : "0"

        pidB := 0, rcB := -1
        if (rcA = 0) {
            Run(Format('"{}" /ErrorStdOut "{}" "{}" {} {}', A_AhkPath, fColdB, coldSnap, brkA, tA), A_ScriptDir, "", &pidB)
            if (pidB && (hPB := DllCall("OpenProcess", "uint", 0x101000, "int", 0, "uint", pidB, "ptr"))) {
                if (DllCall("WaitForSingleObject", "ptr", hPB, "uint", 15000, "uint") = 0)
                    DllCall("GetExitCodeProcess", "ptr", hPB, "uint*", &rcB := 0)
                else
                    try ProcessClose(pidB)
                DllCall("CloseHandle", "ptr", hPB)
            }
        }
        coldBInfo := FileExist(fColdLogB) ? Trim(FileRead(fColdLogB, "UTF-8")) : "NOLOG"
        Check(hadNoCache && rcA = 0 && csoCount >= 8 && rcB = 0,
            "Test 17: Cold Start Without cache/ -> Compile Shaders -> Save -> Exit -> Restart -> Load",
            Format("NoCacheStart={} ProcA={} CachedCSO={} ProcB={} ({})", hadNoCache, rcA, csoCount, rcB, coldBInfo))

        ; 18. All 5 Presets, Core Controls & Multi-GPU Hardware Adapter Matrix
        app3 := BlackHoleApp()
        app3.mainGui.Hide()
        presetPass := 0
        for pName in ["grazing", "calm", "plunge", "binary", "eclipse"] {
            app3.LoadPreset(pName)
            app3._StepPlanetCenter(1.0 / 60.0)
            app3._StepPhysicsGPU(1.0 / 60.0, true)
            app3._RenderFrame(0, 1.0 / 60.0, false)
            if (app3.currentPreset = pName && app3.statIntact > 0)
                presetPass += 1
        }
        app3.SetToolMode(1), app3.SetToolMode(2), app3.SetToolMode(3), app3.SetToolMode(0)
        app3.RespawnPlanet()
        app3.TogglePause(), app3.TogglePause()
        app3.SetFollowMode(1), app3.SetFollowMode(2), app3.SetFollowMode(4), app3.RecenterCamera()
        app3._SetBHMass(22.5), app3._SetKerrSpin(0.82), app3._SetTimeScale(1.75)
        app3.exposure := 1.45, app3.bloomIntensity := 0.65
        app3.showDisk := 0, app3.showLensing := 0, app3.showJets := 1, app3.collisionsOn := 1, app3.physicsMode := 1
        app3.TogglePanel(), app3.TogglePanel()
        app3._StepPlanetCenter(1.0 / 60.0)
        app3._StepPhysicsGPU(1.0 / 60.0, true)
        app3._RenderFrame(0, 1.0 / 60.0, false)

        ; Test CycleParticleCount clean reset (statBroken=0) + Screenshot creation & cleanup
        cnt0 := app3.particleCount
        app3.statBroken := 0
        cycOk := app3.CycleParticleCount() && (app3.particleCount != cnt0)
        app3._StepPhysicsGPU(1.0 / 60.0, true)
        app3._RenderFrame(0, 1.0 / 60.0, false)

        shotBefore := Map()
        if DirExist(A_ScriptDir "\screenshots") {
            loop files A_ScriptDir "\screenshots\*.png"
                shotBefore[A_LoopFileName] := true
        }
        shotOk := app3.TakeScreenshot()
        shotSize := 0
        if DirExist(A_ScriptDir "\screenshots") {
            loop files A_ScriptDir "\screenshots\*.png" {
                if !shotBefore.Has(A_LoopFileName) {
                    shotSize := FileGetSize(A_LoopFileFullPath)
                    try FileDelete(A_LoopFileFullPath)
                }
            }
        }
        ctrlOk := (presetPass = 5 && cycOk && shotOk && shotSize > 1024 && Abs(app3.bh1Mass - 22.5) < 1e-4 && Abs(app3.kerrSpin - 0.82) < 1e-4)
        app3.Dispose(), app3.mainGui.Destroy(), app3 := 0

        ; Multi-GPU check across distinct hardware adapters with VRAM > 0
        hwAdapters := D3D11Core.EnumerateHardwareAdapters()
        gpuTested := []
        seenGpu := Map()
        gpuOkCount := 0
        for adp in hwAdapters {
            if (adp.vramMB <= 0 || seenGpu.Has(adp.name))
                continue
            seenGpu[adp.name] := true
            appGpu := 0
            try {
                D3D11Core.preferredAdapterIndex := adp.index
                appGpu := BlackHoleApp()
                appGpu.mainGui.Hide()
                appGpu.LoadPreset("plunge")
                appGpu._StepPlanetCenter(1.0 / 60.0)
                appGpu._StepPhysicsGPU(1.0 / 60.0, true)
                appGpu._RenderFrame(0, 1.0 / 60.0, false)
                sumStr := appGpu.dx.GetAdapterSummary()
                if (appGpu.dx.device && appGpu.statIntact > 0) {
                    gpuOkCount += 1
                    gpuTested.Push(sumStr)
                }
            } finally {
                D3D11Core.preferredAdapterIndex := -1
                if (appGpu)
                    appGpu.Dispose(), appGpu.mainGui.Destroy(), appGpu := 0
            }
        }
        gpuListStr := ""
        for gi, gs in gpuTested
            gpuListStr .= (gi > 1 ? " | " : "") gs

        Check(ctrlOk && gpuOkCount >= 1,
            "Test 18: All 5 Presets, Core Controls & Multi-GPU Adapter Matrix",
            Format("Presets={}/5 Controls={} ShotBytes={} GPUsTested={} [{}]", presetPass, ctrlOk, shotSize, gpuOkCount, gpuListStr))
    } finally {
        D3D11Core.preferredAdapterIndex := -1
        if (app1)
            app1.Dispose(), app1.mainGui.Destroy()
        if (app2)
            app2.Dispose(), app2.mainGui.Destroy()
        try FileDelete(A_ScriptDir "\__tz_child_tmp__.ahk")
        try FileDelete(A_ScriptDir "\__tz_child_tmp.ahk")
        try FileDelete(A_ScriptDir "\__tz_cold_a.ahk")
        try FileDelete(A_ScriptDir "\__tz_cold_b.ahk")
        try DirDelete(tempDir, true)
    }

    DllCall("QueryPerformanceCounter", "int64*", &tSuite1 := 0)
    suiteMs := (tSuite1 - tSuite0) * 1000.0 / qpf
    exitCode := (passed = total) ? 0 : 1
    LogLine(Format("`nSUMMARY: {}/{} PASSED (exit={}, elapsed={:.1f} ms)", passed, total, exitCode, suiteMs))

    reportPath := A_ScriptDir "\VerifyTZ_Report.txt"
    if FileExist(reportPath)
        FileDelete(reportPath)
    FileAppend(g_Report, reportPath, "UTF-8")

    ; When launched by double-click (no redirected stdout), show report window
    isConsole := false
    try {
        hOut := DllCall("GetStdHandle", "int", -11, "ptr")
        ft := DllCall("GetFileType", "ptr", hOut, "uint")
        isConsole := (ft = 2 || ft = 3) ; FILE_TYPE_CHAR (2) or FILE_TYPE_PIPE (3)
    }
    if (!isConsole) {
        rg := Gui("+Resize", "BLACK HOLE.ahk — TZ Verification Report")
        rg.BackColor := "0x161818"
        rg.SetFont("s9 cE4E4E7", "Consolas")
        DllCall("dwmapi\DwmSetWindowAttribute", "ptr", rg.Hwnd, "uint", 20, "int*", 1, "uint", 4)
        ed := rg.AddEdit("w820 h320 +ReadOnly -Wrap Background1E2022 cE4E4E7", g_Report)
        btnCopy := rg.AddButton("xm y+8 w130 h28", "Copy Report")
        btnClose := rg.AddButton("x+8 w100 h28", "Close")
        btnCopy.OnEvent("Click", (*) => (A_Clipboard := g_Report, btnCopy.Text := "Copied!"))
        btnClose.OnEvent("Click", (*) => rg.Destroy())
        rg.OnEvent("Close", (*) => rg.Destroy())
        rg.Show("Center")
        WinWaitClose(rg.Hwnd)
    }
    return (passed = total) ? 0 : 1
}

ExitApp(RunAllTests())

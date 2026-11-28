#Requires AutoHotkey v2.0
#SingleInstance Force
SetWorkingDir A_ScriptDir

#Include BlackHole.ahk

; Continuous 100,000-particle GPU simulation & memory soak runner (default: 60 minutes)
RunSoakTest() {
    durationMin := 60.0
    for arg in A_Args {
        if RegExMatch(arg, "^--minutes=([0-9.]+)$", &m)
            durationMin := Number(m[1])
    }
    totalSec := Max(3.0, durationMin * 60.0)
    sampleIntervalSec := (totalSec >= 120.0) ? 60.0 : Max(1.0, totalSec / 3.0)

    ; Keep system and display active during unattended 60-minute GPU soak
    DllCall("kernel32\SetThreadExecutionState", "uint", 0x80000003)

    hSelf := DllCall("GetCurrentProcess", "ptr")
    ; x64 PROCESS_MEMORY_COUNTERS_EX: WorkingSetSize=16, PeakPagefileUsage=64, PrivateUsage=72
    GetMem(&wsMB, &privMB, &peakCommitMB) {
        pmc := Buffer(80, 0)
        NumPut("uint", 80, pmc, 0)
        DllCall("psapi\GetProcessMemoryInfo", "ptr", hSelf, "ptr", pmc, "uint", 80, "int")
        wsMB := NumGet(pmc, 16, "uptr") / (1024.0 * 1024.0)
        peakCommitMB := NumGet(pmc, 64, "uptr") / (1024.0 * 1024.0)
        privMB := NumGet(pmc, 72, "uptr") / (1024.0 * 1024.0)
    }

    DllCall("QueryPerformanceFrequency", "int64*", &qpf := 0)
    DllCall("QueryPerformanceCounter", "int64*", &t0 := 0)

    logPath := A_ScriptDir "\Soak60m_Report.txt"
    if FileExist(logPath)
        FileDelete(logPath)

    app := BlackHoleApp()
    ; Keep swapchain active (non-occluded small corner window) so all GPU compute + render passes run every frame
    app.mainGui.Show("x-32000 y-32000 w320 h240 NoActivate")
    if (app.particleCount != 100000) {
        app._SetParticleCount(100000)
        app._InitPlanetGPU()
    }
    app.LoadPreset("plunge")
    app.collisionsOn := 1
    app.physicsMode := 1

    header := Format("ENV: AHK={} | OS={} | GPU={} | Particles={} | Target={:.2f} min`r`n",
        A_AhkVersion, A_OSVersion, app.dx.GetAdapterSummary(), app.particleCount, durationMin)
    FileAppend(header, logPath, "UTF-8")
    try FileAppend(header, "*", "UTF-8")

    msg := Buffer(48, 0)
    fixedDt := 1.0 / 120.0
    simAccum := 0.0
    prevT := t0
    nextSampleSec := sampleIntervalSec
    warmupBaselineTaken := false
    baseWsMB := 0.0, basePrivMB := 0.0
    maxWsMB := 0.0, maxPrivMB := 0.0
    rollovers := 0
    framesTotal := 0, framesSinceSample := 0
    lastSampleSec := 0.0
    recoveryErrors := 0
    lastSampleTime := 0.0

    try {
        app.running := true
        while (app.running) {
            while (DllCall("PeekMessageW", "ptr", msg, "ptr", 0, "uint", 0, "uint", 0, "uint", 1, "int")) {
                if (NumGet(msg, 8, "uint") = 0x0012) {
                    app.running := false
                    break
                }
                DllCall("TranslateMessage", "ptr", msg)
                DllCall("DispatchMessageW", "ptr", msg)
            }
            if (!app.running)
                break

            DllCall("QueryPerformanceCounter", "int64*", &nowT := 0)
            elapsed := (nowT - t0) / qpf
            if (elapsed >= totalSec)
                break

            realDt := (nowT - prevT) / qpf
            prevT := nowT
            realDt := Max(0.0001, Min(0.05, realDt))

            app.elapsed += realDt
            if (app.bannerTimer > 0.0)
                app.bannerTimer := Max(0.0, app.bannerTimer - realDt)
            app.fpsAccum += realDt
            app.fpsFrames += 1
            app.statsTimer += realDt
            app.checkpointTimer += realDt

            pollStats := (app.statsTimer >= 0.12)
            if (pollStats)
                app.statsTimer := 0.0
            if (app.checkpointTimer >= 5.0 && !app.paused && app.recoveryState = "OK") {
                app.checkpointTimer := 0.0
                app._SaveCheckpoint()
            }
            if (app.fpsAccum >= 0.35) {
                app.currentFps := app.fpsFrames / app.fpsAccum
                app.fpsAccum := 0.0, app.fpsFrames := 0
                app._UpdateTelemetry()
            }

            ; Roll over scenario cleanly after sustained disruption so physics & collisions stay active
            if (app.statIntact < 5000 && app.simTime > 20.0) {
                rollovers += 1
                app.LoadPreset(Mod(rollovers, 2) = 1 ? "grazing" : "plunge")
            }

            simSteps := 0
            stepDt := fixedDt * app.timeScale
            if (!app.paused && app.recoveryState = "OK") {
                simAccum := Min(simAccum + realDt, fixedDt * 6.0)
                while (simAccum >= fixedDt) {
                    app.simTime += stepDt
                    app._StepPlanetCenter(stepDt)
                    simAccum -= fixedDt
                    simSteps += 1
                }
            } else {
                simAccum := 0.0
            }

            app._UpdateCamera(realDt)
            app._RenderFrame(simSteps, stepDt, pollStats)
            Sleep(0)

            if (app.recoveryState = "FAILED") {
                recoveryErrors += 1
                break
            }

            framesTotal += 1
            framesSinceSample += 1

            warmAt := (totalSec >= 120.0) ? 20.0 : 1.5
            if (!warmupBaselineTaken && elapsed >= warmAt) {
                GetMem(&baseWsMB, &basePrivMB, &basePeakMB := 0.0)
                maxWsMB := baseWsMB, maxPrivMB := basePrivMB
                warmupBaselineTaken := true
            }

            if (elapsed >= nextSampleSec) {
                GetMem(&ws, &priv, &peakCommit := 0.0)
                maxWsMB := Max(maxWsMB, ws)
                maxPrivMB := Max(maxPrivMB, priv)
                avgFps := framesSinceSample / Max(0.001, elapsed - lastSampleSec)
                gpuMs := app.dx ? app.dx.lastGpuMs : 0.0
                line := Format("[t={:6.1f}s] FPS={:.1f} GPU={:.2f}ms WS={:.2f}MB Priv={:.2f}MB PeakCommit={:.2f}MB Intact={} Broken={} Swal={} Rollovers={} Recov={}`r`n",
                    elapsed, avgFps, gpuMs, ws, priv, peakCommit, app.statIntact, app.statBroken, app.statSwallowed, rollovers, app.recoveryState)
                FileAppend(line, logPath, "UTF-8")
                try FileAppend(line, "*", "UTF-8")
                framesSinceSample := 0
                lastSampleSec := elapsed
                lastSampleTime := elapsed
                nextSampleSec += sampleIntervalSec
            }
        }

        DllCall("QueryPerformanceCounter", "int64*", &endT := 0)
        actualElapsed := (endT - t0) / qpf
        GetMem(&endWs, &endPriv, &endPeakCommit := 0.0)
        if (!warmupBaselineTaken) {
            baseWsMB := endWs, basePrivMB := endPriv
        }
        dWs := endWs - baseWsMB
        dPriv := endPriv - basePrivMB
        pass := (recoveryErrors = 0 && dWs < 64.0 && dPriv < 64.0 && framesTotal > 0 && actualElapsed >= totalSec * 0.98)
        summary := Format("`r`nSOAK RESULT: {} | Target={:.1f}s Actual={:.1f}s | Frames={} | Rollovers={} | BaseWS={:.2f}MB EndWS={:.2f}MB (dWS={:+.2f}MB) | BasePriv={:.2f}MB EndPriv={:.2f}MB (dPriv={:+.2f}MB) | PeakCommit={:.2f}MB | RecovErr={}`r`n",
            pass ? "PASS" : "FAIL", totalSec, actualElapsed, framesTotal, rollovers, baseWsMB, endWs, dWs, basePrivMB, endPriv, dPriv, endPeakCommit, recoveryErrors)
        FileAppend(summary, logPath, "UTF-8")
        try FileAppend(summary, "*", "UTF-8")
        return pass ? 0 : 1
    } finally {
        DllCall("kernel32\SetThreadExecutionState", "uint", 0x80000000)
        app.Dispose(), app.mainGui.Destroy()
    }
}

ExitApp(RunSoakTest())

#Requires AutoHotkey v2.0
#SingleInstance Force
SetWorkingDir A_ScriptDir

#Include D3D11Core.ahk

class BlackHoleApp {
    static SIDEBAR_W := 286
    static GRID_BUCKETS := 262144

    ; Window & Docked Layout
    mainGui := 0
    hwnd := 0
    vpCtrl := 0
    vpHwnd := 0
    running := false
    panelVisible := true
    _lastSidebarX := 1108
    sidebarCtrls := []
    darkBtnMap := Map()
    ctrlTextColor := Map()
    hBrushBg := 0
    hBrushBox := 0
    hBrushBtn := 0
    hBrushBtnHot := 0
    hBrushBtnActive := 0
    hBrushBorder := 0

    ; D3D11 & Resources
    dx := 0
    cbFrame := 0
    cbData := Buffer(512, 0)
    sbA := 0
    sbB := 0
    sbGridHead := 0
    sbGridNext := 0
    sbStats := 0
    stgStats := 0
    statsReadBuf := Buffer(16, 0)
    ping := 0

    csInit := 0
    csClearGrid := 0
    csBuildGrid := 0
    csPhys := 0
    vsQuad := 0
    psBlackHole := 0
    vsPartRock := 0
    psPartRock := 0
    vsPartGas := 0
    psPartGas := 0
    psBloom := 0
    psComposite := 0

    ; Simulation state
    particleCount := 100000
    seed := 42.0
    paused := false
    timeScale := 1.0
    simTime := 0.0
    elapsed := 0.0
    statIntact := 100000
    statBroken := 0
    statSwallowed := 0

    ; Camera (Smooth Orbit + Free Fly)
    camTarget := [0.0, 0.0, 0.0]
    camGoalTarget := [0.0, 0.0, 0.0]
    camYaw := 0.08
    camPitch := 0.36
    camDist := 42.0
    camGoalDist := 42.0
    camPos := [0.0, 14.0, -35.0]
    camRight := [1.0, 0.0, 0.0]
    camUp := [0.0, 1.0, 0.0]
    camFwd := [0.0, 0.0, 1.0]
    fovDeg := 50.0
    nearZ := 0.15
    farZ := 2500.0
    followMode := 4 ; 1=Earth, 2=BH1, 3=Free, 4=Midpoint

    ; Mouse interaction & tools
    dragMode := 0 ; 0=none, 1=orbit, 2=pan, 3=giveVelocity
    toolMode := 0 ; 0=orbit, 1=placeBH, 2=placeStar, 3=giveVel
    lastMouseX := 0
    lastMouseY := 0
    velStartX := 0
    velStartY := 0

    ; Bodies & Physics parameters
    bh1Pos := [20.0, 0.0, 2.0]
    bh1Mass := 12.0
    bh2Pos := [-24.0, -1.5, 8.0]
    bh2Mass := 0.0

    starPos := [56.0, 2.0, 48.0]
    starMass := 0.0
    starRadius := 4.8

    planetPos := [-12.0, 0.0, -8.0]
    planetVel := [0.65, 0.0, 2.15]
    planetRadius := 6.4
    planetMass := 1.0
    planetSpin := 0.0
    planetSpinAxis := [0.18, 0.96, 0.20]

    rsScale := 0.24
    gravityG := 25.0
    softeningEps := 1.2
    cohesionStrength := 6.8
    rocheSensitivity := 0.58
    diskSwirl := 1.8
    heatRate := 180.0
    coolRate := 55.0

    ; Visual & Extended Features
    exposure := 1.12
    bloomIntensity := 0.38
    particleScale := 0.075
    showDisk := true
    showLensing := true
    physicsMode := false
    showJets := false
    collisionsOn := true
    kerrSpin := 0.25
    dopplerStrength := 0.85
    bhSpinDir := 1.0
    starDensity := 1.0

    ; Timing / Stats
    qpf := 0
    lastTick := 0
    fpsAccum := 0.0
    fpsFrames := 0
    statsTimer := 0.0
    currentFps := 0.0
    pendingResizeW := 0
    pendingResizeH := 0
    currentPreset := "grazing"
    statusBanner := ""
    bannerTimer := 0.0
    recoveryState := "OK"
    recoveryAttempts := 0
    lastRecoveryTick := 0
    checkpointBuf := 0
    checkpointMeta := 0
    checkpointTimer := 0.0
    f3ConfirmUntil := 0
    msgHandlers := []
    testFailSaveAfterBin := false
    testFailInitGraphics := false

    ; UI Controls
    ctrlStats := 0
    ctrlNav := 0
    ctrlMassSlider := 0
    ctrlMassVal := 0
    ctrlSpinSlider := 0
    ctrlSpinVal := 0
    ctrlTimeSlider := 0
    ctrlTimeVal := 0
    ctrlExpSlider := 0
    ctrlBloomSlider := 0
    ctrlChkDisk := 0
    ctrlChkLens := 0
    ctrlChkJets := 0
    ctrlChkCols := 0
    ctrlChkPhys := 0
    ctrlBtnSpawnBH := 0
    ctrlBtnSpawnStar := 0
    ctrlBtnGiveVel := 0
    ctrlBtnPause := 0
    ctrlBtnPart := 0

    __New() {
        DllCall("QueryPerformanceFrequency", "int64*", &f := 0)
        this.qpf := f
        DllCall("QueryPerformanceCounter", "int64*", &t := 0)
        this.lastTick := t

        ; BGR palette (#1B1D21 panel, #23262C box, #2A2D34 button, #383C45 border)
        this.hBrushBg := DllCall("CreateSolidBrush", "uint", 0x211D1B, "ptr")
        this.hBrushBox := DllCall("CreateSolidBrush", "uint", 0x2C2623, "ptr")
        this.hBrushBtn := DllCall("CreateSolidBrush", "uint", 0x342D2A, "ptr")
        this.hBrushBtnHot := DllCall("CreateSolidBrush", "uint", 0x453E3A, "ptr")
        this.hBrushBtnActive := DllCall("CreateSolidBrush", "uint", 0x5A3F26, "ptr")
        this.hBrushBorder := DllCall("CreateSolidBrush", "uint", 0x48423E, "ptr")

        this._EnsureDefaultScenes()
        this._CreateWindow()
        this._InitGraphics()
        this.LoadPreset("grazing")
    }

    _EnsureDefaultScenes() {
        DirCreate(A_ScriptDir "\scenes")
        presets := Map(
            "earth_and_hole.json", '{"preset":"grazing","particleCount":100000,"bh1Pos":[20.0,0.0,2.0],"bh1Mass":12.0,"bh2Pos":[0,0,0],"bh2Mass":0.0,"starPos":[56,2,48],"starMass":0.0,"planetPos":[-12.0,0.0,-8.0],"planetVel":[0.65,0.0,2.15],"timeScale":1.0,"exposure":1.12,"bloomIntensity":0.38,"kerrSpin":0.25}',
            "stable_orbit.json", '{"preset":"stable","particleCount":100000,"bh1Pos":[68.0,0.0,0.0],"bh1Mass":12.0,"bh2Pos":[0,0,0],"bh2Mass":0.0,"starPos":[0,0,0],"starMass":0.0,"planetPos":[0.0,0.0,0.0],"planetVel":[0.0,0.0,2.10],"timeScale":1.0,"exposure":1.12,"bloomIntensity":0.38,"kerrSpin":0.0}',
            "disruption_test.json", '{"preset":"plunge","particleCount":100000,"bh1Pos":[18.0,0.0,0.0],"bh1Mass":16.0,"bh2Pos":[0,0,0],"bh2Mass":0.0,"starPos":[0,0,0],"starMass":0.0,"planetPos":[-14.0,0.0,-4.0],"planetVel":[0.80,0.0,0.75],"timeScale":1.0,"exposure":1.12,"bloomIntensity":0.38,"kerrSpin":0.45}'
        )
        for name, data in presets {
            p := A_ScriptDir "\scenes\" name
            if !FileExist(p)
                FileAppend(data, p, "UTF-8")
        }
    }

    _AddLabel(opts, text, bgrCol := 0xEAECEF) {
        c := this.mainGui.AddText(opts, text)
        this.ctrlTextColor[c.Hwnd] := bgrCol
        this.sidebarCtrls.Push(c)
        return c
    }

    _AddDarkBtn(opts, label, fn) {
        btn := this.mainGui.AddButton(opts, label)
        DllCall("uxtheme\SetWindowTheme", "ptr", btn.Hwnd, "wstr", "", "wstr", "")
        ControlSetStyle((ControlGetStyle(btn) & ~0xF) | 0xB, btn)
        btn.OnEvent("Click", fn)
        this.darkBtnMap[btn.Hwnd] := { ctrl: btn, active: false }
        this.sidebarCtrls.Push(btn)
        return btn
    }

    _AddCheck(opts, label) {
        c := this.mainGui.AddCheckbox(opts, label)
        DllCall("uxtheme\SetWindowTheme", "ptr", c.Hwnd, "wstr", "", "wstr", "")
        this.ctrlTextColor[c.Hwnd] := 0xEBECEE
        this.sidebarCtrls.Push(c)
        return c
    }

    _AddSlider(opts, val) {
        c := this.mainGui.AddSlider(opts, val)
        DllCall("uxtheme\SetWindowTheme", "ptr", c.Hwnd, "wstr", "DarkMode_Explorer", "ptr", 0)
        this.sidebarCtrls.Push(c)
        return c
    }

    _CreateWindow() {
        g := Gui("+Resize +MinSize780x640 +0x02000000", "BLACK HOLE.ahk — Direct3D 11 / HLSL")
        g.BackColor := "0x1B1D21"
        g.MarginX := 12, g.MarginY := 6
        g.SetFont("s9 cECEEF2", "Segoe UI")
        this.mainGui := g
        this.hwnd := g.Hwnd

        DllCall("dwmapi\DwmSetWindowAttribute", "ptr", this.hwnd, "uint", 20, "int*", 1, "uint", 4)

        initW := 1420, initH := 860
        vpW := initW - BlackHoleApp.SIDEBAR_W
        this._lastSidebarX := vpW + 14

        this.vpCtrl := g.AddText("x0 y0 w" vpW " h" initH " +0x0100 +Background000000", "")
        this.vpHwnd := this.vpCtrl.Hwnd

        sx := vpW + 14
        bw := BlackHoleApp.SIDEBAR_W - 28
        hw := (bw - 6) // 2
        tw := (bw - 12) // 3

        ; Header & telemetry
        g.SetFont("s10 Bold cF4F4F5", "Consolas")
        this._AddLabel("x" sx " y10 w" bw, "BLACK HOLE // D3D11", 0xF5F4F4)

        g.SetFont("s8 cE4E7EC", "Consolas")
        this.ctrlStats := this._AddLabel("x" sx " y+6 w" bw " h64 Background23262C +Border", "Initializing GPU...", 0xECE7E4)

        g.SetFont("s8 cB8C0CC", "Consolas")
        this.ctrlNav := this._AddLabel("x" sx " y+4 w" bw " h18", "Focus: Midpoint", 0xCCC0B8)

        g.SetFont("s8 Bold c9CA3AF", "Segoe UI")
        this._AddLabel("x" sx " y+8 w" bw, "SCENARIOS", 0xAFA39C)
        g.SetFont("s9 cF3F4F6", "Segoe UI")
        this._AddDarkBtn("x" sx " y+4 w" hw " h25", "1 Grazing", (*) => this.LoadPreset("grazing"))
        this._AddDarkBtn("x+6 w" hw " h25", "2 Calm Earth", (*) => this.LoadPreset("calm"))
        this._AddDarkBtn("x" sx " y+4 w" hw " h25", "3 Plunge", (*) => this.LoadPreset("plunge"))
        this._AddDarkBtn("x+6 w" hw " h25", "4 Binary BH", (*) => this.LoadPreset("binary"))
        this._AddDarkBtn("x" sx " y+4 w" bw " h25", "5 Solar Eclipse Lens", (*) => this.LoadPreset("eclipse"))

        g.SetFont("s8 Bold c9CA3AF", "Segoe UI")
        this._AddLabel("x" sx " y+10 w" bw, "SANDBOX TOOLS", 0xAFA39C)
        g.SetFont("s9 cF3F4F6", "Segoe UI")
        this.ctrlBtnSpawnBH := this._AddDarkBtn("x" sx " y+4 w" hw " h26", "Place Hole [B]", (*) => this.SetToolMode(1))
        this.ctrlBtnSpawnStar := this._AddDarkBtn("x+6 w" hw " h26", "Place Star [G]", (*) => this.SetToolMode(2))
        this.ctrlBtnGiveVel := this._AddDarkBtn("x" sx " y+4 w" hw " h26", "Give Vel [V]", (*) => this.SetToolMode(3))
        this._AddDarkBtn("x+6 w" hw " h26", "New Earth [N]", (*) => this.RespawnPlanet())
        this.ctrlBtnPause := this._AddDarkBtn("x" sx " y+4 w" hw " h26", "Pause [Space]", (*) => this.TogglePause())
        this._AddDarkBtn("x+6 w" hw " h26", "Reset [R]", (*) => this.LoadPreset(this.currentPreset))

        g.SetFont("s8 Bold c9CA3AF", "Segoe UI")
        this._AddLabel("x" sx " y+10 w" bw, "CAMERA", 0xAFA39C)
        g.SetFont("s9 cF3F4F6", "Segoe UI")
        this._AddDarkBtn("x" sx " y+4 w" tw " h24", "Earth", (*) => this.SetFollowMode(1))
        this._AddDarkBtn("x+6 w" tw " h24", "Hole", (*) => this.SetFollowMode(2))
        this._AddDarkBtn("x+6 w" tw " h24", "Mid", (*) => this.SetFollowMode(4))
        this._AddDarkBtn("x" sx " y+4 w" bw " h23", "Recenter View [C]", (*) => this.RecenterCamera())

        g.SetFont("s9 cE5E7EB", "Consolas")
        this.ctrlMassVal := this._AddLabel("x" sx " y+8 w" bw, "BH Mass: 12.0   (Shift+Wheel)", 0xEBE7E5)
        this.ctrlMassSlider := this._AddSlider("x" sx " y+2 w" bw " h22 Range0-400 AltSubmit Background1B1D21", 120)
        this.ctrlMassSlider.OnEvent("Change", (c, *) => this._SetBHMass(c.Value / 10.0))

        this.ctrlSpinVal := this._AddLabel("x" sx " y+4 w" bw, "Kerr Spin (a): 0.25", 0xEBE7E5)
        this.ctrlSpinSlider := this._AddSlider("x" sx " y+2 w" bw " h22 Range0-95 AltSubmit Background1B1D21", 25)
        this.ctrlSpinSlider.OnEvent("Change", (c, *) => this._SetKerrSpin(c.Value / 100.0))

        this.ctrlTimeVal := this._AddLabel("x" sx " y+4 w" bw, "Time: 1.00x   ([ / ])", 0xEBE7E5)
        this.ctrlTimeSlider := this._AddSlider("x" sx " y+2 w" bw " h22 Range5-350 AltSubmit Background1B1D21", 100)
        this.ctrlTimeSlider.OnEvent("Change", (c, *) => this._SetTimeScale(c.Value / 100.0))

        this._AddLabel("x" sx " y+4 w" bw, "Exposure  /  Bloom", 0xEBE7E5)
        this.ctrlExpSlider := this._AddSlider("x" sx " y+2 w" hw " h22 Range40-260 AltSubmit Background1B1D21", 112)
        this.ctrlBloomSlider := this._AddSlider("x+6 w" hw " h22 Range0-150 AltSubmit Background1B1D21", 38)
        this.ctrlExpSlider.OnEvent("Change", (c, *) => (this.exposure := c.Value / 100.0))
        this.ctrlBloomSlider.OnEvent("Change", (c, *) => (this.bloomIntensity := c.Value / 100.0))

        g.SetFont("s9 cECEEF2", "Segoe UI")
        this.ctrlChkDisk := this._AddCheck("x" sx " y+6 Checked Background1B1D21", "Disk")
        this.ctrlChkLens := this._AddCheck("x+10 Checked Background1B1D21", "Lensing")
        this.ctrlChkJets := this._AddCheck("x+10 Background1B1D21", "Jets")
        this.ctrlChkCols := this._AddCheck("x" sx " y+4 Checked Background1B1D21", "Debris Collisions")
        this.ctrlChkPhys := this._AddCheck("x" sx " y+4 Background1B1D21", "Paczynski-Wiita [F2]")

        this.ctrlChkDisk.OnEvent("Click", (c, *) => (this.showDisk := c.Value))
        this.ctrlChkLens.OnEvent("Click", (c, *) => (this.showLensing := c.Value))
        this.ctrlChkJets.OnEvent("Click", (c, *) => (this.showJets := c.Value))
        this.ctrlChkCols.OnEvent("Click", (c, *) => (this.collisionsOn := c.Value))
        this.ctrlChkPhys.OnEvent("Click", (c, *) => (this.physicsMode := c.Value))

        this.ctrlBtnPart := this._AddDarkBtn("x" sx " y+8 w" hw " h25", "100k [F3]", (*) => this.CycleParticleCount())
        this._AddDarkBtn("x+6 w" hw " h25", "Shot [P]", (*) => this.TakeScreenshot())
        this._AddDarkBtn("x" sx " y+4 w" hw " h25", "Save JSON", (*) => this.SaveScene())
        this._AddDarkBtn("x+6 w" hw " h25", "Load JSON", (*) => this.LoadScene())

        g.SetFont("s8 cA8B0BC", "Consolas")
        this._AddLabel("x" sx " y+8 w" bw, "LMB Orbit | RMB Pan | WASD Fly`nC Recenter | H Hide | Esc Quit", 0xBCB0A8)

        this.msgHandlers := [
            [0x002B, (wP, lP, msg, hw) => this._OnDrawItem(lP)],
            [0x0138, (wP, lP, msg, hw) => this._OnCtlColorStatic(wP, lP)],
            [0x0201, (wP, lP, msg, hw) => this._OnLButtonDown(wP, lP, hw)],
            [0x0202, (wP, lP, msg, hw) => this._OnLButtonUp(lP, hw)],
            [0x0204, (wP, lP, msg, hw) => this._OnRButtonDown(lP, hw)],
            [0x0205, (wP, lP, msg, hw) => this._OnRButtonUp(hw)],
            [0x0200, (wP, lP, msg, hw) => this._OnMouseMove(lP, hw)],
            [0x020A, (wP, lP, msg, hw) => this._OnMouseWheel(wP, hw)],
            [0x0100, (wP, lP, msg, hw) => this._OnKeyDown(wP, lP, hw)],
            [0x0102, (wP, lP, msg, hw) => (hw = this.hwnd || hw = this.vpHwnd) ? 0 : ""]
        ]
        for pair in this.msgHandlers
            OnMessage(pair[1], pair[2])

        g.OnEvent("Close", (*) => (this.running := false))
        g.OnEvent("Size", (guiObj, minMax, w, h) => this._OnResize(minMax, w, h))
        g.Show("w" initW " h" initH " Center")
    }

    _OnCtlColorStatic(hdc, ctrlHwnd) {
        if (!this.hBrushBg || ctrlHwnd = this.vpHwnd)
            return 0
        if (!this.ctrlTextColor.Has(ctrlHwnd) && (!this.ctrlStats || ctrlHwnd != this.ctrlStats.Hwnd))
            return
        txtCol := this.ctrlTextColor.Has(ctrlHwnd) ? this.ctrlTextColor[ctrlHwnd] : 0xEFECE9
        DllCall("SetTextColor", "ptr", hdc, "uint", txtCol)
        if (this.ctrlStats && ctrlHwnd = this.ctrlStats.Hwnd) {
            DllCall("SetBkColor", "ptr", hdc, "uint", 0x2C2623)
            return this.hBrushBox
        }
        DllCall("SetBkColor", "ptr", hdc, "uint", 0x211D1B)
        return this.hBrushBg
    }

    _OnDrawItem(lP) {
        hwndItem := NumGet(lP, 24, "ptr")
        if !this.darkBtnMap.Has(hwndItem)
            return
        info := this.darkBtnMap[hwndItem]
        state := NumGet(lP, 16, "uint")
        hdc := NumGet(lP, 32, "ptr")
        rc := lP + 40

        if (state & 1)
            brush := this.hBrushBtnHot, bgCol := 0x453E3A
        else if (info.active)
            brush := this.hBrushBtnActive, bgCol := 0x5A3F26
        else
            brush := this.hBrushBtn, bgCol := 0x342D2A

        DllCall("FillRect", "ptr", hdc, "ptr", rc, "ptr", brush)
        DllCall("FrameRect", "ptr", hdc, "ptr", rc, "ptr", this.hBrushBorder)
        DllCall("SetBkColor", "ptr", hdc, "uint", bgCol)
        DllCall("SetBkMode", "ptr", hdc, "int", 1)
        DllCall("SetTextColor", "ptr", hdc, "uint", 0xF5F4F4)

        txt := info.ctrl.Text
        DllCall("DrawTextW", "ptr", hdc, "wstr", txt, "int", -1, "ptr", rc, "uint", 0x25)
        return 1
    }

    _LayoutSidebar(w, h) {
        if (!this.vpCtrl)
            return
        vpW := this.panelVisible ? Max(320, w - BlackHoleApp.SIDEBAR_W) : w
        this.vpCtrl.Move(0, 0, vpW, h)
        sx := vpW + 14
        for c in this.sidebarCtrls {
            c.Visible := this.panelVisible
            if (this.panelVisible) {
                c.GetPos(&cx, &cy)
                rel := cx - (this._lastSidebarX ? this._lastSidebarX : sx)
                c.Move(sx + Max(0, rel))
            }
        }
        this._lastSidebarX := sx
    }

    _InitGraphics() {
        if (this.testFailInitGraphics) {
            this.testFailInitGraphics := false
            throw Error("Injected D3D11 init failure")
        }
        WinGetClientPos(, , &cw, &ch, this.vpHwnd)
        this.dx := D3D11Core(this.vpHwnd, cw, ch)

        commonSrc := FileRead(A_ScriptDir "\Common.hlsli", "UTF-8")
        simSrc := commonSrc "`n" FileRead(A_ScriptDir "\Sim.hlsl", "UTF-8")
        renSrc := commonSrc "`n" FileRead(A_ScriptDir "\Render.hlsl", "UTF-8")

        this.csInit := this.dx.CompileShader(simSrc, "CSInitPlanet", "cs_5_0", "Sim.hlsl")
        this.csClearGrid := this.dx.CompileShader(simSrc, "CSClearGrid", "cs_5_0", "Sim.hlsl")
        this.csBuildGrid := this.dx.CompileShader(simSrc, "CSBuildGrid", "cs_5_0", "Sim.hlsl")
        this.csPhys := this.dx.CompileShader(simSrc, "CSPhysics", "cs_5_0", "Sim.hlsl")

        this.vsQuad := this.dx.CompileShader(renSrc, "VSFullscreen", "vs_5_0", "Render.hlsl")
        this.psBlackHole := this.dx.CompileShader(renSrc, "PSBlackHole", "ps_5_0", "Render.hlsl")
        this.vsPartRock := this.dx.CompileShader(renSrc, "VSParticleRock", "vs_5_0", "Render.hlsl")
        this.psPartRock := this.dx.CompileShader(renSrc, "PSParticleRock", "ps_5_0", "Render.hlsl")
        this.vsPartGas := this.dx.CompileShader(renSrc, "VSParticleGas", "vs_5_0", "Render.hlsl")
        this.psPartGas := this.dx.CompileShader(renSrc, "PSParticleGas", "ps_5_0", "Render.hlsl")
        this.psBloom := this.dx.CompileShader(renSrc, "PSBloom", "ps_5_0", "Render.hlsl")
        this.psComposite := this.dx.CompileShader(renSrc, "PSComposite", "ps_5_0", "Render.hlsl")

        this.cbFrame := this.dx.CreateConstantBuffer(512)
        this.sbGridHead := this.dx.CreateStructuredBuffer(BlackHoleApp.GRID_BUCKETS, 4, true, true)
        this.sbStats := this.dx.CreateStructuredBuffer(4, 4, false, true)
        this.stgStats := this.dx.CreateStagingBuffer(16)
        this._AllocParticleBuffers()
    }

    _AllocParticleBuffers(initDataPtr := 0) {
        if (this.sbA)
            this.dx.ReleaseSB(this.sbA)
        if (this.sbB)
            this.dx.ReleaseSB(this.sbB)
        if (this.sbGridNext)
            this.dx.ReleaseSB(this.sbGridNext)
        this.sbA := this.dx.CreateStructuredBuffer(this.particleCount, 64, true, true, initDataPtr)
        this.sbB := this.dx.CreateStructuredBuffer(this.particleCount, 64, true, true)
        this.sbGridNext := this.dx.CreateStructuredBuffer(this.particleCount, 4, true, true)
        this.ping := 0
    }

    _InitPlanetGPU() {
        this.statIntact := this.particleCount
        this.statBroken := 0
        this.statSwallowed := 0
        this._WriteConstants(0.0)
        groups := (this.particleCount + 255) // 256
        this.dx.DispatchCS(this.csInit, this.cbFrame, [], [this.sbA.uav], groups)
        this.ping := 0
    }

    LoadPreset(name) {
        this.currentPreset := name
        this.simTime := 0.0
        this.planetSpin := 0.0
        this.planetRadius := 6.4
        this.planetMass := 1.0
        this.bh2Mass := 0.0
        this.starMass := 0.0
        this.seed := 42.0
        this.planetSpinAxis := [0.18, 0.96, 0.20]
        this.starRadius := 4.8
        this.checkpointMeta := 0
        this.f3ConfirmUntil := 0
        this.showJets := false
        this.ctrlChkJets.Value := 0
        this.SetToolMode(0)

        if (name = "calm") {
            this.planetPos := [0.0, 0.0, 0.0]
            this.planetVel := [0.0, 0.0, 0.0]
            this.bh1Pos := [42.0, 2.0, 0.0]
            this.bh1Mass := 0.0
            this.starPos := [120.0, 40.0, -90.0]
            this.starMass := 1.5
            this.camGoalDist := 17.0
            this.camDist := 17.0
            this.camYaw := 0.45
            this.camPitch := 0.22
            this.followMode := 1
            this.camTarget := [0.0, 0.0, 0.0]
        } else if (name = "grazing") {
            this.planetPos := [-18.0, 0.0, -10.0]
            this.bh1Pos := [22.0, 0.0, 2.0]
            this.bh1Mass := 12.0
            this.planetVel := [0.75, 0.0, 2.05]
            this.camGoalDist := 46.0
            this.camDist := 46.0
            this.camYaw := 0.08
            this.camPitch := 0.36
            this.followMode := 4
            this.camTarget := [2.0, 0.0, -4.0]
        } else if (name = "plunge") {
            this.planetPos := [-14.0, 0.0, -4.0]
            this.bh1Pos := [18.0, 0.0, 0.0]
            this.bh1Mass := 16.0
            this.planetVel := [0.8, 0.0, 0.75]
            this.camGoalDist := 38.0
            this.camDist := 38.0
            this.camYaw := 0.12
            this.camPitch := 0.32
            this.followMode := 4
            this.camTarget := [2.0, 0.0, -2.0]
        } else if (name = "binary") {
            this.planetPos := [0.0, 0.0, -8.0]
            this.bh1Pos := [24.0, 1.5, 4.0]
            this.bh1Mass := 11.0
            this.bh2Pos := [-24.0, -1.5, 8.0]
            this.bh2Mass := 9.0
            this.planetVel := [0.0, 0.0, 2.35]
            this.camGoalDist := 48.0
            this.camDist := 48.0
            this.camYaw := 0.0
            this.camPitch := 0.42
            this.followMode := 4
            this.camTarget := [12.0, 0.75, -2.0]
        } else if (name = "eclipse") {
            this.bh1Pos := [0.0, 0.0, 0.0]
            this.bh1Mass := 14.0
            this.starPos := [0.0, 0.5, 38.0]
            this.starMass := 6.0
            this.starRadius := 4.8
            this.planetPos := [-22.0, 1.0, -10.0]
            this.planetVel := [0.4, 0.0, 2.65]
            this.camGoalDist := 44.0
            this.camDist := 44.0
            this.camYaw := 0.0
            this.camPitch := 0.06
            this.followMode := 2
            this.camTarget := [0.0, 0.0, 0.0]
            this.showJets := true
            this.ctrlChkJets.Value := 1
        }

        this.ctrlMassSlider.Value := Round(this.bh1Mass * 10)
        this.ctrlMassVal.Text := Format("BH Mass: {:.1f}   (Shift+Wheel)", this.bh1Mass)
        this._InitPlanetGPU()
        this._UpdateTelemetry()
    }

    RecenterCamera() {
        this.followMode := (this.bh1Mass > 0.0) ? 4 : 1
        this.camGoalDist := (this.bh1Mass > 0.0) ? 38.0 : 17.5
        this.statusBanner := "View recentered"
        this.bannerTimer := 2.0
    }

    RespawnPlanet() {
        this.seed += 1.0
        this.planetPos := [this.camTarget[1] - 12.0, this.camTarget[2], this.camTarget[3] - 6.0]
        this.planetVel := [0.4, 0.0, 1.8]
        this._InitPlanetGPU()
    }

    SetToolMode(mode) {
        this.toolMode := (this.toolMode = mode) ? 0 : mode
        this.darkBtnMap[this.ctrlBtnSpawnBH.Hwnd].active := (this.toolMode = 1)
        this.darkBtnMap[this.ctrlBtnSpawnStar.Hwnd].active := (this.toolMode = 2)
        this.darkBtnMap[this.ctrlBtnGiveVel.Hwnd].active := (this.toolMode = 3)
        this.ctrlBtnSpawnBH.Text := (this.toolMode = 1) ? "Click Space..." : "Place Hole [B]"
        this.ctrlBtnSpawnStar.Text := (this.toolMode = 2) ? "Click Space..." : "Place Star [G]"
        this.ctrlBtnGiveVel.Text := (this.toolMode = 3) ? "Drag Planet..." : "Give Vel [V]"
        this.ctrlBtnSpawnBH.Redraw(), this.ctrlBtnSpawnStar.Redraw(), this.ctrlBtnGiveVel.Redraw()
    }

    CycleParticleCount() {
        if (this.statBroken > 50 && A_TickCount > this.f3ConfirmUntil) {
            this.f3ConfirmUntil := A_TickCount + 3500
            this.statusBanner := "Press F3 again to switch count (resets)"
            this.bannerTimer := 3.5
            this._UpdateTelemetry()
            return false
        }
        this.f3ConfirmUntil := 0
        counts := [25000, 50000, 100000, 200000]
        next := counts[1]
        for i, c in counts {
            if (c = this.particleCount) {
                next := (i < counts.Length) ? counts[i + 1] : counts[1]
                break
            }
        }
        this._SetParticleCount(next)
        this._InitPlanetGPU()
        return true
    }

    _SetParticleCount(next, initDataPtr := 0) {
        this.particleCount := Max(1000, Min(250000, Integer(next)))
        this.particleScale := (this.particleCount >= 200000) ? 0.058 : ((this.particleCount >= 100000) ? 0.075 : 0.105)
        this.ctrlBtnPart.Text := Format("{}k [F3]", this.particleCount // 1000)
        this._AllocParticleBuffers(initDataPtr)
    }

    TogglePause() {
        this.paused := !this.paused
        this._SyncPauseButton()
        if (this.paused)
            this._SaveCheckpoint()
    }

    _SyncPauseButton() {
        this.ctrlBtnPause.Text := this.paused ? "Resume [Space]" : "Pause [Space]"
        this.darkBtnMap[this.ctrlBtnPause.Hwnd].active := this.paused
        this.ctrlBtnPause.Redraw()
    }

    TogglePanel() {
        this.panelVisible := !this.panelVisible
        WinGetClientPos(, , &cw, &ch, this.hwnd)
        this._LayoutSidebar(cw, ch)
        vpW := this.panelVisible ? Max(320, cw - BlackHoleApp.SIDEBAR_W) : cw
        this.pendingResizeW := vpW
        this.pendingResizeH := ch
    }

    SetFollowMode(m) {
        this.followMode := m
    }

    _SetBHMass(m) {
        this.bh1Mass := Max(0.0, Min(40.0, m))
        this.ctrlMassSlider.Value := Round(this.bh1Mass * 10)
        this.ctrlMassVal.Text := Format("BH Mass: {:.1f}   (Shift+Wheel)", this.bh1Mass)
    }

    _SetKerrSpin(s) {
        this.kerrSpin := Max(0.0, Min(0.95, s))
        this.ctrlSpinSlider.Value := Round(this.kerrSpin * 100)
        this.ctrlSpinVal.Text := Format("Kerr Spin (a): {:.2f}", this.kerrSpin)
    }

    _SetTimeScale(s) {
        this.timeScale := Max(0.05, Min(3.5, s))
        this.ctrlTimeSlider.Value := Round(this.timeScale * 100)
        this.ctrlTimeVal.Text := Format("Time: {:.2f}x   ([ / ])", this.timeScale)
    }

    TakeScreenshot() {
        try {
            DirCreate(A_ScriptDir "\screenshots")
            ts := FormatTime(, "yyyyMMdd_HHmmss")
            out := A_ScriptDir "\screenshots\blackhole_" ts ".png"
            if this.dx.SaveBackBufferPNG(out) {
                this.statusBanner := "Saved: " ts ".png"
                this.bannerTimer := 3.0
                this._UpdateTelemetry()
                return true
            }
        }
        this.statusBanner := "Screenshot Failed (Write Error)"
        this.bannerTimer := 3.0
        this._UpdateTelemetry()
        return false
    }

    _OnResize(minMax, w, h) {
        if (minMax = -1 || w < 128 || h < 128)
            return
        this._LayoutSidebar(w, h)
        vpW := this.panelVisible ? Max(320, w - BlackHoleApp.SIDEBAR_W) : w
        this.pendingResizeW := vpW
        this.pendingResizeH := h
    }

    _OnLButtonDown(wP, lP, hw) {
        if (hw != this.vpHwnd && hw != this.hwnd)
            return
        DllCall("SetFocus", "ptr", this.hwnd)
        x := lP & 0xFFFF
        y := (lP >> 16) & 0xFFFF
        if (x > 32767) x -= 65536
        if (y > 32767) y -= 65536

        if (this.toolMode = 1 || (wP & 0x0008)) {
            this._PlaceBodyAtScreen(x, y, "bh")
            if (this.toolMode = 1)
                this.SetToolMode(0)
            return 0
        }
        if (this.toolMode = 2) {
            this._PlaceBodyAtScreen(x, y, "star")
            this.SetToolMode(0)
            return 0
        }
        if (this.toolMode = 3) {
            this.dragMode := 3
            this.velStartX := x, this.velStartY := y
            DllCall("SetCapture", "ptr", hw)
            return 0
        }
        this.dragMode := 1
        this.lastMouseX := x, this.lastMouseY := y
        DllCall("SetCapture", "ptr", hw)
        return 0
    }

    _OnLButtonUp(lP, hw) {
        if (this.dragMode = 3) {
            x := lP & 0xFFFF
            y := (lP >> 16) & 0xFFFF
            if (x > 32767) x -= 65536
            if (y > 32767) y -= 65536
            dx := x - this.velStartX
            dy := -(y - this.velStartY)
            this.planetVel[1] += (this.camRight[1] * dx + this.camUp[1] * dy) * 0.025
            this.planetVel[2] += (this.camRight[2] * dx + this.camUp[2] * dy) * 0.025
            this.planetVel[3] += (this.camRight[3] * dx + this.camUp[3] * dy) * 0.025
            this.SetToolMode(0)
            this.dragMode := 0
            DllCall("ReleaseCapture")
            return
        }
        if (this.dragMode = 1) {
            this.dragMode := 0
            DllCall("ReleaseCapture")
        }
    }

    _OnRButtonDown(lP, hw) {
        if (hw != this.vpHwnd && hw != this.hwnd)
            return
        DllCall("SetFocus", "ptr", this.hwnd)
        x := lP & 0xFFFF
        y := (lP >> 16) & 0xFFFF
        if (x > 32767) x -= 65536
        if (y > 32767) y -= 65536
        this.dragMode := 2
        this.lastMouseX := x, this.lastMouseY := y
        DllCall("SetCapture", "ptr", hw)
        return 0
    }

    _OnRButtonUp(hw) {
        if (this.dragMode = 2) {
            this.dragMode := 0
            DllCall("ReleaseCapture")
        }
    }

    _OnMouseMove(lP, hw) {
        if (this.dragMode = 0 || this.dragMode = 3)
            return
        x := lP & 0xFFFF
        y := (lP >> 16) & 0xFFFF
        if (x > 32767) x -= 65536
        if (y > 32767) y -= 65536
        dx := x - this.lastMouseX
        dy := y - this.lastMouseY
        this.lastMouseX := x, this.lastMouseY := y

        if (this.dragMode = 1) {
            this.camYaw -= dx * 0.0065
            this.camPitch := Max(-1.48, Min(1.48, this.camPitch + dy * 0.0065))
        } else if (this.dragMode = 2) {
            this.followMode := 3
            scale := Max(0.4, this.camDist) * 0.0022
            this.camTarget[1] -= (this.camRight[1] * dx - this.camUp[1] * dy) * scale
            this.camTarget[2] -= (this.camRight[2] * dx - this.camUp[2] * dy) * scale
            this.camTarget[3] -= (this.camRight[3] * dx - this.camUp[3] * dy) * scale
        }
        return 0
    }

    _OnMouseWheel(wP, hw) {
        MouseGetPos(, , &hoverWin, &hoverCtrl, 2)
        if (hoverWin != this.hwnd)
            return
        if (hoverCtrl != this.vpHwnd && hw != this.vpHwnd && hw != this.hwnd)
            return

        delta := (wP >> 16) & 0xFFFF
        if (delta > 32767) delta -= 65536
        steps := delta / 120.0
        if (steps = 0.0)
            return 0

        if (GetKeyState("Shift", "P")) {
            this._SetBHMass(this.bh1Mass + steps * 1.2)
        } else if (this.followMode = 3) {
            dolly := steps * Max(0.75, this.camDist * 0.16)
            this.camTarget[1] += this.camFwd[1] * dolly
            this.camTarget[2] += this.camFwd[2] * dolly
            this.camTarget[3] += this.camFwd[3] * dolly
        } else {
            this.camGoalDist := Max(1.2, Min(300.0, this.camGoalDist * (0.86 ** steps)))
        }
        return 0
    }

    _OnKeyDown(vk, lP, hw) {
        if (hw != this.hwnd && hw != this.vpHwnd && !WinActive("ahk_id " this.hwnd))
            return
        ctrl := GetKeyState("Control", "P")
        if (vk = 0x20)
            this.TogglePause()
        else if (vk = 0x52)
            this.LoadPreset(this.currentPreset)
        else if (vk = 0x43)
            this.RecenterCamera()
        else if (vk = 0x48)
            this.TogglePanel()
        else if (vk = 0x42)
            this.SetToolMode(1)
        else if (vk = 0x47)
            this.SetToolMode(2)
        else if (vk = 0x56)
            this.SetToolMode(3)
        else if (vk = 0x4E)
            this.RespawnPlanet()
        else if (vk = 0x50)
            this.TakeScreenshot()
        else if (vk = 0xDB)
            this._SetTimeScale(this.timeScale * 0.75)
        else if (vk = 0xDD)
            this._SetTimeScale(this.timeScale * 1.33)
        else if (vk = 0x71) {
            this.physicsMode := !this.physicsMode
            this.ctrlChkPhys.Value := this.physicsMode
        } else if (vk = 0x72)
            this.CycleParticleCount()
        else if (vk = 0x31)
            this.LoadPreset("grazing")
        else if (vk = 0x32)
            this.LoadPreset("calm")
        else if (vk = 0x33)
            this.LoadPreset("plunge")
        else if (vk = 0x34)
            this.LoadPreset("binary")
        else if (vk = 0x35)
            this.LoadPreset("eclipse")
        else if (ctrl && vk = 0x53)
            this.SaveScene()
        else if (ctrl && vk = 0x4F)
            this.LoadScene()
        else if (vk = 0x1B)
            this.running := false
        return 0
    }

    _PlaceBodyAtScreen(sx, sy, which) {
        w := this.dx.width, h := this.dx.height
        ndcX := (sx / w) * 2.0 - 1.0
        ndcY := 1.0 - (sy / h) * 2.0
        fovTan := Tan(this.fovDeg * 0.5 * 3.1415926535 / 180.0)
        aspect := w / h

        rx := this.camFwd[1] + this.camRight[1] * (ndcX * fovTan * aspect) + this.camUp[1] * (ndcY * fovTan)
        ry := this.camFwd[2] + this.camRight[2] * (ndcX * fovTan * aspect) + this.camUp[2] * (ndcY * fovTan)
        rz := this.camFwd[3] + this.camRight[3] * (ndcX * fovTan * aspect) + this.camUp[3] * (ndcY * fovTan)
        len := Sqrt(rx*rx + ry*ry + rz*rz)
        rx /= len, ry /= len, rz /= len

        dx := this.planetPos[1] - this.camPos[1]
        dy := this.planetPos[2] - this.camPos[2]
        dz := this.planetPos[3] - this.camPos[3]
        dist := Max(22.0, Sqrt(dx*dx + dy*dy + dz*dz))
        pos := [this.camPos[1] + rx * dist, this.camPos[2] + ry * dist, this.camPos[3] + rz * dist]

        if (which = "bh") {
            this.bh1Pos := pos
            if (this.bh1Mass <= 0.1)
                this._SetBHMass(12.0)
        } else {
            this.starPos := pos
            if (this.starMass <= 0.1)
                this.starMass := 6.0
        }
    }

    _CalcCRC32(buf, byteLen, offset := 0) {
        return DllCall("ntdll\RtlComputeCrc32", "uint", 0, "ptr", buf.Ptr + offset, "uint", byteLen, "uint")
    }

    _ParseJson(str) {
        pos := 1, len := StrLen(str)
        skipWS() {
            while (pos <= len) {
                ch := SubStr(str, pos, 1)
                if (ch = " " || ch = "`t" || ch = "`r" || ch = "`n")
                    pos += 1
                else
                    break
            }
        }
        parseStr() {
            pos += 1
            out := ""
            while (pos <= len) {
                ch := SubStr(str, pos, 1)
                if (ch = '"') {
                    pos += 1
                    return out
                }
                if (ch = "\") {
                    pos += 1
                    if (pos > len)
                        throw Error("JSON unterminated escape")
                    esc := SubStr(str, pos, 1)
                    if (esc = "n") {
                        out .= "`n"
                    } else if (esc = "r") {
                        out .= "`r"
                    } else if (esc = "t") {
                        out .= "`t"
                    } else if (esc = "u" && pos + 4 <= len) {
                        out .= Chr(Integer("0x" SubStr(str, pos + 1, 4)))
                        pos += 4
                    } else {
                        out .= esc
                    }
                } else {
                    out .= ch
                }
                pos += 1
            }
            throw Error("JSON unterminated string")
        }
        parseVal() {
            skipWS()
            if (pos > len)
                throw Error("JSON unexpected end")
            ch := SubStr(str, pos, 1)
            if (ch = "{") {
                pos += 1
                obj := Map()
                skipWS()
                if (pos <= len && SubStr(str, pos, 1) = "}") {
                    pos += 1
                    return obj
                }
                loop {
                    skipWS()
                    if (pos > len || SubStr(str, pos, 1) != '"')
                        throw Error("JSON expected key at " pos)
                    k := parseStr()
                    skipWS()
                    if (pos > len || SubStr(str, pos, 1) != ":")
                        throw Error("JSON expected ':' after " k)
                    pos += 1
                    obj[k] := parseVal()
                    skipWS()
                    if (pos > len)
                        throw Error("JSON unclosed object")
                    sep := SubStr(str, pos, 1)
                    pos += 1
                    if (sep = "}")
                        return obj
                    if (sep != ",")
                        throw Error("JSON expected ',' or '}' at " pos)
                }
            } else if (ch = "[") {
                pos += 1
                arr := []
                skipWS()
                if (pos <= len && SubStr(str, pos, 1) = "]") {
                    pos += 1
                    return arr
                }
                loop {
                    arr.Push(parseVal())
                    skipWS()
                    if (pos > len)
                        throw Error("JSON unclosed array")
                    sep := SubStr(str, pos, 1)
                    pos += 1
                    if (sep = "]")
                        return arr
                    if (sep != ",")
                        throw Error("JSON expected ',' or ']' at " pos)
                }
            } else if (ch = '"') {
                return parseStr()
            } else if (SubStr(str, pos, 4) = "true") {
                pos += 4
                return 1
            } else if (SubStr(str, pos, 5) = "false") {
                pos += 5
                return 0
            } else if (SubStr(str, pos, 4) = "null") {
                pos += 4
                return 0
            } else if RegExMatch(SubStr(str, pos, 48), "^-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?", &m) {
                pos += StrLen(m[0])
                return InStr(m[0], ".") || InStr(m[0], "e") || InStr(m[0], "E") ? Float(m[0]) : Integer(m[0])
            }
            throw Error("JSON unexpected token at " pos)
        }
        res := parseVal()
        skipWS()
        if (pos <= len)
            throw Error("JSON trailing characters at " pos)
        if !(res is Map)
            throw Error("JSON root must be an object")
        return res
    }

    _SerializeScene(snapId, crc32, snapFileName := "", hasSnap := 1) {
        j := Format(
            '{"schemaVersion":2,"preset":"{}","particleCount":{},"simTime":{:.4f},"planetSpin":{:.4f},"seed":{:.4f},"starRadius":{:.4f},"paused":{},"toolMode":{},"statIntact":{},"statBroken":{},"statSwallowed":{},"hasSnapshot":{},"snapshotId":"{}","snapshotCrc32":{:.0f},"snapshotFile":"{}"',
            this.currentPreset, this.particleCount, this.simTime, this.planetSpin,
            this.seed, this.starRadius, this.paused ? 1 : 0, this.toolMode,
            this.statIntact, this.statBroken, this.statSwallowed, hasSnap, snapId, Float(crc32), snapFileName
        )
        j .= Format(
            ',"bh1Pos":[{:.4f},{:.4f},{:.4f}],"bh1Mass":{:.4f},"bh2Pos":[{:.4f},{:.4f},{:.4f}],"bh2Mass":{:.4f},"starPos":[{:.4f},{:.4f},{:.4f}],"starMass":{:.4f}',
            this.bh1Pos[1], this.bh1Pos[2], this.bh1Pos[3], this.bh1Mass,
            this.bh2Pos[1], this.bh2Pos[2], this.bh2Pos[3], this.bh2Mass,
            this.starPos[1], this.starPos[2], this.starPos[3], this.starMass
        )
        j .= Format(
            ',"planetPos":[{:.4f},{:.4f},{:.4f}],"planetVel":[{:.4f},{:.4f},{:.4f}],"planetSpinAxis":[{:.4f},{:.4f},{:.4f}],"planetRadius":{:.4f},"planetMass":{:.4f},"gravityG":{:.4f},"cohesionStrength":{:.4f},"rocheSensitivity":{:.4f}',
            this.planetPos[1], this.planetPos[2], this.planetPos[3],
            this.planetVel[1], this.planetVel[2], this.planetVel[3],
            this.planetSpinAxis[1], this.planetSpinAxis[2], this.planetSpinAxis[3],
            this.planetRadius, this.planetMass, this.gravityG, this.cohesionStrength, this.rocheSensitivity
        )
        j .= Format(
            ',"camPos":[{:.4f},{:.4f},{:.4f}],"camTarget":[{:.4f},{:.4f},{:.4f}],"camYaw":{:.5f},"camPitch":{:.5f},"camDist":{:.4f},"camGoalDist":{:.4f},"followMode":{}',
            this.camPos[1], this.camPos[2], this.camPos[3],
            this.camTarget[1], this.camTarget[2], this.camTarget[3],
            this.camYaw, this.camPitch, this.camDist, this.camGoalDist, this.followMode
        )
        j .= Format(
            ',"timeScale":{:.4f},"exposure":{:.4f},"bloomIntensity":{:.4f},"kerrSpin":{:.4f},"physicsMode":{},"collisionsOn":{},"showDisk":{},"showLensing":{},"showJets":{}',
            this.timeScale, this.exposure, this.bloomIntensity, this.kerrSpin,
            this.physicsMode ? 1 : 0, this.collisionsOn ? 1 : 0,
            this.showDisk ? 1 : 0, this.showLensing ? 1 : 0, this.showJets ? 1 : 0
        ) . "}"
        return j
    }

    _SaveCheckpoint() {
        if (!this.dx || !this.dx.ctx || !this.sbA || !this.sbB)
            return false
        bytes := this.particleCount * 64
        activeSB := (this.ping = 0) ? this.sbA : this.sbB
        buf := Buffer(bytes, 0)
        stg := 0
        try {
            stg := this.dx.CreateStagingBuffer(bytes)
            if !this.dx.ReadbackBuffer(activeSB.buf, stg, bytes, buf)
                return false
        } catch {
            return false
        } finally {
            if (stg)
                this.dx.SafeRelease(stg)
        }
        this.checkpointBuf := buf
        this.checkpointMeta := {
            particleCount: this.particleCount,
            simTime: this.simTime,
            planetSpin: this.planetSpin,
            planetPos: [this.planetPos[1], this.planetPos[2], this.planetPos[3]],
            planetVel: [this.planetVel[1], this.planetVel[2], this.planetVel[3]],
            statIntact: this.statIntact,
            statBroken: this.statBroken,
            statSwallowed: this.statSwallowed
        }
        return true
    }

    SaveScene(pathOverride := "") {
        path := pathOverride ? pathOverride : FileSelect("S16", A_ScriptDir "\scenes\scene.json", "Save BLACK HOLE.ahk Scene", "JSON (*.json)")
        if !path
            return false
        SplitPath(path, , &dir)
        if (dir) {
            try DirCreate(dir)
            catch {
                this.statusBanner := "Save Failed: Cannot Create Dir"
                this.bannerTimer := 3.0
                this._UpdateTelemetry()
                return false
            }
        }
        baseNoExt := RegExReplace(path, "i)\.json$", "")
        oldBinPath := ""
        if FileExist(path) {
            try {
                oldObj := this._ParseJson(FileRead(path, "UTF-8"))
                if (oldObj.Has("snapshotFile") && !InStr(oldObj["snapshotFile"], "\") && !InStr(oldObj["snapshotFile"], "/") && !InStr(oldObj["snapshotFile"], ".."))
                    oldBinPath := (dir ? dir "\" : "") oldObj["snapshotFile"]
            }
        }

        bytes := this.particleCount * 64
        activeSB := (this.ping = 0) ? this.sbA : this.sbB
        snapBuf := Buffer(24 + bytes, 0)
        stg := 0
        try {
            stg := this.dx.CreateStagingBuffer(bytes)
            if !this.dx.ReadbackBuffer(activeSB.buf, stg, bytes, snapBuf.Ptr + 24)
                throw Error("GPU readback failed")
        } catch as e {
            this.statusBanner := "Save Failed: " e.Message
            this.bannerTimer := 3.0
            this._UpdateTelemetry()
            return false
        } finally {
            if (stg)
                this.dx.SafeRelease(stg)
        }

        crc := this._CalcCRC32(snapBuf, bytes, 24)
        snapIdHi := (A_TickCount & 0xFFFFFFFF)
        snapIdLo := Random(1, 0x7FFFFFFF)
        snapIdStr := Format("{:08X}{:08X}", snapIdHi, snapIdLo)
        NumPut("uint", 0x50534842, snapBuf, 0) ; "BHSP"
        NumPut("uint", 2, snapBuf, 4)          ; v2 header (24 bytes)
        NumPut("uint", this.particleCount, snapBuf, 8)
        NumPut("uint", crc, snapBuf, 12)
        NumPut("uint", snapIdLo, snapBuf, 16)
        NumPut("uint", snapIdHi, snapBuf, 20)

        newBinPath := baseNoExt "." snapIdStr ".particles.bin"
        SplitPath(newBinPath, &newBinName)
        binTmp := newBinPath ".tmp"
        jsonTmp := path ".tmp"
        json := this._SerializeScene(snapIdStr, crc, newBinName, 1)

        try {
            parsed := this._ParseJson(json)
            if (!parsed.Has("showJets") || parsed["snapshotId"] != snapIdStr || parsed["snapshotFile"] != newBinName)
                throw Error("Serialized JSON verification mismatch")

            ; Phase 1: write unique new binary snapshot (previous .json and old .bin stay untouched)
            fBin := FileOpen(binTmp, "w")
            if !fBin
                throw Error("Cannot write binary temp")
            try fBin.RawWrite(snapBuf, 24 + bytes)
            finally fBin.Close()
            if (FileGetSize(binTmp) != 24 + bytes)
                throw Error("Binary temp size mismatch")
            FileMove(binTmp, newBinPath, 1)

            if (this.testFailSaveAfterBin) {
                this.testFailSaveAfterBin := false
                throw Error("Injected JSON write failure after binary commit")
            }

            ; Phase 2: write temp JSON & atomically replace only the JSON manifest
            if FileExist(jsonTmp)
                FileDelete(jsonTmp)
            FileAppend(json, jsonTmp, "UTF-8")
            if (FileGetSize(jsonTmp) < 32)
                throw Error("JSON temp write incomplete")
            FileMove(jsonTmp, path, 1)

            ; Phase 3: cleanup superseded old binary snapshot only after new JSON is live
            if (oldBinPath != "" && oldBinPath != newBinPath && FileExist(oldBinPath))
                try FileDelete(oldBinPath)
        } catch as e {
            try {
                if FileExist(binTmp)
                    FileDelete(binTmp)
                if FileExist(newBinPath)
                    FileDelete(newBinPath)
                if FileExist(jsonTmp)
                    FileDelete(jsonTmp)
            }
            this.statusBanner := "Save Failed (Preserved Previous)"
            this.bannerTimer := 3.0
            this._UpdateTelemetry()
            return false
        }

        this.statusBanner := "Saved Atomic Snapshot (" (crc & 0xFFFFFFFF) ")"
        this.bannerTimer := 2.5
        this._UpdateTelemetry()
        return true
    }

    _ReqVec3(obj, key, defaultArr) {
        if !obj.Has(key)
            return [defaultArr[1], defaultArr[2], defaultArr[3]]
        v := obj[key]
        if !(v is Array) || v.Length != 3
            throw Error("Invalid vec3 field: " key)
        x := Float(v[1]), y := Float(v[2]), z := Float(v[3])
        if (Abs(x) > 1e12 || Abs(y) > 1e12 || Abs(z) > 1e12)
            throw Error("Out-of-range vec3 field: " key)
        return [x, y, z]
    }

    _OptFloat(obj, key, defVal, minV := -1e9, maxV := 1e9) {
        if !obj.Has(key)
            return defVal
        v := Float(obj[key])
        if (v != v || v < minV || v > maxV)
            throw Error("Out-of-range float: " key)
        return v
    }

    _OptInt(obj, key, defVal, minV := -2147483647, maxV := 2147483647) {
        if !obj.Has(key)
            return defVal
        v := Integer(obj[key])
        if (v < minV || v > maxV)
            throw Error("Out-of-range int: " key)
        return v
    }

    _OptBool(obj, key, defVal) {
        if !obj.Has(key)
            return defVal ? 1 : 0
        return (Integer(obj[key]) != 0) ? 1 : 0
    }

    LoadScene(pathOverride := "") {
        path := pathOverride ? pathOverride : FileSelect(3, A_ScriptDir "\scenes", "Load BLACK HOLE.ahk Scene", "JSON (*.json)")
        if !path || !FileExist(path)
            return false

        try {
            txt := FileRead(path, "UTF-8")
            obj := this._ParseJson(txt)
            hasSnap := obj.Has("hasSnapshot") ? (Integer(obj["hasSnapshot"]) != 0) : false
            newCount := obj.Has("particleCount") ? Integer(obj["particleCount"]) : this.particleCount
            if (newCount < 1000 || newCount > 250000)
                throw Error("particleCount out of bounds (1000..250000)")

            ; Stage & validate ALL fields + binary snapshot BEFORE any mutation
            st := {
                preset: obj.Has("preset") ? String(obj["preset"]) : this.currentPreset,
                hasSnap: hasSnap,
                newCount: newCount,
                bh1Mass: this._OptFloat(obj, "bh1Mass", this.bh1Mass, 0.0, 100.0),
                bh2Mass: this._OptFloat(obj, "bh2Mass", this.bh2Mass, 0.0, 100.0),
                starMass: this._OptFloat(obj, "starMass", this.starMass, 0.0, 100.0),
                planetRadius: this._OptFloat(obj, "planetRadius", this.planetRadius, 0.5, 50.0),
                planetMass: this._OptFloat(obj, "planetMass", this.planetMass, 0.1, 100.0),
                seed: this._OptFloat(obj, "seed", this.seed, -1e6, 1e6),
                starRadius: this._OptFloat(obj, "starRadius", this.starRadius, 0.5, 50.0),
                gravityG: this._OptFloat(obj, "gravityG", this.gravityG, 0.0, 1000.0),
                cohesionStrength: this._OptFloat(obj, "cohesionStrength", this.cohesionStrength, 0.0, 1000.0),
                rocheSensitivity: this._OptFloat(obj, "rocheSensitivity", this.rocheSensitivity, 0.01, 100.0),
                camYaw: this._OptFloat(obj, "camYaw", this.camYaw, -1000.0, 1000.0),
                camPitch: Max(-1.48, Min(1.48, this._OptFloat(obj, "camPitch", this.camPitch, -3.15, 3.15))),
                camDist: this._OptFloat(obj, "camDist", this.camDist, 1.2, 500.0),
                camGoalDist: this._OptFloat(obj, "camGoalDist", this.camGoalDist, 1.2, 500.0),
                followMode: this._OptInt(obj, "followMode", this.followMode, 1, 4),
                timeScale: Max(0.05, Min(3.5, this._OptFloat(obj, "timeScale", this.timeScale, 0.01, 10.0))),
                exposure: Max(0.4, Min(2.6, this._OptFloat(obj, "exposure", this.exposure, 0.1, 10.0))),
                bloomIntensity: Max(0.0, Min(1.5, this._OptFloat(obj, "bloomIntensity", this.bloomIntensity, 0.0, 5.0))),
                kerrSpin: Max(0.0, Min(0.95, this._OptFloat(obj, "kerrSpin", this.kerrSpin, 0.0, 0.99))),
                physicsMode: this._OptBool(obj, "physicsMode", this.physicsMode),
                collisionsOn: this._OptBool(obj, "collisionsOn", this.collisionsOn),
                showDisk: this._OptBool(obj, "showDisk", this.showDisk),
                showLensing: this._OptBool(obj, "showLensing", this.showLensing),
                showJets: this._OptBool(obj, "showJets", this.showJets),
                paused: this._OptBool(obj, "paused", this.paused),
                toolMode: this._OptInt(obj, "toolMode", this.toolMode, 0, 3),
                simTime: this._OptFloat(obj, "simTime", 0.0, 0.0, 1e8),
                planetSpin: this._OptFloat(obj, "planetSpin", 0.0, -1e8, 1e8),
                statIntact: this._OptInt(obj, "statIntact", newCount, 0, newCount),
                statBroken: this._OptInt(obj, "statBroken", 0, 0, newCount),
                statSwallowed: this._OptInt(obj, "statSwallowed", 0, 0, newCount),
                bh1Pos: this._ReqVec3(obj, "bh1Pos", this.bh1Pos),
                bh2Pos: this._ReqVec3(obj, "bh2Pos", this.bh2Pos),
                starPos: this._ReqVec3(obj, "starPos", this.starPos),
                planetPos: this._ReqVec3(obj, "planetPos", this.planetPos),
                planetVel: this._ReqVec3(obj, "planetVel", this.planetVel),
                spinAxis: this._ReqVec3(obj, "planetSpinAxis", this.planetSpinAxis),
                camPos: this._ReqVec3(obj, "camPos", this.camPos),
                camTarget: this._ReqVec3(obj, "camTarget", this.camTarget),
                snapBuf: 0
            }

            expectBytes := newCount * 64
            if (hasSnap) {
                if (expectBytes > 250000 * 64)
                    throw Error("Snapshot byte cap exceeded")
                SplitPath(path, , &jsonDir)
                if (obj.Has("snapshotFile")) {
                    sf := String(obj["snapshotFile"])
                    if (sf = "" || InStr(sf, "\") || InStr(sf, "/") || InStr(sf, ".."))
                        throw Error("Invalid snapshotFile name")
                    binPath := (jsonDir ? jsonDir "\" : "") sf
                } else {
                    binPath := RegExReplace(path, "i)\.json$", "") ".particles.bin"
                }
                if !FileExist(binPath)
                    throw Error("Missing snapshot binary")
                sz := FileGetSize(binPath)
                if (sz != 24 + expectBytes)
                    throw Error("Snapshot binary size mismatch")
                snapBuf := Buffer(sz, 0)
                f := FileOpen(binPath, "r")
                if !f
                    throw Error("Cannot open snapshot binary")
                try f.RawRead(snapBuf, sz)
                finally f.Close()

                magic := NumGet(snapBuf, 0, "uint")
                ver := NumGet(snapBuf, 4, "uint")
                hdrCount := NumGet(snapBuf, 8, "uint")
                hdrCrc := NumGet(snapBuf, 12, "uint")
                hdrLo := NumGet(snapBuf, 16, "uint")
                hdrHi := NumGet(snapBuf, 20, "uint")
                hdrSnapId := Format("{:08X}{:08X}", hdrHi, hdrLo)
                if (magic != 0x50534842 || ver != 2 || hdrCount != newCount)
                    throw Error("Incompatible snapshot header/version")
                if !obj.Has("snapshotId") || String(obj["snapshotId"]) != hdrSnapId
                    throw Error("JSON/binary snapshotId mismatch")
                calcCrc := this._CalcCRC32(snapBuf, expectBytes, 24)
                if (calcCrc != hdrCrc)
                    throw Error("Snapshot CRC32 mismatch")
                if obj.Has("snapshotCrc32") && (Integer(obj["snapshotCrc32"]) != calcCrc)
                    throw Error("JSON CRC32 mismatch")
                st.snapBuf := snapBuf
            }
        } catch as e {
            this.statusBanner := "Load Failed: " SubStr(e.Message, 1, 32)
            this.bannerTimer := 4.0
            this._UpdateTelemetry()
            return false
        }

        ; Commit validated state atomically (zero untrusted conversions below)
        this.currentPreset := st.preset
        if obj.Has("bh1Mass")
            this._SetBHMass(st.bh1Mass)
        this.bh1Pos := st.bh1Pos
        this.bh2Mass := st.bh2Mass
        this.bh2Pos := st.bh2Pos
        this.starMass := st.starMass
        this.starPos := st.starPos
        this.planetPos := st.planetPos
        this.planetVel := st.planetVel
        this.planetSpinAxis := st.spinAxis
        this.planetRadius := st.planetRadius
        this.planetMass := st.planetMass
        this.seed := st.seed
        this.starRadius := st.starRadius
        this.gravityG := st.gravityG
        this.cohesionStrength := st.cohesionStrength
        this.rocheSensitivity := st.rocheSensitivity
        this.camPos := st.camPos
        this.camTarget := st.camTarget
        this.camGoalTarget := [st.camTarget[1], st.camTarget[2], st.camTarget[3]]
        this.camYaw := st.camYaw
        this.camPitch := st.camPitch
        this.camDist := st.camDist
        this.camGoalDist := st.camGoalDist
        this.followMode := st.followMode
        this._SetTimeScale(st.timeScale)
        this.exposure := st.exposure
        this.ctrlExpSlider.Value := Round(st.exposure * 100.0)
        this.bloomIntensity := st.bloomIntensity
        this.ctrlBloomSlider.Value := Round(st.bloomIntensity * 100.0)
        this._SetKerrSpin(st.kerrSpin)
        this.physicsMode := (st.physicsMode != 0)
        this.ctrlChkPhys.Value := this.physicsMode
        this.collisionsOn := (st.collisionsOn != 0)
        this.ctrlChkCols.Value := this.collisionsOn
        this.showDisk := (st.showDisk != 0)
        this.ctrlChkDisk.Value := this.showDisk
        this.showLensing := (st.showLensing != 0)
        this.ctrlChkLens.Value := this.showLensing
        this.showJets := (st.showJets != 0)
        this.ctrlChkJets.Value := this.showJets
        this.paused := (st.paused != 0)
        this._SyncPauseButton()
        this.SetToolMode(st.toolMode)
        this.simTime := st.simTime
        this.planetSpin := st.planetSpin

        if (st.hasSnap && st.snapBuf) {
            this._SetParticleCount(st.newCount, st.snapBuf.Ptr + 24)
            this.statIntact := st.statIntact
            this.statBroken := st.statBroken
            this.statSwallowed := st.statSwallowed
            this.statusBanner := "Loaded Verified Snapshot"
        } else {
            if (st.newCount != this.particleCount)
                this._SetParticleCount(st.newCount)
            this._InitPlanetGPU()
            this.statusBanner := "Loaded Scene Preset"
        }
        this.bannerTimer := 2.5
        this._UpdateTelemetry()
        return true
    }

    _UpdateCamera(realDt) {
        if (this.followMode = 1)
            this.camGoalTarget := [this.planetPos[1], this.planetPos[2], this.planetPos[3]]
        else if (this.followMode = 2 && this.bh1Mass > 0.0)
            this.camGoalTarget := [this.bh1Pos[1], this.bh1Pos[2], this.bh1Pos[3]]
        else if (this.followMode = 4 && this.bh1Mass > 0.0)
            this.camGoalTarget := [
                (this.planetPos[1] + this.bh1Pos[1]) * 0.5,
                (this.planetPos[2] + this.bh1Pos[2]) * 0.5,
                (this.planetPos[3] + this.bh1Pos[3]) * 0.5
            ]

        if (this.followMode != 3) {
            alpha := 1.0 - Exp(-realDt * 8.0)
            this.camTarget[1] += (this.camGoalTarget[1] - this.camTarget[1]) * alpha
            this.camTarget[2] += (this.camGoalTarget[2] - this.camTarget[2]) * alpha
            this.camTarget[3] += (this.camGoalTarget[3] - this.camTarget[3]) * alpha
        }
        this.camDist += (this.camGoalDist - this.camDist) * (1.0 - Exp(-realDt * 14.0))

        cp := Cos(this.camPitch), sp := Sin(this.camPitch)
        cy := Cos(this.camYaw), sy := Sin(this.camYaw)
        ox := cp * sy * this.camDist
        oy := sp * this.camDist
        oz := -cp * cy * this.camDist

        this.camPos := [this.camTarget[1] + ox, this.camTarget[2] + oy, this.camTarget[3] + oz]
        fx := -ox, fy := -oy, fz := -oz
        fl := Sqrt(fx*fx + fy*fy + fz*fz)
        fx /= fl, fy /= fl, fz /= fl
        this.camFwd := [fx, fy, fz]

        rx := fz, ry := 0.0, rz := -fx
        rl := Sqrt(rx*rx + rz*rz)
        if (rl < 1e-5) {
            rx := 1.0, rz := 0.0, rl := 1.0
        }
        rx /= rl, rz /= rl
        this.camRight := [rx, 0.0, rz]

        ux := fy * rz
        uy := fz * rx - fx * rz
        uz := -fy * rx
        this.camUp := [ux, uy, uz]

        if (WinActive("ahk_id " this.hwnd)) {
            moveSpd := Max(4.0, this.camDist * 0.85) * realDt
            if (GetKeyState("Shift", "P"))
                moveSpd *= 2.5
            mx := 0.0, my := 0.0, mz := 0.0
            moved := false
            if (GetKeyState("W", "P"))
                mx += fx*moveSpd, my += fy*moveSpd, mz += fz*moveSpd, moved := true
            if (GetKeyState("S", "P"))
                mx -= fx*moveSpd, my -= fy*moveSpd, mz -= fz*moveSpd, moved := true
            if (GetKeyState("D", "P"))
                mx += rx*moveSpd, mz += rz*moveSpd, moved := true
            if (GetKeyState("A", "P"))
                mx -= rx*moveSpd, mz -= rz*moveSpd, moved := true
            if (GetKeyState("E", "P"))
                my += moveSpd, moved := true
            if (GetKeyState("Q", "P"))
                my -= moveSpd, moved := true
            if (moved) {
                this.followMode := 3
                this.camTarget[1] += mx, this.camTarget[2] += my, this.camTarget[3] += mz
                this.camPos[1] += mx, this.camPos[2] += my, this.camPos[3] += mz
            }
        }
    }

    _StepPlanetCenter(dt) {
        if (dt <= 0.0)
            return
        acc := this._ComputeCOMAccel(this.planetPos)
        halfDt := 0.5 * dt
        vxHalf := this.planetVel[1] + acc[1] * halfDt
        vyHalf := this.planetVel[2] + acc[2] * halfDt
        vzHalf := this.planetVel[3] + acc[3] * halfDt

        this.planetPos[1] += vxHalf * dt
        this.planetPos[2] += vyHalf * dt
        this.planetPos[3] += vzHalf * dt

        acc2 := this._ComputeCOMAccel(this.planetPos)
        this.planetVel[1] := vxHalf + acc2[1] * halfDt
        this.planetVel[2] := vyHalf + acc2[2] * halfDt
        this.planetVel[3] := vzHalf + acc2[3] * halfDt
        this.planetSpin += 0.45 * dt
    }

    _ComputeCOMAccel(pos) {
        ax := 0.0, ay := 0.0, az := 0.0
        eps2 := this.softeningEps * this.softeningEps
        bodies := [[this.bh1Pos, this.bh1Mass, true], [this.bh2Pos, this.bh2Mass, false], [this.starPos, this.starMass, false]]
        for body in bodies {
            m := body[2]
            if (m <= 0.0)
                continue
            dx := body[1][1] - pos[1]
            dy := body[1][2] - pos[2]
            dz := body[1][3] - pos[3]
            r2 := dx*dx + dy*dy + dz*dz
            denom := (r2 + eps2) ** 1.5
            pw := 1.0
            if (body[3] && this.physicsMode) {
                r := Sqrt(Max(r2, 1e-8))
                rs := m * this.rsScale
                pw := (r2 / Max((r - rs) * (r - rs), 0.12 * rs * rs)) * (r2 + eps2) / Max(r2, 1e-5)
            }
            k := (this.gravityG * m / Max(denom, 1e-8)) * pw
            ax += dx * k, ay += dy * k, az += dz * k
        }
        return [ax, ay, az]
    }

    _WriteConstants(simDt) {
        b := this.cbData
        fovTan := Tan(this.fovDeg * 0.5 * 3.1415926535 / 180.0)
        aspect := this.dx.width / this.dx.height
        flags := (this.paused ? 1 : 0) | (this.showDisk ? 2 : 0) | (this.showLensing ? 4 : 0) | (this.physicsMode ? 8 : 0)
        jetPow := 0.65 + 1.8 * Min(1.0, this.statSwallowed / Max(1.0, this.particleCount * 0.08))
        intactFrac := Max(0.0, Min(1.0, this.statIntact / Max(1.0, Float(this.particleCount))))

        this._PutF4(b, 0,   this.camPos[1], this.camPos[2], this.camPos[3], this.elapsed)
        this._PutF4(b, 16,  this.camRight[1], this.camRight[2], this.camRight[3], simDt)
        this._PutF4(b, 32,  this.camUp[1], this.camUp[2], this.camUp[3], fovTan)
        this._PutF4(b, 48,  this.camFwd[1], this.camFwd[2], this.camFwd[3], aspect)
        this._PutF4(b, 64,  this.bh1Pos[1], this.bh1Pos[2], this.bh1Pos[3], this.bh1Mass)
        this._PutF4(b, 80,  this.bh2Pos[1], this.bh2Pos[2], this.bh2Pos[3], this.bh2Mass)
        this._PutF4(b, 96,  this.planetPos[1], this.planetPos[2], this.planetPos[3], this.planetRadius)
        this._PutF4(b, 112, this.planetVel[1], this.planetVel[2], this.planetVel[3], this.planetSpin)
        this._PutF4(b, 128, this.planetSpinAxis[1], this.planetSpinAxis[2], this.planetSpinAxis[3], this.planetMass)
        this._PutF4(b, 144, Float(this.particleCount), this.seed, this.nearZ, this.farZ)
        this._PutF4(b, 160, this.rsScale, this.gravityG, this.softeningEps, this.cohesionStrength)
        this._PutF4(b, 176, this.rocheSensitivity, this.diskSwirl, this.heatRate, this.coolRate)
        this._PutF4(b, 192, this.exposure, this.bloomIntensity, this.particleScale, Float(flags))
        this._PutF4(b, 208, Float(this.dx.width), Float(this.dx.height), 1.65, 6.8)
        this._PutF4(b, 224, this.dopplerStrength, this.bhSpinDir, this.starDensity, 0.23)
        this._PutF4(b, 240, this.starPos[1], this.starPos[2], this.starPos[3], this.starMass)
        this._PutF4(b, 256, this.starRadius, this.kerrSpin, this.showJets ? 1.0 : 0.0, jetPow)
        this._PutF4(b, 272, this.collisionsOn ? 1.0 : 0.0, 4.5, 0.55, intactFrac)

        this.dx.UpdateCB(this.cbFrame, b)
    }

    _PutF4(buf, off, x, y, z, w) {
        NumPut("float", x, buf, off)
        NumPut("float", y, buf, off + 4)
        NumPut("float", z, buf, off + 8)
        NumPut("float", w, buf, off + 12)
    }

    _StepPhysicsGPU(stepDt, pollStats := false) {
        dx := this.dx
        this._WriteConstants(stepDt)
        src := (this.ping = 0) ? this.sbA : this.sbB
        dst := (this.ping = 0) ? this.sbB : this.sbA
        groups := (this.particleCount + 255) // 256

        dx.DispatchCS(this.csClearGrid, this.cbFrame, [], [0, this.sbGridHead.uav, 0, this.sbStats.uav], (BlackHoleApp.GRID_BUCKETS + 255) // 256)
        if (this.collisionsOn) {
            dx.DispatchCS(this.csBuildGrid, this.cbFrame, [src.srv], [0, this.sbGridHead.uav, this.sbGridNext.uav], groups)
        }
        dx.DispatchCS(this.csPhys, this.cbFrame, [src.srv, this.sbGridHead.srv, this.sbGridNext.srv], [dst.uav, 0, 0, this.sbStats.uav], groups)
        this.ping := 1 - this.ping

        if (pollStats) {
            dx.ReadbackBuffer(this.sbStats.buf, this.stgStats, 16, this.statsReadBuf)
            this.statIntact := NumGet(this.statsReadBuf, 0, "uint")
            this.statBroken := NumGet(this.statsReadBuf, 4, "uint")
            this.statSwallowed := NumGet(this.statsReadBuf, 8, "uint")
        }
    }

    _RecoverFromPresentError(presentRes) {
        if (this.recoveryState = "RECOVERING" || this.recoveryState = "FAILED")
            return false
        if (A_TickCount - this.lastRecoveryTick < 15000 && this.recoveryAttempts >= 3) {
            this.recoveryState := "FAILED"
            this.paused := true
            this._SyncPauseButton()
            this.statusBanner := "GPU Failed (>3x) — Paused"
            this.bannerTimer := 8.0
            this._UpdateTelemetry()
            return false
        }
        if (A_TickCount - this.lastRecoveryTick >= 15000)
            this.recoveryAttempts := 0
        this.recoveryAttempts += 1
        this.lastRecoveryTick := A_TickCount
        this.recoveryState := "RECOVERING"

        try {
            this._ReleaseGraphics()
            this._InitGraphics()
            if (this.checkpointBuf && this.checkpointMeta && this.checkpointMeta.particleCount = this.particleCount) {
                m := this.checkpointMeta
                this.simTime := m.simTime
                this.planetSpin := m.planetSpin
                this.planetPos := [m.planetPos[1], m.planetPos[2], m.planetPos[3]]
                this.planetVel := [m.planetVel[1], m.planetVel[2], m.planetVel[3]]
                this.statIntact := m.statIntact
                this.statBroken := m.statBroken
                this.statSwallowed := m.statSwallowed
                this._SetParticleCount(this.particleCount, this.checkpointBuf.Ptr)
                this.statusBanner := "GPU Recovered (Checkpoint)"
            } else {
                this.paused := true
                this._SyncPauseButton()
                this._InitPlanetGPU()
                this.statusBanner := "GPU Reset (No Checkpoint — Paused)"
            }
            this.bannerTimer := 4.5
            this.recoveryState := "OK"
            this._UpdateTelemetry()
            return true
        } catch as e {
            this.recoveryState := "FAILED"
            this.paused := true
            this._SyncPauseButton()
            this.statusBanner := "GPU Recovery Failed: " SubStr(e.Message, 1, 20)
            this.bannerTimer := 8.0
            this._UpdateTelemetry()
            return false
        }
    }

    _RenderFrame(simSteps, stepDt, pollStats := false) {
        if (this.recoveryState = "FAILED" || !this.dx)
            return
        dx := this.dx
        ctx := dx.ctx

        dx.BeginFrame()
        if (simSteps > 0) {
            loop simSteps {
                doPoll := pollStats && (A_Index = simSteps)
                this._StepPhysicsGPU(stepDt, doPoll)
            }
        } else {
            this._WriteConstants(0.0)
        }
        activeSB := (this.ping = 0) ? this.sbA : this.sbB

        ComCall(D3D11Core.VT_CTX_CLEARRTV, ctx, "ptr", dx.hdrRTV, "ptr", dx.clearBlack, "uptr")
        ComCall(D3D11Core.VT_CTX_CLEARDSV, ctx, "ptr", dx.depthDSV, "uint", 1, "float", 1.0, "uchar", 0, "uptr")
        NumPut("ptr", dx.hdrRTV, dx.rtvArr1, 0)
        ComCall(D3D11Core.VT_CTX_OMSETRT, ctx, "uint", 1, "ptr", dx.rtvArr1, "ptr", dx.depthDSV, "uptr")
        ComCall(D3D11Core.VT_CTX_RSSetState, ctx, "ptr", dx.rsNoCull, "uptr")
        ComCall(D3D11Core.VT_CTX_RSSetViewports, ctx, "uint", 1, "ptr", dx.vpFull, "uptr")
        ComCall(D3D11Core.VT_CTX_OMSETBLEND, ctx, "ptr", dx.blendOpaque, "ptr", 0, "uint", 0xFFFFFFFF, "uptr")
        ComCall(D3D11Core.VT_CTX_OMSETDS, ctx, "ptr", dx.dsDepthWrite, "uint", 0, "uptr")
        ComCall(D3D11Core.VT_CTX_IASETINPUTLAYOUT, ctx, "ptr", 0, "uptr")

        NumPut("ptr", this.cbFrame, dx.cbArr1, 0)
        ComCall(D3D11Core.VT_CTX_VSSETCB, ctx, "uint", 0, "uint", 1, "ptr", dx.cbArr1, "uptr")
        ComCall(D3D11Core.VT_CTX_PSSETCB, ctx, "uint", 0, "uint", 1, "ptr", dx.cbArr1, "uptr")

        ; Pass A: background + black hole + analytic planet
        ComCall(D3D11Core.VT_CTX_IASETTOPOLOGY, ctx, "int", D3D11Core.TOPOLOGY_TRILIST, "uptr")
        ComCall(D3D11Core.VT_CTX_VSSETSHADER, ctx, "ptr", this.vsQuad, "ptr", 0, "uint", 0, "uptr")
        ComCall(D3D11Core.VT_CTX_PSSETSHADER, ctx, "ptr", this.psBlackHole, "ptr", 0, "uint", 0, "uptr")
        ComCall(D3D11Core.VT_CTX_DRAW, ctx, "uint", 3, "uint", 0, "uptr")

        ; Pass B1: solid debris (depth write)
        ComCall(D3D11Core.VT_CTX_IASETTOPOLOGY, ctx, "int", D3D11Core.TOPOLOGY_TRISTRIP, "uptr")
        ComCall(D3D11Core.VT_CTX_VSSETSHADER, ctx, "ptr", this.vsPartRock, "ptr", 0, "uint", 0, "uptr")
        ComCall(D3D11Core.VT_CTX_PSSETSHADER, ctx, "ptr", this.psPartRock, "ptr", 0, "uint", 0, "uptr")
        NumPut("ptr", activeSB.srv, dx.srvArr, 0)
        ComCall(25, ctx, "uint", 0, "uint", 1, "ptr", dx.srvArr, "uptr")
        ComCall(D3D11Core.VT_CTX_DRAWINSTANCED, ctx, "uint", 4, "uint", this.particleCount, "uint", 0, "uint", 0, "uptr")

        ; Pass B2: gas/vapor (alpha blend, depth read-only)
        ComCall(D3D11Core.VT_CTX_OMSETBLEND, ctx, "ptr", dx.blendAlpha, "ptr", 0, "uint", 0xFFFFFFFF, "uptr")
        ComCall(D3D11Core.VT_CTX_OMSETDS, ctx, "ptr", dx.dsDepthRead, "uint", 0, "uptr")
        ComCall(D3D11Core.VT_CTX_VSSETSHADER, ctx, "ptr", this.vsPartGas, "ptr", 0, "uint", 0, "uptr")
        ComCall(D3D11Core.VT_CTX_PSSETSHADER, ctx, "ptr", this.psPartGas, "ptr", 0, "uint", 0, "uptr")
        ComCall(D3D11Core.VT_CTX_DRAWINSTANCED, ctx, "uint", 4, "uint", this.particleCount, "uint", 0, "uint", 0, "uptr")

        ComCall(25, ctx, "uint", 0, "uint", 1, "ptr", dx.nullPtrs8, "uptr")
        ComCall(D3D11Core.VT_CTX_OMSETBLEND, ctx, "ptr", dx.blendOpaque, "ptr", 0, "uint", 0xFFFFFFFF, "uptr")

        ; Pass C: quarter-res bloom
        ComCall(D3D11Core.VT_CTX_OMSETDS, ctx, "ptr", dx.dsNoDepth, "uint", 0, "uptr")
        NumPut("ptr", dx.bloomRTV, dx.rtvArr1, 0)
        ComCall(D3D11Core.VT_CTX_OMSETRT, ctx, "uint", 1, "ptr", dx.rtvArr1, "ptr", 0, "uptr")
        ComCall(D3D11Core.VT_CTX_RSSetViewports, ctx, "uint", 1, "ptr", dx.vpQuarter, "uptr")
        ComCall(D3D11Core.VT_CTX_IASETTOPOLOGY, ctx, "int", D3D11Core.TOPOLOGY_TRILIST, "uptr")
        ComCall(D3D11Core.VT_CTX_VSSETSHADER, ctx, "ptr", this.vsQuad, "ptr", 0, "uint", 0, "uptr")
        ComCall(D3D11Core.VT_CTX_PSSETSHADER, ctx, "ptr", this.psBloom, "ptr", 0, "uint", 0, "uptr")
        NumPut("ptr", dx.hdrSRV, dx.srvArr, 0)
        ComCall(D3D11Core.VT_CTX_PSSETSRV, ctx, "uint", 0, "uint", 1, "ptr", dx.srvArr, "uptr")
        ComCall(D3D11Core.VT_CTX_PSSETSAMPLERS, ctx, "uint", 0, "uint", 1, "ptr", dx.sampArr1, "uptr")
        ComCall(D3D11Core.VT_CTX_DRAW, ctx, "uint", 3, "uint", 0, "uptr")

        ; Pass D: ACES tone map -> backbuffer
        NumPut("ptr", dx.backRTV, dx.rtvArr1, 0)
        ComCall(D3D11Core.VT_CTX_OMSETRT, ctx, "uint", 1, "ptr", dx.rtvArr1, "ptr", 0, "uptr")
        ComCall(D3D11Core.VT_CTX_RSSetViewports, ctx, "uint", 1, "ptr", dx.vpFull, "uptr")
        ComCall(D3D11Core.VT_CTX_PSSETSHADER, ctx, "ptr", this.psComposite, "ptr", 0, "uint", 0, "uptr")
        NumPut("ptr", dx.hdrSRV, dx.srvArr, 0)
        NumPut("ptr", dx.bloomSRV, dx.srvArr, 8)
        ComCall(D3D11Core.VT_CTX_PSSETSRV, ctx, "uint", 0, "uint", 2, "ptr", dx.srvArr, "uptr")
        ComCall(D3D11Core.VT_CTX_DRAW, ctx, "uint", 3, "uint", 0, "uptr")
        ComCall(D3D11Core.VT_CTX_PSSETSRV, ctx, "uint", 0, "uint", 2, "ptr", dx.nullPtrs8, "uptr")

        presentRes := dx.EndFrame(1)
        if (presentRes = "DEVICE_LOST" || SubStr(presentRes, 1, 13) = "PRESENT_ERROR")
            this._RecoverFromPresentError(presentRes)
    }

    _UpdateTelemetry() {
        dist := Sqrt((this.planetPos[1]-this.bh1Pos[1])**2 + (this.planetPos[2]-this.bh1Pos[2])**2 + (this.planetPos[3]-this.bh1Pos[3])**2)
        rs := this.bh1Mass * this.rsScale
        roche := (this.bh1Mass > 0.0) ? (this.planetRadius * ((this.bh1Mass / 0.08) ** (1.0/3.0))) : 0.0
        modeStr := this.physicsMode ? "Physics" : "Cinematic"
        intactPct := Round(100.0 * this.statIntact / Max(1, this.particleCount), 1)
        line4 := (this.bannerTimer > 0.0 && this.statusBanner != "")
            ? this.statusBanner
            : Format("Intact: {:.1f}%  Broken: {}  Swal: {}", intactPct, this.statBroken, this.statSwallowed)
        gpuMs := this.dx ? this.dx.lastGpuMs : 0.0
        stat := Format(
            "FPS:{:.0f} | GPU:{:.2f}ms | {}`nPreset: {} | {} | t={:.1f}s`nBH r_s:{:.2f} | Dist:{:.1f} / R_t {:.1f}`n{}",
            this.currentFps, gpuMs, modeStr,
            this.currentPreset, this.paused ? "PAUSED" : "LIVE", this.simTime,
            rs, dist, roche, line4
        )
        this.ctrlStats.Text := stat

        ; Camera target distance readout
        dEarth := Sqrt((this.planetPos[1]-this.camPos[1])**2 + (this.planetPos[2]-this.camPos[2])**2 + (this.planetPos[3]-this.camPos[3])**2)
        dHole := Sqrt((this.bh1Pos[1]-this.camPos[1])**2 + (this.bh1Pos[2]-this.camPos[2])**2 + (this.bh1Pos[3]-this.camPos[3])**2)
        fNames := Map(1, "Earth", 2, "Black Hole", 3, "Free Fly", 4, "Midpoint")
        this.ctrlNav.Text := Format("Cam: {} | dEarth {:.0f} | dBH {:.0f}", fNames[this.followMode], dEarth, dHole)

        WinSetTitle(Format("BLACK HOLE.ahk  |  {:.0f} FPS  |  GPU {:.2f} ms  |  {}  |  {}",
            this.currentFps, gpuMs, this.currentPreset, this.paused ? "PAUSED" : "LIVE"), this.hwnd)
    }

    Run() {
        this.running := true
        msg := Buffer(48, 0)
        simAccum := 0.0
        fixedDt := 1.0 / 120.0
        while (this.running) {
            while (DllCall("PeekMessageW", "ptr", msg, "ptr", 0, "uint", 0, "uint", 0, "uint", 1, "int")) {
                if (NumGet(msg, 8, "uint") = 0x0012) {
                    this.running := false
                    break
                }
                DllCall("TranslateMessage", "ptr", msg)
                DllCall("DispatchMessageW", "ptr", msg)
            }
            if (!this.running)
                break

            if (this.pendingResizeW > 0 && this.pendingResizeH > 0) {
                rRes := this.dx.Resize(this.pendingResizeW, this.pendingResizeH)
                if (rRes = "DEVICE_LOST")
                    this._RecoverFromPresentError("DEVICE_LOST")
                this.pendingResizeW := 0, this.pendingResizeH := 0
            }

            DllCall("QueryPerformanceCounter", "int64*", &now := 0)
            realDt := (now - this.lastTick) / this.qpf
            this.lastTick := now
            realDt := Max(0.0001, Min(0.05, realDt))

            this.elapsed += realDt
            if (this.bannerTimer > 0.0)
                this.bannerTimer := Max(0.0, this.bannerTimer - realDt)
            this.fpsAccum += realDt
            this.fpsFrames += 1
            this.statsTimer += realDt
            this.checkpointTimer += realDt

            pollStats := (this.statsTimer >= 0.12)
            if (pollStats)
                this.statsTimer := 0.0
            if (this.checkpointTimer >= 5.0 && !this.paused && this.recoveryState = "OK") {
                this.checkpointTimer := 0.0
                this._SaveCheckpoint()
            }

            if (this.fpsAccum >= 0.35) {
                this.currentFps := this.fpsFrames / this.fpsAccum
                this.fpsAccum := 0.0, this.fpsFrames := 0
                this._UpdateTelemetry()
            }

            simSteps := 0
            stepDt := fixedDt * this.timeScale
            if (!this.paused && this.recoveryState = "OK") {
                simAccum := Min(simAccum + realDt, fixedDt * 6.0)
                while (simAccum >= fixedDt) {
                    this.simTime += stepDt
                    this._StepPlanetCenter(stepDt)
                    simAccum -= fixedDt
                    simSteps += 1
                }
            } else {
                simAccum := 0.0
            }
            this._UpdateCamera(realDt)
            if (this.dx && this.dx.isOccluded) {
                oRes := this.dx.EndFrame(1)
                if (oRes = "DEVICE_LOST" || SubStr(oRes, 1, 13) = "PRESENT_ERROR")
                    this._RecoverFromPresentError(oRes)
                Sleep(30)
            } else {
                this._RenderFrame(simSteps, stepDt, pollStats)
                Sleep(0) ; avoid 15ms Windows timer granularity stall
            }
        }
        this.Dispose()
    }

    _ReleaseGraphics() {
        if (this.dx) {
            this.csInit := this.dx.SafeRelease(this.csInit)
            this.csClearGrid := this.dx.SafeRelease(this.csClearGrid)
            this.csBuildGrid := this.dx.SafeRelease(this.csBuildGrid)
            this.csPhys := this.dx.SafeRelease(this.csPhys)
            this.vsQuad := this.dx.SafeRelease(this.vsQuad)
            this.psBlackHole := this.dx.SafeRelease(this.psBlackHole)
            this.vsPartRock := this.dx.SafeRelease(this.vsPartRock)
            this.psPartRock := this.dx.SafeRelease(this.psPartRock)
            this.vsPartGas := this.dx.SafeRelease(this.vsPartGas)
            this.psPartGas := this.dx.SafeRelease(this.psPartGas)
            this.psBloom := this.dx.SafeRelease(this.psBloom)
            this.psComposite := this.dx.SafeRelease(this.psComposite)
            this.cbFrame := this.dx.SafeRelease(this.cbFrame)
            this.stgStats := this.dx.SafeRelease(this.stgStats)
            this.dx.ReleaseSB(this.sbStats), this.sbStats := 0
            this.dx.ReleaseSB(this.sbGridHead), this.sbGridHead := 0
            this.dx.ReleaseSB(this.sbGridNext), this.sbGridNext := 0
            this.dx.ReleaseSB(this.sbA), this.sbA := 0
            this.dx.ReleaseSB(this.sbB), this.sbB := 0
            this.dx.Dispose()
            this.dx := 0
        }
    }

    Dispose() {
        for pair in this.msgHandlers {
            try OnMessage(pair[1], pair[2], 0)
        }
        this.msgHandlers := []
        this._ReleaseGraphics()
        for h in [this.hBrushBg, this.hBrushBox, this.hBrushBtn, this.hBrushBtnHot, this.hBrushBtnActive, this.hBrushBorder] {
            if (h)
                DllCall("DeleteObject", "ptr", h)
        }
        this.hBrushBg := 0, this.hBrushBox := 0, this.hBrushBtn := 0
        this.hBrushBtnHot := 0, this.hBrushBtnActive := 0, this.hBrushBorder := 0
    }
}

if (A_ScriptFullPath = A_LineFile) {
    app := 0
    try {
        app := BlackHoleApp()
        if (A_Args.Length >= 1 && FileExist(A_Args[1]))
            app.LoadScene(A_Args[1])
        app.Run()
    } catch as err {
        MsgBox("BLACK HOLE.ahk Error:`n`n" err.Message "`n`nLine: " err.Line " (" err.File ")`n`n" err.Stack, "Error", 16)
    } finally {
        if (app)
            app.Dispose()
    }
    ExitApp
}

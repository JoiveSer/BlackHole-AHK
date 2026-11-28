#Requires AutoHotkey v2.0

; Direct3D 11 / DXGI x64 COM wrapper

class D3D11Core {
    ; x64 vtable indices (via CINTERFACE)
    static VT_RELEASE := 2
    static VT_BLOB_PTR := 3
    static VT_BLOB_SIZE := 4

    static VT_SC_PRESENT := 8
    static VT_SC_GETBUFFER := 9
    static VT_SC_RESIZEBUFFERS := 13

    static VT_DEV_CREATEBUFFER := 3
    static VT_DEV_CREATETEX2D := 5
    static VT_DEV_CREATESRV := 7
    static VT_DEV_CREATEUAV := 8
    static VT_DEV_CREATERTV := 9
    static VT_DEV_CREATEDSV := 10
    static VT_DEV_CREATEVS := 12
    static VT_DEV_CREATEPS := 15
    static VT_DEV_CREATECS := 18
    static VT_DEV_CREATEBLEND := 20
    static VT_DEV_CREATEDS := 21
    static VT_DEV_CREATERS := 22
    static VT_DEV_CREATESAMPLER := 23
    static VT_DEV_CREATEQUERY := 24
    static VT_DEV_DEVICEREMOVED := 39

    static VT_CTX_VSSETCB := 7
    static VT_CTX_PSSETSRV := 8
    static VT_CTX_PSSETSHADER := 9
    static VT_CTX_PSSETSAMPLERS := 10
    static VT_CTX_VSSETSHADER := 11
    static VT_CTX_DRAW := 13
    static VT_CTX_MAP := 14
    static VT_CTX_UNMAP := 15
    static VT_CTX_PSSETCB := 16
    static VT_CTX_IASETINPUTLAYOUT := 17
    static VT_CTX_DRAWINSTANCED := 21
    static VT_CTX_IASETTOPOLOGY := 24
    static VT_CTX_BEGIN := 27
    static VT_CTX_END := 28
    static VT_CTX_GETDATA := 29
    static VT_CTX_OMSETRT := 33
    static VT_CTX_OMSETBLEND := 35
    static VT_CTX_OMSETDS := 36
    static VT_CTX_DISPATCH := 41
    static VT_CTX_RSSETSTATE := 43
    static VT_CTX_RSSETVIEWPORTS := 44
    static VT_CTX_COPYRESOURCE := 47
    static VT_CTX_UPDATESUBRESOURCE := 48
    static VT_CTX_CLEARRTV := 50
    static VT_CTX_CLEARDSV := 53
    static VT_CTX_CSSETSRV := 67
    static VT_CTX_CSSETUAV := 68
    static VT_CTX_CSSETSHADER := 69
    static VT_CTX_CSSETCB := 71
    static VT_CTX_CLEARSTATE := 110
    static VT_CTX_FLUSH := 111

    ; DXGI / D3D11 constants
    static DXGI_FORMAT_R16G16B16A16_FLOAT := 10
    static DXGI_FORMAT_R8G8B8A8_UNORM := 28
    static DXGI_FORMAT_D32_FLOAT := 40

    static BIND_CB := 4
    static BIND_SRV := 8
    static BIND_RTV := 32
    static BIND_DSV := 64
    static BIND_UAV := 128

    static MISC_STRUCTURED := 64
    static TOPOLOGY_TRILIST := 4
    static TOPOLOGY_TRISTRIP := 5

    hwnd := 0
    width := 1280
    height := 720
    swapChain := 0
    device := 0
    ctx := 0
    featureLevel := 0

    ; SwapChain backbuffer
    backBuffer := 0
    backRTV := 0

    ; Offscreen HDR, Depth, Quarter-res Bloom
    hdrTex := 0
    hdrRTV := 0
    hdrSRV := 0

    depthTex := 0
    depthDSV := 0

    bloomTex := 0
    bloomRTV := 0
    bloomSRV := 0

    ; Pipeline states
    rsNoCull := 0
    dsDepthWrite := 0
    dsDepthRead := 0
    dsNoDepth := 0
    blendOpaque := 0
    blendAlpha := 0
    samplerLinear := 0

    ; Helpers
    iidTex2D := Buffer(16, 0)
    nullPtrs8 := Buffer(64, 0)
    rtvArr1 := Buffer(8, 0)
    srvArr := Buffer(32, 0)
    uavArr := Buffer(32, 0)
    cbArr1 := Buffer(8, 0)
    sampArr1 := Buffer(8, 0)
    clearBlack := Buffer(16, 0)
    vpFull := Buffer(24, 0)
    vpQuarter := Buffer(24, 0)

    ; Quad-buffered timestamp queries (3-frame ring avoids stalls)
    qDisjoint := [0, 0, 0, 0]
    qStart := [0, 0, 0, 0]
    qEnd := [0, 0, 0, 0]
    qIdx := 1
    qPrimed := [false, false, false, false]
    lastGpuMs := 0.0
    injectPresentHr := 0
    isOccluded := false
    static preferredAdapterIndex := -1

    static EnumerateHardwareAdapters() {
        out := []
        iidFac := Buffer(16, 0)
        DllCall("ole32\CLSIDFromString", "wstr", "{770aae78-f26f-4dba-a829-253c83d1b387}", "ptr", iidFac)
        pFac := 0
        if (DllCall("dxgi\CreateDXGIFactory1", "ptr", iidFac, "ptr*", &pFac, "int") != 0 || !pFac)
            return out
        try {
            idx := 0
            desc := Buffer(312, 0)
            while true {
                pAdp := 0
                hr := ComCall(12, pFac, "uint", idx, "ptr*", &pAdp, "int") ; EnumAdapters1
                if (hr != 0 || !pAdp)
                    break
                try {
                    if (ComCall(10, pAdp, "ptr", desc, "int") = 0) { ; GetDesc1
                        flags := NumGet(desc, 304, "uint")
                        if ((flags & 2) = 0) { ; exclude DXGI_ADAPTER_FLAG_SOFTWARE
                            out.Push({
                                index: idx,
                                name: Trim(StrGet(desc.Ptr, 128, "UTF-16")),
                                vramMB: Round(NumGet(desc, 272, "uptr") / (1024.0 * 1024.0))
                            })
                        }
                    }
                } finally {
                    ComCall(D3D11Core.VT_RELEASE, pAdp, "uint")
                }
                idx += 1
            }
        } finally {
            ComCall(D3D11Core.VT_RELEASE, pFac, "uint")
        }
        return out
    }

    __New(hwnd, w, h) {
        this.hwnd := hwnd
        this.width := Max(w, 64)
        this.height := Max(h, 64)

        ; IID_ID3D11Texture2D = {6F15AAF2-D208-4E89-9AB4-489535D34F9C}
        bytes := [0xF2,0xAA,0x15,0x6F,0x08,0xD2,0x89,0x4E,0x9A,0xB4,0x48,0x95,0x35,0xD3,0x4F,0x9C]
        for i, b in bytes
            NumPut("uchar", b, this.iidTex2D, i - 1)

        this._EnsureDLLs()
        this._CreateDeviceAndSwapChain()
        this._CreateStates()
        this._CreateQueries()
        this.Resize(this.width, this.height)
    }

    _EnsureDLLs() {
        for dll in ["d3d11.dll", "dxgi.dll", "d3dcompiler_47.dll"] {
            if !DllCall("GetModuleHandleW", "wstr", dll, "ptr") {
                if !DllCall("LoadLibraryW", "wstr", dll, "ptr")
                    throw Error("Missing required Windows system library: " dll ". Windows 10/11 x64 + Direct3D 11 Feature Level 11.0 required.")
            }
        }
    }

    _CreateDeviceAndSwapChain() {
        pChosenAdp := 0
        pFac := 0
        drvType := 1 ; D3D_DRIVER_TYPE_HARDWARE
        if (D3D11Core.preferredAdapterIndex >= 0) {
            iidFac := Buffer(16, 0)
            DllCall("ole32\CLSIDFromString", "wstr", "{770aae78-f26f-4dba-a829-253c83d1b387}", "ptr", iidFac)
            if (DllCall("dxgi\CreateDXGIFactory1", "ptr", iidFac, "ptr*", &pFac, "int") = 0 && pFac) {
                if (ComCall(12, pFac, "uint", D3D11Core.preferredAdapterIndex, "ptr*", &pChosenAdp, "int") = 0 && pChosenAdp)
                    drvType := 0 ; D3D_DRIVER_TYPE_UNKNOWN (required when pAdapter != NULL)
            }
        }
        try {
            scDesc := Buffer(72, 0)
            ; Try FLIP_DISCARD (BufferCount=2, SwapEffect=4), fallback to DISCARD (BufferCount=1, SwapEffect=0)
            for attempt in [[2, 4], [1, 0]] {
                NumPut("uint", this.width, scDesc, 0)
                NumPut("uint", this.height, scDesc, 4)
                NumPut("uint", 60, scDesc, 8)
                NumPut("uint", 1, scDesc, 12)
                NumPut("uint", D3D11Core.DXGI_FORMAT_R8G8B8A8_UNORM, scDesc, 16)
                NumPut("uint", 1, scDesc, 28) ; SampleDesc.Count
                NumPut("uint", 0, scDesc, 32) ; SampleDesc.Quality
                NumPut("uint", 32, scDesc, 36) ; DXGI_USAGE_RENDER_TARGET_OUTPUT
                NumPut("uint", attempt[1], scDesc, 40) ; BufferCount
                NumPut("ptr", this.hwnd, scDesc, 48) ; OutputWindow
                NumPut("int", 1, scDesc, 56) ; Windowed
                NumPut("uint", attempt[2], scDesc, 60) ; SwapEffect

                fl := Buffer(4, 0)
                NumPut("uint", 0xB000, fl, 0) ; D3D_FEATURE_LEVEL_11_0
                flOut := 0
                pSC := 0, pDev := 0, pCtx := 0

                hr := DllCall("d3d11\D3D11CreateDeviceAndSwapChain",
                    "ptr", pChosenAdp,
                    "int", drvType,
                    "ptr", 0,
                    "uint", 0,
                    "ptr", fl,
                    "uint", 1,
                    "uint", 7, ; D3D11_SDK_VERSION
                    "ptr", scDesc,
                    "ptr*", &pSC,
                    "ptr*", &pDev,
                    "uint*", &flOut,
                    "ptr*", &pCtx,
                    "int")

                if (hr = 0 && pDev && pCtx && pSC) {
                    this.swapChain := pSC
                    this.device := pDev
                    this.ctx := pCtx
                    this.featureLevel := flOut
                    return
                }
            }
            throw Error(Format("D3D11CreateDeviceAndSwapChain failed: 0x{:08X}", hr & 0xFFFFFFFF))
        } finally {
            this.SafeRelease(pChosenAdp)
            this.SafeRelease(pFac)
        }
    }

    _CreateStates() {
        ; Rasterizer: Fill=Solid(3), Cull=None(1), DepthClip=1
        rsDesc := Buffer(40, 0)
        NumPut("int", 3, rsDesc, 0)
        NumPut("int", 1, rsDesc, 4)
        NumPut("int", 1, rsDesc, 24)
        pRS := 0
        this._Check(ComCall(D3D11Core.VT_DEV_CREATERS, this.device, "ptr", rsDesc, "ptr*", &pRS, "int"), "CreateRasterizerState")
        this.rsNoCull := pRS

        ; DepthStencil: DepthEnable=1, WriteMask=1, Func=LESS_EQUAL(4)
        dsDesc := Buffer(52, 0)
        NumPut("int", 1, dsDesc, 0)
        NumPut("int", 1, dsDesc, 4)
        NumPut("int", 4, dsDesc, 8)
        pDS := 0
        this._Check(ComCall(D3D11Core.VT_DEV_CREATEDS, this.device, "ptr", dsDesc, "ptr*", &pDS, "int"), "CreateDepthStencilState(Write)")
        this.dsDepthWrite := pDS

        ; DepthStencil: DepthEnable=1, WriteMask=0 (Read-Only for soft gas/vapor sprites)
        dsRO := Buffer(52, 0)
        NumPut("int", 1, dsRO, 0)
        NumPut("int", 0, dsRO, 4)
        NumPut("int", 4, dsRO, 8)
        pDSRO := 0
        this._Check(ComCall(D3D11Core.VT_DEV_CREATEDS, this.device, "ptr", dsRO, "ptr*", &pDSRO, "int"), "CreateDepthStencilState(ReadOnly)")
        this.dsDepthRead := pDSRO

        ; DepthStencil: disabled
        dsOff := Buffer(52, 0)
        NumPut("int", 0, dsOff, 0)
        NumPut("int", 0, dsOff, 4)
        NumPut("int", 8, dsOff, 8)
        pDSOff := 0
        this._Check(ComCall(D3D11Core.VT_DEV_CREATEDS, this.device, "ptr", dsOff, "ptr*", &pDSOff, "int"), "CreateDepthStencilState(Off)")
        this.dsNoDepth := pDSOff

        ; Blend: opaque
        bd := Buffer(264, 0)
        NumPut("int", 0, bd, 8)
        NumPut("uchar", 15, bd, 8 + 28) ; D3D11_COLOR_WRITE_ENABLE_ALL
        pBO := 0
        this._Check(ComCall(D3D11Core.VT_DEV_CREATEBLEND, this.device, "ptr", bd, "ptr*", &pBO, "int"), "CreateBlendState(Opaque)")
        this.blendOpaque := pBO

        ; Blend: alpha (SRC_ALPHA=5, INV_SRC_ALPHA=6, ADD=1)
        bda := Buffer(264, 0)
        NumPut("int", 1, bda, 8)
        NumPut("int", 5, bda, 8 + 4)
        NumPut("int", 6, bda, 8 + 8)
        NumPut("int", 1, bda, 8 + 12)
        NumPut("int", 2, bda, 8 + 16) ; ONE
        NumPut("int", 6, bda, 8 + 20)
        NumPut("int", 1, bda, 8 + 24)
        NumPut("uchar", 15, bda, 8 + 28)
        pBA := 0
        this._Check(ComCall(D3D11Core.VT_DEV_CREATEBLEND, this.device, "ptr", bda, "ptr*", &pBA, "int"), "CreateBlendState(Alpha)")
        this.blendAlpha := pBA

        ; Sampler: Linear Clamp
        sd := Buffer(52, 0)
        NumPut("int", 21, sd, 0) ; D3D11_FILTER_MIN_MAG_MIP_LINEAR
        NumPut("int", 3, sd, 4)  ; CLAMP
        NumPut("int", 3, sd, 8)
        NumPut("int", 3, sd, 12)
        NumPut("int", 1, sd, 24) ; NEVER
        NumPut("float", 3.402823e38, sd, 48)
        pSamp := 0
        this._Check(ComCall(D3D11Core.VT_DEV_CREATESAMPLER, this.device, "ptr", sd, "ptr*", &pSamp, "int"), "CreateSamplerState")
        this.samplerLinear := pSamp
        NumPut("ptr", pSamp, this.sampArr1, 0)
    }

    _CreateQueries() {
        qDesc := Buffer(8, 0)
        loop 4 {
            i := A_Index
            NumPut("int", 3, qDesc, 0) ; D3D11_QUERY_TIMESTAMP_DISJOINT
            pD := 0, pS := 0, pE := 0
            if (ComCall(D3D11Core.VT_DEV_CREATEQUERY, this.device, "ptr", qDesc, "ptr*", &pD, "int") = 0)
                this.qDisjoint[i] := pD
            NumPut("int", 2, qDesc, 0) ; D3D11_QUERY_TIMESTAMP
            if (ComCall(D3D11Core.VT_DEV_CREATEQUERY, this.device, "ptr", qDesc, "ptr*", &pS, "int") = 0)
                this.qStart[i] := pS
            if (ComCall(D3D11Core.VT_DEV_CREATEQUERY, this.device, "ptr", qDesc, "ptr*", &pE, "int") = 0)
                this.qEnd[i] := pE
        }
    }

    Resize(w, h) {
        if (!this.device || !this.swapChain || w < 16 || h < 16)
            return false
        w := Max(w, 64), h := Max(h, 64)
        this.width := w
        this.height := h

        ; Unbind targets before releasing
        ComCall(D3D11Core.VT_CTX_OMSETRT, this.ctx, "uint", 0, "ptr", 0, "ptr", 0, "uptr")
        this._ReleaseSizeDependent()

        hr := ComCall(D3D11Core.VT_SC_RESIZEBUFFERS, this.swapChain, "uint", 0, "uint", w, "uint", h, "uint", 0, "uint", 0, "int")
        if (D3D11Core.IsDeviceLostHr(hr))
            return "DEVICE_LOST"
        this._Check(hr, "IDXGISwapChain::ResizeBuffers")

        ; Backbuffer RTV
        pBB := 0
        this._Check(ComCall(D3D11Core.VT_SC_GETBUFFER, this.swapChain, "uint", 0, "ptr", this.iidTex2D, "ptr*", &pBB, "int"), "GetBuffer(0)")
        this.backBuffer := pBB
        pRTV := 0
        this._Check(ComCall(D3D11Core.VT_DEV_CREATERTV, this.device, "ptr", pBB, "ptr", 0, "ptr*", &pRTV, "int"), "CreateRTV(BackBuffer)")
        this.backRTV := pRTV

        ; HDR RT (R16G16B16A16_FLOAT)
        this._CreateTexRT(w, h, D3D11Core.DXGI_FORMAT_R16G16B16A16_FLOAT, &hdrT, &hdrR, &hdrS)
        this.hdrTex := hdrT, this.hdrRTV := hdrR, this.hdrSRV := hdrS

        ; Quarter-res Bloom RT
        bw := Max(w // 4, 32), bh := Max(h // 4, 32)
        this._CreateTexRT(bw, bh, D3D11Core.DXGI_FORMAT_R16G16B16A16_FLOAT, &blmT, &blmR, &blmS)
        this.bloomTex := blmT, this.bloomRTV := blmR, this.bloomSRV := blmS

        ; Depth D32_FLOAT
        td := Buffer(44, 0)
        NumPut("uint", w, td, 0)
        NumPut("uint", h, td, 4)
        NumPut("uint", 1, td, 8)
        NumPut("uint", 1, td, 12)
        NumPut("uint", D3D11Core.DXGI_FORMAT_D32_FLOAT, td, 16)
        NumPut("uint", 1, td, 20)
        NumPut("uint", D3D11Core.BIND_DSV, td, 32)
        pDT := 0, pDSV := 0
        this._Check(ComCall(D3D11Core.VT_DEV_CREATETEX2D, this.device, "ptr", td, "ptr", 0, "ptr*", &pDT, "int"), "CreateTex2D(Depth)")
        this._Check(ComCall(D3D11Core.VT_DEV_CREATEDSV, this.device, "ptr", pDT, "ptr", 0, "ptr*", &pDSV, "int"), "CreateDSV")
        this.depthTex := pDT, this.depthDSV := pDSV

        ; Viewports
        this._FillVP(this.vpFull, w, h)
        this._FillVP(this.vpQuarter, bw, bh)
        return "OK"
    }

    _FillVP(buf, w, h) {
        NumPut("float", 0.0, buf, 0)
        NumPut("float", 0.0, buf, 4)
        NumPut("float", Float(w), buf, 8)
        NumPut("float", Float(h), buf, 12)
        NumPut("float", 0.0, buf, 16)
        NumPut("float", 1.0, buf, 20)
    }

    _CreateTexRT(w, h, fmt, &outTex, &outRTV, &outSRV) {
        td := Buffer(44, 0)
        NumPut("uint", w, td, 0)
        NumPut("uint", h, td, 4)
        NumPut("uint", 1, td, 8)
        NumPut("uint", 1, td, 12)
        NumPut("uint", fmt, td, 16)
        NumPut("uint", 1, td, 20)
        NumPut("uint", D3D11Core.BIND_RTV | D3D11Core.BIND_SRV, td, 32)
        pT := 0, pR := 0, pS := 0
        this._Check(ComCall(D3D11Core.VT_DEV_CREATETEX2D, this.device, "ptr", td, "ptr", 0, "ptr*", &pT, "int"), "CreateTex2D(RT)")
        this._Check(ComCall(D3D11Core.VT_DEV_CREATERTV, this.device, "ptr", pT, "ptr", 0, "ptr*", &pR, "int"), "CreateRTV(RT)")
        this._Check(ComCall(D3D11Core.VT_DEV_CREATESRV, this.device, "ptr", pT, "ptr", 0, "ptr*", &pS, "int"), "CreateSRV(RT)")
        outTex := pT, outRTV := pR, outSRV := pS
    }

    _HashFNV1a(str) {
        h := 0x811C9DC5
        len := StrLen(str)
        loop len {
            h := ((h ^ Ord(SubStr(str, A_Index, 1))) * 0x01000193) & 0xFFFFFFFF
        }
        return Format("{:08X}", h)
    }

    CompileShader(sourceCode, entryPoint, target, sourceName := "shader.hlsl") {
        cacheDir := A_ScriptDir "\cache"
        key := entryPoint "_" target "_" StrLen(sourceCode) "_" this._HashFNV1a(sourceCode)
        cachePath := cacheDir "\" key ".cso"
        if (sourceName != "TestErr.hlsl" && FileExist(cachePath)) {
            bin := FileRead(cachePath, "RAW")
            pShader := 0
            if (SubStr(target, 1, 2) = "vs")
                this._Check(ComCall(D3D11Core.VT_DEV_CREATEVS, this.device, "ptr", bin.Ptr, "uptr", bin.Size, "ptr", 0, "ptr*", &pShader, "int"), "CreateVS(Cache)")
            else if (SubStr(target, 1, 2) = "ps")
                this._Check(ComCall(D3D11Core.VT_DEV_CREATEPS, this.device, "ptr", bin.Ptr, "uptr", bin.Size, "ptr", 0, "ptr*", &pShader, "int"), "CreatePS(Cache)")
            else if (SubStr(target, 1, 2) = "cs")
                this._Check(ComCall(D3D11Core.VT_DEV_CREATECS, this.device, "ptr", bin.Ptr, "uptr", bin.Size, "ptr", 0, "ptr*", &pShader, "int"), "CreateCS(Cache)")
            return pShader
        }

        utf8 := Buffer(StrPut(sourceCode, "UTF-8") - 1)
        StrPut(sourceCode, utf8, "UTF-8")
        pCode := 0, pErr := 0
        flags1 := (1 << 11)
        hr := DllCall("d3dcompiler_47\D3DCompile",
            "ptr", utf8,
            "uptr", utf8.Size,
            "astr", sourceName,
            "ptr", 0,
            "ptr", 0,
            "astr", entryPoint,
            "astr", target,
            "uint", flags1,
            "uint", 0,
            "ptr*", &pCode,
            "ptr*", &pErr,
            "int")

        if (hr != 0 || !pCode) {
            errText := ""
            if (pErr) {
                ptr := ComCall(D3D11Core.VT_BLOB_PTR, pErr, "ptr")
                sz := ComCall(D3D11Core.VT_BLOB_SIZE, pErr, "uptr")
                if (ptr && sz > 0)
                    errText := StrGet(ptr, sz, "UTF-8")
                this._SafeRelease(&pErr)
            }
            throw Error("HLSL ошибка [" sourceName " -> " entryPoint " (" target ")]:`n" errText)
        }
        this._SafeRelease(&pErr)

        ptr := ComCall(D3D11Core.VT_BLOB_PTR, pCode, "ptr")
        sz := ComCall(D3D11Core.VT_BLOB_SIZE, pCode, "uptr")
        if (sourceName != "TestErr.hlsl") {
            try {
                DirCreate(cacheDir)
                rawBuf := Buffer(sz)
                DllCall("RtlMoveMemory", "ptr", rawBuf, "ptr", ptr, "uptr", sz)
                f := FileOpen(cachePath, "w")
                if (f) {
                    try f.RawWrite(rawBuf)
                    finally f.Close()
                }
            }
        }
        pShader := 0
        if (SubStr(target, 1, 2) = "vs")
            this._Check(ComCall(D3D11Core.VT_DEV_CREATEVS, this.device, "ptr", ptr, "uptr", sz, "ptr", 0, "ptr*", &pShader, "int"), "CreateVS")
        else if (SubStr(target, 1, 2) = "ps")
            this._Check(ComCall(D3D11Core.VT_DEV_CREATEPS, this.device, "ptr", ptr, "uptr", sz, "ptr", 0, "ptr*", &pShader, "int"), "CreatePS")
        else if (SubStr(target, 1, 2) = "cs")
            this._Check(ComCall(D3D11Core.VT_DEV_CREATECS, this.device, "ptr", ptr, "uptr", sz, "ptr", 0, "ptr*", &pShader, "int"), "CreateCS")

        this._SafeRelease(&pCode)
        return pShader
    }

    CreateConstantBuffer(byteSize) {
        bd := Buffer(24, 0)
        NumPut("uint", byteSize, bd, 0)
        NumPut("uint", 0, bd, 4) ; DEFAULT
        NumPut("uint", D3D11Core.BIND_CB, bd, 8)
        pBuf := 0
        this._Check(ComCall(D3D11Core.VT_DEV_CREATEBUFFER, this.device, "ptr", bd, "ptr", 0, "ptr*", &pBuf, "int"), "CreateConstantBuffer")
        return pBuf
    }

    CreateStructuredBuffer(count, stride, bindSRV := true, bindUAV := true, initDataPtr := 0) {
        bd := Buffer(24, 0)
        NumPut("uint", count * stride, bd, 0)
        NumPut("uint", 0, bd, 4) ; DEFAULT
        bf := (bindSRV ? D3D11Core.BIND_SRV : 0) | (bindUAV ? D3D11Core.BIND_UAV : 0)
        NumPut("uint", bf, bd, 8)
        NumPut("uint", D3D11Core.MISC_STRUCTURED, bd, 16)
        NumPut("uint", stride, bd, 20)

        pInit := 0
        if (initDataPtr) {
            srd := Buffer(16, 0)
            NumPut("ptr", initDataPtr, srd, 0)
            pInit := srd.Ptr
        }

        pBuf := 0, pSRV := 0, pUAV := 0
        this._Check(ComCall(D3D11Core.VT_DEV_CREATEBUFFER, this.device, "ptr", bd, "ptr", pInit, "ptr*", &pBuf, "int"), "CreateStructuredBuffer")
        if (bindSRV)
            this._Check(ComCall(D3D11Core.VT_DEV_CREATESRV, this.device, "ptr", pBuf, "ptr", 0, "ptr*", &pSRV, "int"), "CreateSRV(SB)")
        if (bindUAV)
            this._Check(ComCall(D3D11Core.VT_DEV_CREATEUAV, this.device, "ptr", pBuf, "ptr", 0, "ptr*", &pUAV, "int"), "CreateUAV(SB)")
        return { buf: pBuf, srv: pSRV, uav: pUAV }
    }

    CreateStagingBuffer(byteSize) {
        bd := Buffer(24, 0)
        NumPut("uint", byteSize, bd, 0)
        NumPut("uint", 3, bd, 4) ; D3D11_USAGE_STAGING
        NumPut("uint", 0, bd, 8)
        NumPut("uint", 0x20000, bd, 12) ; D3D11_CPU_ACCESS_READ
        pBuf := 0
        this._Check(ComCall(D3D11Core.VT_DEV_CREATEBUFFER, this.device, "ptr", bd, "ptr", 0, "ptr*", &pBuf, "int"), "CreateStagingBuffer")
        return pBuf
    }

    ReadbackBuffer(srcBuf, stagingBuf, byteSize, outBuf) {
        if (!this.ctx || !srcBuf || !stagingBuf)
            return false
        ComCall(D3D11Core.VT_CTX_COPYRESOURCE, this.ctx, "ptr", stagingBuf, "ptr", srcBuf, "uptr")
        mapped := Buffer(16, 0)
        hr := ComCall(D3D11Core.VT_CTX_MAP, this.ctx, "ptr", stagingBuf, "uint", 0, "int", 1, "uint", 0, "ptr", mapped, "int")
        if (hr != 0)
            return false
        try {
            pData := NumGet(mapped, 0, "ptr")
            DllCall("RtlMoveMemory", "ptr", outBuf, "ptr", pData, "uptr", byteSize)
        } finally {
            ComCall(D3D11Core.VT_CTX_UNMAP, this.ctx, "ptr", stagingBuf, "uint", 0, "uptr")
        }
        return true
    }

    SaveBackBufferPNG(outPath) {
        if (!this.backBuffer || !this.device || !this.ctx)
            return false
        w := this.width, h := this.height
        td := Buffer(44, 0)
        NumPut("uint", w, td, 0)
        NumPut("uint", h, td, 4)
        NumPut("uint", 1, td, 8)
        NumPut("uint", 1, td, 12)
        NumPut("uint", D3D11Core.DXGI_FORMAT_R8G8B8A8_UNORM, td, 16)
        NumPut("uint", 1, td, 20)
        NumPut("uint", 3, td, 28) ; D3D11_USAGE_STAGING
        NumPut("uint", 0, td, 32)
        NumPut("uint", 0x20000, td, 36) ; CPU_ACCESS_READ
        pStg := 0
        hr := ComCall(D3D11Core.VT_DEV_CREATETEX2D, this.device, "ptr", td, "ptr", 0, "ptr*", &pStg, "int")
        if (hr != 0 || !pStg)
            return false

        dstPitch := w * 4
        pixels := Buffer(dstPitch * h, 0)
        pDst := pixels.Ptr
        try {
            ComCall(D3D11Core.VT_CTX_COPYRESOURCE, this.ctx, "ptr", pStg, "ptr", this.backBuffer, "uptr")
            mapped := Buffer(16, 0)
            if (ComCall(D3D11Core.VT_CTX_MAP, this.ctx, "ptr", pStg, "uint", 0, "int", 1, "uint", 0, "ptr", mapped, "int") != 0)
                return false
            try {
                pSrc := NumGet(mapped, 0, "ptr")
                srcPitch := NumGet(mapped, 8, "uint")
                y := 0
                while (y < h) {
                    rowSrc := pSrc + y * srcPitch
                    rowDst := pDst + y * dstPitch
                    x := 0
                    while (x < dstPitch) {
                        px := NumGet(rowSrc, x, "uint")
                        bgra := ((px & 0xFF) << 16) | (px & 0x0000FF00) | ((px >> 16) & 0xFF) | 0xFF000000
                        NumPut("uint", bgra, rowDst, x)
                        x += 4
                    }
                    y += 1
                }
            } finally {
                ComCall(D3D11Core.VT_CTX_UNMAP, this.ctx, "ptr", pStg, "uint", 0, "uptr")
            }
        } finally {
            this.SafeRelease(pStg)
        }

        if !DllCall("GetModuleHandleW", "wstr", "gdiplus.dll", "ptr")
            DllCall("LoadLibraryW", "wstr", "gdiplus.dll", "ptr")
        si := Buffer(24, 0)
        NumPut("uint", 1, si, 0)
        token := 0
        DllCall("gdiplus\GdiplusStartup", "ptr*", &token, "ptr", si, "ptr", 0)
        pBmp := 0
        try {
            DllCall("gdiplus\GdipCreateBitmapFromScan0", "int", w, "int", h, "int", dstPitch, "int", 0x26200A, "ptr", pDst, "ptr*", &pBmp)
            clsid := Buffer(16, 0)
            DllCall("ole32\CLSIDFromString", "wstr", "{557CF406-1A04-11D3-9A73-0000F81EF32E}", "ptr", clsid)
            if (pBmp)
                DllCall("gdiplus\GdipSaveImageToFile", "ptr", pBmp, "wstr", outPath, "ptr", clsid, "ptr", 0)
        } finally {
            if (pBmp)
                DllCall("gdiplus\GdipDisposeImage", "ptr", pBmp)
            if (token)
                DllCall("gdiplus\GdiplusShutdown", "ptr", token)
        }
        return FileExist(outPath) ? true : false
    }

    UpdateCB(cb, dataBuf) {
        ComCall(D3D11Core.VT_CTX_UPDATESUBRESOURCE, this.ctx, "ptr", cb, "uint", 0, "ptr", 0, "ptr", dataBuf, "uint", 0, "uint", 0, "uptr")
    }

    DispatchCS(cs, cb, srvs, uavs, gx, gy := 1, gz := 1) {
        ComCall(D3D11Core.VT_CTX_PSSETSRV, this.ctx, "uint", 0, "uint", 4, "ptr", this.nullPtrs8, "uptr")
        ComCall(25, this.ctx, "uint", 0, "uint", 4, "ptr", this.nullPtrs8, "uptr")

        if (srvs.Length > 0) {
            for i, s in srvs
                NumPut("ptr", s, this.srvArr, (i - 1) * 8)
            ComCall(D3D11Core.VT_CTX_CSSETSRV, this.ctx, "uint", 0, "uint", srvs.Length, "ptr", this.srvArr, "uptr")
        }
        if (uavs.Length > 0) {
            for i, u in uavs
                NumPut("ptr", u, this.uavArr, (i - 1) * 8)
            ComCall(D3D11Core.VT_CTX_CSSETUAV, this.ctx, "uint", 0, "uint", uavs.Length, "ptr", this.uavArr, "ptr", 0, "uptr")
        }
        NumPut("ptr", cb, this.cbArr1, 0)
        ComCall(D3D11Core.VT_CTX_CSSETCB, this.ctx, "uint", 0, "uint", 1, "ptr", this.cbArr1, "uptr")
        ComCall(D3D11Core.VT_CTX_CSSETSHADER, this.ctx, "ptr", cs, "ptr", 0, "uint", 0, "uptr")
        ComCall(D3D11Core.VT_CTX_DISPATCH, this.ctx, "uint", gx, "uint", gy, "uint", gz, "uptr")

        ; Clear CS UAV/SRV bindings before PS reads buffer as SRV
        ComCall(D3D11Core.VT_CTX_CSSETUAV, this.ctx, "uint", 0, "uint", 4, "ptr", this.nullPtrs8, "ptr", 0, "uptr")
        ComCall(D3D11Core.VT_CTX_CSSETSRV, this.ctx, "uint", 0, "uint", 4, "ptr", this.nullPtrs8, "uptr")
    }

    BeginFrame() {
        cur := this.qIdx
        if (this.qPrimed[cur] && this.qDisjoint[cur] && this.qStart[cur] && this.qEnd[cur]) {
            disj := Buffer(16, 0)
            if (ComCall(D3D11Core.VT_CTX_GETDATA, this.ctx, "ptr", this.qDisjoint[cur], "ptr", disj, "uint", 16, "uint", 1, "int") = 0) {
                if (!NumGet(disj, 8, "int")) {
                    freq := NumGet(disj, 0, "uint64")
                    t0 := 0, t1 := 0
                    if (freq > 0
                        && ComCall(D3D11Core.VT_CTX_GETDATA, this.ctx, "ptr", this.qStart[cur], "uint64*", &t0, "uint", 8, "uint", 1, "int") = 0
                        && ComCall(D3D11Core.VT_CTX_GETDATA, this.ctx, "ptr", this.qEnd[cur], "uint64*", &t1, "uint", 8, "uint", 1, "int") = 0) {
                        this.lastGpuMs := (t1 - t0) * 1000.0 / freq
                    }
                }
            }
        }
        if (this.qDisjoint[cur] && this.qStart[cur]) {
            ComCall(D3D11Core.VT_CTX_BEGIN, this.ctx, "ptr", this.qDisjoint[cur], "uptr")
            ComCall(D3D11Core.VT_CTX_END, this.ctx, "ptr", this.qStart[cur], "uptr")
        }
    }

    EndFrame(vsync := 1) {
        if (!this.ctx || !this.swapChain)
            return "DEVICE_LOST"
        cur := this.qIdx
        if (this.qDisjoint[cur] && this.qEnd[cur]) {
            ComCall(D3D11Core.VT_CTX_END, this.ctx, "ptr", this.qEnd[cur], "uptr")
            ComCall(D3D11Core.VT_CTX_END, this.ctx, "ptr", this.qDisjoint[cur], "uptr")
            this.qPrimed[cur] := true
        }
        this.qIdx := Mod(cur, 4) + 1

        if (this.injectPresentHr != 0) {
            hr := this.injectPresentHr
            this.injectPresentHr := 0
        } else {
            flags := this.isOccluded ? 0x00000001 : 0 ; DXGI_PRESENT_TEST when occluded
            hr := ComCall(D3D11Core.VT_SC_PRESENT, this.swapChain, "uint", vsync, "uint", flags, "int")
        }
        hrU := hr & 0xFFFFFFFF
        if (hrU = 0x087A0001) { ; DXGI_STATUS_OCCLUDED
            this.isOccluded := true
            return "OCCLUDED"
        }
        this.isOccluded := false
        if (D3D11Core.IsDeviceLostHr(hr))
            return "DEVICE_LOST"
        if ((hrU & 0x80000000) != 0)
            return Format("PRESENT_ERROR:0x{:08X}", hrU)
        return "OK"
    }

    GetAdapterSummary() {
        pDev := 0, pAdp := 0
        desc := Buffer(304, 0)
        gpuName := "Unknown D3D11 Adapter"
        vramMB := 0
        if (!this.device)
            return gpuName
        try {
            ; ID3D11Device -> IDXGIDevice ({54ec77fa-1377-44e6-8c32-88fd5f44c84c})
            iid := Buffer(16, 0)
            DllCall("ole32\CLSIDFromString", "wstr", "{54ec77fa-1377-44e6-8c32-88fd5f44c84c}", "ptr", iid)
            if (ComCall(0, this.device, "ptr", iid, "ptr*", &pDev, "int") = 0 && pDev) {
                if (ComCall(7, pDev, "ptr*", &pAdp, "int") = 0 && pAdp) { ; GetAdapter
                    if (ComCall(8, pAdp, "ptr", desc, "int") = 0) { ; GetDesc
                        gpuName := Trim(StrGet(desc.Ptr, 128, "UTF-16"))
                        vramMB := Round(NumGet(desc, 272, "uptr") / (1024.0 * 1024.0))
                    }
                }
            }
        } finally {
            this.SafeRelease(pAdp)
            this.SafeRelease(pDev)
        }
        return Format("{} ({} MB, FL 0x{:X})", gpuName, vramMB, this.featureLevel)
    }

    static IsDeviceLostHr(hr) {
        hrU := hr & 0xFFFFFFFF
        return (hrU = 0x887A0005 || hrU = 0x887A0007)
    }

    _ReleaseSizeDependent() {
        this.backRTV := this.SafeRelease(this.backRTV)
        this.backBuffer := this.SafeRelease(this.backBuffer)
        this.hdrSRV := this.SafeRelease(this.hdrSRV)
        this.hdrRTV := this.SafeRelease(this.hdrRTV)
        this.hdrTex := this.SafeRelease(this.hdrTex)
        this.bloomSRV := this.SafeRelease(this.bloomSRV)
        this.bloomRTV := this.SafeRelease(this.bloomRTV)
        this.bloomTex := this.SafeRelease(this.bloomTex)
        this.depthDSV := this.SafeRelease(this.depthDSV)
        this.depthTex := this.SafeRelease(this.depthTex)
    }

    Dispose() {
        if (this.ctx) {
            ComCall(D3D11Core.VT_CTX_CLEARSTATE, this.ctx, "uptr")
            ComCall(D3D11Core.VT_CTX_FLUSH, this.ctx, "uptr")
        }
        this._ReleaseSizeDependent()
        loop 4 {
            this.qDisjoint[A_Index] := this.SafeRelease(this.qDisjoint[A_Index])
            this.qStart[A_Index] := this.SafeRelease(this.qStart[A_Index])
            this.qEnd[A_Index] := this.SafeRelease(this.qEnd[A_Index])
        }
        this.samplerLinear := this.SafeRelease(this.samplerLinear)
        this.blendAlpha := this.SafeRelease(this.blendAlpha)
        this.blendOpaque := this.SafeRelease(this.blendOpaque)
        this.dsNoDepth := this.SafeRelease(this.dsNoDepth)
        this.dsDepthRead := this.SafeRelease(this.dsDepthRead)
        this.dsDepthWrite := this.SafeRelease(this.dsDepthWrite)
        this.rsNoCull := this.SafeRelease(this.rsNoCull)
        this.ctx := this.SafeRelease(this.ctx)
        this.device := this.SafeRelease(this.device)
        this.swapChain := this.SafeRelease(this.swapChain)
    }

    ReleaseSB(sb) {
        if !sb
            return
        sb.srv := this.SafeRelease(sb.srv)
        sb.uav := this.SafeRelease(sb.uav)
        sb.buf := this.SafeRelease(sb.buf)
    }

    SafeRelease(ptr) {
        if (ptr)
            ComCall(D3D11Core.VT_RELEASE, ptr, "uint")
        return 0
    }

    _SafeRelease(&ptr) {
        if (ptr) {
            ComCall(D3D11Core.VT_RELEASE, ptr, "uint")
            ptr := 0
        }
    }

    _Check(hr, where) {
        if (hr != 0)
            throw Error(Format("{} failed with HRESULT 0x{:08X}", where, hr & 0xFFFFFFFF))
    }
}

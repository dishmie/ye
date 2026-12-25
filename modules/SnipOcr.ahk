; ==============================================================================
; modules/SnipOcr.ahk - 框选贴图 (轻量 Snipaste) + 离线屏幕 OCR 取字
;
; 热键:
;   大写键(F13)+F1   框选贴图 (松手把选区钉成置顶悬浮窗, 支持同时钉多张)
;   大写键(F13)+o    框选离线 OCR (优先 RapidOCR，自动回退 Windows OCR)
;
; 贴图窗口操作:
;   左键拖拽         自由移动位置
;   滚轮             缩放 (25% ~ 400%)
;   Ctrl+滚轮        调节贴图透明度
;   O 键             对当前贴图直接跑离线 OCR 取字
;   Ctrl+C           复制贴图图片到剪贴板
;   0 / 1 键         还原 100% 尺寸与不透明度
;   双击/右键/中键/Esc  关闭该贴图
; ==============================================================================

class SnipOcr {
    ; --- 框选浮层状态 ---
    static selecting := false
    static selMode   := "pin"     ; "pin" | "ocr"
    static selGui    := ""
    static selHwnd   := 0
    static vx := 0, vy := 0, vw := 0, vh := 0
    static orig := "", dim := "", back := ""
    static dragging  := false
    static sx := 0, sy := 0, cx := 0, cy := 0

    ; --- 贴图集合: hwnd -> pinObj ---
    static pins := Map()
    static hCrossCursor := 0
    static msgBound := false
    static handlers := Map()

    static Start() {
        Gdip.Startup()
        this.hCrossCursor := DllCall("user32\LoadCursorW", "Ptr", 0, "Ptr", 32515, "Ptr") ; IDC_CROSS
        this.BindMessages()
        ; AddRemove = -1: 确保在 Gdip.Shutdown() 之前释放贴图与画布
        OnExit((*) => SnipOcr.CleanupAll(), -1)

        Features.Bind("SnipOcr.Pin", "F1", (*) => this.BeginSelect("pin"), (*) => Nav.capsDown)
        Features.Bind("SnipOcr.Ocr", "o", (*) => this.BeginSelect("ocr"), (*) => Nav.capsDown && !Nav.HasAltChord())
    }

    static BindMessages() {
        if this.msgBound
            return
        this.handlers := Map(
            0x000F, ObjBindMethod(this, "OnPaint"),
            0x0020, ObjBindMethod(this, "OnSetCursor"),
            0x0201, ObjBindMethod(this, "OnLButtonDown"),
            0x0200, ObjBindMethod(this, "OnMouseMove"),
            0x0202, ObjBindMethod(this, "OnLButtonUp"),
            0x0203, ObjBindMethod(this, "OnLButtonDblClk"),
            0x0204, ObjBindMethod(this, "OnRButtonDown"),
            0x0207, ObjBindMethod(this, "OnMButtonDown"),
            0x020A, ObjBindMethod(this, "OnMouseWheel"),
            0x0100, ObjBindMethod(this, "OnKeyDown")
        )
        for msg, fn in this.handlers
            OnMessage(msg, fn)
        this.msgBound := true
    }

    static CleanupAll() {
        this.CancelSelect()
        this.CloseAllPins()
    }

    ; ==========================================================================
    ; 1. 冻结屏幕 + 双缓冲框选浮层 (支持多显示器, 零闪烁)
    ; ==========================================================================
    static BeginSelect(mode := "pin") {
        if this.selecting
            return
        Gdip.Startup()

        this.selecting := true
        this.selMode   := mode
        this.dragging  := false
        this.sx := 0, this.sy := 0, this.cx := 0, this.cy := 0

        ; 覆盖整个虚拟桌面 (所有显示器)
        this.vx := SysGet(76)
        this.vy := SysGet(77)
        this.vw := SysGet(78)
        this.vh := SysGet(79)

        ; 1) 冻结抓取桌面像素 (CAPTUREBLT | SRCCOPY = 0x40CC0020)
        this.orig := this.CreateDib(this.vw, this.vh)
        hScr := DllCall("user32\GetDC", "Ptr", 0, "Ptr")
        DllCall("gdi32\BitBlt", "Ptr", this.orig.hdc, "Int", 0, "Int", 0, "Int", this.vw, "Int", this.vh
              , "Ptr", hScr, "Int", this.vx, "Int", this.vy, "UInt", 0x40CC0020)
        DllCall("user32\ReleaseDC", "Ptr", 0, "Ptr", hScr)

        ; 2) 生成压暗背景副本 (42% 黑色遮罩)
        this.dim  := this.CreateDib(this.vw, this.vh)
        this.back := this.CreateDib(this.vw, this.vh)
        DllCall("gdi32\BitBlt", "Ptr", this.dim.hdc, "Int", 0, "Int", 0, "Int", this.vw, "Int", this.vh
              , "Ptr", this.orig.hdc, "Int", 0, "Int", 0, "UInt", 0x00CC0020)

        ; 用 1x1 纯黑 DIB + AlphaBlend 快速压暗整屏
        blk := this.CreateDib(1, 1)
        NumPut("UInt", 0xFF000000, blk.bits, 0)
        ; BLENDFUNCTION: {AC_SRC_OVER=0, 0, alpha=110, 0} -> 0x006E0000
        DllCall("msimg32\AlphaBlend", "Ptr", this.dim.hdc, "Int", 0, "Int", 0, "Int", this.vw, "Int", this.vh
              , "Ptr", blk.hdc, "Int", 0, "Int", 0, "Int", 1, "Int", 1, "UInt", 0x006E0000)
        this.FreeDib(blk)

        ; 3) 创建全屏无边框选区窗口 (-DPIScale 保证物理像素 1:1 对应)
        g := Gui("-Caption +AlwaysOnTop +ToolWindow -DPIScale", "ye Snip Overlay")
        g.OnEvent("Escape", (*) => this.CancelSelect())
        g.OnEvent("Close",  (*) => this.CancelSelect())
        this.selGui  := g
        this.selHwnd := g.Hwnd

        g.Show("x" this.vx " y" this.vy " w" this.vw " h" this.vh)
        this.RenderSelect()
        if (mode = "ocr")
            RapidOcr.Prewarm()
    }

    static CancelSelect() {
        if !this.selecting
            return
        this.selecting := false
        this.dragging  := false
        try DllCall("user32\ReleaseCapture")
        if IsObject(this.selGui) {
            try this.selGui.Destroy()
            this.selGui := ""
        }
        this.selHwnd := 0
        if IsObject(this.orig)
            this.FreeDib(this.orig), this.orig := ""
        if IsObject(this.dim)
            this.FreeDib(this.dim), this.dim := ""
        if IsObject(this.back)
            this.FreeDib(this.back), this.back := ""
    }

    static RenderSelect() {
        if (!this.selecting || !this.selHwnd || !IsObject(this.back))
            return

        ; 底层先铺压暗图
        DllCall("gdi32\BitBlt", "Ptr", this.back.hdc, "Int", 0, "Int", 0, "Int", this.vw, "Int", this.vh
              , "Ptr", this.dim.hdc, "Int", 0, "Int", 0, "UInt", 0x00CC0020)

        accent := (this.selMode = "ocr") ? 0x0066D1FF : 0x00BBC539 ; COLORREF = 0x00BBGGRR
        tagTxt := (this.selMode = "ocr") ? "OCR 取字" : "贴图"

        if this.dragging {
            rx := Min(this.sx, this.cx)
            ry := Min(this.sy, this.cy)
            rw := Abs(this.cx - this.sx)
            rh := Abs(this.cy - this.sy)

            if (rw > 0 && rh > 0) {
                ; 选区内还原原始高亮画面
                DllCall("gdi32\BitBlt", "Ptr", this.back.hdc, "Int", rx, "Int", ry, "Int", rw, "Int", rh
                      , "Ptr", this.orig.hdc, "Int", rx, "Int", ry, "UInt", 0x00CC0020)

                ; 2px 彩色边框
                hPen := DllCall("gdi32\CreatePen", "Int", 0, "Int", 2, "UInt", accent, "Ptr")
                oldP := DllCall("gdi32\SelectObject", "Ptr", this.back.hdc, "Ptr", hPen, "Ptr")
                oldB := DllCall("gdi32\SelectObject", "Ptr", this.back.hdc, "Ptr", DllCall("gdi32\GetStockObject", "Int", 5, "Ptr"), "Ptr")
                DllCall("gdi32\Rectangle", "Ptr", this.back.hdc, "Int", rx, "Int", ry, "Int", rx + rw, "Int", ry + rh)
                DllCall("gdi32\SelectObject", "Ptr", this.back.hdc, "Ptr", oldB)
                DllCall("gdi32\SelectObject", "Ptr", this.back.hdc, "Ptr", oldP)
                DllCall("gdi32\DeleteObject", "Ptr", hPen)

                ; 左上角尺寸标签
                lbl := rw " × " rh "  |  " tagTxt
                lx  := rx
                ly  := (ry >= 26) ? (ry - 24) : (ry + 6)
                this.DrawGdiTag(this.back.hdc, lx, ly, lbl)
            }
        } else {
            ; 刚进入框选时在鼠标旁给极简提示
            pt := Buffer(8, 0)
            DllCall("user32\GetCursorPos", "Ptr", pt)
            mx := NumGet(pt, 0, "Int") - this.vx + 16
            my := NumGet(pt, 4, "Int") - this.vy + 16
            this.DrawGdiTag(this.back.hdc, mx, my, "拖拽框选 (" tagTxt ")  ·  右键/Esc 取消")
        }

        hWinDC := DllCall("user32\GetDC", "Ptr", this.selHwnd, "Ptr")
        DllCall("gdi32\BitBlt", "Ptr", hWinDC, "Int", 0, "Int", 0, "Int", this.vw, "Int", this.vh
              , "Ptr", this.back.hdc, "Int", 0, "Int", 0, "UInt", 0x00CC0020)
        DllCall("user32\ReleaseDC", "Ptr", this.selHwnd, "Ptr", hWinDC)
    }

    static DrawGdiTag(hdc, x, y, text) {
        hFont := DllCall("gdi32\CreateFontW", "Int", -13, "Int", 0, "Int", 0, "Int", 0, "Int", 600
                       , "UInt", 0, "UInt", 0, "UInt", 0, "UInt", 1, "UInt", 0, "UInt", 0, "UInt", 5, "UInt", 0
                       , "WStr", "Microsoft YaHei", "Ptr")
        oldF := DllCall("gdi32\SelectObject", "Ptr", hdc, "Ptr", hFont, "Ptr")
        sz := Buffer(8, 0)
        DllCall("gdi32\GetTextExtentPoint32W", "Ptr", hdc, "WStr", text, "Int", StrLen(text), "Ptr", sz)
        tw := NumGet(sz, 0, "Int") + 14
        th := NumGet(sz, 4, "Int") + 6
        if (x + tw > this.vw)
            x := this.vw - tw - 4
        if (y + th > this.vh)
            y := this.vh - th - 4

        rc := Buffer(16, 0)
        NumPut("Int", x, rc, 0), NumPut("Int", y, rc, 4), NumPut("Int", x + tw, rc, 8), NumPut("Int", y + th, rc, 12)
        hBr := DllCall("gdi32\CreateSolidBrush", "UInt", 0x00241E1B, "Ptr")
        DllCall("user32\FillRect", "Ptr", hdc, "Ptr", rc, "Ptr", hBr)
        DllCall("gdi32\DeleteObject", "Ptr", hBr)

        DllCall("gdi32\SetBkMode", "Ptr", hdc, "Int", 1) ; TRANSPARENT
        DllCall("gdi32\SetTextColor", "Ptr", hdc, "UInt", 0x00F5F2EE)
        DllCall("gdi32\TextOutW", "Ptr", hdc, "Int", x + 7, "Int", y + 3, "WStr", text, "Int", StrLen(text))
        DllCall("gdi32\SelectObject", "Ptr", hdc, "Ptr", oldF)
        DllCall("gdi32\DeleteObject", "Ptr", hFont)
    }

    static FinishSelect() {
        rx := Min(this.sx, this.cx)
        ry := Min(this.sy, this.cy)
        rw := Abs(this.cx - this.sx)
        rh := Abs(this.cy - this.sy)
        mode := this.selMode
        scrX := this.vx + rx
        scrY := this.vy + ry

        if (rw < 6 || rh < 6) {
            this.CancelSelect()
            return
        }

        ; 从冻结快照裁出独立 GDI+ Bitmap (24/32bpp 不透明副本)
        pBmp := this.CropOrigToGdipBitmap(rx, ry, rw, rh)
        this.CancelSelect()
        if !pBmp
            return

        if (mode = "pin") {
            this.CreatePin(pBmp, scrX, scrY, rw, rh)
        } else {
            this.RunOcrOnBitmap(pBmp)
        }
    }

    static CropOrigToGdipBitmap(rx, ry, rw, rh) {
        crop := this.CreateDib(rw, rh)
        DllCall("gdi32\BitBlt", "Ptr", crop.hdc, "Int", 0, "Int", 0, "Int", rw, "Int", rh
              , "Ptr", this.orig.hdc, "Int", rx, "Int", ry, "UInt", 0x00CC0020)
        ; 从 GDI HBITMAP 建独立 GDI+ Bitmap, 随后可安全释放 crop DIB
        pBmp := 0
        hr := DllCall("gdiplus\GdipCreateBitmapFromHBITMAP", "Ptr", crop.hbm, "Ptr", 0, "Ptr*", &pBmp)
        this.FreeDib(crop)
        return (hr = 0) ? pBmp : 0
    }

    ; ==========================================================================
    ; 2. 悬浮贴图窗口管理 (支持多张同时置顶 / 拖拽 / 缩放 / 透明 / OCR / 复制)
    ; ==========================================================================
    static CreatePin(pBmp, x, y, w, h) {
        g := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale +E0x80000", "ye Pin")
        g.Show("NoActivate x0 y0 w0 h0")

        pin := {
            gui:     g,
            hwnd:    g.Hwnd,
            pBmp:    pBmp,
            origW:   w,
            origH:   h,
            scale:   1.0,
            alpha:   255,
            x:       x,
            y:       y,
            layered: ""
        }
        this.pins[g.Hwnd] := pin
        this.RenderPin(pin)
    }

    static RenderPin(pin) {
        bw := 2 ; 边框余量 (每侧 1px)
        dw := Max(24, Round(pin.origW * pin.scale))
        dh := Max(24, Round(pin.origH * pin.scale))
        cw := dw + bw
        ch := dh + bw

        if IsObject(pin.layered) {
            if (pin.layered.w != cw || pin.layered.h != ch) {
                Gdip.FreeLayered(pin.layered)
                pin.layered := Gdip.CreateLayered(cw, ch)
            }
        } else {
            pin.layered := Gdip.CreateLayered(cw, ch)
        }

        L := pin.layered
        Gdip.Clear(L)
        Gdip.DrawImage(L, pin.pBmp, 1, 1, dw, dh)
        ; 1px 精致半透明青绿边框, 防止白底贴图融进白底文档
        Gdip.DrawRoundRect(L, 0xCC39C5BB, 1.2, 0.5, 0.5, cw - 1, ch - 1, 2)

        Gdip.PushToWindow(pin.hwnd, L, pin.x, pin.y, pin.alpha)
    }

    static ClosePin(hwnd) {
        if !this.pins.Has(hwnd)
            return
        pin := this.pins.Delete(hwnd)
        if IsObject(pin.layered)
            Gdip.FreeLayered(pin.layered)
        if pin.pBmp
            Gdip.DisposeImage(pin.pBmp)
        if IsObject(pin.gui)
            try pin.gui.Destroy()
    }

    static CloseAllPins() {
        hwnds := []
        for hwnd, _ in this.pins
            hwnds.Push(hwnd)
        for hwnd in hwnds
            this.ClosePin(hwnd)
        if (hwnds.Length > 0)
            ShowTip("已关闭全部 " hwnds.Length " 张贴图", 1200)
    }

    static CopyBitmapToClipboard(pBmp) {
        hbm := 0
        if (DllCall("gdiplus\GdipCreateHBITMAPFromBitmap", "Ptr", pBmp, "Ptr*", &hbm, "UInt", 0xFFFFFFFF) != 0 || !hbm) {
            ShowTip("复制图片失败", 1500, "FF4D4F")
            return
        }
        if DllCall("user32\OpenClipboard", "Ptr", 0) {
            DllCall("user32\EmptyClipboard")
            ; CF_BITMAP = 2; SetClipboardData 成功接管 hbm 所有权, 失败才需手动释放
            if !DllCall("user32\SetClipboardData", "UInt", 2, "Ptr", hbm, "Ptr")
                DllCall("gdi32\DeleteObject", "Ptr", hbm)
            DllCall("user32\CloseClipboard")
            ShowTip("已复制贴图到剪贴板", 1200, "39C5BB")
        } else {
            DllCall("gdi32\DeleteObject", "Ptr", hbm)
            ShowTip("打开剪贴板失败", 1500, "FF4D4F")
        }
    }

    ; ==========================================================================
    ; 3. 离线 OCR：可选 RapidOCR，缺失或无结果时使用 WinRT
    ; ==========================================================================
    ; 接管独立位图的所有权。等待识别期间可以关闭原贴图。
    static RunOcrOnBitmap(pBmp) {
        static busy := false
        if busy {
            Gdip.DisposeImage(pBmp)
            ShowTip("OCR 正在识别中", 1200, "FFD166")
            return
        }
        busy := true
        pending := () => ShowTip("OCR 正在识别中…", 9500, "FFD166")
        SetTimer pending, -450
        try {
            txt := this.RecognizeBitmap(pBmp, &source)

            if (txt = "") {
                ShowTip("OCR 未识别到文字", 1800, "FFD166")
                return
            }

            A_Clipboard := txt
            preview := StrReplace(txt, "`n", " ")
            if (StrLen(preview) > 90)
                preview := SubStr(preview, 1, 90) "..."
            ShowTip(source " 已复制 (" StrLen(txt) " 字):`n" preview, 2600, "FFD166")
        } catch as e {
            ShowTip("OCR 识别失败: " e.Message, 2500, "FF4D4F")
        } finally {
            SetTimer pending, 0
            busy := false
            Gdip.DisposeImage(pBmp)
        }
    }

    static CreateOcrEngine() {
        statics := this.WinRtFactory("Windows.Media.Ocr.OcrEngine", "{5BFFA85A-3384-3540-9940-699120D428A8}")
        ; 默认引擎跟随用户语言顺序，英文排在前面时会跳过中文。
        pEngine := 0
        try {
            ComCall(7, statics, "Ptr*", &pList := 0) ; AvailableRecognizerLanguages
            langs := ComValue(13, pList)
            ComCall(7, langs, "UInt*", &count := 0)
            loop count {
                ComCall(6, langs, "UInt", A_Index - 1, "Ptr*", &pLang := 0)
                lang := ComValue(13, pLang)
                ComCall(6, lang, "Ptr*", &tag := 0) ; ILanguage.LanguageTag
                if !RegExMatch(this.ReadHString(tag), "i)^zh-(Hans|CN)(-|$)")
                    continue
                ComCall(9, statics, "Ptr", lang, "Ptr*", &pEngine) ; TryCreateFromLanguage
                if pEngine
                    return ComValue(13, pEngine)
            }
        }
        ComCall(10, statics, "Ptr*", &pEngine) ; TryCreateFromUserProfileLanguages
        if !pEngine
            throw Error("系统未安装可用的 OCR 语言包")
        return ComValue(13, pEngine)
    }

    static ReadHString(hStr) {
        if !hStr
            return ""
        try {
            ptr := DllCall("combase\WindowsGetStringRawBuffer", "Ptr", hStr, "UInt*", &length := 0, "Ptr")
            return StrGet(ptr, length, "UTF-16")
        } finally DllCall("combase\WindowsDeleteString", "Ptr", hStr)
    }

    static RecognizeBitmap(pBmp, &source := "") {
        source := "RapidOCR"
        ow := 0, oh := 0
        DllCall("gdiplus\GdipGetImageWidth",  "Ptr", pBmp, "UInt*", &ow)
        DllCall("gdiplus\GdipGetImageHeight", "Ptr", pBmp, "UInt*", &oh)
        if (ow = 0 || oh = 0)
            return ""

        text := RapidOcr.Recognize(pBmp, ow, oh)
        if text != ""
            return text

        source := "Windows OCR"
        ; 小图自动 2x 双三次放大 + 四周加 16px 留白 (取左上角像素作底色, 兼顾浅色与暗色主题)
        ; 紧贴文字边缘框选时, 留白能显著避免首尾字符漏识
        scale := (ow < 1200 && oh < 800) ? 2.0 : 1.0
        if (Max(ow, oh) * scale > 2360)
            scale := 2360.0 / Max(ow, oh)
        engine := this.CreateOcrEngine()
        text := this.RecognizeAtScale(pBmp, engine, ow, oh, scale)
        ; 短数字等内容放大后可能检测不到，仅在空结果时按原尺寸重试。
        if text = "" && scale > 1
            text := this.RecognizeAtScale(pBmp, engine, ow, oh, 1)
        return text
    }

    static RecognizeAtScale(pBmp, engine, ow, oh, scale) {
        dw  := Max(1, Round(ow * scale))
        dh  := Max(1, Round(oh * scale))
        pad := 16
        tw  := dw + pad * 2
        th  := dh + pad * 2

        bgArgb := 0xFFFFFFFF
        DllCall("gdiplus\GdipBitmapGetPixel", "Ptr", pBmp, "Int", 0, "Int", 0, "UInt*", &bgArgb)
        bgArgb := (bgArgb & 0x00FFFFFF) | 0xFF000000

        L := Gdip.CreateLayered(tw, th)
        Gdip.Clear(L, bgArgb)
        Gdip.DrawImage(L, pBmp, pad, pad, dw, dh)

        rect := Buffer(16, 0)
        NumPut("Int", 0, rect, 0), NumPut("Int", 0, rect, 4), NumPut("Int", tw, rect, 8), NumPut("Int", th, rect, 12)
        bd := Buffer(A_PtrSize = 8 ? 32 : 24, 0)
        ; PixelFormat32bppARGB = 0x26200A (内存中字节序即 BGRA8)
        DllCall("gdiplus\GdipBitmapLockBits", "Ptr", L.pBmp, "Ptr", rect, "UInt", 1, "Int", 0x26200A, "Ptr", bd)
        scan0     := NumGet(bd, 16, "Ptr")
        stride    := NumGet(bd, 8, "Int")
        byteCount := tw * th * 4

        bufFactory := this.WinRtFactory("Windows.Storage.Streams.Buffer", "{71AF914D-C10F-484B-BC50-14BC623B3A27}")
        pBuf := 0
        ComCall(6, bufFactory, "UInt", byteCount, "Ptr*", &pBuf)
        ibuf := ComValue(13, pBuf)
        ComCall(8, ibuf, "UInt", byteCount)
        bba := ComObjQuery(ibuf, "{905a0fef-bc53-11df-8c49-001e4fc686da}")
        destPtr := 0
        ComCall(3, bba, "Ptr*", &destPtr)

        if (stride = tw * 4) {
            DllCall("ntdll\RtlMoveMemory", "Ptr", destPtr, "Ptr", scan0, "UPtr", byteCount)
        } else {
            loop th
                DllCall("ntdll\RtlMoveMemory", "Ptr", destPtr + (A_Index - 1) * tw * 4
                      , "Ptr", scan0 + (A_Index - 1) * stride, "UPtr", tw * 4)
        }
        DllCall("gdiplus\GdipBitmapUnlockBits", "Ptr", L.pBmp, "Ptr", bd)
        Gdip.FreeLayered(L)

        ; ISoftwareBitmapStatics::CreateCopyFromBuffer (vtable 9): BitmapPixelFormat::Bgra8 = 87
        sbStatics := this.WinRtFactory("Windows.Graphics.Imaging.SoftwareBitmap", "{DF0385DB-672F-4A9D-806E-C2442F343E86}")
        pSb := 0
        ComCall(9, sbStatics, "Ptr", ibuf, "Int", 87, "Int", tw, "Int", th, "Ptr*", &pSb)
        sb := ComValue(13, pSb)

        pAsync := 0
        ComCall(6, engine, "Ptr", sb, "Ptr*", &pAsync) ; RecognizeAsync
        asyncOp   := ComValue(13, pAsync)
        asyncInfo := ComObjQuery(asyncOp, "{00000036-0000-0000-C000-000000000046}")
        status := 0
        loop 300 {
            ComCall(7, asyncInfo, "Int*", &status)
            if (status != 0)
                break
            Sleep 10
        }
        if (status != 1)
            throw Error("OCR 异步任务未完成 (状态 " status ")")

        pRes := 0
        ComCall(8, asyncOp, "Ptr*", &pRes)
        ocrRes := ComValue(13, pRes)

        pLines := 0
        ComCall(6, ocrRes, "Ptr*", &pLines)
        lines := ComValue(13, pLines)
        lineCount := 0
        ComCall(7, lines, "UInt*", &lineCount)

        out := ""
        loop lineCount {
            pLine := 0
            ComCall(6, lines, "UInt", A_Index - 1, "Ptr*", &pLine)
            lineObj := ComValue(13, pLine)
            hStr := 0
            ComCall(7, lineObj, "Ptr*", &hStr)
            lineTxt := this.CleanCjkSpaces(this.ReadHString(hStr))
            out .= (A_Index > 1 ? "`n" : "") lineTxt
        }

        try {
            closable := ComObjQuery(sb, "{30D5A829-7FA4-4026-83BB-D75BAE4EA99E}")
            ComCall(6, closable)
        }
        return Trim(out, " `t`r`n")
    }

    ; 清理 WinRT zh-Hans-CN OCR 在中文字符 / 中文标点之间插入的多余空格
    static CleanCjkSpaces(s) {
        static pat := "(?<=[\x{4E00}-\x{9FFF}\x{3000}-\x{303F}\x{FF00}-\x{FFEF}])[ \t]+(?=[\x{4E00}-\x{9FFF}\x{3000}-\x{303F}\x{FF00}-\x{FFEF}])"
        return RegExReplace(Trim(s), pat, "")
    }

    static WinRtFactory(className, iidStr) {
        hStr := 0
        DllCall("combase\WindowsCreateString", "WStr", className, "UInt", StrLen(className), "Ptr*", &hStr)
        guid := Buffer(16, 0)
        DllCall("ole32\CLSIDFromString", "WStr", iidStr, "Ptr", guid)
        pFact := 0
        hr := DllCall("combase\RoGetActivationFactory", "Ptr", hStr, "Ptr", guid, "Ptr*", &pFact, "Int")
        DllCall("combase\WindowsDeleteString", "Ptr", hStr)
        if (hr != 0 || !pFact)
            throw Error("WinRT 工厂加载失败: " className)
        return ComValue(13, pFact)
    }

    ; ==========================================================================
    ; 4. 窗口消息路由 (框选浮层 + 全部贴图窗口)
    ; ==========================================================================
    static OnPaint(wParam, lParam, msg, hwnd) {
        if (this.selecting && hwnd = this.selHwnd)
            this.RenderSelect()
    }

    static OnSetCursor(wParam, lParam, msg, hwnd) {
        if (this.selecting && hwnd = this.selHwnd) {
            DllCall("user32\SetCursor", "Ptr", this.hCrossCursor)
            return true
        }
    }

    static OnLButtonDown(wParam, lParam, msg, hwnd) {
        if (this.selecting && hwnd = this.selHwnd) {
            this.sx := this.LoWordSigned(lParam)
            this.sy := this.HiWordSigned(lParam)
            this.cx := this.sx
            this.cy := this.sy
            this.dragging := true
            DllCall("user32\SetCapture", "Ptr", hwnd)
            this.RenderSelect()
            return 0
        }
        if this.pins.Has(hwnd) {
            ; 原生系统标题栏拖拽, 零延迟丝滑移动
            PostMessage(0x00A1, 2, 0, hwnd)
            return 0
        }
    }

    static OnMouseMove(wParam, lParam, msg, hwnd) {
        if (this.selecting && hwnd = this.selHwnd) {
            if this.dragging {
                this.cx := this.LoWordSigned(lParam)
                this.cy := this.HiWordSigned(lParam)
            }
            this.RenderSelect()
            return 0
        }
    }

    static OnLButtonUp(wParam, lParam, msg, hwnd) {
        if (this.selecting && hwnd = this.selHwnd && this.dragging) {
            this.cx := this.LoWordSigned(lParam)
            this.cy := this.HiWordSigned(lParam)
            this.dragging := false
            DllCall("user32\ReleaseCapture")
            SetTimer () => this.FinishSelect(), -1
            return 0
        }
    }

    static OnLButtonDblClk(wParam, lParam, msg, hwnd) {
        if this.pins.Has(hwnd) {
            SetTimer () => this.ClosePin(hwnd), -1
            return 0
        }
    }

    static OnRButtonDown(wParam, lParam, msg, hwnd) {
        if (this.selecting && hwnd = this.selHwnd) {
            SetTimer () => this.CancelSelect(), -1
            return 0
        }
        if this.pins.Has(hwnd) {
            SetTimer () => this.ClosePin(hwnd), -1
            return 0
        }
    }

    static OnMButtonDown(wParam, lParam, msg, hwnd) {
        if this.pins.Has(hwnd) {
            SetTimer () => this.ClosePin(hwnd), -1
            return 0
        }
    }

    static OnMouseWheel(wParam, lParam, msg, hwnd) {
        if !this.pins.Has(hwnd)
            return
        pin := this.pins[hwnd]
        ; 同步拖拽后的实时坐标
        try {
            WinGetPos(&wx, &wy, , , "ahk_id " hwnd)
            pin.x := wx, pin.y := wy
        }
        delta := this.HiWordSigned(wParam)
        dir   := (delta > 0) ? 1 : -1

        if (wParam & 0x0008) {
            ; Ctrl + 滚轮: 调节贴图透明度
            pin.alpha := Min(255, Max(60, pin.alpha + dir * 20))
            this.RenderPin(pin)
            ShowMeter("贴图透明度", Round(pin.alpha * 100 / 255), "38BDF8", 750)
        } else {
            ; 滚轮: 缩放贴图 (25% ~ 400%)
            pin.scale := Min(4.0, Max(0.25, Round(pin.scale + dir * 0.1, 2)))
            this.RenderPin(pin)
            ShowTip("贴图缩放: " Round(pin.scale * 100) "%", 750, "39C5BB")
        }
        return 0
    }

    static OnKeyDown(wParam, lParam, msg, hwnd) {
        if !this.pins.Has(hwnd)
            return
        pin := this.pins[hwnd]
        if (wParam = 0x1B) {                 ; Esc: 关闭
            SetTimer () => this.ClosePin(hwnd), -1
            return 0
        }
        if (wParam = 0x4F) {                 ; O: 对当前贴图直接跑 OCR
            if !DllCall("gdiplus\GdipCloneImage", "Ptr", pin.pBmp, "Ptr*", &copy := 0)
                SetTimer () => this.RunOcrOnBitmap(copy), -1
            return 0
        }
        if (wParam = 0x43 && GetKeyState("Ctrl", "P")) { ; Ctrl+C: 复制图片
            SetTimer () => this.CopyBitmapToClipboard(pin.pBmp), -1
            return 0
        }
        if (wParam = 0x30 || wParam = 0x31) { ; 0 / 1: 还原 100%
            try {
                WinGetPos(&wx, &wy, , , "ahk_id " hwnd)
                pin.x := wx, pin.y := wy
            }
            pin.scale := 1.0
            pin.alpha := 255
            this.RenderPin(pin)
            ShowTip("贴图已还原 100%", 750, "39C5BB")
            return 0
        }
    }

    static LoWordSigned(v) {
        n := v & 0xFFFF
        return (n >= 0x8000) ? (n - 0x10000) : n
    }

    static HiWordSigned(v) {
        n := (v >> 16) & 0xFFFF
        return (n >= 0x8000) ? (n - 0x10000) : n
    }

    ; --- 底层 GDI 32bpp DIB 辅助 ---
    static CreateDib(w, h) {
        hdc := DllCall("gdi32\CreateCompatibleDC", "Ptr", 0, "Ptr")
        bi := Buffer(40, 0)
        NumPut("UInt", 40, bi, 0), NumPut("Int", w, bi, 4), NumPut("Int", -h, bi, 8)
        NumPut("UShort", 1, bi, 12), NumPut("UShort", 32, bi, 14)
        hbm := DllCall("gdi32\CreateDIBSection", "Ptr", hdc, "Ptr", bi, "UInt", 0
                     , "Ptr*", &bits := 0, "Ptr", 0, "UInt", 0, "Ptr")
        obm := DllCall("gdi32\SelectObject", "Ptr", hdc, "Ptr", hbm, "Ptr")
        return { hdc: hdc, hbm: hbm, obm: obm, bits: bits, w: w, h: h }
    }

    static FreeDib(d) {
        DllCall("gdi32\SelectObject", "Ptr", d.hdc, "Ptr", d.obm)
        DllCall("gdi32\DeleteObject", "Ptr", d.hbm)
        DllCall("gdi32\DeleteDC",     "Ptr", d.hdc)
    }
}

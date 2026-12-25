; ##############################################################################
; PART 0 | 脚本入口与管理员权限自提（全局公共）
; ##############################################################################
#Requires AutoHotkey v2.0
#SingleInstance Force

; 管理员权限自提
if not A_IsAdmin {
    Run '*RunAs "' A_ScriptFullPath '"'
    ExitApp
}

; ##############################################################################
; PART 1 | [核心主程序] Windows 任务栏防误触与自动隐藏引擎（核心隔离区）
; 说明：以下专职负责底边任务栏保活/隐藏，勿与下方扩展快捷键混写。
;       在 VS Code 等编辑器中可直接折叠此 #region，防止改扩展时误伤主程序。
; ##############################################################################
; #region [CORE] Windows Taskbar Engine (核心主程序，勿随意改动)
; ============================================================
; 全局配置与状态（fuxx2：极简双条件悬停保活 + 纯净 Win+1/2/3 路由）
; 核心交互：
; 1. 唤醒：按住 Win 键 + 鼠标放到底部 -> 任务栏持续展开显示（此时松开 Win 键也不会缩回）
; 2. 交互：只要鼠标在任务栏/托盘/右键菜单内，持续保持显示，从容点击或拖拽重排 Pin 图标
; 3. 收起：鼠标一旦移出任务栏范围 -> 自动平滑隐藏
; 4. 防误触：鼠标单独划到底部坚决不弹！
; 5. 快捷键：Win+1/2/3/4... 瞬发切换应用，150ms 自然收起，零焦点干扰
; 6. 纯净精简：彻底剔除三击 Win 检测与全局鼠标按键 Hook，极低系统开销
; 7. 稳定性：彻底修复 fuxx9 原始看门狗状态死锁，无需按 Win+1 碰巧解锁
; ============================================================
global g_State := -1             ; 任务栏逻辑状态：-1=未知, 0=隐藏, 1=显示
global g_HoverActive := false    ; 是否已通过 Win+触底 激活了任务栏鼠标悬停交互会话
global g_LeaveGraceTick := 0     ; 鼠标刚移开任务栏时的微缓冲（250ms 防手抖闪烁）

; 退出脚本时恢复任务栏显示，避免残留隐藏
OnExit((*) => DoShow())

; 启动后 600ms 初次收起（等待 Explorer 桌面环境完全加载就绪）
SetTimer(() => DoHide(), -600)

; ============================================================
; 【看门狗】Inspector：每 800ms 巡查一次
; 彻底修复原版 ForceHide 未同步 g_State 的致命 Bug！
; 仅在完全没有保活需求时，压制第三方应用偷弹的任务栏
; ============================================================
SetTimer(Inspector, 800)

Inspector() {
    global g_State
    if ShouldKeepAlive()
        return
        
    prev := DetectHiddenWindows(true)
    hwndMain := WinExist("ahk_class Shell_TrayWnd")
    DetectHiddenWindows(prev)
    if hwndMain && DllCall("User32\IsWindowVisible", "Ptr", hwndMain) {
        ForceHide()
    } else {
        g_State := 0
    }
}

ForceHide() {
    global g_State
    g_State := 0  ; ★★★ 强制同步状态，彻底消灭状态机死锁！
    prev := DetectHiddenWindows(true)
    hwndMain := WinExist("ahk_class Shell_TrayWnd")
    hwndSec  := WinExist("ahk_class Shell_SecondaryTrayWnd")
    DetectHiddenWindows(prev)
    if hwndMain
        DllCall("User32\ShowWindow", "Ptr", hwndMain, "Int", 0)   ; SW_HIDE
    if hwndSec
        DllCall("User32\ShowWindow", "Ptr", hwndSec,  "Int", 0)
}

; ============================================================
; 显示任务栏
; 使用 SW_SHOWNA (8)：纯显示，绝不抢焦点，绝不改变 Z 序，绝不干扰 Win+1/2/3！
; ============================================================
DoShow() {
    global g_State
    prev := DetectHiddenWindows(true)
    hwndMain := WinExist("ahk_class Shell_TrayWnd")
    hwndSec  := WinExist("ahk_class Shell_SecondaryTrayWnd")
    DetectHiddenWindows(prev)
    
    isVis := hwndMain ? DllCall("User32\IsWindowVisible", "Ptr", hwndMain) : false
    if (g_State == 1 && isVis)
        return
        
    g_State := 1
    if hwndMain
        DllCall("User32\ShowWindow", "Ptr", hwndMain, "Int", 8)   ; SW_SHOWNA
    if hwndSec
        DllCall("User32\ShowWindow", "Ptr", hwndSec,  "Int", 8)
}

; ============================================================
; 隐藏任务栏
; ============================================================
DoHide() {
    global g_State
    prev := DetectHiddenWindows(true)
    hwndMain := WinExist("ahk_class Shell_TrayWnd")
    hwndSec  := WinExist("ahk_class Shell_SecondaryTrayWnd")
    DetectHiddenWindows(prev)
    
    isVis := hwndMain ? DllCall("User32\IsWindowVisible", "Ptr", hwndMain) : false
    if (g_State == 0 && !isVis)
        return
        
    g_State := 0
    if hwndMain
        DllCall("User32\ShowWindow", "Ptr", hwndMain, "Int", 0)   ; SW_HIDE
    if hwndSec
        DllCall("User32\ShowWindow", "Ptr", hwndSec,  "Int", 0)
}

; ============================================================
; 【核心引擎】保活仲裁主循环：每 50ms 评估一次全局保活状态
; ============================================================
SetTimer(KeepAliveArbiter, 50)

KeepAliveArbiter() {
    global g_State
    if ShouldKeepAlive() {
        DoShow()
    } else {
        if g_State != 0
            DoHide()
    }
}

; ============================================================
; 保活判定逻辑（真·极简状态流）
; ============================================================
ShouldKeepAlive() {
    global g_HoverActive, g_LeaveGraceTick
    
    ; 1. 系统开始菜单、搜索UI、托盘右键菜单处于打开状态 -> 保持显示
    if IsMenuOrSearchOpen()
        return true

    isWinHeld := GetKeyState("LWin", "P") || GetKeyState("RWin", "P")
    inTaskbar := IsMouseInTaskbarArea()
    atBottom  := IsMouseAtBottomEdge()
    now       := A_TickCount

    ; 2. 【核心唤醒触发点】
    ; 只要同时满足【按住 Win 键】并且【鼠标放到底部/任务栏】，立刻激活悬停交互会话！
    if (isWinHeld && (atBottom || inTaskbar)) {
        g_HoverActive := true
        g_LeaveGraceTick := 0
        return true
    }

    ; 3. 【悬停会话中】：松开 Win 键后依然可以从容操作
    if g_HoverActive {
        if inTaskbar {
            ; 只要鼠标一直在任务栏区域内（点击、拖拽图标、看托盘等），无限保活！
            g_LeaveGraceTick := 0
            return true
        } else {
            ; 鼠标离开任务栏，给 250ms 防手抖缓冲期；超过缓冲期则结束悬停会话并收起
            if (g_LeaveGraceTick == 0) {
                g_LeaveGraceTick := now + 250
                return true
            } else if (now < g_LeaveGraceTick) {
                return true
            } else {
                g_HoverActive := false
                g_LeaveGraceTick := 0
                return false
            }
        }
    }

    ; 4. 【Win 组合键切换期】：按住 Win 键（但未去底栏）
    ; 任务栏保持显示，供系统识别 Win+1/2/3/4... Pin 切换
    if isWinHeld
        return true

    ; 5. 既没按 Win，又不在悬停会话中：鼠标单独放到底部坚决不弹，保持隐藏！
    return false
}

; ============================================================
; 获取鼠标所在显示器的物理工作区底边（支持多显示器与不同DPI缩放）
; ============================================================
GetMouseMonitorBottom() {
    CoordMode "Mouse", "Screen"
    MouseGetPos(&mX, &mY)
    monCount := MonitorGetCount()
    loop monCount {
        MonitorGet(A_Index, &mL, &mT, &mR, &mB)
        if (mX >= mL && mX < mR && mY >= mT && mY < mB)
            return mB
    }
    return A_ScreenHeight
}

; ============================================================
; 检测光标是否处于屏幕最底边（触底判定：距离底边 <= 5 像素）
; ============================================================
IsMouseAtBottomEdge() {
    CoordMode "Mouse", "Screen"
    MouseGetPos(&mX, &mY)
    monB := GetMouseMonitorBottom()
    return (mY >= monB - 5)
}

; ============================================================
; 检测光标是否在任务栏、托盘或其上下文浮层内
; 支持：任务栏背景、Pin 图标子控件、系统托盘区、溢出浮窗、右键菜单等
; ============================================================
IsMouseInTaskbarArea() {
    CoordMode "Mouse", "Screen"
    MouseGetPos(&mX, &mY, &mHwnd)
    if !mHwnd
        return false
        
    prev := DetectHiddenWindows(true)
    hwndMain := WinExist("ahk_class Shell_TrayWnd")
    hwndSec  := WinExist("ahk_class Shell_SecondaryTrayWnd")
    DetectHiddenWindows(prev)
    
    ; 1. 祖先窗口判定（子控件溯源，Pin 图标点击/拖拽支持）
    rootHwnd := DllCall("User32\GetAncestor", "Ptr", mHwnd, "UInt", 2, "Ptr") ; GA_ROOT = 2
    if (mHwnd == hwndMain || mHwnd == hwndSec || rootHwnd == hwndMain || rootHwnd == hwndSec)
        return true
        
    ; 2. 物理几何坐标碰撞判定
    if hwndMain {
        rc := Buffer(16, 0)
        if DllCall("User32\GetWindowRect", "Ptr", hwndMain, "Ptr", rc) {
            tL := NumGet(rc, 0, "Int"), tT := NumGet(rc, 4, "Int")
            tR := NumGet(rc, 8, "Int"), tB := NumGet(rc, 12, "Int")
            if (mX >= tL && mX <= tR && mY >= tT && mY <= tB)
                return true
        }
    }
    if hwndSec {
        rc := Buffer(16, 0)
        if DllCall("User32\GetWindowRect", "Ptr", hwndSec, "Ptr", rc) {
            tL := NumGet(rc, 0, "Int"), tT := NumGet(rc, 4, "Int")
            tR := NumGet(rc, 8, "Int"), tB := NumGet(rc, 12, "Int")
            if (mX >= tL && mX <= tR && mY >= tT && mY <= tB)
                return true
        }
    }
    
    ; 3. 白名单类名与进程判定（系统托盘溢出单、右键上下文菜单、开始菜单等）
    try {
        cClass := WinGetClass(mHwnd)
        rClass := rootHwnd ? WinGetClass(rootHwnd) : ""
        cExe   := WinGetProcessName(mHwnd)
        if (cClass = "Shell_TrayWnd" || rClass = "Shell_TrayWnd"
         || cClass = "Shell_SecondaryTrayWnd" || rClass = "Shell_SecondaryTrayWnd"
         || cClass = "NotifyIconOverflowWindow" || rClass = "NotifyIconOverflowWindow"
         || cClass = "#32768"
         || cClass = "Windows.UI.Core.CoreWindow"
         || cClass = "MSTaskListWClass"
         || cClass = "TrayNotifyWnd"
         || cClass = "ToolbarWindow32"
         || cClass = "DirectUIHWND"
         || cExe = "StartMenuExperienceHost.exe"
         || cExe = "SearchHost.exe"
         || cExe = "SearchApp.exe"
         || cExe = "SearchUI.exe"
         || cExe = "ShellExperienceHost.exe") {
            return true
        }
    }
    
    return false
}

; ============================================================
; 检测开始菜单/Windows 搜索是否仍打开
; ============================================================
IsMenuOrSearchOpen() {
    prev := DetectHiddenWindows(false)
    r := WinExist("ahk_exe StartMenuExperienceHost.exe")
      || WinExist("ahk_exe SearchHost.exe")
      || WinExist("ahk_exe SearchApp.exe")
      || WinExist("ahk_exe SearchUI.exe")
      || WinExist("ahk_class #32768")
    DetectHiddenWindows(prev)
    return r
}

; ============================================================
; Win 键按下：
; 1. 瞬发展现任务栏（SW_SHOWNA），确保原生 Win+1/2/3 完美切换
; 2. 发送 vkE8 屏蔽系统开始菜单误闪烁
; ============================================================
~LWin::
~RWin:: {
    Send "{Blind}{vkE8}"
    DoShow()
}

; ============================================================
; Win 键抬起：
; 1. 组合键（Win+1/2/3, Win+E, Win+R 等）：抬起后 150ms 自动收回任务栏
; 2. 单按松开：
;    - 若已激活底部悬停会话（Win+放到底部），继续保持悬停，绝不收起！
;    - 若没有触发底部悬停会话，松开后立即平滑收起！
; ============================================================
~LWin Up::
~RWin Up:: {
    global g_HoverActive
    
    ; 场景 1：组合键（用户按了 Win+1/2/3/E/R 等）
    if (A_PriorKey != "LWin" && A_PriorKey != "RWin") {
        if !g_HoverActive
            SetTimer(() => (!g_HoverActive && DoHide()), -150)
        return
    }
    
    ; 场景 2：单按 Win 松开
    ; 若当前鼠标未在任务栏激活悬停会话，松开 Win 键立即收回
    if !g_HoverActive {
        DoHide()
    }
}
; #endregion [CORE] Windows Taskbar Engine


; ##############################################################################
; PART 2 | [独立扩展工具箱] 个人全局快捷键（与任务栏核心完全隔离）
; 隔离约定：
;   1. 每个扩展功能用独立 class 封装私有状态/定时器/弹窗，不污染全局命名空间。
;   2. 应用专属热键必须成对使用 #HotIf ... #HotIf 收尾，避免影响后续模块。
; ##############################################################################

; #region [EXT-1] Antigravity 2.0 防误触快捷键屏蔽（仅对 Antigravity.exe 生效）
#HotIf WinActive("ahk_exe Antigravity.exe")
^+r::return  ; 禁用 Ctrl+Shift+R（防止强制刷新/重登）
^w::return   ; 禁用 Ctrl+W（防止意外关闭窗口）
#HotIf
; #endregion [EXT-1] Antigravity 2.0 防误触快捷键屏蔽

; #region [EXT-2] 全局 Windows 音频控制（静音 + 音量加减 + 长按1秒连调 + 输出设备切换）
; 热键总览（严格限定组合键，不影响任务栏引擎与编辑器多光标热键）：
;   Ctrl + Alt + M    : 一键静音 / 取消静音
;   Ctrl + Alt + Up   : 音量 +2%（按住 1 秒后持续连加，松开即停）
;   Ctrl + Alt + Down : 音量 -2%（按住 1 秒后持续连减，松开即停）
;   Ctrl + Alt + L    : 切换输出设备（EDIFIER W820NB Stereo 耳机 ↔ Realtek 扬声器）
^!m::AudioHotkeyModule.ToggleMute()
^!Up::AudioHotkeyModule.OnVolumeKeyDown("Up", AudioHotkeyModule.StepSize)
^!Up Up::AudioHotkeyModule.OnVolumeKeyUp("Up")
^!Down::AudioHotkeyModule.OnVolumeKeyDown("Down", -AudioHotkeyModule.StepSize)
^!Down Up::AudioHotkeyModule.OnVolumeKeyUp("Down")
^!l::AudioHotkeyModule.ToggleOutputDevice()

class AudioHotkeyModule {
    ; --- 可调手感与设备参数（集中管理） ---
    static StepSize       := 2     ; 单次/连调步长（%）
    static HoldDelayMs    := 1000  ; 按住多少毫秒后进入连续加减
    static RepeatRateMs   := 80    ; 连调间隔（毫秒，约 25%/秒）
    static ToastTimeoutMs := 1200  ; 右下角小弹窗自动消失时长（毫秒）

    ; Ctrl+Alt+L 交替切换的两个播放设备（优先精确匹配全名，再按关键字兜底，避免蓝牙重连换 GUID 失效）
    static OutputDevices := [
        {
            title:  "🎧 已切至耳机",
            short:  "EDIFIER W820NB Stereo",
            accent: "38BDF8",
            exact:  "Headphones (EDIFIER W820NB 双金标版 Stereo)",
            tokens: ["EDIFIER W820NB", "Stereo"]
        },
        {
            title:  "🔈 已切至扬声器",
            short:  "Speakers (Realtek Audio)",
            accent: "22C55E",
            exact:  "Speakers (Realtek(R) Audio)",
            tokens: ["Speakers", "Realtek"]
        }
    ]

    ; --- 内部私有状态（类内完全隔离，不与任务栏核心共享任何变量） ---
    static _toastGui       := 0
    static _barCtrl        := 0
    static _titleCtrl      := 0
    static _bodyCtrl       := 0
    static _progCtrl       := 0
    static _hideTimer      := 0

    static _holdKey        := ""
    static _holdDelta      := 0
    static _holdStartTick  := 0
    static _lastRepeatTick := 0
    static _holdTimer      := 0
    static _chimeBuf       := 0   ; 内存 WAV 提示音缓存（首次使用时合成）

    static __New() {
        this._hideTimer := ObjBindMethod(this, "HideToast")
        this._holdTimer := ObjBindMethod(this, "_OnHoldTick")
    }

    static ToggleMute() {
        try {
            SoundSetMute(-1)
            isMuted := SoundGetMute()
        } catch {
            this.ShowToast("⚠️ 无法切换静音", "未检测到可用的 Windows 音频输出设备", "F59E0B", -1, 1800)
            return
        }

        vol := -1
        volPrefix := ""
        try {
            vol := Round(SoundGetVolume())
            volPrefix := "当前音量 " vol "% · "
        }

        if isMuted {
            this.ShowToast("🔇 系统已静音", volPrefix "再按 Ctrl+Alt+M 恢复", "EF4444", vol)
        } else {
            this.PlayUnmuteChime()
            this.ShowToast("🔊 已恢复声音", volPrefix "按 Ctrl+Alt+M 静音", "22C55E", vol)
        }
    }

    ; 温柔的两音符上行提示音（G5→D6 正弦波 + 柔和起音/指数衰减，纯内存合成，无需外部文件，异步不阻塞）
    static PlayUnmuteChime() {
        try {
            if !IsObject(this._chimeBuf)
                this._chimeBuf := this._BuildChime()
            DllCall("winmm\PlaySoundW", "Ptr", this._chimeBuf, "Ptr", 0, "UInt", 0x4 | 0x1) ; SND_MEMORY | SND_ASYNC
        }
    }

    static _BuildChime() {
        rate  := 22050
        amp   := 0.28   ; 整体音量（0~1），调小更轻柔
        notes := [[783.99, 0.12, 12], [1174.66, 0.26, 8]]  ; [频率Hz, 时长s, 衰减速度]
        total := 0
        for n in notes
            total += Round(rate * n[2])
        dataLen := total * 2
        buf := Buffer(44 + dataLen, 0)
        NumPut("UInt", 0x46464952, buf, 0)         ; "RIFF"
        NumPut("UInt", 36 + dataLen, buf, 4)
        NumPut("UInt", 0x45564157, buf, 8)         ; "WAVE"
        NumPut("UInt", 0x20746D66, buf, 12)        ; "fmt "
        NumPut("UInt", 16, buf, 16)
        NumPut("UShort", 1, buf, 20)               ; PCM
        NumPut("UShort", 1, buf, 22)               ; mono
        NumPut("UInt", rate, buf, 24)
        NumPut("UInt", rate * 2, buf, 28)
        NumPut("UShort", 2, buf, 32)
        NumPut("UShort", 16, buf, 34)
        NumPut("UInt", 0x61746164, buf, 36)        ; "data"
        NumPut("UInt", dataLen, buf, 40)
        twoPi := 8 * ATan(1)
        pos := 44
        for n in notes {
            cnt := Round(rate * n[2])
            loop cnt {
                t := (A_Index - 1) / rate
                env := Min(1, t / 0.012) * Exp(-t * n[3]) * Min(1, (cnt - A_Index) / (rate * 0.01))
                NumPut("Short", Round(Sin(twoPi * n[1] * t) * env * amp * 32767), buf, pos)
                pos += 2
            }
        }
        return buf
    }

    static ToggleOutputDevice() {
        info := this._GetPlaybackDevices()
        if (info.devices.Length = 0) {
            this.ShowToast("⚠️ 无法切换输出设备", "未检测到可用的 Windows 播放设备", "F59E0B", -1, 1800)
            return
        }

        specA := this.OutputDevices[1]
        specB := this.OutputDevices[2]
        devA  := this._FindMatchingDevice(info.devices, specA)
        devB  := this._FindMatchingDevice(info.devices, specB)

        isCurA := (IsObject(devA) && devA.id = info.defaultId)
        isCurB := (IsObject(devB) && devB.id = info.defaultId)

        targetDev  := 0
        targetSpec := 0
        missingSpec := 0

        if isCurA {
            if IsObject(devB) {
                targetDev := devB, targetSpec := specB
            } else {
                missingSpec := specB
            }
        } else if isCurB {
            if IsObject(devA) {
                targetDev := devA, targetSpec := specA
            } else {
                missingSpec := specA
            }
        } else {
            ; 当前在其它输出设备（如 Pico / Hands-Free）时，优先切到耳机，耳机未连接则切扬声器
            if IsObject(devA) {
                targetDev := devA, targetSpec := specA
            } else if IsObject(devB) {
                targetDev := devB, targetSpec := specB
            } else {
                this.ShowToast("⚠️ 未找到目标输出设备", "耳机与 Realtek 扬声器当前均不可用", "F59E0B", -1, 1800)
                return
            }
        }

        if !IsObject(targetDev) {
            this.ShowToast("⚠️ 目标设备未连接", missingSpec.short " 当前不可用", "F59E0B", -1, 1800)
            return
        }

        if !this._SetDefaultPlaybackDevice(targetDev.id) {
            this.ShowToast("⚠️ 切换输出设备失败", "系统拒绝切换至 " targetSpec.short, "EF4444", -1, 1800)
            return
        }

        vol := -1
        isMuted := 0
        try {
            vol := Round(SoundGetVolume(, targetDev.name))
            isMuted := SoundGetMute(, targetDev.name)
        }

        if isMuted {
            this.ShowToast(targetSpec.title, targetSpec.short " · 🔇 已静音", "EF4444", vol, 1400)
        } else if (vol >= 0) {
            this.ShowToast(targetSpec.title, targetSpec.short " · 音量 " vol "%", targetSpec.accent, vol, 1400)
        } else {
            this.ShowToast(targetSpec.title, targetSpec.short, targetSpec.accent, -1, 1400)
        }
    }

    static _GetPlaybackDevices() {
        result := { defaultId: "", devices: [] }
        try {
            mmEnum := ComObject("{BCDE0395-E52F-467C-8E3D-C4579291692E}", "{A95664D2-9614-4F35-A746-DE8DB63617E6}")

            ; GetDefaultAudioEndpoint(eRender=0, eConsole=0) -> vtable 4
            if (ComCall(4, mmEnum, "UInt", 0, "UInt", 0, "Ptr*", &pDef := 0) == 0 && pDef) {
                try {
                    if (ComCall(5, pDef, "Ptr*", &pId := 0) == 0 && pId) {
                        result.defaultId := StrGet(pId, "UTF-16")
                        DllCall("Ole32\CoTaskMemFree", "Ptr", pId)
                    }
                } finally {
                    ObjRelease(pDef)
                }
            }

            ; PKEY_Device_FriendlyName = {a45c254e-df1c-4efd-8020-67d146a850e0}, pid 14
            pkey := Buffer(20, 0)
            DllCall("Ole32\CLSIDFromString", "WStr", "{a45c254e-df1c-4efd-8020-67d146a850e0}", "Ptr", pkey)
            NumPut("UInt", 14, pkey, 16)

            ; EnumAudioEndpoints(eRender=0, DEVICE_STATE_ACTIVE=1) -> vtable 3
            if (ComCall(3, mmEnum, "UInt", 0, "UInt", 1, "Ptr*", &pColl := 0) == 0 && pColl) {
                try {
                    ComCall(3, pColl, "UInt*", &count := 0)
                    loop count {
                        if (ComCall(4, pColl, "UInt", A_Index - 1, "Ptr*", &pDev := 0) == 0 && pDev) {
                            try {
                                devId := ""
                                if (ComCall(5, pDev, "Ptr*", &pId := 0) == 0 && pId) {
                                    devId := StrGet(pId, "UTF-16")
                                    DllCall("Ole32\CoTaskMemFree", "Ptr", pId)
                                }

                                devName := ""
                                if (ComCall(4, pDev, "UInt", 0, "Ptr*", &pStore := 0) == 0 && pStore) {
                                    try {
                                        pv := Buffer(A_PtrSize = 8 ? 24 : 16, 0)
                                        if (ComCall(5, pStore, "Ptr", pkey, "Ptr", pv) == 0) {
                                            if (NumGet(pv, 0, "UShort") == 31) { ; VT_LPWSTR
                                                pStr := NumGet(pv, 8, "Ptr")
                                                if pStr
                                                    devName := StrGet(pStr, "UTF-16")
                                            }
                                            DllCall("Ole32\PropVariantClear", "Ptr", pv)
                                        }
                                    } finally {
                                        ObjRelease(pStore)
                                    }
                                }

                                if (devId != "" && devName != "")
                                    result.devices.Push({ id: devId, name: devName })
                            } finally {
                                ObjRelease(pDev)
                            }
                        }
                    }
                } finally {
                    ObjRelease(pColl)
                }
            }
        }
        return result
    }

    static _FindMatchingDevice(devices, spec) {
        for dev in devices {
            if (StrLower(dev.name) = StrLower(spec.exact))
                return dev
        }
        for dev in devices {
            allMatch := true
            for tok in spec.tokens {
                if !InStr(dev.name, tok) {
                    allMatch := false
                    break
                }
            }
            if allMatch
                return dev
        }
        return 0
    }

    static _SetDefaultPlaybackDevice(deviceId) {
        try {
            ; IPolicyConfig::SetDefaultEndpoint (vtable 13) -> eConsole(0), eMultimedia(1), eCommunications(2)
            pc := ComObject("{870af99c-171d-4f9e-af0d-e63df40c2bc9}", "{f8679f50-850a-41cf-9c72-430f290290c8}")
            hr0 := ComCall(13, pc, "WStr", deviceId, "UInt", 0, "Int")
            hr1 := ComCall(13, pc, "WStr", deviceId, "UInt", 1, "Int")
            hr2 := ComCall(13, pc, "WStr", deviceId, "UInt", 2, "Int")
            return (hr0 == 0 && hr1 == 0 && hr2 == 0)
        } catch {
            return false
        }
    }

    static OnVolumeKeyDown(keyName, delta) {
        ; 吸收系统自带键盘重复事件，严格等满 HoldDelayMs（1秒）后再进入平滑连调
        if (this._holdKey = keyName)
            return

        this._holdKey        := keyName
        this._holdDelta      := delta
        this._holdStartTick  := A_TickCount
        this._lastRepeatTick := 0

        this._StepVolume(delta, false)
        SetTimer(this._holdTimer, 40)
    }

    static OnVolumeKeyUp(keyName) {
        if (this._holdKey = keyName)
            this._StopHold()
    }

    static _OnHoldTick() {
        if (this._holdKey = "") {
            this._StopHold()
            return
        }

        ; 只要方向键、Ctrl 或 Alt 任意一个松开，立刻停止连调
        if !(GetKeyState(this._holdKey, "P") && GetKeyState("Ctrl", "P") && GetKeyState("Alt", "P")) {
            this._StopHold()
            return
        }

        now := A_TickCount
        if (now - this._holdStartTick < this.HoldDelayMs)
            return

        if (this._lastRepeatTick = 0 || now - this._lastRepeatTick >= this.RepeatRateMs) {
            this._lastRepeatTick := now
            this._StepVolume(this._holdDelta, true)
        }
    }

    static _StopHold() {
        SetTimer(this._holdTimer, 0)
        this._holdKey        := ""
        this._holdDelta      := 0
        this._holdStartTick  := 0
        this._lastRepeatTick := 0
    }

    static _StepVolume(delta, isRepeating) {
        try {
            curVol  := Round(SoundGetVolume())
            isMuted := SoundGetMute()

            ; 静音状态下按“加音量”自动解除静音，符合 Windows 原生直觉
            if (delta > 0 && isMuted) {
                SoundSetMute(0)
                isMuted := 0
                if !isRepeating
                    this.PlayUnmuteChime()
            }

            newVol := Min(100, Max(0, curVol + delta))
            if (newVol != curVol)
                SoundSetVolume(newVol)
        } catch {
            this._StopHold()
            this.ShowToast("⚠️ 无法调节音量", "未检测到可用的 Windows 音频输出设备", "F59E0B", -1, 1800)
            return
        }

        hint := isRepeating ? "连调中… 松开即停" : "Ctrl+Alt+↑/↓ 调节 · 按住 1 秒连调"
        if isMuted {
            this.ShowToast("🔇 已静音 · 音量 " newVol "%", hint, "EF4444", newVol)
        } else if (newVol = 0) {
            this.ShowToast("🔇 音量 0%", hint, "F59E0B", 0)
        } else {
            this.ShowToast("🔊 音量 " newVol "%", hint, "22C55E", newVol)
        }
    }

    static ShowToast(title, body, accent := "22C55E", volPercent := -1, durationMs := 0) {
        if (durationMs <= 0)
            durationMs := this.ToastTimeoutMs

        ; 若弹窗已存在，直接原地更新文字/色条/进度条，连续调音量时零闪烁
        if IsObject(this._toastGui) {
            try {
                this._barCtrl.Opt("+Background" accent)
                this._barCtrl.Redraw()
                this._titleCtrl.Value := title
                this._bodyCtrl.Value  := body
                if (volPercent >= 0) {
                    this._progCtrl.Opt("+c" accent)
                    this._progCtrl.Value   := volPercent
                    this._progCtrl.Visible := true
                } else {
                    this._progCtrl.Visible := false
                }
                SetTimer(this._hideTimer, -durationMs)
                return
            } catch {
                this.HideToast()
            }
        }

        cardW := 304
        cardH := 70

        g := Gui("-Caption +AlwaysOnTop +ToolWindow +E0x08000000")
        g.BackColor := "1F1F24"
        g.MarginX := 0
        g.MarginY := 0

        ; 1px 外边框（#2E2E38）与 4px 左侧状态色条（对齐桌面 desktop_backup.py 风格）
        g.AddText("x0 y0 w" cardW " h1 Background2E2E38")
        g.AddText("x0 y" (cardH - 1) " w" cardW " h2 Background2E2E38")
        g.AddText("x0 y1 w1 h" (cardH - 2) " Background2E2E38")
        g.AddText("x" (cardW - 1) " y1 w2 h" (cardH - 2) " Background2E2E38")
        bar := g.AddText("x1 y1 w4 h" (cardH - 2) " Background" accent)

        ; 标题、说明与底部细音量条
        g.SetFont("s10 bold cF4F4F5", "Microsoft YaHei UI")
        lblTitle := g.AddText("x17 y10 w" (cardW - 28) " h22 Background1F1F24", title)
        g.SetFont("s9 norm cD4D4D8", "Microsoft YaHei UI")
        lblBody := g.AddText("x17 y33 w" (cardW - 28) " h18 Background1F1F24", body)
        prog := g.AddProgress("x17 y56 w" (cardW - 34) " h4 -Theme +Smooth Background2E2E38 c" accent " Range0-100", Max(0, volPercent))
        prog.Visible := (volPercent >= 0)

        dismiss := (*) => this.HideToast()
        bar.OnEvent("Click", dismiss)
        lblTitle.OnEvent("Click", dismiss)
        lblBody.OnEvent("Click", dismiss)

        ; 隐藏测量实际物理尺寸，确保高 DPI（125%/150%）下精准贴合主屏工作区右下角
        g.Show("Hide w" cardW " h" cardH)
        WinGetPos(, , &physW, &physH, g.Hwnd)
        MonitorGetWorkArea(MonitorGetPrimary(), &workL, &workT, &workR, &workB)
        posX := Max(workL + 8, workR - physW - 16)
        posY := Max(workT + 8, workB - physH - 16)

        this._toastGui  := g
        this._barCtrl   := bar
        this._titleCtrl := lblTitle
        this._bodyCtrl  := lblBody
        this._progCtrl  := prog

        g.Show("NoActivate x" posX " y" posY)
        SetTimer(this._hideTimer, -durationMs)
    }

    static HideToast() {
        SetTimer(this._hideTimer, 0)
        if IsObject(this._toastGui) {
            try this._toastGui.Destroy()
        }
        this._toastGui  := 0
        this._barCtrl   := 0
        this._titleCtrl := 0
        this._bodyCtrl  := 0
        this._progCtrl  := 0
    }
}
; #endregion [EXT-2] 全局 Windows 音频控制

; #region [EXT-3] Godot 最近场景快捷启动面板 (Ctrl + Alt + G)
; 快捷键：Ctrl + Alt + G  呼出 / 再次按关闭暗黑搜索面板（与任务栏引擎及音频模块完全隔离）
^!g::GodotLauncherHotkeyModule.Toggle()

class GodotLauncherHotkeyModule {
    static WindowTitle := "GodotRun Quick Launcher"
    static PythonwPath := "C:\Users\26070\AppData\Local\Programs\Python\Python38\pythonw.exe"
    static ScriptPath  := "C:\scripts\GodotRun\godot_launcher_ui.pyw"
    static WorkDir     := "C:\scripts\GodotRun"
    static _activateTimer := 0
    static _activateDeadline := 0

    static __New() {
        this._activateTimer := ObjBindMethod(this, "_WaitAndActivate")
    }

    static Toggle() {
        SetTimer(this._activateTimer, 0)
        prev := DetectHiddenWindows(false)
        hwnd := WinExist(this.WindowTitle)
        DetectHiddenWindows(prev)
        if hwnd {
            try WinClose("ahk_id " hwnd)
            return
        }

        if !FileExist(this.ScriptPath) {
            try AudioHotkeyModule.ShowToast("⚠️ 找不到 Godot 面板脚本", this.ScriptPath, "F59E0B", -1, 1800)
            return
        }

        ; 解除 Windows 前台焦点锁，允许即将拉起的面板直接接管键盘焦点
        DllCall("User32\AllowSetForegroundWindow", "UInt", 0xFFFFFFFF)

        pyw := FileExist(this.PythonwPath) ? this.PythonwPath : "pythonw.exe"
        params := '"' this.ScriptPath '"'
        launched := false

        ; 通过 Explorer Shell 以普通用户权限启动（避免继承 main.ahk 的管理员权限）
        try {
            shell := ComObject("Shell.Application")
            desktop := shell.Windows.FindWindowSW(0, 0, 8, 0, 1)
            desktop.Document.Application.ShellExecute(pyw, params, this.WorkDir, "open", 1)
            launched := true
        }

        if !launched {
            try {
                Run('"' pyw '" ' params, this.WorkDir)
                launched := true
            } catch as err {
                try AudioHotkeyModule.ShowToast("⚠️ 启动 Godot 面板失败", err.Message, "EF4444", -1, 2000)
                return
            }
        }

        ; 非阻塞轮询等待窗口出现并强制激活前台键盘焦点（最多 2.5 秒，绝不阻塞任务栏引擎）
        this._activateDeadline := A_TickCount + 2500
        SetTimer(this._activateTimer, 25)
    }

    static _WaitAndActivate() {
        if (A_TickCount > this._activateDeadline) {
            SetTimer(this._activateTimer, 0)
            return
        }
        prev := DetectHiddenWindows(false)
        hwnd := WinExist(this.WindowTitle)
        DetectHiddenWindows(prev)
        if !hwnd
            return

        try {
            WinActivate("ahk_id " hwnd)
            if WinActive("ahk_id " hwnd) {
                SetTimer(this._activateTimer, 0)
            }
        }
    }
}
; #endregion [EXT-3] Godot 最近场景快捷启动面板 (Ctrl + Alt + G)

; #region [EXT-4] 悬浮 Markdown 记事本 (Ctrl + Alt + N)
; 快捷键：Ctrl + Alt + N  秒开 / 关闭悬浮记事本（纯Qt热驻留秒醒 + 30天自动清理 + 空记事关闭自删，与任务栏引擎完全隔离）
^!n::QuickNotebookHotkeyModule.Toggle()

; 脚本启动 1.5 秒后静默预热一次（零弹窗、零CPU），保证开机后第一次 Ctrl+Alt+N 也秒开
SetTimer(() => QuickNotebookHotkeyModule.Preload(), -1500)

class QuickNotebookHotkeyModule {
    static WindowTitle  := "Quick Notebook Overlay"
    static ToggleMsg    := 0x8065  ; WM_APP + 101
    static PythonwPath  := "C:\Users\26070\AppData\Local\Programs\Python\Python38\pythonw.exe"
    static ScriptPath   := "C:\scripts\QuickNotebook\quick_notebook_ui.pyw"
    static WorkDir      := "C:\scripts\QuickNotebook"
    static _activateTimer := 0
    static _activateDeadline := 0

    static __New() {
        this._activateTimer := ObjBindMethod(this, "_WaitAndActivate")
    }

    static Preload() {
        if !FileExist(this.ScriptPath)
            return
        prev := DetectHiddenWindows(true)
        hwnd := WinExist(this.WindowTitle)
        DetectHiddenWindows(prev)
        if hwnd
            return
        this._SpawnProcess('"' this.ScriptPath '" --preload')
    }

    static Toggle() {
        SetTimer(this._activateTimer, 0)

        ; 极速热通道：若驻留实例已在后台就绪，直接发 Win32 消息瞬时唤起/隐藏（约 50ms，免重新启动 Python）
        prev := DetectHiddenWindows(true)
        hwnd := WinExist(this.WindowTitle)
        DetectHiddenWindows(prev)
        if hwnd {
            wasVisible := DllCall("User32\IsWindowVisible", "Ptr", hwnd)
            DllCall("User32\AllowSetForegroundWindow", "UInt", 0xFFFFFFFF)
            ok := DllCall("User32\PostMessageW", "Ptr", hwnd, "UInt", this.ToggleMsg, "UPtr", 0, "Ptr", 0)
            if ok {
                if !wasVisible {
                    this._activateDeadline := A_TickCount + 1500
                    SetTimer(this._activateTimer, 20)
                }
                return
            }
        }

        if !FileExist(this.ScriptPath) {
            try AudioHotkeyModule.ShowToast("⚠️ 找不到悬浮记事本脚本", this.ScriptPath, "F59E0B", -1, 1800)
            return
        }

        ; 冷启动兜底（首次或用户手动退出驻留后）：解除前台锁并直接拉起（已移除 PIL，冷启动也很快）
        DllCall("User32\AllowSetForegroundWindow", "UInt", 0xFFFFFFFF)
        if !this._SpawnProcess('"' this.ScriptPath '"')
            return

        this._activateDeadline := A_TickCount + 2500
        SetTimer(this._activateTimer, 25)
    }

    static _SpawnProcess(params) {
        pyw := FileExist(this.PythonwPath) ? this.PythonwPath : "pythonw.exe"
        launched := false

        ; 通过 Explorer Shell 以普通用户权限启动（避免继承 main.ahk 的管理员权限）
        try {
            shell := ComObject("Shell.Application")
            desktop := shell.Windows.FindWindowSW(0, 0, 8, 0, 1)
            desktop.Document.Application.ShellExecute(pyw, params, this.WorkDir, "open", 1)
            launched := true
        }

        if !launched {
            try {
                Run('"' pyw '" ' params, this.WorkDir)
                launched := true
            } catch as err {
                try AudioHotkeyModule.ShowToast("⚠️ 启动悬浮记事本失败", err.Message, "EF4444", -1, 2000)
                return false
            }
        }
        return true
    }

    static _WaitAndActivate() {
        if (A_TickCount > this._activateDeadline) {
            SetTimer(this._activateTimer, 0)
            return
        }
        prev := DetectHiddenWindows(false)
        hwnd := WinExist(this.WindowTitle)
        DetectHiddenWindows(prev)
        if !hwnd
            return

        try {
            WinActivate("ahk_id " hwnd)
            if WinActive("ahk_id " hwnd) {
                SetTimer(this._activateTimer, 0)
            }
        }
    }
}
; #endregion [EXT-4] 悬浮 Markdown 记事本 (Ctrl + Alt + N)

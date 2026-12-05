// Floats 2.3 for Windows 10/11 (x64 — Native Win32 + GDI+ + DWM Acrylic + RichEdit)
// Full feature parity with macOS Floats:
// - Translucent Frosted Glass notes by default (DWM Acrylic + adjustable opacity & corner radius)
// - 3 macOS-style traffic-light dots (Hide, Collapse, Pin) + rounded photo rendering
// - RichEdit Smart Inline Formatting (# Heading, ## Subheading, `code`, - bullets, ☑ strikethrough)
// - Custom Dark-Glass Tray Flyout (active/background notes, inline Move to Trash, Show/Hide, Manager, Settings)
// - Full Dark-Glass Settings Window (Appearance, Typography, Behavior) with live preview & sliders
// - Full Dark-Glass Notes Manager Window (Search, All/Pinned/Trash, Color filter, Live editor, Export & Import JSON)
// - Glowing Focus Timer (5m/15m/25m/45m) + Edge-Docking Peek Tabs + 30-day Trash + Global Hotkeys

#ifndef UNICODE
#define UNICODE
#endif
#ifndef _UNICODE
#define _UNICODE
#endif
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX

#include <windows.h>
#include <windowsx.h>
#include <shellapi.h>
#include <commdlg.h>
#include <shlobj.h>
#include <dwmapi.h>
#include <richedit.h>
#include <objidl.h>
#include <gdiplus.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <ctime>
#include <map>
#include <memory>
#include <sstream>
#include <string>
#include <vector>

#include "FloatsCore.h"

#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif
#ifndef DWMWA_WINDOW_CORNER_PREFERENCE
#define DWMWA_WINDOW_CORNER_PREFERENCE 33
#endif
#ifndef DWMWA_BORDER_COLOR
#define DWMWA_BORDER_COLOR 34
#endif
#ifndef DWMWA_SYSTEMBACKDROP_TYPE
#define DWMWA_SYSTEMBACKDROP_TYPE 38
#endif
#ifndef DWMWCP_DONOTROUND
#define DWMWCP_DONOTROUND 1
#endif
#ifndef DWMWCP_ROUND
#define DWMWCP_ROUND 2
#endif
#ifndef DWMWCP_ROUNDSMALL
#define DWMWCP_ROUNDSMALL 3
#endif
#ifndef DWMSBT_NONE
#define DWMSBT_NONE 1
#endif
#ifndef DWMSBT_TRANSIENTWINDOW
#define DWMSBT_TRANSIENTWINDOW 3
#endif

static const wchar_t* kAppName = L"Floats";
static const wchar_t* kNoteClass = L"FloatsNoteWindowClass";
static const wchar_t* kTrayClass = L"FloatsTrayHostClass";
static const wchar_t* kFlyoutClass = L"FloatsTrayFlyoutClass";
static const wchar_t* kSettingsClass = L"FloatsSettingsWindowClass";
static const wchar_t* kManagerClass = L"FloatsManagerWindowClass";

static const UINT WM_TRAYICON = WM_APP + 10;
static const int kHotKeyNewNote = 1001;
static const int kHotKeyManager = 1002;
static const int kTitleBarHeight = 30;
static const int kCollapsedHeight = 36;

static const int kEditControlID = 2001;
static const int kMgrSearchID = 2101;
static const int kMgrEditorID = 2102;

static const UINT_PTR kSaveTimerID = 3001;
static const UINT_PTR kFocusTimerID = 3002;
static const UINT_PTR kGlowPulseTimerID = 3003;
static const UINT_PTR kEdgeSnapTimerID = 3004;
static const UINT_PTR kPeekRetractTimerID = 3005;
static const UINT_PTR kFormatTimerID = 3006;

enum : UINT {
    IDM_NOTE_INSERT_IMAGE = 4100,
    IDM_NOTE_REMOVE_IMAGE,
    IDM_NOTE_CHECKLIST,
    IDM_NOTE_TIMER_5,
    IDM_NOTE_TIMER_15,
    IDM_NOTE_TIMER_25,
    IDM_NOTE_TIMER_45,
    IDM_NOTE_TIMER_STOP,
    IDM_NOTE_DOCK_LEFT,
    IDM_NOTE_DOCK_RIGHT,
    IDM_NOTE_UNDOCK,
    IDM_NOTE_PIN,
    IDM_NOTE_COLLAPSE,
    IDM_NOTE_FREEZE,
    IDM_NOTE_DUPLICATE,
    IDM_NOTE_EXPORT_PNG,
    IDM_NOTE_EXPORT_TXT,
    IDM_NOTE_OPEN_MANAGER,
    IDM_NOTE_OPEN_SETTINGS,
    IDM_NOTE_HIDE,
    IDM_NOTE_TRASH,

    IDM_PAPER_BASE = 4200,
    IDM_INK_BASE = 4220,
    IDM_FONT_BASE = 4240,
    IDM_SIZE_BASE = 4260
};

struct NoteWindowState {
    floats::NoteRecord* note = nullptr;
    HWND hwnd = nullptr;
    HWND editHwnd = nullptr;
    bool isRichEdit = false;
    bool suppressChange = false;
    HFONT font = nullptr;
    HBRUSH bgBrush = nullptr;
    WNDPROC origEditProc = nullptr;
    std::unique_ptr<Gdiplus::Image> loadedImage;
    std::wstring loadedImageName;

    // Focus Timer
    int timerTotalSec = 0;
    int timerRemSec = 0;
    bool timerRunning = false;
    bool timerFinished = false;
    bool glowBright = false;

    // Edge-Docking Peek
    bool peekExpanded = false;
    bool trackingMouse = false;
    bool suppressMoveSnap = false;
};

static HINSTANCE g_hInst = nullptr;
static HWND g_trayHwnd = nullptr;
static HWND g_flyoutHwnd = nullptr;
static HWND g_settingsHwnd = nullptr;
static HWND g_managerHwnd = nullptr;
static NOTIFYICONDATAW g_nid = {};
static HICON g_appIcon = nullptr;
static ULONG_PTR g_gdiplusToken = 0;
static HMODULE g_richEditMod = nullptr;

static std::wstring g_dataDir;
static std::wstring g_imagesDir;
static std::wstring g_notesFile;
static std::wstring g_trashFile;
static std::wstring g_settingsFile;

static floats::AppSettings g_settings;
static std::vector<std::unique_ptr<floats::NoteRecord>> g_notes;
static std::vector<std::unique_ptr<floats::NoteRecord>> g_trash;
static std::map<std::string, std::unique_ptr<NoteWindowState>> g_windows;

// Settings UI state
static int g_settingsTab = 0; // 0 = Appearance, 1 = Typography, 2 = Behavior
static int g_draggingSlider = 0; // 1 = radius, 2 = opacity, 3 = fontSize

// Flyout UI state
static int g_flyoutScrollY = 0;
static int g_flyoutHoverRow = -1;

// Notes Manager UI state
static HWND g_mgrSearchHwnd = nullptr;
static HWND g_mgrEditorHwnd = nullptr;
static HFONT g_mgrUiFont = nullptr;
static HFONT g_mgrEditFont = nullptr;
static HBRUSH g_mgrSearchBrush = nullptr;
static HBRUSH g_mgrEditBrush = nullptr;
static int g_mgrScope = 0; // 0 = All, 1 = Pinned, 2 = Trash
static int g_mgrColorFilter = -1; // -1 = Any, 0..6 = paper preset index
static int g_mgrScrollY = 0;
static std::string g_mgrSelectedId;
static std::string g_mgrSearchQuery;
static bool g_mgrSuppressEdit = false;

// Forward declarations
static void SaveAllNotes();
static void SaveTrash();
static void SaveSettings();
static void UpdateTrayTooltip();
static HWND OpenNoteWindow(floats::NoteRecord* note, bool activate = true);
static void DestroyNoteWindow(const std::string& id);
static void ApplyNoteVisuals(NoteWindowState* st);
static void ApplySettingsToAllNotes();
static void LayoutNoteChildren(NoteWindowState* st);
static void PositionDockedWindow(NoteWindowState* st, bool expanded);
static void ApplySmartInlineFormatting(NoteWindowState* st);
static void ShowNoteContextMenu(NoteWindowState* st, POINT screenPt);
static void ShowTrayFlyout();
static void OpenSettingsWindow();
static void OpenNotesManagerWindow();
static void RefreshManagerUI(bool reloadEditor = true);
static void RefreshFlyoutUI();

// MARK: - String & Color Helpers
static COLORREF ToColorRef(floats::RgbColor c) { return RGB(c.r, c.g, c.b); }
static floats::RgbColor FromColorRef(COLORREF c) { return { GetRValue(c), GetGValue(c), GetBValue(c) }; }

static std::string WideToUtf8(const std::wstring& w) {
    if (w.empty()) return {};
    int len = WideCharToMultiByte(CP_UTF8, 0, w.data(), (int)w.size(), nullptr, 0, nullptr, nullptr);
    std::string out(len, '\0');
    WideCharToMultiByte(CP_UTF8, 0, w.data(), (int)w.size(), out.data(), len, nullptr, nullptr);
    return out;
}

static std::wstring Utf8ToWide(const std::string& s) {
    if (s.empty()) return {};
    int len = MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), nullptr, 0);
    std::wstring out(len, L'\0');
    MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), out.data(), len);
    return out;
}

static std::string GenerateID() {
    GUID guid = {};
    CoCreateGuid(&guid);
    char buf[64] = {};
    snprintf(buf, sizeof(buf), "%08lX-%04hX-%04hX-%02hhX%02hhX-%02hhX%02hhX%02hhX%02hhX%02hhX%02hhX",
        guid.Data1, guid.Data2, guid.Data3,
        guid.Data4[0], guid.Data4[1], guid.Data4[2], guid.Data4[3],
        guid.Data4[4], guid.Data4[5], guid.Data4[6], guid.Data4[7]);
    return buf;
}

static std::wstring NoteTitleW(const floats::NoteRecord* note) {
    if (!note) return L"New Note";
    std::wstring w = Utf8ToWide(note->text);
    size_t pos = w.find_first_of(L"\r\n");
    std::wstring first = (pos == std::wstring::npos) ? w : w.substr(0, pos);
    while (!first.empty() && (first.front() == L' ' || first.front() == L'\t')) first.erase(first.begin());
    while (!first.empty() && (first.back() == L' ' || first.back() == L'\t')) first.pop_back();
    if (!first.empty()) return first.size() > 34 ? first.substr(0, 34) + L"…" : first;
    return note->imageFile.empty() ? L"New Note" : L"Photo Note";
}

static void EnableDarkModeMenus() {
    HMODULE hUx = LoadLibraryExW(L"uxtheme.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!hUx) return;
    using fnSetPreferredAppMode = int(WINAPI*)(int);
    using fnFlushMenuThemes = void(WINAPI*)();
    auto setMode = reinterpret_cast<fnSetPreferredAppMode>(reinterpret_cast<void*>(GetProcAddress(hUx, MAKEINTRESOURCEA(135))));
    auto flushThemes = reinterpret_cast<fnFlushMenuThemes>(reinterpret_cast<void*>(GetProcAddress(hUx, MAKEINTRESOURCEA(136))));
    if (setMode) setMode(2); // ForceDark
    if (flushThemes) flushThemes();
}

static void ApplyGlassBackdrop(HWND hwnd, int cornerRadius, bool frosted, BYTE alpha, bool darkTheme) {
    if (!hwnd || !IsWindow(hwnd)) return;
    BOOL dark = darkTheme ? TRUE : FALSE;
    DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark, sizeof(dark));

    DWORD cornerPref = DWMWCP_ROUND;
    if (cornerRadius <= 1) cornerPref = DWMWCP_DONOTROUND;
    else if (cornerRadius <= 10) cornerPref = DWMWCP_ROUNDSMALL;
    DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, &cornerPref, sizeof(cornerPref));

    COLORREF borderCol = darkTheme ? RGB(74, 80, 96) : RGB(208, 212, 220);
    DwmSetWindowAttribute(hwnd, DWMWA_BORDER_COLOR, &borderCol, sizeof(borderCol));

    DWORD backdrop = frosted ? DWMSBT_TRANSIENTWINDOW : DWMSBT_NONE;
    DwmSetWindowAttribute(hwnd, DWMWA_SYSTEMBACKDROP_TYPE, &backdrop, sizeof(backdrop));

    SetLayeredWindowAttributes(hwnd, 0, alpha, LWA_ALPHA);
}

// MARK: - GDI+ Drawing Helpers
static void AddRoundedRectPath(Gdiplus::GraphicsPath& path, float x, float y, float w, float h, float r) {
    float maxR = std::min(w, h) * 0.5f;
    r = std::clamp(r, 0.0f, maxR);
    if (r < 0.5f) {
        path.AddRectangle(Gdiplus::RectF(x, y, w, h));
        return;
    }
    float d = r * 2.0f;
    path.AddArc(x, y, d, d, 180.0f, 90.0f);
    path.AddArc(x + w - d, y, d, d, 270.0f, 90.0f);
    path.AddArc(x + w - d, y + h - d, d, d, 0.0f, 90.0f);
    path.AddArc(x, y + h - d, d, d, 90.0f, 90.0f);
    path.CloseFigure();
}

static void FillRoundedRect(Gdiplus::Graphics& g, float x, float y, float w, float h, float r, Gdiplus::Color fill, Gdiplus::Color stroke = Gdiplus::Color(0, 0, 0, 0), float strokeW = 1.0f) {
    Gdiplus::GraphicsPath path;
    AddRoundedRectPath(path, x, y, w, h, r);
    Gdiplus::SolidBrush br(fill);
    g.FillPath(&br, &path);
    if (stroke.GetAlpha() > 0) {
        Gdiplus::Pen pen(stroke, strokeW);
        g.DrawPath(&pen, &path);
    }
}

static void DrawToggleSwitch(Gdiplus::Graphics& g, float x, float y, bool on) {
    Gdiplus::Color track = on ? Gdiplus::Color(255, 245, 130, 32) : Gdiplus::Color(255, 58, 63, 76);
    FillRoundedRect(g, x, y, 40.0f, 22.0f, 11.0f, track, Gdiplus::Color(40, 255, 255, 255), 1.0f);
    float kx = on ? (x + 20.0f) : (x + 2.0f);
    Gdiplus::SolidBrush knob(Gdiplus::Color(255, 255, 255, 255));
    g.FillEllipse(&knob, kx, y + 2.0f, 18.0f, 18.0f);
}

static void DrawSmoothSlider(Gdiplus::Graphics& g, float x, float y, float w, double t) {
    t = std::clamp(t, 0.0, 1.0);
    FillRoundedRect(g, x, y + 7.0f, w, 5.0f, 2.5f, Gdiplus::Color(255, 52, 57, 70));
    float fillW = std::max(5.0f, (float)(w * t));
    FillRoundedRect(g, x, y + 7.0f, fillW, 5.0f, 2.5f, Gdiplus::Color(255, 245, 130, 32));
    float cx = x + (float)(w * t);
    Gdiplus::SolidBrush halo(Gdiplus::Color(55, 255, 255, 255));
    g.FillEllipse(&halo, cx - 10.0f, y - 0.5f, 20.0f, 20.0f);
    Gdiplus::SolidBrush thumb(Gdiplus::Color(255, 250, 251, 255));
    g.FillEllipse(&thumb, cx - 7.5f, y + 2.0f, 15.0f, 15.0f);
}

static void DrawUiText(Gdiplus::Graphics& g, const std::wstring& txt, float x, float y, float w, float h, float sizePt, Gdiplus::Color col, bool bold = false, Gdiplus::StringAlignment align = Gdiplus::StringAlignmentNear) {
    Gdiplus::FontFamily fam(L"Segoe UI");
    Gdiplus::Font font(&fam, sizePt, bold ? Gdiplus::FontStyleBold : Gdiplus::FontStyleRegular, Gdiplus::UnitPoint);
    Gdiplus::SolidBrush br(col);
    Gdiplus::StringFormat fmt;
    fmt.SetAlignment(align);
    fmt.SetLineAlignment(Gdiplus::StringAlignmentCenter);
    fmt.SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);
    fmt.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);
    Gdiplus::RectF r(x, y, w, h);
    g.DrawString(txt.c_str(), -1, &font, r, &fmt, &br);
}

// MARK: - File I/O & Persistence
static std::string ReadFileUtf8(const std::wstring& path) {
    HANDLE hFile = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (hFile == INVALID_HANDLE_VALUE) return {};
    DWORD sz = GetFileSize(hFile, nullptr);
    if (sz == INVALID_FILE_SIZE || sz == 0 || sz > 16 * 1024 * 1024) { CloseHandle(hFile); return {}; }
    std::string content(sz, '\0');
    DWORD read = 0;
    ReadFile(hFile, content.data(), sz, &read, nullptr);
    CloseHandle(hFile);
    return content;
}

static bool WriteFileUtf8(const std::wstring& path, const std::string& data) {
    HANDLE hFile = CreateFileW(path.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (hFile == INVALID_HANDLE_VALUE) return false;
    DWORD written = 0;
    BOOL ok = WriteFile(hFile, data.data(), (DWORD)data.size(), &written, nullptr);
    CloseHandle(hFile);
    return ok && written == data.size();
}

static void InitStoragePaths() {
    wchar_t appData[MAX_PATH] = {};
    if (SUCCEEDED(SHGetFolderPathW(nullptr, CSIDL_APPDATA, nullptr, 0, appData))) {
        g_dataDir = std::wstring(appData) + L"\\Floats";
    } else {
        g_dataDir = L".\\FloatsData";
    }
    g_imagesDir = g_dataDir + L"\\Images";
    g_notesFile = g_dataDir + L"\\notes.json";
    g_trashFile = g_dataDir + L"\\trash.json";
    g_settingsFile = g_dataDir + L"\\settings.json";
    CreateDirectoryW(g_dataDir.c_str(), nullptr);
    CreateDirectoryW(g_imagesDir.c_str(), nullptr);
}

static void SaveSettings() {
    g_settings.clamp();
    WriteFileUtf8(g_settingsFile, floats::SerializeSettingsJson(g_settings));
}

static void LoadSettings() {
    std::string raw = ReadFileUtf8(g_settingsFile);
    if (!raw.empty()) g_settings = floats::ParseSettingsJson(raw);
    g_settings.clamp();
}

static void SaveNotesListToPath(const std::vector<std::unique_ptr<floats::NoteRecord>>& list, const std::wstring& path) {
    std::vector<floats::NoteRecord> snap;
    snap.reserve(list.size());
    for (const auto& p : list) if (p) snap.push_back(*p);
    WriteFileUtf8(path, floats::SerializeNotesJson(snap));
}

static void SaveAllNotes() { SaveNotesListToPath(g_notes, g_notesFile); }
static void SaveTrash() { SaveNotesListToPath(g_trash, g_trashFile); }

static void LoadAllNotesAndTrash() {
    auto loaded = floats::ParseNotesJson(ReadFileUtf8(g_notesFile));
    for (auto& rec : loaded) {
        if (rec.id.empty()) rec.id = GenerateID();
        g_notes.push_back(std::make_unique<floats::NoteRecord>(std::move(rec)));
    }
    auto loadedTrash = floats::ParseNotesJson(ReadFileUtf8(g_trashFile));
    int64_t now = (int64_t)std::time(nullptr);
    size_t pruned = floats::PruneExpiredTrash(loadedTrash, now);
    for (auto& rec : loadedTrash) {
        if (rec.id.empty()) rec.id = GenerateID();
        g_trash.push_back(std::make_unique<floats::NoteRecord>(std::move(rec)));
    }
    if (pruned > 0) SaveTrash();
}

// MARK: - Launch at Login & Global Hotkeys
static bool IsLaunchAtLoginEnabled() {
    HKEY hKey = nullptr;
    if (RegOpenKeyExW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Run", 0, KEY_READ, &hKey) != ERROR_SUCCESS) return false;
    DWORD type = 0, cb = 0;
    bool exists = (RegQueryValueExW(hKey, L"Floats", nullptr, &type, nullptr, &cb) == ERROR_SUCCESS);
    RegCloseKey(hKey);
    return exists;
}

static void SetLaunchAtLogin(bool enable) {
    HKEY hKey = nullptr;
    if (RegOpenKeyExW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Run", 0, KEY_WRITE, &hKey) != ERROR_SUCCESS) return;
    if (enable) {
        wchar_t exePath[MAX_PATH] = {};
        GetModuleFileNameW(nullptr, exePath, MAX_PATH);
        std::wstring quoted = std::wstring(L"\"") + exePath + L"\"";
        RegSetValueExW(hKey, L"Floats", 0, REG_SZ, (const BYTE*)quoted.c_str(), (DWORD)((quoted.size() + 1) * sizeof(wchar_t)));
    } else {
        RegDeleteValueW(hKey, L"Floats");
    }
    RegCloseKey(hKey);
}

static void UpdateGlobalHotkeys() {
    if (!g_trayHwnd) return;
    UnregisterHotKey(g_trayHwnd, kHotKeyNewNote);
    UnregisterHotKey(g_trayHwnd, kHotKeyManager);
    if (g_settings.globalShortcuts) {
        RegisterHotKey(g_trayHwnd, kHotKeyNewNote, MOD_CONTROL | MOD_SHIFT, 'N');
        RegisterHotKey(g_trayHwnd, kHotKeyManager, MOD_CONTROL | MOD_SHIFT, 'F');
    }
}

static HICON CreateFloatsIcon() {
    const int sz = 32;
    Gdiplus::Bitmap bmp(sz, sz, PixelFormat32bppARGB);
    Gdiplus::Graphics g(&bmp);
    g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    g.Clear(Gdiplus::Color(0, 0, 0, 0));

    Gdiplus::GraphicsPath path;
    AddRoundedRectPath(path, 2.0f, 2.0f, 28.0f, 28.0f, 7.0f);
    Gdiplus::LinearGradientBrush bg(
        Gdiplus::Point(0, 0), Gdiplus::Point(sz, sz),
        Gdiplus::Color(255, 255, 224, 130), Gdiplus::Color(255, 245, 148, 24)
    );
    g.FillPath(&bg, &path);

    Gdiplus::Pen linePen(Gdiplus::Color(225, 42, 30, 12), 2.2f);
    g.DrawLine(&linePen, 8, 11, 24, 11);
    g.DrawLine(&linePen, 8, 17, 24, 17);
    g.DrawLine(&linePen, 8, 23, 18, 23);

    HICON hIcon = nullptr;
    bmp.GetHICON(&hIcon);
    return hIcon;
}

// MARK: - Focus Timer & Edge-Docking Helpers
static void StartFocusTimer(NoteWindowState* st, int seconds) {
    if (!st || !st->hwnd || seconds <= 0) return;
    KillTimer(st->hwnd, kFocusTimerID);
    KillTimer(st->hwnd, kGlowPulseTimerID);
    st->timerTotalSec = seconds;
    st->timerRemSec = seconds;
    st->timerRunning = true;
    st->timerFinished = false;
    st->glowBright = false;
    SetTimer(st->hwnd, kFocusTimerID, 1000, nullptr);
    InvalidateRect(st->hwnd, nullptr, FALSE);
}

static void StopFocusTimer(NoteWindowState* st) {
    if (!st || !st->hwnd) return;
    KillTimer(st->hwnd, kFocusTimerID);
    KillTimer(st->hwnd, kGlowPulseTimerID);
    st->timerTotalSec = 0;
    st->timerRemSec = 0;
    st->timerRunning = false;
    st->timerFinished = false;
    st->glowBright = false;
    InvalidateRect(st->hwnd, nullptr, FALSE);
}

static void PositionDockedWindow(NoteWindowState* st, bool expanded) {
    if (!st || !st->note || !st->hwnd || st->note->dockedEdge == 0) return;
    HMONITOR mon = MonitorFromWindow(st->hwnd, MONITOR_DEFAULTTONEAREST);
    MONITORINFO mi = {};
    mi.cbSize = sizeof(mi);
    GetMonitorInfoW(mon, &mi);
    RECT rc = {};
    GetWindowRect(st->hwnd, &rc);
    int w = rc.right - rc.left;
    int h = rc.bottom - rc.top;
    int targetX = floats::ComputeDockedX(st->note->dockedEdge, expanded, mi.rcWork.left, mi.rcWork.right, w, 24);

    st->peekExpanded = expanded;
    st->suppressMoveSnap = true;
    SetWindowPos(st->hwnd, nullptr, targetX, rc.top, w, h, SWP_NOZORDER | SWP_NOACTIVATE);
    st->suppressMoveSnap = false;
}

static void BringAllNotesOnScreen() {
    RECT work = {};
    SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
    int idx = 0;
    for (auto& n : g_notes) {
        n->dockedEdge = 0;
        n->x = work.left + 80 + (idx % 7) * 36;
        n->y = work.top + 70 + (idx % 7) * 32;
        n->isVisible = true;
        auto it = g_windows.find(n->id);
        if (it != g_windows.end() && it->second && IsWindow(it->second->hwnd)) {
            it->second->peekExpanded = false;
            it->second->suppressMoveSnap = true;
            SetWindowPos(it->second->hwnd, n->isPinned ? HWND_TOPMOST : HWND_NOTOPMOST,
                         n->x, n->y, n->width, n->isCollapsed ? kCollapsedHeight : n->height, SWP_SHOWWINDOW);
            it->second->suppressMoveSnap = false;
        } else {
            OpenNoteWindow(n.get(), false);
        }
        ++idx;
    }
    SaveAllNotes();
    UpdateTrayTooltip();
}

// MARK: - RichEdit Smart Inline Formatting
static void ApplySmartInlineFormatting(NoteWindowState* st) {
    if (!st || !st->note || !st->editHwnd || !st->isRichEdit) return;

    int len = GetWindowTextLengthW(st->editHwnd);
    std::wstring text(len + 1, L'\0');
    GetWindowTextW(st->editHwnd, text.data(), len + 1);
    text.resize(len);

    CHARRANGE savedSel = {};
    SendMessageW(st->editHwnd, EM_EXGETSEL, 0, (LPARAM)&savedSel);
    SendMessageW(st->editHwnd, WM_SETREDRAW, FALSE, 0);

    COLORREF baseFg = ToColorRef(floats::EffectiveTextRgb(st->note->bgColor, st->note->fgColor));
    std::wstring baseFontW = Utf8ToWide(st->note->fontName);

    CHARFORMAT2W baseFmt = {};
    baseFmt.cbSize = sizeof(baseFmt);
    baseFmt.dwMask = CFM_FACE | CFM_SIZE | CFM_COLOR | CFM_BOLD | CFM_STRIKEOUT | CFM_BACKCOLOR;
    wcsncpy(baseFmt.szFaceName, baseFontW.c_str(), LF_FACESIZE - 1);
    baseFmt.yHeight = st->note->fontSize * 20;
    baseFmt.crTextColor = baseFg;
    baseFmt.crBackColor = ToColorRef(st->note->bgColor);
    baseFmt.dwEffects = 0;

    CHARRANGE all = { 0, -1 };
    SendMessageW(st->editHwnd, EM_EXSETSEL, 0, (LPARAM)&all);
    SendMessageW(st->editHwnd, EM_SETCHARFORMAT, SCF_SELECTION, (LPARAM)&baseFmt);

    bool lightPaper = floats::IsLightRgb(st->note->bgColor);
    auto spans = floats::ScanInlineFormatting(text);
    for (const auto& sp : spans) {
        CHARRANGE cr = { (LONG)sp.start, (LONG)(sp.start + sp.length) };
        SendMessageW(st->editHwnd, EM_EXSETSEL, 0, (LPARAM)&cr);

        CHARFORMAT2W cf = {};
        cf.cbSize = sizeof(cf);
        if (sp.kind == floats::InlineSpanKind::Heading1) {
            cf.dwMask = CFM_BOLD | CFM_SIZE;
            cf.dwEffects = CFE_BOLD;
            cf.yHeight = (st->note->fontSize + 4) * 20;
        } else if (sp.kind == floats::InlineSpanKind::Heading2) {
            cf.dwMask = CFM_BOLD | CFM_SIZE;
            cf.dwEffects = CFE_BOLD;
            cf.yHeight = (st->note->fontSize + 2) * 20;
        } else if (sp.kind == floats::InlineSpanKind::InlineCode) {
            cf.dwMask = CFM_FACE | CFM_SIZE | CFM_COLOR | CFM_BACKCOLOR;
            wcsncpy(cf.szFaceName, L"Consolas", LF_FACESIZE - 1);
            cf.yHeight = std::max(st->note->fontSize - 1, 10) * 20;
            cf.crTextColor = lightPaper ? RGB(15, 118, 110) : RGB(125, 211, 252);
            cf.crBackColor = lightPaper ? RGB(230, 232, 238) : RGB(44, 50, 66);
        } else if (sp.kind == floats::InlineSpanKind::BulletAccent) {
            cf.dwMask = CFM_COLOR | CFM_BOLD;
            cf.dwEffects = CFE_BOLD;
            cf.crTextColor = RGB(245, 130, 32);
        } else if (sp.kind == floats::InlineSpanKind::CheckedStrike) {
            cf.dwMask = CFM_STRIKEOUT | CFM_COLOR;
            cf.dwEffects = CFE_STRIKEOUT;
            cf.crTextColor = lightPaper ? RGB(120, 124, 132) : RGB(130, 138, 152);
        }
        SendMessageW(st->editHwnd, EM_SETCHARFORMAT, SCF_SELECTION, (LPARAM)&cf);
    }

    SendMessageW(st->editHwnd, EM_EXSETSEL, 0, (LPARAM)&savedSel);
    SendMessageW(st->editHwnd, WM_SETREDRAW, TRUE, 0);
    InvalidateRect(st->editHwnd, nullptr, FALSE);
}

// MARK: - Image Import & Note Export
static bool AttachImageFromPath(NoteWindowState* st, const std::wstring& srcPath) {
    if (!st || !st->note || st->note->isFrozen) return false;
    auto probe = std::make_unique<Gdiplus::Image>(srcPath.c_str());
    if (!probe || probe->GetLastStatus() != Gdiplus::Ok || probe->GetWidth() == 0) return false;

    std::wstring ext = L".png";
    size_t dot = srcPath.rfind(L'.');
    if (dot != std::wstring::npos && dot + 1 < srcPath.size()) ext = srcPath.substr(dot);
    std::wstring newName = Utf8ToWide(GenerateID()) + ext;
    std::wstring destPath = g_imagesDir + L"\\" + newName;
    if (!CopyFileW(srcPath.c_str(), destPath.c_str(), FALSE)) return false;

    if (!st->note->imageFile.empty()) DeleteFileW((g_imagesDir + L"\\" + Utf8ToWide(st->note->imageFile)).c_str());
    st->note->imageFile = WideToUtf8(newName);
    st->note->updatedAt = (int64_t)std::time(nullptr);
    st->loadedImage = std::make_unique<Gdiplus::Image>(destPath.c_str());
    st->loadedImageName = newName;
    SaveAllNotes();
    LayoutNoteChildren(st);
    InvalidateRect(st->hwnd, nullptr, FALSE);
    return true;
}

static void PromptInsertImage(NoteWindowState* st) {
    if (!st || !st->note || st->note->isFrozen) return;
    wchar_t fileBuf[MAX_PATH] = {};
    OPENFILENAMEW ofn = {};
    ofn.lStructSize = sizeof(ofn);
    ofn.hwndOwner = st->hwnd;
    ofn.lpstrFilter = L"Images (*.png;*.jpg;*.jpeg;*.bmp;*.gif;*.tif)\0*.png;*.jpg;*.jpeg;*.bmp;*.gif;*.tif;*.tiff\0All Files\0*.*\0";
    ofn.lpstrFile = fileBuf;
    ofn.nMaxFile = MAX_PATH;
    ofn.lpstrTitle = L"Insert Image into Note";
    ofn.Flags = OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST;
    if (GetOpenFileNameW(&ofn)) AttachImageFromPath(st, fileBuf);
}

static bool GetPngEncoderClsid(CLSID* pClsid) {
    UINT num = 0, size = 0;
    Gdiplus::GetImageEncodersSize(&num, &size);
    if (size == 0) return false;
    std::vector<BYTE> buf(size);
    auto* pInfo = reinterpret_cast<Gdiplus::ImageCodecInfo*>(buf.data());
    Gdiplus::GetImageEncoders(num, size, pInfo);
    for (UINT i = 0; i < num; ++i) {
        if (wcscmp(pInfo[i].MimeType, L"image/png") == 0) { *pClsid = pInfo[i].Clsid; return true; }
    }
    return false;
}

static void ExportNoteAsPNG(NoteWindowState* st) {
    if (!st || !st->note) return;
    wchar_t fileBuf[MAX_PATH] = L"FloatNote.png";
    OPENFILENAMEW ofn = {};
    ofn.lStructSize = sizeof(ofn);
    ofn.hwndOwner = st->hwnd;
    ofn.lpstrFilter = L"PNG Image (*.png)\0*.png\0";
    ofn.lpstrDefExt = L"png";
    ofn.lpstrFile = fileBuf;
    ofn.nMaxFile = MAX_PATH;
    ofn.lpstrTitle = L"Export Note as PNG";
    ofn.Flags = OFN_OVERWRITEPROMPT;
    if (!GetSaveFileNameW(&ofn)) return;

    RECT rc = {};
    GetClientRect(st->hwnd, &rc);
    int w = std::max((int)(rc.right - rc.left), 340);
    int h = std::max((int)(rc.bottom - rc.top), 240);

    Gdiplus::Bitmap bmp(w, h, PixelFormat32bppARGB);
    Gdiplus::Graphics g(&bmp);
    g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    g.SetTextRenderingHint(Gdiplus::TextRenderingHintClearTypeGridFit);

    auto bg = st->note->bgColor;
    auto fg = floats::EffectiveTextRgb(bg, st->note->fgColor);
    g.Clear(Gdiplus::Color(255, bg.r, bg.g, bg.b));

    int topY = 18;
    if (st->loadedImage && st->loadedImage->GetLastStatus() == Gdiplus::Ok) {
        int imgW = (int)st->loadedImage->GetWidth(), imgH = (int)st->loadedImage->GetHeight();
        double scale = std::min(1.0, std::min((double)(w - 32) / std::max(imgW, 1), (double)std::max(100, h / 2) / std::max(imgH, 1)));
        int drawW = (int)(imgW * scale), drawH = (int)(imgH * scale);
        g.DrawImage(st->loadedImage.get(), (w - drawW) / 2, topY, drawW, drawH);
        topY += drawH + 14;
    }

    std::wstring fontW = Utf8ToWide(st->note->fontName);
    std::wstring textW = Utf8ToWide(st->note->text);
    Gdiplus::FontFamily fam(fontW.c_str());
    Gdiplus::Font font(&fam, (Gdiplus::REAL)st->note->fontSize, Gdiplus::FontStyleRegular, Gdiplus::UnitPoint);
    Gdiplus::SolidBrush textBrush(Gdiplus::Color(255, fg.r, fg.g, fg.b));
    Gdiplus::RectF layoutRect(16.0f, (Gdiplus::REAL)topY, (Gdiplus::REAL)(w - 32), (Gdiplus::REAL)(h - topY - 16));
    g.DrawString(textW.c_str(), -1, &font, layoutRect, nullptr, &textBrush);

    CLSID pngClsid = {};
    if (GetPngEncoderClsid(&pngClsid)) bmp.Save(fileBuf, &pngClsid, nullptr);
}

static void ExportNoteAsTXT(const floats::NoteRecord* note, HWND owner) {
    if (!note) return;
    wchar_t fileBuf[MAX_PATH] = L"FloatNote.txt";
    OPENFILENAMEW ofn = {};
    ofn.lStructSize = sizeof(ofn);
    ofn.hwndOwner = owner;
    ofn.lpstrFilter = L"Text Document (*.txt)\0*.txt\0Markdown (*.md)\0*.md\0";
    ofn.lpstrDefExt = L"txt";
    ofn.lpstrFile = fileBuf;
    ofn.nMaxFile = MAX_PATH;
    ofn.lpstrTitle = L"Export Note";
    ofn.Flags = OFN_OVERWRITEPROMPT;
    if (GetSaveFileNameW(&ofn)) WriteFileUtf8(fileBuf, note->text);
}

static void PromptExportBackup(HWND owner) {
    wchar_t fileBuf[MAX_PATH] = L"Floats-Backup.json";
    OPENFILENAMEW ofn = {};
    ofn.lStructSize = sizeof(ofn);
    ofn.hwndOwner = owner;
    ofn.lpstrFilter = L"JSON Backup (*.json)\0*.json\0";
    ofn.lpstrDefExt = L"json";
    ofn.lpstrFile = fileBuf;
    ofn.nMaxFile = MAX_PATH;
    ofn.lpstrTitle = L"Export JSON Backup";
    ofn.Flags = OFN_OVERWRITEPROMPT;
    if (GetSaveFileNameW(&ofn)) SaveNotesListToPath(g_notes, fileBuf);
}

static void PromptImportBackup(HWND owner) {
    wchar_t fileBuf[MAX_PATH] = {};
    OPENFILENAMEW ofn = {};
    ofn.lStructSize = sizeof(ofn);
    ofn.hwndOwner = owner;
    ofn.lpstrFilter = L"JSON Backup (*.json)\0*.json\0All Files\0*.*\0";
    ofn.lpstrFile = fileBuf;
    ofn.nMaxFile = MAX_PATH;
    ofn.lpstrTitle = L"Import JSON Backup";
    ofn.Flags = OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST;
    if (!GetOpenFileNameW(&ofn)) return;

    auto imported = floats::ParseNotesJson(ReadFileUtf8(fileBuf));
    if (imported.empty()) return;
    for (auto& rec : imported) {
        rec.id = GenerateID();
        rec.updatedAt = (int64_t)std::time(nullptr);
        rec.deletedAt = 0;
        g_notes.insert(g_notes.begin(), std::make_unique<floats::NoteRecord>(std::move(rec)));
    }
    SaveAllNotes();
    UpdateTrayTooltip();
    RefreshManagerUI(true);
    RefreshFlyoutUI();
}

// MARK: - Note Lifecycle (Create, Trash, Restore, Permanent Delete)
static floats::NoteRecord* CreateNewNote(const floats::NoteRecord* cloneFrom = nullptr, bool openWindow = true) {
    auto item = std::make_unique<floats::NoteRecord>();
    item->id = GenerateID();
    item->updatedAt = (int64_t)std::time(nullptr);
    if (cloneFrom) {
        item->text = cloneFrom->text;
        item->fontName = cloneFrom->fontName;
        item->fontSize = cloneFrom->fontSize;
        item->bgColor = cloneFrom->bgColor;
        item->fgColor = cloneFrom->fgColor;
        item->isPinned = cloneFrom->isPinned;
        item->x = cloneFrom->x + 28;
        item->y = cloneFrom->y + 28;
        item->width = cloneFrom->width;
        item->height = cloneFrom->height;
        if (!cloneFrom->imageFile.empty()) {
            std::string newName = GenerateID() + ".png";
            if (CopyFileW((g_imagesDir + L"\\" + Utf8ToWide(cloneFrom->imageFile)).c_str(),
                          (g_imagesDir + L"\\" + Utf8ToWide(newName)).c_str(), FALSE)) {
                item->imageFile = newName;
            }
        }
    } else {
        item->fontName = g_settings.defaultFont;
        item->fontSize = g_settings.defaultFontSize;
        item->bgColor = g_settings.defaultPaper;
        item->fgColor = g_settings.defaultInk;
        item->isPinned = g_settings.pinNewNotes;
        int idx = (int)g_notes.size();
        item->x = 120 + (idx % 8) * 32;
        item->y = 100 + (idx % 8) * 32;
    }
    floats::NoteRecord* raw = item.get();
    g_notes.insert(g_notes.begin(), std::move(item));
    SaveAllNotes();
    if (openWindow) OpenNoteWindow(raw, true);
    UpdateTrayTooltip();
    RefreshManagerUI(true);
    RefreshFlyoutUI();
    return raw;
}

static void MoveNoteToTrash(const std::string& id) {
    auto it = std::find_if(g_notes.begin(), g_notes.end(), [&](const auto& n) { return n->id == id; });
    if (it == g_notes.end() || (*it)->isFrozen) return;
    DestroyNoteWindow(id);
    (*it)->deletedAt = (int64_t)std::time(nullptr);
    (*it)->isVisible = false;
    (*it)->isCollapsed = false;
    g_trash.insert(g_trash.begin(), std::move(*it));
    g_notes.erase(it);
    SaveAllNotes();
    SaveTrash();
    UpdateTrayTooltip();
    RefreshManagerUI(true);
    RefreshFlyoutUI();
}

static void RestoreNoteFromTrash(const std::string& id) {
    auto it = std::find_if(g_trash.begin(), g_trash.end(), [&](const auto& n) { return n->id == id; });
    if (it == g_trash.end()) return;
    (*it)->deletedAt = 0;
    (*it)->updatedAt = (int64_t)std::time(nullptr);
    (*it)->isVisible = true;
    floats::NoteRecord* restored = it->get();
    g_notes.insert(g_notes.begin(), std::move(*it));
    g_trash.erase(it);
    SaveAllNotes();
    SaveTrash();
    OpenNoteWindow(restored, true);
    UpdateTrayTooltip();
    RefreshManagerUI(true);
    RefreshFlyoutUI();
}

static void PermanentlyDeleteFromTrash(const std::string& id) {
    auto it = std::find_if(g_trash.begin(), g_trash.end(), [&](const auto& n) { return n->id == id; });
    if (it == g_trash.end()) return;
    if (!(*it)->imageFile.empty()) DeleteFileW((g_imagesDir + L"\\" + Utf8ToWide((*it)->imageFile)).c_str());
    g_trash.erase(it);
    SaveTrash();
    RefreshManagerUI(true);
}

static void EmptyTrash() {
    for (auto& n : g_trash) {
        if (!n->imageFile.empty()) DeleteFileW((g_imagesDir + L"\\" + Utf8ToWide(n->imageFile)).c_str());
    }
    g_trash.clear();
    SaveTrash();
    RefreshManagerUI(true);
}

static void ToggleCollapse(NoteWindowState* st) {
    if (!st || !st->note || st->note->isFrozen) return;
    st->note->isCollapsed = !st->note->isCollapsed;
    RECT rc = {};
    GetWindowRect(st->hwnd, &rc);
    int w = rc.right - rc.left;
    if (st->note->isCollapsed) {
        st->note->height = std::max((int)(rc.bottom - rc.top), 84);
        SetWindowPos(st->hwnd, nullptr, rc.left, rc.top, w, kCollapsedHeight, SWP_NOZORDER | SWP_NOACTIVATE);
    } else {
        SetWindowPos(st->hwnd, nullptr, rc.left, rc.top, w, std::max(st->note->height, 84), SWP_NOZORDER | SWP_NOACTIVATE);
    }
    LayoutNoteChildren(st);
    InvalidateRect(st->hwnd, nullptr, FALSE);
    SaveAllNotes();
}

static void ApplyNoteVisuals(NoteWindowState* st) {
    if (!st || !st->note || !st->hwnd) return;
    COLORREF bgRef = ToColorRef(st->note->bgColor);
    if (st->bgBrush) DeleteObject(st->bgBrush);
    st->bgBrush = CreateSolidBrush(bgRef);

    if (st->font) DeleteObject(st->font);
    HDC hdc = GetDC(st->hwnd);
    int dpiY = GetDeviceCaps(hdc, LOGPIXELSY);
    ReleaseDC(st->hwnd, hdc);
    std::wstring fontW = Utf8ToWide(st->note->fontName);
    st->font = CreateFontW(-MulDiv(st->note->fontSize, dpiY, 72), 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE,
                           DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
                           CLEARTYPE_QUALITY, DEFAULT_PITCH | FF_DONTCARE, fontW.c_str());
    if (st->editHwnd) {
        SendMessageW(st->editHwnd, WM_SETFONT, (WPARAM)st->font, TRUE);
        SendMessageW(st->editHwnd, EM_SETREADONLY, st->note->isFrozen ? TRUE : FALSE, 0);
        if (st->isRichEdit) {
            SendMessageW(st->editHwnd, EM_SETBKGNDCOLOR, 0, (LPARAM)bgRef);
            ApplySmartInlineFormatting(st);
        }
    }
    SetWindowPos(st->hwnd, st->note->isPinned ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);

    bool isDark = !floats::IsLightRgb(st->note->bgColor);
    ApplyGlassBackdrop(st->hwnd, g_settings.cornerRadius, g_settings.frostedGlass, g_settings.opacityByte(), isDark);

    std::wstring imgW = Utf8ToWide(st->note->imageFile);
    if (!imgW.empty() && st->loadedImageName != imgW) {
        auto img = std::make_unique<Gdiplus::Image>((g_imagesDir + L"\\" + imgW).c_str());
        if (img && img->GetLastStatus() == Gdiplus::Ok) {
            st->loadedImage = std::move(img);
            st->loadedImageName = imgW;
        }
    } else if (imgW.empty()) {
        st->loadedImage.reset();
        st->loadedImageName.clear();
    }
    LayoutNoteChildren(st);
    InvalidateRect(st->hwnd, nullptr, FALSE);
}

static void ApplySettingsToAllNotes() {
    for (auto& kv : g_windows) {
        if (kv.second) ApplyNoteVisuals(kv.second.get());
    }
}

static void LayoutNoteChildren(NoteWindowState* st) {
    if (!st || !st->note || !st->editHwnd) return;
    if (st->note->isCollapsed) { ShowWindow(st->editHwnd, SW_HIDE); return; }
    ShowWindow(st->editHwnd, SW_SHOW);
    RECT rc = {};
    GetClientRect(st->hwnd, &rc);
    int w = rc.right - rc.left, h = rc.bottom - rc.top;
    int topY = kTitleBarHeight + 6;
    if (st->loadedImage && st->loadedImage->GetLastStatus() == Gdiplus::Ok) {
        topY += std::clamp((h - kTitleBarHeight) / 2, 54, 210) + 10;
    }
    MoveWindow(st->editHwnd, 12, topY, std::max(w - 24, 40), std::max(h - topY - 12, 24), TRUE);
}

// MARK: - Note Right-Click Context Menu (Dark Windows 11 Styled)
static void ShowNoteContextMenu(NoteWindowState* st, POINT screenPt) {
    if (!st || !st->note) return;
    HMENU menu = CreatePopupMenu();

    if (st->note->isFrozen) {
        AppendMenuW(menu, MF_STRING, IDM_NOTE_FREEZE, L"Unfreeze Note");
    } else {
        AppendMenuW(menu, MF_STRING, IDM_NOTE_INSERT_IMAGE, L"Insert Image…");
        if (!st->note->imageFile.empty()) AppendMenuW(menu, MF_STRING, IDM_NOTE_REMOVE_IMAGE, L"Remove Photo");
        AppendMenuW(menu, MF_STRING, IDM_NOTE_CHECKLIST, L"Insert Checklist Item (☐)");
        AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);

        HMENU timerMenu = CreatePopupMenu();
        AppendMenuW(timerMenu, MF_STRING, IDM_NOTE_TIMER_5, L"5 Minutes");
        AppendMenuW(timerMenu, MF_STRING, IDM_NOTE_TIMER_15, L"15 Minutes");
        AppendMenuW(timerMenu, MF_STRING, IDM_NOTE_TIMER_25, L"25 Minutes (Pomodoro)");
        AppendMenuW(timerMenu, MF_STRING, IDM_NOTE_TIMER_45, L"45 Minutes");
        if (st->timerRunning || st->timerFinished) {
            AppendMenuW(timerMenu, MF_SEPARATOR, 0, nullptr);
            AppendMenuW(timerMenu, MF_STRING, IDM_NOTE_TIMER_STOP, L"Stop / Dismiss Timer");
        }
        AppendMenuW(menu, MF_POPUP, (UINT_PTR)timerMenu, L"Focus Timer");

        HMENU dockMenu = CreatePopupMenu();
        AppendMenuW(dockMenu, MF_STRING | (st->note->dockedEdge == 1 ? MF_CHECKED : 0), IDM_NOTE_DOCK_LEFT, L"Dock to Left Edge");
        AppendMenuW(dockMenu, MF_STRING | (st->note->dockedEdge == 2 ? MF_CHECKED : 0), IDM_NOTE_DOCK_RIGHT, L"Dock to Right Edge");
        if (st->note->dockedEdge != 0) {
            AppendMenuW(dockMenu, MF_SEPARATOR, 0, nullptr);
            AppendMenuW(dockMenu, MF_STRING, IDM_NOTE_UNDOCK, L"Undock Note");
        }
        AppendMenuW(menu, MF_POPUP, (UINT_PTR)dockMenu, L"Edge Peek Dock");

        HMENU styleMenu = CreatePopupMenu();
        HMENU paperMenu = CreatePopupMenu();
        for (int i = 0; i < 7; ++i) {
            std::wstring nm = Utf8ToWide(floats::kPaperPresets[i].name);
            AppendMenuW(paperMenu, MF_STRING | (st->note->bgColor == floats::kPaperPresets[i].rgb ? MF_CHECKED : 0), IDM_PAPER_BASE + i, nm.c_str());
        }
        AppendMenuW(styleMenu, MF_POPUP, (UINT_PTR)paperMenu, L"Paper Color");

        HMENU inkMenu = CreatePopupMenu();
        for (int i = 0; i < 7; ++i) {
            std::wstring nm = Utf8ToWide(floats::kInkPresets[i].name);
            AppendMenuW(inkMenu, MF_STRING | (st->note->fgColor == floats::kInkPresets[i].rgb ? MF_CHECKED : 0), IDM_INK_BASE + i, nm.c_str());
        }
        AppendMenuW(styleMenu, MF_POPUP, (UINT_PTR)inkMenu, L"Text Color");

        HMENU fontMenu = CreatePopupMenu();
        for (int i = 0; i < 6; ++i) {
            std::wstring nm = Utf8ToWide(floats::kFontPresets[i]);
            AppendMenuW(fontMenu, MF_STRING | (st->note->fontName == floats::kFontPresets[i] ? MF_CHECKED : 0), IDM_FONT_BASE + i, nm.c_str());
        }
        AppendMenuW(styleMenu, MF_POPUP, (UINT_PTR)fontMenu, L"Font");

        HMENU sizeMenu = CreatePopupMenu();
        for (int i = 0; i < 7; ++i) {
            wchar_t lbl[16]; swprintf(lbl, 16, L"%d pt", floats::kSizePresets[i]);
            AppendMenuW(sizeMenu, MF_STRING | (st->note->fontSize == floats::kSizePresets[i] ? MF_CHECKED : 0), IDM_SIZE_BASE + i, lbl);
        }
        AppendMenuW(styleMenu, MF_POPUP, (UINT_PTR)sizeMenu, L"Font Size");
        AppendMenuW(menu, MF_POPUP, (UINT_PTR)styleMenu, L"Style & Paper");

        AppendMenuW(menu, MF_STRING | (st->note->isPinned ? MF_CHECKED : 0), IDM_NOTE_PIN, L"Pin Above Other Apps");
        AppendMenuW(menu, MF_STRING, IDM_NOTE_COLLAPSE, st->note->isCollapsed ? L"Expand Note" : L"Collapse to Title Bar");
        AppendMenuW(menu, MF_STRING, IDM_NOTE_FREEZE, L"Freeze Note");
        AppendMenuW(menu, MF_STRING, IDM_NOTE_DUPLICATE, L"Duplicate Note");

        HMENU exportMenu = CreatePopupMenu();
        AppendMenuW(exportMenu, MF_STRING, IDM_NOTE_EXPORT_PNG, L"Export as PNG…");
        AppendMenuW(exportMenu, MF_STRING, IDM_NOTE_EXPORT_TXT, L"Export as Text / Markdown…");
        AppendMenuW(menu, MF_POPUP, (UINT_PTR)exportMenu, L"Export");

        AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
        AppendMenuW(menu, MF_STRING, IDM_NOTE_OPEN_MANAGER, L"Open Notes Manager (Ctrl+Shift+F)");
        AppendMenuW(menu, MF_STRING, IDM_NOTE_OPEN_SETTINGS, L"Settings…");
        AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
        AppendMenuW(menu, MF_STRING, IDM_NOTE_HIDE, L"Send to Background");
        AppendMenuW(menu, MF_STRING, IDM_NOTE_TRASH, L"Move to Trash");
    }

    SetForegroundWindow(st->hwnd);
    UINT cmd = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, screenPt.x, screenPt.y, 0, st->hwnd, nullptr);
    DestroyMenu(menu);
    if (cmd == 0) return;

    if (cmd == IDM_NOTE_INSERT_IMAGE) PromptInsertImage(st);
    else if (cmd == IDM_NOTE_REMOVE_IMAGE) {
        if (!st->note->imageFile.empty()) {
            DeleteFileW((g_imagesDir + L"\\" + Utf8ToWide(st->note->imageFile)).c_str());
            st->note->imageFile.clear();
            ApplyNoteVisuals(st); SaveAllNotes();
        }
    } else if (cmd == IDM_NOTE_CHECKLIST) SendMessageW(st->editHwnd, EM_REPLACESEL, TRUE, (LPARAM)L"☐ ");
    else if (cmd == IDM_NOTE_TIMER_5) StartFocusTimer(st, 300);
    else if (cmd == IDM_NOTE_TIMER_15) StartFocusTimer(st, 900);
    else if (cmd == IDM_NOTE_TIMER_25) StartFocusTimer(st, 1500);
    else if (cmd == IDM_NOTE_TIMER_45) StartFocusTimer(st, 2700);
    else if (cmd == IDM_NOTE_TIMER_STOP) StopFocusTimer(st);
    else if (cmd == IDM_NOTE_DOCK_LEFT) { st->note->dockedEdge = 1; PositionDockedWindow(st, false); SaveAllNotes(); }
    else if (cmd == IDM_NOTE_DOCK_RIGHT) { st->note->dockedEdge = 2; PositionDockedWindow(st, false); SaveAllNotes(); }
    else if (cmd == IDM_NOTE_UNDOCK) {
        st->note->dockedEdge = 0; st->peekExpanded = false;
        HMONITOR mon = MonitorFromWindow(st->hwnd, MONITOR_DEFAULTTONEAREST);
        MONITORINFO mi = {}; mi.cbSize = sizeof(mi); GetMonitorInfoW(mon, &mi);
        RECT rc = {}; GetWindowRect(st->hwnd, &rc);
        int w = rc.right - rc.left, h = rc.bottom - rc.top;
        int nx = std::clamp((int)rc.left, (int)mi.rcWork.left + 24, std::max((int)mi.rcWork.left + 24, (int)mi.rcWork.right - w - 24));
        st->suppressMoveSnap = true;
        SetWindowPos(st->hwnd, nullptr, nx, rc.top, w, h, SWP_NOZORDER | SWP_NOACTIVATE);
        st->suppressMoveSnap = false;
        SaveAllNotes();
    } else if (cmd == IDM_NOTE_PIN) { st->note->isPinned = !st->note->isPinned; ApplyNoteVisuals(st); SaveAllNotes(); RefreshManagerUI(false); }
    else if (cmd == IDM_NOTE_COLLAPSE) ToggleCollapse(st);
    else if (cmd == IDM_NOTE_FREEZE) { st->note->isFrozen = !st->note->isFrozen; ApplyNoteVisuals(st); SaveAllNotes(); RefreshManagerUI(false); }
    else if (cmd == IDM_NOTE_DUPLICATE) CreateNewNote(st->note);
    else if (cmd == IDM_NOTE_EXPORT_PNG) ExportNoteAsPNG(st);
    else if (cmd == IDM_NOTE_EXPORT_TXT) ExportNoteAsTXT(st->note, st->hwnd);
    else if (cmd == IDM_NOTE_OPEN_MANAGER) OpenNotesManagerWindow();
    else if (cmd == IDM_NOTE_OPEN_SETTINGS) OpenSettingsWindow();
    else if (cmd == IDM_NOTE_HIDE) { st->note->isVisible = false; ShowWindow(st->hwnd, SW_HIDE); SaveAllNotes(); UpdateTrayTooltip(); RefreshFlyoutUI(); }
    else if (cmd == IDM_NOTE_TRASH) MoveNoteToTrash(st->note->id);
    else if (cmd >= IDM_PAPER_BASE && cmd < IDM_PAPER_BASE + 7) {
        int idx = (int)(cmd - IDM_PAPER_BASE);
        st->note->bgColor = floats::kPaperPresets[idx].rgb;
        if (idx == 0 && !floats::IsLightRgb(st->note->fgColor)) st->note->fgColor = { 0xF5, 0xF6, 0xF8 };
        else if (idx != 0 && floats::IsLightRgb(st->note->fgColor)) st->note->fgColor = { 0x24, 0x24, 0x24 };
        ApplyNoteVisuals(st); SaveAllNotes(); RefreshManagerUI(false); RefreshFlyoutUI();
    } else if (cmd >= IDM_INK_BASE && cmd < IDM_INK_BASE + 7) {
        st->note->fgColor = floats::kInkPresets[cmd - IDM_INK_BASE].rgb;
        ApplyNoteVisuals(st); SaveAllNotes(); RefreshManagerUI(false);
    } else if (cmd >= IDM_FONT_BASE && cmd < IDM_FONT_BASE + 6) {
        st->note->fontName = floats::kFontPresets[cmd - IDM_FONT_BASE];
        ApplyNoteVisuals(st); SaveAllNotes();
    } else if (cmd >= IDM_SIZE_BASE && cmd < IDM_SIZE_BASE + 7) {
        st->note->fontSize = floats::kSizePresets[cmd - IDM_SIZE_BASE];
        ApplyNoteVisuals(st); SaveAllNotes();
    }
}

static LRESULT CALLBACK NoteEditSubProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    auto* st = reinterpret_cast<NoteWindowState*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (!st) return DefWindowProcW(hwnd, msg, wParam, lParam);

    if (msg == WM_CONTEXTMENU) {
        POINT pt = { GET_X_LPARAM(lParam), GET_Y_LPARAM(lParam) };
        if (pt.x == -1 && pt.y == -1) GetCursorPos(&pt);
        ShowNoteContextMenu(st, pt);
        return 0;
    }
    if (msg == WM_MOUSEMOVE && st->note && st->note->dockedEdge != 0 && !st->peekExpanded) {
        KillTimer(st->hwnd, kPeekRetractTimerID);
        PositionDockedWindow(st, true);
    }
    if (msg == WM_LBUTTONUP && st->note && !st->note->isFrozen) {
        LRESULT res = CallWindowProcW(st->origEditProc, hwnd, msg, wParam, lParam);
        DWORD selStart = 0, selEnd = 0;
        SendMessageW(hwnd, EM_GETSEL, (WPARAM)&selStart, (LPARAM)&selEnd);
        if (selStart == selEnd) {
            int lineIdx = (int)SendMessageW(hwnd, EM_LINEFROMCHAR, selStart, 0);
            int lineStart = (int)SendMessageW(hwnd, EM_LINEINDEX, lineIdx, 0);
            if ((int)selStart - lineStart <= 2) {
                int len = GetWindowTextLengthW(hwnd);
                std::wstring full(len + 1, L'\0');
                GetWindowTextW(hwnd, full.data(), len + 1);
                full.resize(len);
                if (lineStart < (int)full.size() && (full[lineStart] == L'☐' || full[lineStart] == L'☑')) {
                    full[lineStart] = (full[lineStart] == L'☐') ? L'☑' : L'☐';
                    st->suppressChange = true;
                    SetWindowTextW(hwnd, full.c_str());
                    SendMessageW(hwnd, EM_SETSEL, selStart, selStart);
                    st->suppressChange = false;
                    st->note->text = WideToUtf8(full);
                    st->note->updatedAt = (int64_t)std::time(nullptr);
                    ApplySmartInlineFormatting(st);
                    SetTimer(st->hwnd, kSaveTimerID, 350, nullptr);
                }
            }
        }
        return res;
    }
    return CallWindowProcW(st->origEditProc, hwnd, msg, wParam, lParam);
}

// MARK: - Double-Buffered 3D Frosted Glass Note Window Proc
static LRESULT CALLBACK NoteWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    auto* st = reinterpret_cast<NoteWindowState*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));

    switch (msg) {
        case WM_ERASEBKGND:
            return 1;

        case WM_PAINT: {
            PAINTSTRUCT ps = {};
            HDC screenDC = BeginPaint(hwnd, &ps);
            if (st && st->note) {
                RECT rc = {};
                GetClientRect(hwnd, &rc);
                int w = std::max((int)(rc.right - rc.left), 1);
                int h = std::max((int)(rc.bottom - rc.top), 1);

                HDC memDC = CreateCompatibleDC(screenDC);
                HBITMAP memBmp = CreateCompatibleBitmap(screenDC, w, h);
                HGDIOBJ oldBmp = SelectObject(memDC, memBmp);

                auto bg = st->note->bgColor;
                bool light = floats::IsLightRgb(bg);

                Gdiplus::Graphics g(memDC);
                g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
                g.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);

                // Subtle 3D glass gradient surface
                int topDelta = light ? 6 : 12;
                int botDelta = light ? -6 : -6;
                Gdiplus::Color topCol(255,
                    (BYTE)std::clamp((int)bg.r + topDelta, 0, 255),
                    (BYTE)std::clamp((int)bg.g + topDelta, 0, 255),
                    (BYTE)std::clamp((int)bg.b + topDelta, 0, 255));
                Gdiplus::Color botCol(255,
                    (BYTE)std::clamp((int)bg.r + botDelta, 0, 255),
                    (BYTE)std::clamp((int)bg.g + botDelta, 0, 255),
                    (BYTE)std::clamp((int)bg.b + botDelta, 0, 255));
                Gdiplus::LinearGradientBrush bgGrad(Gdiplus::Point(0, 0), Gdiplus::Point(0, h), topCol, botCol);
                g.FillRectangle(&bgGrad, 0, 0, w, h);

                // Top specular glass highlight hairline
                Gdiplus::Pen topSpec(light ? Gdiplus::Color(110, 255, 255, 255) : Gdiplus::Color(55, 255, 255, 255), 1.0f);
                g.DrawLine(&topSpec, 1, 1, w - 2, 1);

                // Subtle glass rim (or pulsing golden-coral glow when timer finishes)
                if (st->timerFinished) {
                    Gdiplus::Pen glowPen(
                        st->glowBright ? Gdiplus::Color(255, 249, 115, 22) : Gdiplus::Color(165, 251, 191, 36),
                        st->glowBright ? 4.0f : 2.0f
                    );
                    g.DrawRectangle(&glowPen, 1.5f, 1.5f, (float)w - 3.0f, (float)h - 3.0f);
                } else {
                    Gdiplus::Pen borderPen(light ? Gdiplus::Color(36, 0, 0, 0) : Gdiplus::Color(48, 255, 255, 255), 1.0f);
                    g.DrawRectangle(&borderPen, 0.5f, 0.5f, (float)w - 1.0f, (float)h - 1.0f);
                }

                // Hairline Focus Timer progress bar along top edge
                if (st->timerRunning || st->timerFinished) {
                    double frac = st->timerFinished ? 1.0 : (st->timerTotalSec > 0 ? (double)st->timerRemSec / st->timerTotalSec : 0.0);
                    int barW = (int)(w * std::clamp(frac, 0.0, 1.0));
                    Gdiplus::SolidBrush barBrush(st->timerFinished ? Gdiplus::Color(255, 249, 115, 22) : Gdiplus::Color(255, 56, 189, 248));
                    g.FillRectangle(&barBrush, 0, 0, barW, 3);
                }

                // 3 Crisp macOS-style traffic-light dots: Red (Hide), Yellow (Collapse), Green (Pin)
                Gdiplus::SolidBrush closeDot(Gdiplus::Color(240, 255, 95, 86));
                Gdiplus::SolidBrush minDot(Gdiplus::Color(240, 255, 189, 46));
                Gdiplus::SolidBrush pinDot(st->note->isPinned ? Gdiplus::Color(245, 40, 200, 64) : Gdiplus::Color(115, 40, 200, 64));
                g.FillEllipse(&closeDot, 11, 10, 10, 10);
                g.FillEllipse(&minDot, 27, 10, 10, 10);
                g.FillEllipse(&pinDot, 43, 10, 10, 10);

                // Frozen subtle badge
                if (st->note->isFrozen && !st->timerRunning && !st->timerFinished) {
                    DrawUiText(g, L"Frozen", (float)(w - 64), 4.0f, 54.0f, 22.0f, 8.5f, Gdiplus::Color(200, 56, 189, 248), true, Gdiplus::StringAlignmentFar);
                }

                // Countdown / Time's Up pill
                if (st->timerRunning || st->timerFinished) {
                    wchar_t tbuf[32];
                    if (st->timerFinished) wcscpy(tbuf, L"Time's Up");
                    else swprintf(tbuf, 32, L"%02d:%02d", st->timerRemSec / 60, st->timerRemSec % 60);
                    auto fg = floats::EffectiveTextRgb(bg, st->note->fgColor);
                    Gdiplus::Color tc = st->timerFinished ? Gdiplus::Color(255, 249, 115, 22) : Gdiplus::Color(235, fg.r, fg.g, fg.b);
                    DrawUiText(g, tbuf, (float)(w - 86), 4.0f, 76.0f, 22.0f, 9.0f, tc, true, Gdiplus::StringAlignmentFar);
                }

                if (st->note->isCollapsed) {
                    auto fg = floats::EffectiveTextRgb(bg, st->note->fgColor);
                    DrawUiText(g, NoteTitleW(st->note), 60.0f, 4.0f, (float)std::max(w - 72, 20), 22.0f, 9.5f, Gdiplus::Color(230, fg.r, fg.g, fg.b), false);
                } else if (st->loadedImage && st->loadedImage->GetLastStatus() == Gdiplus::Ok) {
                    int maxW = w - 24;
                    int maxH = std::clamp((h - kTitleBarHeight) / 2, 54, 210);
                    int imgW = (int)st->loadedImage->GetWidth(), imgH = (int)st->loadedImage->GetHeight();
                    double scale = std::min(1.0, std::min((double)maxW / std::max(imgW, 1), (double)maxH / std::max(imgH, 1)));
                    int drawW = std::max(1, (int)(imgW * scale)), drawH = std::max(1, (int)(imgH * scale));
                    float dx = (float)((w - drawW) / 2);
                    float dy = (float)(kTitleBarHeight + 6 + (maxH - drawH) / 2);

                    Gdiplus::GraphicsPath clipPath;
                    AddRoundedRectPath(clipPath, dx, dy, (float)drawW, (float)drawH, 10.0f);
                    Gdiplus::GraphicsState savedState = g.Save();
                    g.SetClip(&clipPath);
                    g.DrawImage(st->loadedImage.get(), dx, dy, (float)drawW, (float)drawH);
                    g.Restore(savedState);

                    // Subtle frosted inner frame around photo (no harsh black border!)
                    Gdiplus::Pen imgRim(light ? Gdiplus::Color(35, 0, 0, 0) : Gdiplus::Color(45, 255, 255, 255), 1.0f);
                    g.DrawPath(&imgRim, &clipPath);
                }

                BitBlt(screenDC, 0, 0, w, h, memDC, 0, 0, SRCCOPY);
                SelectObject(memDC, oldBmp);
                DeleteObject(memBmp);
                DeleteDC(memDC);
            }
            EndPaint(hwnd, &ps);
            return 0;
        }

        case WM_CTLCOLOREDIT:
        case WM_CTLCOLORSTATIC: {
            if (st && st->note) {
                HDC hdc = (HDC)wParam;
                SetTextColor(hdc, ToColorRef(floats::EffectiveTextRgb(st->note->bgColor, st->note->fgColor)));
                SetBkColor(hdc, ToColorRef(st->note->bgColor));
                return (LRESULT)st->bgBrush;
            }
            break;
        }

        case WM_MOUSEMOVE: {
            if (st && st->note && st->note->dockedEdge != 0) {
                if (!st->trackingMouse) {
                    TRACKMOUSEEVENT tme = { sizeof(tme), TME_LEAVE, hwnd, 0 };
                    TrackMouseEvent(&tme);
                    st->trackingMouse = true;
                }
                KillTimer(hwnd, kPeekRetractTimerID);
                if (!st->peekExpanded) PositionDockedWindow(st, true);
            }
            break;
        }

        case WM_MOUSELEAVE: {
            if (st) {
                st->trackingMouse = false;
                if (st->note && st->note->dockedEdge != 0 && st->peekExpanded) {
                    SetTimer(hwnd, kPeekRetractTimerID, 380, nullptr);
                }
            }
            return 0;
        }

        case WM_NCHITTEST: {
            if (!st || !st->note) break;
            POINT pt = { GET_X_LPARAM(lParam), GET_Y_LPARAM(lParam) };
            ScreenToClient(hwnd, &pt);
            RECT rc = {};
            GetClientRect(hwnd, &rc);

            if (pt.y <= kTitleBarHeight && pt.x >= 6 && pt.x <= 58) return HTCLIENT;
            if (st->timerFinished && pt.y <= kTitleBarHeight && pt.x >= rc.right - 88) return HTCLIENT;

            if (!st->note->isFrozen && !st->note->isCollapsed) {
                const int b = 7;
                bool l = pt.x < b, r = pt.x >= rc.right - b, t = pt.y < b, bm = pt.y >= rc.bottom - b;
                if (t && l) return HTTOPLEFT;
                if (t && r) return HTTOPRIGHT;
                if (bm && l) return HTBOTTOMLEFT;
                if (bm && r) return HTBOTTOMRIGHT;
                if (l) return HTLEFT;
                if (r) return HTRIGHT;
                if (t) return HTTOP;
                if (bm) return HTBOTTOM;
            }
            if (pt.y <= kTitleBarHeight) return st->note->isFrozen ? HTCLIENT : HTCAPTION;
            return HTCLIENT;
        }

        case WM_NCLBUTTONDBLCLK: {
            if (st && wParam == HTCAPTION) { ToggleCollapse(st); return 0; }
            break;
        }

        case WM_LBUTTONUP: {
            if (st && st->note) {
                POINT pt = { GET_X_LPARAM(lParam), GET_Y_LPARAM(lParam) };
                RECT rc = {}; GetClientRect(hwnd, &rc);
                if (st->timerFinished && pt.y <= kTitleBarHeight && pt.x >= rc.right - 88) {
                    StopFocusTimer(st);
                    return 0;
                }
                if (pt.y <= kTitleBarHeight && pt.x >= 8 && pt.x <= 23) {
                    st->note->isVisible = false; ShowWindow(hwnd, SW_HIDE); SaveAllNotes(); UpdateTrayTooltip(); RefreshFlyoutUI();
                    return 0;
                }
                if (pt.y <= kTitleBarHeight && pt.x >= 25 && pt.x <= 39) {
                    ToggleCollapse(st);
                    return 0;
                }
                if (pt.y <= kTitleBarHeight && pt.x >= 41 && pt.x <= 56) {
                    if (!st->note->isFrozen) {
                        st->note->isPinned = !st->note->isPinned;
                        ApplyNoteVisuals(st);
                        SaveAllNotes();
                        RefreshManagerUI(false);
                    }
                    return 0;
                }
            }
            break;
        }

        case WM_CONTEXTMENU: {
            if (st) {
                POINT pt = { GET_X_LPARAM(lParam), GET_Y_LPARAM(lParam) };
                if (pt.x == -1 && pt.y == -1) GetCursorPos(&pt);
                ShowNoteContextMenu(st, pt);
                return 0;
            }
            break;
        }

        case WM_DROPFILES: {
            if (st && st->note && !st->note->isFrozen) {
                HDROP hDrop = (HDROP)wParam;
                wchar_t path[MAX_PATH] = {};
                if (DragQueryFileW(hDrop, 0, path, MAX_PATH) > 0) AttachImageFromPath(st, path);
                DragFinish(hDrop);
                return 0;
            }
            break;
        }

        case WM_COMMAND: {
            if (st && st->note && !st->suppressChange && LOWORD(wParam) == kEditControlID && HIWORD(wParam) == EN_CHANGE) {
                int len = GetWindowTextLengthW(st->editHwnd);
                std::wstring buf(len + 1, L'\0');
                GetWindowTextW(st->editHwnd, buf.data(), len + 1);
                buf.resize(len);
                st->note->text = WideToUtf8(buf);
                st->note->updatedAt = (int64_t)std::time(nullptr);
                SetTimer(hwnd, kSaveTimerID, 400, nullptr);
                if (st->isRichEdit) SetTimer(hwnd, kFormatTimerID, 220, nullptr);
            }
            break;
        }

        case WM_TIMER: {
            if (!st) break;
            if (wParam == kSaveTimerID) {
                KillTimer(hwnd, kSaveTimerID);
                SaveAllNotes();
                RefreshFlyoutUI();
                if (g_managerHwnd && IsWindowVisible(g_managerHwnd) && g_mgrSelectedId != st->note->id) RefreshManagerUI(false);
                return 0;
            }
            if (wParam == kFormatTimerID) {
                KillTimer(hwnd, kFormatTimerID);
                ApplySmartInlineFormatting(st);
                return 0;
            }
            if (wParam == kFocusTimerID && st->timerRunning) {
                if (st->timerRemSec > 1) {
                    st->timerRemSec -= 1;
                } else {
                    st->timerRemSec = 0;
                    st->timerRunning = false;
                    st->timerFinished = true;
                    st->glowBright = true;
                    KillTimer(hwnd, kFocusTimerID);
                    MessageBeep(MB_ICONASTERISK);
                    SetTimer(hwnd, kGlowPulseTimerID, 650, nullptr);
                }
                InvalidateRect(hwnd, nullptr, FALSE);
                return 0;
            }
            if (wParam == kGlowPulseTimerID && st->timerFinished) {
                st->glowBright = !st->glowBright;
                InvalidateRect(hwnd, nullptr, FALSE);
                return 0;
            }
            if (wParam == kEdgeSnapTimerID && st->note && !st->note->isFrozen) {
                KillTimer(hwnd, kEdgeSnapTimerID);
                HMONITOR mon = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
                MONITORINFO mi = {}; mi.cbSize = sizeof(mi); GetMonitorInfoW(mon, &mi);
                RECT rc = {}; GetWindowRect(hwnd, &rc);
                if (st->note->dockedEdge == 0) {
                    if (rc.left <= mi.rcWork.left + 18) { st->note->dockedEdge = 1; PositionDockedWindow(st, false); SaveAllNotes(); }
                    else if (rc.right >= mi.rcWork.right - 18) { st->note->dockedEdge = 2; PositionDockedWindow(st, false); SaveAllNotes(); }
                } else if ((st->note->dockedEdge == 1 && rc.left > mi.rcWork.left + 48) ||
                           (st->note->dockedEdge == 2 && rc.right < mi.rcWork.right - 48)) {
                    st->note->dockedEdge = 0; st->peekExpanded = false; SaveAllNotes();
                }
                return 0;
            }
            if (wParam == kPeekRetractTimerID) {
                KillTimer(hwnd, kPeekRetractTimerID);
                POINT cur = {}; GetCursorPos(&cur);
                RECT rc = {}; GetWindowRect(hwnd, &rc);
                if (!PtInRect(&rc, cur) && st->note && st->note->dockedEdge != 0) {
                    PositionDockedWindow(st, false);
                }
                return 0;
            }
            break;
        }

        case WM_SIZE:
        case WM_MOVE: {
            if (st && st->note && IsWindowVisible(hwnd) && !st->suppressMoveSnap) {
                RECT rc = {}; GetWindowRect(hwnd, &rc);
                st->note->x = rc.left; st->note->y = rc.top;
                st->note->width = rc.right - rc.left;
                if (!st->note->isCollapsed) st->note->height = rc.bottom - rc.top;
                LayoutNoteChildren(st);
                InvalidateRect(hwnd, nullptr, FALSE);
                SetTimer(hwnd, kSaveTimerID, 400, nullptr);
                if (msg == WM_MOVE) SetTimer(hwnd, kEdgeSnapTimerID, 280, nullptr);
            }
            break;
        }

        case WM_GETMINMAXINFO: {
            auto* mmi = reinterpret_cast<MINMAXINFO*>(lParam);
            mmi->ptMinTrackSize.x = 150;
            mmi->ptMinTrackSize.y = (st && st->note && st->note->isCollapsed) ? kCollapsedHeight : 84;
            return 0;
        }
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

static HWND OpenNoteWindow(floats::NoteRecord* note, bool activate) {
    if (!note) return nullptr;
    auto it = g_windows.find(note->id);
    if (it != g_windows.end() && it->second && IsWindow(it->second->hwnd)) {
        note->isVisible = true;
        ShowWindow(it->second->hwnd, activate ? SW_SHOW : SW_SHOWNOACTIVATE);
        if (activate) SetForegroundWindow(it->second->hwnd);
        UpdateTrayTooltip();
        return it->second->hwnd;
    }

    auto st = std::make_unique<NoteWindowState>();
    st->note = note;
    int h = note->isCollapsed ? kCollapsedHeight : note->height;
    DWORD exStyle = WS_EX_TOOLWINDOW | WS_EX_LAYERED | (note->isPinned ? WS_EX_TOPMOST : 0);
    HWND hwnd = CreateWindowExW(exStyle, kNoteClass, L"Floats", WS_POPUP | WS_CLIPCHILDREN,
                                note->x, note->y, note->width, h, nullptr, nullptr, g_hInst, nullptr);
    if (!hwnd) return nullptr;

    st->hwnd = hwnd;
    SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(st.get()));
    DragAcceptFiles(hwnd, TRUE);

    std::wstring textW = Utf8ToWide(note->text);
    if (g_richEditMod) {
        st->editHwnd = CreateWindowExW(0, MSFTEDIT_CLASS, textW.c_str(),
                                       WS_CHILD | WS_VISIBLE | ES_MULTILINE | ES_AUTOVSCROLL | ES_WANTRETURN,
                                       12, kTitleBarHeight + 6, std::max(note->width - 24, 40), std::max(h - kTitleBarHeight - 18, 24),
                                       hwnd, (HMENU)(UINT_PTR)kEditControlID, g_hInst, nullptr);
        if (st->editHwnd) {
            st->isRichEdit = true;
            SendMessageW(st->editHwnd, EM_SETEVENTMASK, 0, ENM_CHANGE);
        }
    }
    if (!st->editHwnd) {
        st->editHwnd = CreateWindowExW(0, L"EDIT", textW.c_str(),
                                       WS_CHILD | WS_VISIBLE | ES_MULTILINE | ES_AUTOVSCROLL | ES_WANTRETURN,
                                       12, kTitleBarHeight + 6, std::max(note->width - 24, 40), std::max(h - kTitleBarHeight - 18, 24),
                                       hwnd, (HMENU)(UINT_PTR)kEditControlID, g_hInst, nullptr);
    }

    SetWindowLongPtrW(st->editHwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(st.get()));
    st->origEditProc = reinterpret_cast<WNDPROC>(SetWindowLongPtrW(st->editHwnd, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(NoteEditSubProc)));

    ApplyNoteVisuals(st.get());
    note->isVisible = true;
    ShowWindow(hwnd, activate ? SW_SHOW : SW_SHOWNOACTIVATE);
    if (note->dockedEdge != 0) PositionDockedWindow(st.get(), false);
    if (activate) SetForegroundWindow(hwnd);

    g_windows[note->id] = std::move(st);
    UpdateTrayTooltip();
    return hwnd;
}

static void DestroyNoteWindow(const std::string& id) {
    auto it = g_windows.find(id);
    if (it == g_windows.end()) return;
    if (it->second) {
        if (it->second->hwnd && IsWindow(it->second->hwnd)) DestroyWindow(it->second->hwnd);
        if (it->second->font) DeleteObject(it->second->font);
        if (it->second->bgBrush) DeleteObject(it->second->bgBrush);
    }
    g_windows.erase(it);
}

static int OpenWindowCount() {
    int count = 0;
    for (const auto& kv : g_windows) {
        if (kv.second && kv.second->hwnd && IsWindowVisible(kv.second->hwnd)) ++count;
    }
    return count;
}

static void UpdateTrayTooltip() {
    if (!g_trayHwnd) return;
    int open = OpenWindowCount();
    swprintf(g_nid.szTip, sizeof(g_nid.szTip) / sizeof(wchar_t), L"Floats 2.3 — %d open note%s", open, open == 1 ? L"" : L"s");
    Shell_NotifyIconW(NIM_MODIFY, &g_nid);
}

// MARK: - Custom Dark-Glass Tray Flyout Popover (320 x 440)
static void RefreshFlyoutUI() {
    if (g_flyoutHwnd && IsWindowVisible(g_flyoutHwnd)) InvalidateRect(g_flyoutHwnd, nullptr, FALSE);
}

static LRESULT CALLBACK FlyoutWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    const int kW = 320, kH = 440;
    const int kListTop = 58, kListBot = 354, kRowH = 44;

    switch (msg) {
        case WM_ERASEBKGND: return 1;

        case WM_ACTIVATE:
            if (LOWORD(wParam) == WA_INACTIVE) ShowWindow(hwnd, SW_HIDE);
            return 0;

        case WM_KEYDOWN:
            if (wParam == VK_ESCAPE) { ShowWindow(hwnd, SW_HIDE); return 0; }
            break;

        case WM_MOUSEWHEEL: {
            int delta = GET_WHEEL_DELTA_WPARAM(wParam);
            int maxScroll = std::max(0, (int)g_notes.size() * kRowH - (kListBot - kListTop));
            g_flyoutScrollY = std::clamp(g_flyoutScrollY - (delta > 0 ? 36 : -36), 0, maxScroll);
            InvalidateRect(hwnd, nullptr, FALSE);
            return 0;
        }

        case WM_MOUSEMOVE: {
            int my = GET_Y_LPARAM(lParam);
            int newHover = -1;
            if (my >= kListTop && my < kListBot) {
                int idx = (my - kListTop + g_flyoutScrollY) / kRowH;
                if (idx >= 0 && idx < (int)g_notes.size()) newHover = idx;
            }
            if (newHover != g_flyoutHoverRow) {
                g_flyoutHoverRow = newHover;
                InvalidateRect(hwnd, nullptr, FALSE);
            }
            return 0;
        }

        case WM_LBUTTONUP: {
            int mx = GET_X_LPARAM(lParam), my = GET_Y_LPARAM(lParam);

            // "+ New" pill button (top right)
            if (mx >= 232 && mx <= 306 && my >= 14 && my <= 42) {
                ShowWindow(hwnd, SW_HIDE);
                CreateNewNote();
                return 0;
            }

            // Note list click (open note OR inline trash button)
            if (my >= kListTop && my < kListBot) {
                int idx = (my - kListTop + g_flyoutScrollY) / kRowH;
                if (idx >= 0 && idx < (int)g_notes.size()) {
                    std::string id = g_notes[idx]->id;
                    if (mx >= 274 && mx <= 304) {
                        MoveNoteToTrash(id);
                    } else {
                        ShowWindow(hwnd, SW_HIDE);
                        OpenNoteWindow(g_notes[idx].get(), true);
                        SaveAllNotes();
                    }
                    return 0;
                }
            }

            // Footer Row 1: Show/Hide All (14..156) | Notes Manager (164..306)
            if (my >= 364 && my <= 394) {
                if (mx >= 14 && mx <= 156) {
                    bool anyOpen = OpenWindowCount() > 0;
                    if (anyOpen) {
                        for (auto& n : g_notes) {
                            n->isVisible = false;
                            auto it = g_windows.find(n->id);
                            if (it != g_windows.end() && it->second) ShowWindow(it->second->hwnd, SW_HIDE);
                        }
                    } else {
                        for (auto& n : g_notes) OpenNoteWindow(n.get(), false);
                    }
                    SaveAllNotes(); UpdateTrayTooltip();
                    InvalidateRect(hwnd, nullptr, FALSE);
                    return 0;
                }
                if (mx >= 164 && mx <= 306) {
                    ShowWindow(hwnd, SW_HIDE);
                    OpenNotesManagerWindow();
                    return 0;
                }
            }

            // Footer Row 2: Settings (14..156) | Quit (164..306)
            if (my >= 402 && my <= 430) {
                if (mx >= 14 && mx <= 156) {
                    ShowWindow(hwnd, SW_HIDE);
                    OpenSettingsWindow();
                    return 0;
                }
                if (mx >= 164 && mx <= 306) {
                    ShowWindow(hwnd, SW_HIDE);
                    SaveAllNotes(); SaveTrash(); SaveSettings();
                    PostQuitMessage(0);
                    return 0;
                }
            }
            return 0;
        }

        case WM_PAINT: {
            PAINTSTRUCT ps = {};
            HDC screenDC = BeginPaint(hwnd, &ps);
            HDC memDC = CreateCompatibleDC(screenDC);
            HBITMAP memBmp = CreateCompatibleBitmap(screenDC, kW, kH);
            HGDIOBJ oldBmp = SelectObject(memDC, memBmp);

            Gdiplus::Graphics g(memDC);
            g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
            g.SetTextRenderingHint(Gdiplus::TextRenderingHintClearTypeGridFit);

            // Dark Frosted Glass background
            Gdiplus::LinearGradientBrush bg(Gdiplus::Point(0, 0), Gdiplus::Point(0, kH),
                                            Gdiplus::Color(255, 28, 31, 40), Gdiplus::Color(255, 20, 22, 30));
            g.FillRectangle(&bg, 0, 0, kW, kH);
            Gdiplus::Pen rim(Gdiplus::Color(55, 255, 255, 255), 1.0f);
            g.DrawRectangle(&rim, 0.5f, 0.5f, (float)kW - 1.0f, (float)kH - 1.0f);

            // Header
            DrawUiText(g, L"Floats", 16.0f, 14.0f, 80.0f, 26.0f, 12.0f, Gdiplus::Color(255, 248, 250, 252), true);
            wchar_t cntBuf[32]; swprintf(cntBuf, 32, L"%d open", OpenWindowCount());
            FillRoundedRect(g, 82.0f, 19.0f, 58.0f, 18.0f, 9.0f, Gdiplus::Color(40, 255, 255, 255));
            DrawUiText(g, cntBuf, 82.0f, 18.0f, 58.0f, 20.0f, 8.0f, Gdiplus::Color(210, 205, 212, 224), false, Gdiplus::StringAlignmentCenter);

            FillRoundedRect(g, 232.0f, 14.0f, 74.0f, 28.0f, 10.0f, Gdiplus::Color(255, 245, 130, 32));
            DrawUiText(g, L"+ New", 232.0f, 14.0f, 74.0f, 28.0f, 9.5f, Gdiplus::Color(255, 255, 255, 255), true, Gdiplus::StringAlignmentCenter);

            Gdiplus::Pen divPen(Gdiplus::Color(28, 255, 255, 255), 1.0f);
            g.DrawLine(&divPen, 14, 50, kW - 14, 50);

            // Clipped Notes List
            Gdiplus::GraphicsState stClip = g.Save();
            g.SetClip(Gdiplus::Rect(0, kListTop, kW, kListBot - kListTop));
            if (g_notes.empty()) {
                DrawUiText(g, L"No notes yet. Click + New to create one.", 16.0f, 160.0f, (float)(kW - 32), 30.0f, 9.0f, Gdiplus::Color(150, 180, 188, 200), false, Gdiplus::StringAlignmentCenter);
            } else {
                for (size_t i = 0; i < g_notes.size(); ++i) {
                    int ry = kListTop + (int)i * kRowH - g_flyoutScrollY;
                    if (ry + kRowH < kListTop || ry > kListBot) continue;
                    const auto& n = *g_notes[i];
                    auto it = g_windows.find(n.id);
                    bool isOpen = (it != g_windows.end() && it->second && IsWindowVisible(it->second->hwnd));
                    bool hovered = ((int)i == g_flyoutHoverRow);

                    FillRoundedRect(g, 12.0f, (float)ry + 2.0f, (float)(kW - 24), (float)(kRowH - 5), 10.0f,
                                    hovered ? Gdiplus::Color(48, 255, 255, 255) : Gdiplus::Color(22, 255, 255, 255),
                                    hovered ? Gdiplus::Color(65, 255, 255, 255) : Gdiplus::Color(18, 255, 255, 255), 1.0f);

                    // Paper swatch + open dot
                    FillRoundedRect(g, 20.0f, (float)ry + 10.0f, 22.0f, 22.0f, 6.0f,
                                    Gdiplus::Color(255, n.bgColor.r, n.bgColor.g, n.bgColor.b),
                                    Gdiplus::Color(80, 255, 255, 255), 1.0f);
                    Gdiplus::SolidBrush dotBr(isOpen ? Gdiplus::Color(255, 52, 211, 153) : Gdiplus::Color(160, 120, 128, 142));
                    g.FillEllipse(&dotBr, 36.0f, (float)ry + 26.0f, 7.0f, 7.0f);

                    DrawUiText(g, NoteTitleW(&n), 50.0f, (float)ry + 4.0f, 195.0f, 22.0f, 9.5f, Gdiplus::Color(245, 245, 247, 252), true);
                    std::wstring sub = isOpen ? L"Open" : L"Background";
                    if (n.isPinned) sub += L" · Pinned";
                    if (n.isFrozen) sub += L" · Frozen";
                    DrawUiText(g, sub, 50.0f, (float)ry + 22.0f, 195.0f, 16.0f, 7.8f, Gdiplus::Color(155, 180, 188, 204), false);

                    // Inline Move-to-Trash button
                    if (!n.isFrozen) {
                        FillRoundedRect(g, 276.0f, (float)ry + 10.0f, 24.0f, 22.0f, 6.0f,
                                        hovered ? Gdiplus::Color(48, 239, 68, 68) : Gdiplus::Color(20, 255, 255, 255));
                        DrawUiText(g, L"×", 276.0f, (float)ry + 9.0f, 24.0f, 22.0f, 11.0f,
                                   hovered ? Gdiplus::Color(255, 252, 165, 165) : Gdiplus::Color(160, 200, 205, 215), true, Gdiplus::StringAlignmentCenter);
                    }
                }
            }
            g.Restore(stClip);

            g.DrawLine(&divPen, 14, 356, kW - 14, 356);

            // Footer buttons
            bool anyOpen = OpenWindowCount() > 0;
            FillRoundedRect(g, 14.0f, 364.0f, 142.0f, 30.0f, 9.0f, Gdiplus::Color(28, 255, 255, 255), Gdiplus::Color(38, 255, 255, 255), 1.0f);
            DrawUiText(g, anyOpen ? L"Hide All Notes" : L"Show All Notes", 14.0f, 364.0f, 142.0f, 30.0f, 8.8f, Gdiplus::Color(235, 240, 244, 250), false, Gdiplus::StringAlignmentCenter);

            FillRoundedRect(g, 164.0f, 364.0f, 142.0f, 30.0f, 9.0f, Gdiplus::Color(38, 255, 255, 255), Gdiplus::Color(60, 255, 255, 255), 1.0f);
            DrawUiText(g, L"Notes Manager", 164.0f, 364.0f, 142.0f, 30.0f, 8.8f, Gdiplus::Color(255, 255, 255, 255), true, Gdiplus::StringAlignmentCenter);

            FillRoundedRect(g, 14.0f, 402.0f, 142.0f, 28.0f, 9.0f, Gdiplus::Color(24, 255, 255, 255), Gdiplus::Color(32, 255, 255, 255), 1.0f);
            DrawUiText(g, L"Settings…", 14.0f, 402.0f, 142.0f, 28.0f, 8.8f, Gdiplus::Color(230, 236, 242, 250), false, Gdiplus::StringAlignmentCenter);

            FillRoundedRect(g, 164.0f, 402.0f, 142.0f, 28.0f, 9.0f, Gdiplus::Color(35, 239, 68, 68), Gdiplus::Color(65, 239, 68, 68), 1.0f);
            DrawUiText(g, L"Quit Floats", 164.0f, 402.0f, 142.0f, 28.0f, 8.8f, Gdiplus::Color(255, 252, 165, 165), false, Gdiplus::StringAlignmentCenter);

            BitBlt(screenDC, 0, 0, kW, kH, memDC, 0, 0, SRCCOPY);
            SelectObject(memDC, oldBmp);
            DeleteObject(memBmp);
            DeleteDC(memDC);
            EndPaint(hwnd, &ps);
            return 0;
        }
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

static void ShowTrayFlyout() {
    const int kW = 320, kH = 440;
    if (!g_flyoutHwnd || !IsWindow(g_flyoutHwnd)) {
        g_flyoutHwnd = CreateWindowExW(WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_LAYERED,
                                       kFlyoutClass, L"Floats Menu", WS_POPUP,
                                       0, 0, kW, kH, nullptr, nullptr, g_hInst, nullptr);
        ApplyGlassBackdrop(g_flyoutHwnd, 18, true, 242, true);
    }
    if (IsWindowVisible(g_flyoutHwnd)) {
        ShowWindow(g_flyoutHwnd, SW_HIDE);
        return;
    }

    POINT pt = {};
    GetCursorPos(&pt);
    HMONITOR mon = MonitorFromPoint(pt, MONITOR_DEFAULTTONEAREST);
    MONITORINFO mi = {}; mi.cbSize = sizeof(mi);
    GetMonitorInfoW(mon, &mi);
    int x = std::clamp((int)pt.x - kW / 2, (int)mi.rcWork.left + 10, (int)mi.rcWork.right - kW - 10);
    int y = mi.rcWork.bottom - kH - 10;
    if (pt.y < mi.rcWork.top + 80) y = mi.rcWork.top + 10;

    g_flyoutScrollY = 0;
    g_flyoutHoverRow = -1;
    SetWindowPos(g_flyoutHwnd, HWND_TOPMOST, x, y, kW, kH, SWP_SHOWWINDOW);
    SetForegroundWindow(g_flyoutHwnd);
    InvalidateRect(g_flyoutHwnd, nullptr, FALSE);
}

// MARK: - Dark-Glass Settings Window (640 x 520, 3 Tabs: Appearance / Typography / Behavior)
static bool PickCustomColor(HWND owner, floats::RgbColor& target) {
    static COLORREF custColors[16] = {};
    CHOOSECOLORW cc = {};
    cc.lStructSize = sizeof(cc);
    cc.hwndOwner = owner;
    cc.rgbResult = ToColorRef(target);
    cc.lpCustColors = custColors;
    cc.Flags = CC_FULLOPEN | CC_RGBINIT;
    if (!ChooseColorW(&cc)) return false;
    target = FromColorRef(cc.rgbResult);
    return true;
}

static void HandleSettingsSliderDrag(HWND hwnd, int mx) {
    if (g_draggingSlider == 1) {
        double t = std::clamp((mx - 88.0) / 168.0, 0.0, 1.0);
        g_settings.cornerRadius = (int)std::round(t * 28.0);
        ApplySettingsToAllNotes();
        InvalidateRect(hwnd, nullptr, FALSE);
    } else if (g_draggingSlider == 2) {
        double t = std::clamp((mx - 396.0) / 164.0, 0.0, 1.0);
        g_settings.opacityPercent = 40 + (int)std::round(t * 60.0);
        ApplySettingsToAllNotes();
        InvalidateRect(hwnd, nullptr, FALSE);
    } else if (g_draggingSlider == 3) {
        double t = std::clamp((mx - 58.0) / 180.0, 0.0, 1.0);
        g_settings.defaultFontSize = 10 + (int)std::round(t * 22.0);
        InvalidateRect(hwnd, nullptr, FALSE);
    }
}

static LRESULT CALLBACK SettingsWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    const int kW = 640, kH = 520;

    switch (msg) {
        case WM_ERASEBKGND: return 1;

        case WM_CLOSE:
            ShowWindow(hwnd, SW_HIDE);
            return 0;

        case WM_NCHITTEST: {
            POINT pt = { GET_X_LPARAM(lParam), GET_Y_LPARAM(lParam) };
            ScreenToClient(hwnd, &pt);
            if (pt.y < 54 && (pt.x < 130 || pt.x > 510) && pt.x < 596) return HTCAPTION;
            return HTCLIENT;
        }

        case WM_LBUTTONDOWN: {
            int mx = GET_X_LPARAM(lParam), my = GET_Y_LPARAM(lParam);
            if (g_settingsTab == 0) {
                if (mx >= 38 && mx <= 270 && my >= 312 && my <= 342) {
                    g_draggingSlider = 1; SetCapture(hwnd); HandleSettingsSliderDrag(hwnd, mx); return 0;
                }
                if (mx >= 342 && mx <= 574 && my >= 312 && my <= 342) {
                    g_draggingSlider = 2; SetCapture(hwnd); HandleSettingsSliderDrag(hwnd, mx); return 0;
                }
            } else if (g_settingsTab == 1) {
                if (mx >= 48 && mx <= 250 && my >= 372 && my <= 404) {
                    g_draggingSlider = 3; SetCapture(hwnd); HandleSettingsSliderDrag(hwnd, mx); return 0;
                }
            }
            return 0;
        }

        case WM_MOUSEMOVE: {
            if (g_draggingSlider != 0 && (wParam & MK_LBUTTON)) {
                HandleSettingsSliderDrag(hwnd, GET_X_LPARAM(lParam));
                return 0;
            }
            return 0;
        }

        case WM_LBUTTONUP: {
            if (g_draggingSlider != 0) {
                g_draggingSlider = 0;
                ReleaseCapture();
                SaveSettings();
                return 0;
            }
            int mx = GET_X_LPARAM(lParam), my = GET_Y_LPARAM(lParam);

            // Close X button (top right)
            if (mx >= 600 && mx <= 628 && my >= 12 && my <= 40) { ShowWindow(hwnd, SW_HIDE); return 0; }

            // 3 Top Tabs (centered 138..502, y 12..44)
            if (my >= 12 && my <= 46) {
                if (mx >= 140 && mx < 260) { g_settingsTab = 0; InvalidateRect(hwnd, nullptr, FALSE); return 0; }
                if (mx >= 260 && mx < 380) { g_settingsTab = 1; InvalidateRect(hwnd, nullptr, FALSE); return 0; }
                if (mx >= 380 && mx <= 500) { g_settingsTab = 2; InvalidateRect(hwnd, nullptr, FALSE); return 0; }
            }

            if (g_settingsTab == 0) {
                // Window Shape presets (4 cards: Sharp 0, Classic 10, Soft 18, Rounded 26)
                const int radii[4] = { 0, 10, 18, 26 };
                if (my >= 254 && my <= 300) {
                    for (int i = 0; i < 4; ++i) {
                        int bx = 38 + i * 64;
                        if (mx >= bx && mx <= bx + 56) {
                            g_settings.cornerRadius = radii[i];
                            SaveSettings(); ApplySettingsToAllNotes();
                            InvalidateRect(hwnd, nullptr, FALSE);
                            return 0;
                        }
                    }
                }
                // Frosted Glass toggle (right card, x 542..584, y 264..288)
                if (mx >= 540 && mx <= 588 && my >= 260 && my <= 290) {
                    g_settings.frostedGlass = !g_settings.frostedGlass;
                    SaveSettings(); ApplySettingsToAllNotes();
                    InvalidateRect(hwnd, nullptr, FALSE);
                    return 0;
                }
                // Default Paper Palette (7 swatches + Custom)
                if (my >= 416 && my <= 454) {
                    for (int i = 0; i < 7; ++i) {
                        int cx = 56 + i * 64;
                        if (mx >= cx - 16 && mx <= cx + 16) {
                            g_settings.defaultPaper = floats::kPaperPresets[i].rgb;
                            if (i == 0 && !floats::IsLightRgb(g_settings.defaultInk)) g_settings.defaultInk = { 0xF5, 0xF6, 0xF8 };
                            else if (i != 0 && floats::IsLightRgb(g_settings.defaultInk)) g_settings.defaultInk = { 0x24, 0x24, 0x24 };
                            SaveSettings(); InvalidateRect(hwnd, nullptr, FALSE);
                            return 0;
                        }
                    }
                    if (mx >= 518 && mx <= 596) {
                        if (PickCustomColor(hwnd, g_settings.defaultPaper)) {
                            SaveSettings(); InvalidateRect(hwnd, nullptr, FALSE);
                        }
                        return 0;
                    }
                }
            } else if (g_settingsTab == 1) {
                // Typeface 6 buttons (3 cols x 2 rows)
                for (int i = 0; i < 6; ++i) {
                    int col = i % 3, row = i / 3;
                    int bx = 38 + col * 192, by = 224 + row * 48;
                    if (mx >= bx && mx <= bx + 180 && my >= by && my <= by + 38) {
                        g_settings.defaultFont = floats::kFontPresets[i];
                        SaveSettings(); InvalidateRect(hwnd, nullptr, FALSE);
                        return 0;
                    }
                }
                // Default Ink swatches (7 + Custom)
                if (my >= 372 && my <= 406) {
                    for (int i = 0; i < 7; ++i) {
                        int cx = 342 + i * 32;
                        if (mx >= cx - 13 && mx <= cx + 13) {
                            g_settings.defaultInk = floats::kInkPresets[i].rgb;
                            SaveSettings(); InvalidateRect(hwnd, nullptr, FALSE);
                            return 0;
                        }
                    }
                    if (mx >= 564 && mx <= 604) {
                        if (PickCustomColor(hwnd, g_settings.defaultInk)) {
                            SaveSettings(); InvalidateRect(hwnd, nullptr, FALSE);
                        }
                        return 0;
                    }
                }
            } else if (g_settingsTab == 2) {
                // Behavior toggles & Bring All On Screen
                if (mx >= 554 && mx <= 598 && my >= 134 && my <= 162) {
                    SetLaunchAtLogin(!IsLaunchAtLoginEnabled());
                    InvalidateRect(hwnd, nullptr, FALSE); return 0;
                }
                if (mx >= 554 && mx <= 598 && my >= 196 && my <= 224) {
                    g_settings.pinNewNotes = !g_settings.pinNewNotes;
                    SaveSettings(); InvalidateRect(hwnd, nullptr, FALSE); return 0;
                }
                if (mx >= 554 && mx <= 598 && my >= 258 && my <= 286) {
                    g_settings.globalShortcuts = !g_settings.globalShortcuts;
                    SaveSettings(); UpdateGlobalHotkeys();
                    InvalidateRect(hwnd, nullptr, FALSE); return 0;
                }
                if (mx >= 434 && mx <= 598 && my >= 332 && my <= 366) {
                    BringAllNotesOnScreen();
                    return 0;
                }
            }
            return 0;
        }

        case WM_PAINT: {
            PAINTSTRUCT ps = {};
            HDC screenDC = BeginPaint(hwnd, &ps);
            HDC memDC = CreateCompatibleDC(screenDC);
            HBITMAP memBmp = CreateCompatibleBitmap(screenDC, kW, kH);
            HGDIOBJ oldBmp = SelectObject(memDC, memBmp);

            Gdiplus::Graphics g(memDC);
            g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
            g.SetTextRenderingHint(Gdiplus::TextRenderingHintClearTypeGridFit);

            // Dark Frosted Glass canvas
            Gdiplus::LinearGradientBrush bg(Gdiplus::Point(0, 0), Gdiplus::Point(0, kH),
                                            Gdiplus::Color(255, 24, 27, 35), Gdiplus::Color(255, 18, 20, 27));
            g.FillRectangle(&bg, 0, 0, kW, kH);
            Gdiplus::Pen rim(Gdiplus::Color(50, 255, 255, 255), 1.0f);
            g.DrawRectangle(&rim, 0.5f, 0.5f, (float)kW - 1.0f, (float)kH - 1.0f);

            // Title & Close button
            DrawUiText(g, L"Floats 2.3", 20.0f, 14.0f, 96.0f, 28.0f, 10.0f, Gdiplus::Color(180, 210, 216, 228), true);
            FillRoundedRect(g, 600.0f, 14.0f, 26.0f, 26.0f, 13.0f, Gdiplus::Color(28, 255, 255, 255));
            DrawUiText(g, L"×", 600.0f, 13.0f, 26.0f, 26.0f, 12.0f, Gdiplus::Color(220, 235, 240, 248), true, Gdiplus::StringAlignmentCenter);

            // Centered 3-Tab Pill Container with Pure White Frosted-Glass Active Pill Glow
            FillRoundedRect(g, 136.0f, 10.0f, 368.0f, 36.0f, 18.0f, Gdiplus::Color(26, 255, 255, 255), Gdiplus::Color(42, 255, 255, 255), 1.0f);
            const wchar_t* tabLabels[3] = { L"Appearance", L"Typography", L"Behavior" };
            for (int i = 0; i < 3; ++i) {
                float tx = 140.0f + i * 120.0f;
                if (g_settingsTab == i) {
                    // Subtle pure-white outer frosted glow + crisp glass pill
                    FillRoundedRect(g, tx - 1.5f, 12.5f, 123.0f, 31.0f, 15.5f, Gdiplus::Color(22, 255, 255, 255));
                    FillRoundedRect(g, tx, 14.0f, 120.0f, 28.0f, 14.0f, Gdiplus::Color(58, 255, 255, 255), Gdiplus::Color(115, 255, 255, 255), 1.0f);
                }
                DrawUiText(g, tabLabels[i], tx, 14.0f, 120.0f, 28.0f, 9.2f,
                           g_settingsTab == i ? Gdiplus::Color(255, 255, 255, 255) : Gdiplus::Color(175, 195, 204, 218),
                           g_settingsTab == i, Gdiplus::StringAlignmentCenter);
            }

            if (g_settingsTab == 0) {
                // Hero Live Preview Card
                FillRoundedRect(g, 24.0f, 64.0f, 592.0f, 126.0f, 16.0f, Gdiplus::Color(24, 255, 255, 255), Gdiplus::Color(38, 255, 255, 255), 1.0f);
                float pr = (float)std::clamp(g_settings.cornerRadius, 0, 22);
                BYTE pAlpha = g_settings.opacityByte();
                auto pBg = g_settings.defaultPaper;
                auto pFg = floats::EffectiveTextRgb(pBg, g_settings.defaultInk);
                FillRoundedRect(g, 195.0f, 78.0f, 250.0f, 98.0f, pr,
                                Gdiplus::Color(pAlpha, pBg.r, pBg.g, pBg.b),
                                Gdiplus::Color(70, 255, 255, 255), 1.0f);
                Gdiplus::SolidBrush d1(Gdiplus::Color(240, 255, 95, 86));
                Gdiplus::SolidBrush d2(Gdiplus::Color(240, 255, 189, 46));
                Gdiplus::SolidBrush d3(Gdiplus::Color(240, 40, 200, 64));
                g.FillEllipse(&d1, 208.0f, 88.0f, 8.0f, 8.0f);
                g.FillEllipse(&d2, 220.0f, 88.0f, 8.0f, 8.0f);
                g.FillEllipse(&d3, 232.0f, 88.0f, 8.0f, 8.0f);
                DrawUiText(g, L"Today on Windows 11", 208.0f, 104.0f, 224.0f, 22.0f, 10.0f, Gdiplus::Color(255, pFg.r, pFg.g, pFg.b), true);
                DrawUiText(g, L"☑ Translucent frosted glass notes", 208.0f, 128.0f, 224.0f, 18.0f, 8.5f, Gdiplus::Color(215, pFg.r, pFg.g, pFg.b), false);
                DrawUiText(g, L"☐ Drag & drop photos anytime", 208.0f, 146.0f, 224.0f, 18.0f, 8.5f, Gdiplus::Color(215, pFg.r, pFg.g, pFg.b), false);

                // Left Card: Window Shape (centered title!)
                FillRoundedRect(g, 24.0f, 206.0f, 290.0f, 148.0f, 16.0f, Gdiplus::Color(22, 255, 255, 255), Gdiplus::Color(36, 255, 255, 255), 1.0f);
                DrawUiText(g, L"Window Shape", 24.0f, 214.0f, 290.0f, 22.0f, 10.0f, Gdiplus::Color(255, 248, 250, 252), true, Gdiplus::StringAlignmentCenter);
                DrawUiText(g, L"Corner roundness", 24.0f, 233.0f, 290.0f, 16.0f, 8.0f, Gdiplus::Color(150, 185, 194, 208), false, Gdiplus::StringAlignmentCenter);

                const wchar_t* shapeNames[4] = { L"Sharp", L"Classic", L"Soft", L"Rounded" };
                const int shapeRadii[4] = { 0, 10, 18, 26 };
                for (int i = 0; i < 4; ++i) {
                    float bx = 38.0f + i * 64.0f;
                    bool sel = std::abs(g_settings.cornerRadius - shapeRadii[i]) <= 3;
                    FillRoundedRect(g, bx, 258.0f, 56.0f, 28.0f, (float)std::min(shapeRadii[i], 10),
                                    sel ? Gdiplus::Color(48, 255, 255, 255) : Gdiplus::Color(22, 255, 255, 255),
                                    sel ? Gdiplus::Color(255, 245, 130, 32) : Gdiplus::Color(42, 255, 255, 255), sel ? 1.5f : 1.0f);
                    DrawUiText(g, shapeNames[i], bx, 287.0f, 56.0f, 16.0f, 7.8f,
                               sel ? Gdiplus::Color(255, 255, 255, 255) : Gdiplus::Color(165, 190, 198, 210), sel, Gdiplus::StringAlignmentCenter);
                }
                DrawUiText(g, L"Radius", 38.0f, 316.0f, 44.0f, 20.0f, 8.2f, Gdiplus::Color(175, 195, 204, 218), false);
                DrawSmoothSlider(g, 88.0f, 317.0f, 168.0f, g_settings.cornerRadius / 28.0);
                wchar_t rBuf[16]; swprintf(rBuf, 16, L"%d px", g_settings.cornerRadius);
                DrawUiText(g, rBuf, 262.0f, 316.0f, 42.0f, 20.0f, 8.2f, Gdiplus::Color(220, 232, 238, 248), false, Gdiplus::StringAlignmentFar);

                // Right Card: Glass & Opacity (centered title!)
                FillRoundedRect(g, 326.0f, 206.0f, 290.0f, 148.0f, 16.0f, Gdiplus::Color(22, 255, 255, 255), Gdiplus::Color(36, 255, 255, 255), 1.0f);
                DrawUiText(g, L"Glass & Opacity", 326.0f, 214.0f, 290.0f, 22.0f, 10.0f, Gdiplus::Color(255, 248, 250, 252), true, Gdiplus::StringAlignmentCenter);
                DrawUiText(g, L"Depth & translucency", 326.0f, 233.0f, 290.0f, 16.0f, 8.0f, Gdiplus::Color(150, 185, 194, 208), false, Gdiplus::StringAlignmentCenter);

                DrawUiText(g, L"Frosted Acrylic glass", 344.0f, 264.0f, 180.0f, 22.0f, 9.0f, Gdiplus::Color(235, 242, 246, 252), false);
                DrawToggleSwitch(g, 544.0f, 264.0f, g_settings.frostedGlass);

                DrawUiText(g, L"Opacity", 344.0f, 316.0f, 48.0f, 20.0f, 8.2f, Gdiplus::Color(175, 195, 204, 218), false);
                DrawSmoothSlider(g, 396.0f, 317.0f, 164.0f, (g_settings.opacityPercent - 40.0) / 60.0);
                wchar_t oBuf[16]; swprintf(oBuf, 16, L"%d%%", g_settings.opacityPercent);
                DrawUiText(g, oBuf, 564.0f, 316.0f, 40.0f, 20.0f, 8.2f, Gdiplus::Color(220, 232, 238, 248), false, Gdiplus::StringAlignmentFar);

                // Bottom Card: Default Paper Palette
                FillRoundedRect(g, 24.0f, 368.0f, 592.0f, 108.0f, 16.0f, Gdiplus::Color(22, 255, 255, 255), Gdiplus::Color(36, 255, 255, 255), 1.0f);
                DrawUiText(g, L"Default Paper Palette", 24.0f, 376.0f, 592.0f, 22.0f, 10.0f, Gdiplus::Color(255, 248, 250, 252), true, Gdiplus::StringAlignmentCenter);
                DrawUiText(g, L"Applied to newly created notes", 24.0f, 395.0f, 592.0f, 16.0f, 8.0f, Gdiplus::Color(150, 185, 194, 208), false, Gdiplus::StringAlignmentCenter);

                for (int i = 0; i < 7; ++i) {
                    float cx = 56.0f + i * 64.0f;
                    auto c = floats::kPaperPresets[i].rgb;
                    bool sel = (g_settings.defaultPaper == c);
                    if (sel) {
                        Gdiplus::Pen selPen(Gdiplus::Color(255, 245, 130, 32), 2.2f);
                        g.DrawEllipse(&selPen, cx - 16.0f, 416.0f, 32.0f, 32.0f);
                    }
                    Gdiplus::SolidBrush swBr(Gdiplus::Color(255, c.r, c.g, c.b));
                    g.FillEllipse(&swBr, cx - 13.0f, 419.0f, 26.0f, 26.0f);
                    Gdiplus::Pen swRim(Gdiplus::Color(70, 255, 255, 255), 1.0f);
                    g.DrawEllipse(&swRim, cx - 13.0f, 419.0f, 26.0f, 26.0f);
                    DrawUiText(g, Utf8ToWide(floats::kPaperPresets[i].name), cx - 30.0f, 452.0f, 60.0f, 16.0f, 7.2f,
                               sel ? Gdiplus::Color(255, 255, 255, 255) : Gdiplus::Color(165, 190, 198, 210), sel, Gdiplus::StringAlignmentCenter);
                }
                FillRoundedRect(g, 520.0f, 419.0f, 76.0f, 28.0f, 9.0f, Gdiplus::Color(32, 255, 255, 255), Gdiplus::Color(60, 255, 255, 255), 1.0f);
                DrawUiText(g, L"Custom…", 520.0f, 419.0f, 76.0f, 28.0f, 8.2f, Gdiplus::Color(240, 244, 250, 255), false, Gdiplus::StringAlignmentCenter);

            } else if (g_settingsTab == 1) {
                // Typography Specimen Card
                FillRoundedRect(g, 24.0f, 64.0f, 592.0f, 114.0f, 16.0f, Gdiplus::Color(24, 255, 255, 255), Gdiplus::Color(38, 255, 255, 255), 1.0f);
                auto ink = g_settings.defaultInk;
                std::wstring fontW = Utf8ToWide(g_settings.defaultFont);
                Gdiplus::FontFamily specFam(fontW.c_str());
                Gdiplus::Font specTitle(&specFam, (Gdiplus::REAL)std::clamp(g_settings.defaultFontSize, 12, 22), Gdiplus::FontStyleBold, Gdiplus::UnitPoint);
                Gdiplus::SolidBrush specBr(Gdiplus::Color(255, ink.r, ink.g, ink.b));
                Gdiplus::RectF rTitle(44.0f, 82.0f, 552.0f, 36.0f);
                g.DrawString(L"Notes that stay out of your way.", -1, &specTitle, rTitle, nullptr, &specBr);
                DrawUiText(g, L"☐ Keep ideas, checklists, and photos floating right where you work.", 44.0f, 128.0f, 552.0f, 26.0f, 9.5f, Gdiplus::Color(200, ink.r, ink.g, ink.b), false);

                // Typeface Card
                FillRoundedRect(g, 24.0f, 192.0f, 592.0f, 134.0f, 16.0f, Gdiplus::Color(22, 255, 255, 255), Gdiplus::Color(36, 255, 255, 255), 1.0f);
                DrawUiText(g, L"Typeface", 24.0f, 198.0f, 592.0f, 22.0f, 10.0f, Gdiplus::Color(255, 248, 250, 252), true, Gdiplus::StringAlignmentCenter);
                for (int i = 0; i < 6; ++i) {
                    int col = i % 3, row = i / 3;
                    float bx = 38.0f + col * 192.0f, by = 224.0f + row * 48.0f;
                    bool sel = (g_settings.defaultFont == floats::kFontPresets[i]);
                    FillRoundedRect(g, bx, by, 180.0f, 38.0f, 10.0f,
                                    sel ? Gdiplus::Color(48, 255, 255, 255) : Gdiplus::Color(18, 255, 255, 255),
                                    sel ? Gdiplus::Color(255, 245, 130, 32) : Gdiplus::Color(35, 255, 255, 255), sel ? 1.5f : 1.0f);
                    DrawUiText(g, Utf8ToWide(floats::kFontPresets[i]), bx + 12.0f, by, 156.0f, 38.0f, 9.5f,
                               sel ? Gdiplus::Color(255, 255, 255, 255) : Gdiplus::Color(195, 210, 218, 230), sel, Gdiplus::StringAlignmentCenter);
                }

                // Bottom Left: Text Size
                FillRoundedRect(g, 24.0f, 340.0f, 286.0f, 102.0f, 16.0f, Gdiplus::Color(22, 255, 255, 255), Gdiplus::Color(36, 255, 255, 255), 1.0f);
                DrawUiText(g, L"Text Size", 24.0f, 348.0f, 286.0f, 22.0f, 10.0f, Gdiplus::Color(255, 248, 250, 252), true, Gdiplus::StringAlignmentCenter);
                DrawUiText(g, L"A", 38.0f, 378.0f, 16.0f, 22.0f, 8.5f, Gdiplus::Color(175, 195, 204, 218), false);
                DrawSmoothSlider(g, 58.0f, 380.0f, 180.0f, (g_settings.defaultFontSize - 10.0) / 22.0);
                wchar_t sBuf[16]; swprintf(sBuf, 16, L"%d pt", g_settings.defaultFontSize);
                DrawUiText(g, sBuf, 244.0f, 378.0f, 52.0f, 22.0f, 8.8f, Gdiplus::Color(235, 240, 246, 252), true, Gdiplus::StringAlignmentFar);

                // Bottom Right: Default Ink
                FillRoundedRect(g, 326.0f, 340.0f, 290.0f, 102.0f, 16.0f, Gdiplus::Color(22, 255, 255, 255), Gdiplus::Color(36, 255, 255, 255), 1.0f);
                DrawUiText(g, L"Default Ink", 326.0f, 348.0f, 290.0f, 22.0f, 10.0f, Gdiplus::Color(255, 248, 250, 252), true, Gdiplus::StringAlignmentCenter);
                for (int i = 0; i < 7; ++i) {
                    float cx = 342.0f + i * 32.0f;
                    auto c = floats::kInkPresets[i].rgb;
                    bool sel = (g_settings.defaultInk == c);
                    if (sel) {
                        Gdiplus::Pen selPen(Gdiplus::Color(255, 245, 130, 32), 2.0f);
                        g.DrawEllipse(&selPen, cx - 12.0f, 377.0f, 24.0f, 24.0f);
                    }
                    Gdiplus::SolidBrush swBr(Gdiplus::Color(255, c.r, c.g, c.b));
                    g.FillEllipse(&swBr, cx - 9.5f, 379.5f, 19.0f, 19.0f);
                }
                FillRoundedRect(g, 562.0f, 376.0f, 44.0f, 26.0f, 8.0f, Gdiplus::Color(32, 255, 255, 255), Gdiplus::Color(60, 255, 255, 255), 1.0f);
                DrawUiText(g, L"...", 562.0f, 374.0f, 44.0f, 26.0f, 10.0f, Gdiplus::Color(245, 248, 252, 255), true, Gdiplus::StringAlignmentCenter);

            } else {
                // Behavior Tab
                FillRoundedRect(g, 24.0f, 68.0f, 592.0f, 326.0f, 16.0f, Gdiplus::Color(22, 255, 255, 255), Gdiplus::Color(36, 255, 255, 255), 1.0f);
                DrawUiText(g, L"Startup, Floating Windows & Shortcuts", 24.0f, 78.0f, 592.0f, 24.0f, 10.5f, Gdiplus::Color(255, 248, 250, 252), true, Gdiplus::StringAlignmentCenter);
                DrawUiText(g, L"Control how Floats launches and behaves on Windows", 24.0f, 99.0f, 592.0f, 16.0f, 8.0f, Gdiplus::Color(150, 185, 194, 208), false, Gdiplus::StringAlignmentCenter);

                DrawUiText(g, L"Launch Floats automatically at Windows login", 44.0f, 134.0f, 460.0f, 26.0f, 9.5f, Gdiplus::Color(240, 244, 250, 255), false);
                DrawToggleSwitch(g, 554.0f, 137.0f, IsLaunchAtLoginEnabled());

                Gdiplus::Pen rowDiv(Gdiplus::Color(24, 255, 255, 255), 1.0f);
                g.DrawLine(&rowDiv, 44, 178, 596, 178);

                DrawUiText(g, L"Pin new notes above other windows by default", 44.0f, 196.0f, 460.0f, 26.0f, 9.5f, Gdiplus::Color(240, 244, 250, 255), false);
                DrawToggleSwitch(g, 554.0f, 199.0f, g_settings.pinNewNotes);

                g.DrawLine(&rowDiv, 44, 240, 596, 240);

                DrawUiText(g, L"Enable global shortcuts (Ctrl+Shift+N New Note · Ctrl+Shift+F Manager)", 44.0f, 258.0f, 490.0f, 26.0f, 9.2f, Gdiplus::Color(240, 244, 250, 255), false);
                DrawToggleSwitch(g, 554.0f, 261.0f, g_settings.globalShortcuts);

                g.DrawLine(&rowDiv, 44, 304, 596, 304);

                DrawUiText(g, L"Window position recovery", 44.0f, 326.0f, 300.0f, 22.0f, 9.5f, Gdiplus::Color(240, 244, 250, 255), true);
                DrawUiText(g, L"Pull any off-screen or docked notes back onto your main display.", 44.0f, 348.0f, 370.0f, 18.0f, 8.0f, Gdiplus::Color(155, 185, 194, 208), false);
                FillRoundedRect(g, 434.0f, 332.0f, 162.0f, 34.0f, 10.0f, Gdiplus::Color(42, 255, 255, 255), Gdiplus::Color(75, 255, 255, 255), 1.0f);
                DrawUiText(g, L"Bring All On Screen", 434.0f, 332.0f, 162.0f, 34.0f, 8.8f, Gdiplus::Color(255, 255, 255, 255), true, Gdiplus::StringAlignmentCenter);
            }

            // Footer badge
            DrawUiText(g, L"● 100% local on your PC · Changes apply live to all floating notes", 24.0f, 488.0f, 592.0f, 20.0f, 8.0f, Gdiplus::Color(165, 134, 239, 172), false, Gdiplus::StringAlignmentCenter);

            BitBlt(screenDC, 0, 0, kW, kH, memDC, 0, 0, SRCCOPY);
            SelectObject(memDC, oldBmp);
            DeleteObject(memBmp);
            DeleteDC(memDC);
            EndPaint(hwnd, &ps);
            return 0;
        }
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

static void OpenSettingsWindow() {
    const int kW = 640, kH = 520;
    if (!g_settingsHwnd || !IsWindow(g_settingsHwnd)) {
        RECT work = {}; SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
        int x = work.left + (work.right - work.left - kW) / 2;
        int y = work.top + (work.bottom - work.top - kH) / 2;
        g_settingsHwnd = CreateWindowExW(WS_EX_LAYERED, kSettingsClass, L"Floats Settings", WS_POPUP,
                                         x, y, kW, kH, nullptr, nullptr, g_hInst, nullptr);
        ApplyGlassBackdrop(g_settingsHwnd, 18, true, 246, true);
    }
    ShowWindow(g_settingsHwnd, SW_SHOW);
    SetForegroundWindow(g_settingsHwnd);
    InvalidateRect(g_settingsHwnd, nullptr, FALSE);
}

// MARK: - Dark-Glass Notes Manager Window (760 x 520, Search / All / Pinned / Trash / Live Editor / Backup & Restore)
static std::vector<floats::NoteRecord*> FilteredManagerNotes() {
    std::vector<floats::NoteRecord*> out;
    auto& src = (g_mgrScope == 2) ? g_trash : g_notes;
    for (auto& up : src) {
        auto* n = up.get();
        if (g_mgrScope == 1 && !n->isPinned) continue;
        if (g_mgrColorFilter >= 0 && g_mgrColorFilter < 7 && n->bgColor != floats::kPaperPresets[g_mgrColorFilter].rgb) continue;
        if (!floats::ContainsCaseInsensitive(n->text, g_mgrSearchQuery)) continue;
        out.push_back(n);
    }
    return out;
}

static floats::NoteRecord* SelectedManagerNote() {
    auto list = FilteredManagerNotes();
    for (auto* n : list) if (n->id == g_mgrSelectedId) return n;
    if (!list.empty()) {
        g_mgrSelectedId = list[0]->id;
        return list[0];
    }
    g_mgrSelectedId.clear();
    return nullptr;
}

static void RefreshManagerUI(bool reloadEditor) {
    if (!g_managerHwnd || !IsWindow(g_managerHwnd)) return;
    auto* sel = SelectedManagerNote();
    if (g_mgrEditorHwnd) {
        if (!sel) {
            ShowWindow(g_mgrEditorHwnd, SW_HIDE);
        } else {
            ShowWindow(g_mgrEditorHwnd, SW_SHOW);
            if (g_mgrEditBrush) DeleteObject(g_mgrEditBrush);
            g_mgrEditBrush = CreateSolidBrush(ToColorRef(sel->bgColor));
            SendMessageW(g_mgrEditorHwnd, EM_SETREADONLY, (g_mgrScope == 2 || sel->isFrozen) ? TRUE : FALSE, 0);
            if (reloadEditor) {
                g_mgrSuppressEdit = true;
                SetWindowTextW(g_mgrEditorHwnd, Utf8ToWide(sel->text).c_str());
                g_mgrSuppressEdit = false;
            }
            InvalidateRect(g_mgrEditorHwnd, nullptr, TRUE);
        }
    }
    InvalidateRect(g_managerHwnd, nullptr, FALSE);
}

static LRESULT CALLBACK ManagerWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    const int kW = 760, kH = 520;
    const int kSideW = 264, kListTop = 166, kListBot = 468, kRowH = 52;

    switch (msg) {
        case WM_ERASEBKGND: return 1;

        case WM_CLOSE:
            ShowWindow(hwnd, SW_HIDE);
            return 0;

        case WM_NCHITTEST: {
            POINT pt = { GET_X_LPARAM(lParam), GET_Y_LPARAM(lParam) };
            ScreenToClient(hwnd, &pt);
            if (pt.y < 44 && pt.x > 160 && pt.x < 714 && (pt.x < 218 || pt.x > 256)) return HTCAPTION;
            return HTCLIENT;
        }

        case WM_CTLCOLOREDIT: {
            HDC hdc = (HDC)wParam;
            HWND ctrl = (HWND)lParam;
            if (ctrl == g_mgrSearchHwnd) {
                SetTextColor(hdc, RGB(240, 244, 250));
                SetBkColor(hdc, RGB(34, 38, 48));
                return (LRESULT)g_mgrSearchBrush;
            }
            if (ctrl == g_mgrEditorHwnd) {
                auto* sel = SelectedManagerNote();
                if (sel) {
                    SetTextColor(hdc, ToColorRef(floats::EffectiveTextRgb(sel->bgColor, sel->fgColor)));
                    SetBkColor(hdc, ToColorRef(sel->bgColor));
                    return (LRESULT)g_mgrEditBrush;
                }
            }
            break;
        }

        case WM_COMMAND: {
            if (LOWORD(wParam) == kMgrSearchID && HIWORD(wParam) == EN_CHANGE) {
                int len = GetWindowTextLengthW(g_mgrSearchHwnd);
                std::wstring w(len + 1, L'\0');
                GetWindowTextW(g_mgrSearchHwnd, w.data(), len + 1);
                w.resize(len);
                g_mgrSearchQuery = WideToUtf8(w);
                g_mgrScrollY = 0;
                RefreshManagerUI(true);
                return 0;
            }
            if (!g_mgrSuppressEdit && LOWORD(wParam) == kMgrEditorID && HIWORD(wParam) == EN_CHANGE) {
                auto* sel = SelectedManagerNote();
                if (sel && g_mgrScope != 2 && !sel->isFrozen) {
                    int len = GetWindowTextLengthW(g_mgrEditorHwnd);
                    std::wstring w(len + 1, L'\0');
                    GetWindowTextW(g_mgrEditorHwnd, w.data(), len + 1);
                    w.resize(len);
                    sel->text = WideToUtf8(w);
                    sel->updatedAt = (int64_t)std::time(nullptr);
                    SaveAllNotes();
                    // Sync live into open floating note window
                    auto it = g_windows.find(sel->id);
                    if (it != g_windows.end() && it->second && it->second->editHwnd) {
                        it->second->suppressChange = true;
                        SetWindowTextW(it->second->editHwnd, w.c_str());
                        it->second->suppressChange = false;
                        ApplySmartInlineFormatting(it->second.get());
                    }
                    InvalidateRect(hwnd, nullptr, FALSE);
                }
                return 0;
            }
            break;
        }

        case WM_MOUSEWHEEL: {
            int mx = GET_X_LPARAM(lParam);
            POINT pt = { mx, GET_Y_LPARAM(lParam) };
            ScreenToClient(hwnd, &pt);
            if (pt.x < kSideW) {
                int delta = GET_WHEEL_DELTA_WPARAM(wParam);
                auto list = FilteredManagerNotes();
                int maxScroll = std::max(0, (int)list.size() * kRowH - (kListBot - kListTop));
                g_mgrScrollY = std::clamp(g_mgrScrollY - (delta > 0 ? 40 : -40), 0, maxScroll);
                InvalidateRect(hwnd, nullptr, FALSE);
                return 0;
            }
            break;
        }

        case WM_LBUTTONUP: {
            int mx = GET_X_LPARAM(lParam), my = GET_Y_LPARAM(lParam);

            // Close X (top-right)
            if (mx >= 722 && mx <= 748 && my >= 12 && my <= 38) { ShowWindow(hwnd, SW_HIDE); return 0; }

            // Sidebar "+ New" orange button
            if (mx >= 218 && mx <= 252 && my >= 14 && my <= 42) {
                g_mgrScope = 0;
                auto* n = CreateNewNote(nullptr, true);
                g_mgrSelectedId = n->id;
                RefreshManagerUI(true);
                return 0;
            }

            // Scope Tabs (All | Pinned | Trash) y 94..122
            if (mx >= 14 && mx <= 252 && my >= 94 && my <= 122) {
                int seg = (mx - 14) / 79;
                g_mgrScope = std::clamp(seg, 0, 2);
                g_mgrScrollY = 0;
                g_mgrSelectedId.clear();
                RefreshManagerUI(true);
                return 0;
            }

            // Color Filter Dots (Any + 7 presets) y 132..156
            if (my >= 132 && my <= 156) {
                if (mx >= 14 && mx <= 50) { g_mgrColorFilter = -1; RefreshManagerUI(true); return 0; }
                for (int i = 0; i < 7; ++i) {
                    int cx = 66 + i * 26;
                    if (mx >= cx - 10 && mx <= cx + 10) {
                        g_mgrColorFilter = (g_mgrColorFilter == i) ? -1 : i;
                        RefreshManagerUI(true);
                        return 0;
                    }
                }
            }

            // Sidebar Note List Click
            if (mx >= 10 && mx < kSideW - 6 && my >= kListTop && my < kListBot) {
                auto list = FilteredManagerNotes();
                int idx = (my - kListTop + g_mgrScrollY) / kRowH;
                if (idx >= 0 && idx < (int)list.size()) {
                    g_mgrSelectedId = list[idx]->id;
                    RefreshManagerUI(true);
                    return 0;
                }
            }

            // Sidebar Footer: Export JSON | Import JSON (y 478..506)
            if (my >= 478 && my <= 508) {
                if (mx >= 14 && mx <= 130) { PromptExportBackup(hwnd); return 0; }
                if (mx >= 136 && mx <= 252) { PromptImportBackup(hwnd); return 0; }
            }

            // Right Detail Pane Actions
            auto* sel = SelectedManagerNote();
            if (sel && mx >= kSideW) {
                if (g_mgrScope == 2) {
                    // Trash actions: Restore (454..542) | Delete Forever (550..644) | Empty Trash (652..742)
                    if (my >= 52 && my <= 82) {
                        if (mx >= 454 && mx <= 542) { RestoreNoteFromTrash(sel->id); return 0; }
                        if (mx >= 550 && mx <= 644) { PermanentlyDeleteFromTrash(sel->id); return 0; }
                        if (mx >= 652 && mx <= 742) { EmptyTrash(); return 0; }
                    }
                } else {
                    // Active actions: Open Window (468..568) | Duplicate (576..632) | Export (640..692) | Trash (700..742)
                    if (my >= 52 && my <= 82) {
                        if (mx >= 468 && mx <= 568) { OpenNoteWindow(sel, true); SaveAllNotes(); return 0; }
                        if (mx >= 576 && mx <= 632) { auto* c = CreateNewNote(sel, true); g_mgrSelectedId = c->id; RefreshManagerUI(true); return 0; }
                        if (mx >= 640 && mx <= 692) { ExportNoteAsTXT(sel, hwnd); return 0; }
                        if (mx >= 700 && mx <= 742) { MoveNoteToTrash(sel->id); return 0; }
                    }
                    // Bottom Paper & Ink Quick Bar
                    if (!sel->isFrozen) {
                        // Paper swatches (y 440..464)
                        if (my >= 436 && my <= 466) {
                            for (int i = 0; i < 7; ++i) {
                                int cx = 342 + i * 28;
                                if (mx >= cx - 11 && mx <= cx + 11) {
                                    sel->bgColor = floats::kPaperPresets[i].rgb;
                                    if (i == 0 && !floats::IsLightRgb(sel->fgColor)) sel->fgColor = { 0xF5, 0xF6, 0xF8 };
                                    else if (i != 0 && floats::IsLightRgb(sel->fgColor)) sel->fgColor = { 0x24, 0x24, 0x24 };
                                    SaveAllNotes();
                                    auto it = g_windows.find(sel->id);
                                    if (it != g_windows.end() && it->second) ApplyNoteVisuals(it->second.get());
                                    RefreshManagerUI(false); RefreshFlyoutUI();
                                    return 0;
                                }
                            }
                        }
                        // Ink swatches (y 474..498)
                        if (my >= 470 && my <= 500) {
                            for (int i = 0; i < 7; ++i) {
                                int cx = 342 + i * 28;
                                if (mx >= cx - 11 && mx <= cx + 11) {
                                    sel->fgColor = floats::kInkPresets[i].rgb;
                                    SaveAllNotes();
                                    auto it = g_windows.find(sel->id);
                                    if (it != g_windows.end() && it->second) ApplyNoteVisuals(it->second.get());
                                    RefreshManagerUI(false);
                                    return 0;
                                }
                            }
                        }
                        // Pin on top toggle (x 688..730, y 438..462)
                        if (mx >= 686 && mx <= 734 && my >= 436 && my <= 464) {
                            sel->isPinned = !sel->isPinned;
                            SaveAllNotes();
                            auto it = g_windows.find(sel->id);
                            if (it != g_windows.end() && it->second) ApplyNoteVisuals(it->second.get());
                            RefreshManagerUI(false); RefreshFlyoutUI();
                            return 0;
                        }
                    }
                    // Freeze toggle (x 688..730, y 472..496)
                    if (mx >= 686 && mx <= 734 && my >= 470 && my <= 498) {
                        sel->isFrozen = !sel->isFrozen;
                        SaveAllNotes();
                        auto it = g_windows.find(sel->id);
                        if (it != g_windows.end() && it->second) ApplyNoteVisuals(it->second.get());
                        RefreshManagerUI(false); RefreshFlyoutUI();
                        return 0;
                    }
                }
            }
            return 0;
        }

        case WM_PAINT: {
            PAINTSTRUCT ps = {};
            HDC screenDC = BeginPaint(hwnd, &ps);
            HDC memDC = CreateCompatibleDC(screenDC);
            HBITMAP memBmp = CreateCompatibleBitmap(screenDC, kW, kH);
            HGDIOBJ oldBmp = SelectObject(memDC, memBmp);

            Gdiplus::Graphics g(memDC);
            g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
            g.SetTextRenderingHint(Gdiplus::TextRenderingHintClearTypeGridFit);

            // Base dark frosted glass
            Gdiplus::LinearGradientBrush bg(Gdiplus::Point(0, 0), Gdiplus::Point(0, kH),
                                            Gdiplus::Color(255, 24, 27, 35), Gdiplus::Color(255, 18, 20, 27));
            g.FillRectangle(&bg, 0, 0, kW, kH);
            // Sidebar subtle darker panel
            Gdiplus::SolidBrush sideBr(Gdiplus::Color(110, 14, 16, 22));
            g.FillRectangle(&sideBr, 0, 0, kSideW, kH);
            Gdiplus::Pen divPen(Gdiplus::Color(35, 255, 255, 255), 1.0f);
            g.DrawLine(&divPen, kSideW, 0, kSideW, kH);
            Gdiplus::Pen rim(Gdiplus::Color(50, 255, 255, 255), 1.0f);
            g.DrawRectangle(&rim, 0.5f, 0.5f, (float)kW - 1.0f, (float)kH - 1.0f);

            // Close X
            FillRoundedRect(g, 722.0f, 12.0f, 26.0f, 26.0f, 13.0f, Gdiplus::Color(28, 255, 255, 255));
            DrawUiText(g, L"×", 722.0f, 11.0f, 26.0f, 26.0f, 12.0f, Gdiplus::Color(220, 235, 240, 248), true, Gdiplus::StringAlignmentCenter);

            // Sidebar Header
            DrawUiText(g, L"Notes", 16.0f, 14.0f, 70.0f, 28.0f, 13.0f, Gdiplus::Color(255, 250, 251, 255), true);
            wchar_t cntBuf[16]; swprintf(cntBuf, 16, L"%d", (int)g_notes.size());
            FillRoundedRect(g, 78.0f, 18.0f, 28.0f, 20.0f, 10.0f, Gdiplus::Color(36, 255, 255, 255));
            DrawUiText(g, cntBuf, 78.0f, 17.0f, 28.0f, 20.0f, 8.5f, Gdiplus::Color(220, 220, 226, 238), true, Gdiplus::StringAlignmentCenter);

            FillRoundedRect(g, 218.0f, 14.0f, 34.0f, 28.0f, 9.0f, Gdiplus::Color(255, 245, 130, 32));
            DrawUiText(g, L"+", 218.0f, 12.0f, 34.0f, 28.0f, 14.0f, Gdiplus::Color(255, 255, 255, 255), true, Gdiplus::StringAlignmentCenter);

            // Search box background frame
            FillRoundedRect(g, 14.0f, 52.0f, 238.0f, 30.0f, 9.0f, Gdiplus::Color(255, 34, 38, 48), Gdiplus::Color(48, 255, 255, 255), 1.0f);

            // Scope Tabs: All | Pinned | Trash (N)
            FillRoundedRect(g, 14.0f, 94.0f, 238.0f, 28.0f, 9.0f, Gdiplus::Color(24, 255, 255, 255));
            wchar_t trashLbl[24]; swprintf(trashLbl, 24, L"Trash (%d)", (int)g_trash.size());
            const wchar_t* scopes[3] = { L"All", L"Pinned", trashLbl };
            for (int i = 0; i < 3; ++i) {
                float sx = 16.0f + i * 78.0f;
                if (g_mgrScope == i) {
                    FillRoundedRect(g, sx, 96.0f, 78.0f, 24.0f, 7.0f, Gdiplus::Color(55, 255, 255, 255), Gdiplus::Color(85, 255, 255, 255), 1.0f);
                }
                DrawUiText(g, scopes[i], sx, 96.0f, 78.0f, 24.0f, 8.2f,
                           g_mgrScope == i ? Gdiplus::Color(255, 255, 255, 255) : Gdiplus::Color(170, 190, 198, 210),
                           g_mgrScope == i, Gdiplus::StringAlignmentCenter);
            }

            // Color Filter Dots
            FillRoundedRect(g, 14.0f, 134.0f, 36.0f, 20.0f, 10.0f,
                            g_mgrColorFilter == -1 ? Gdiplus::Color(60, 245, 130, 32) : Gdiplus::Color(26, 255, 255, 255));
            DrawUiText(g, L"Any", 14.0f, 133.0f, 36.0f, 20.0f, 7.5f, Gdiplus::Color(245, 245, 250, 255), g_mgrColorFilter == -1, Gdiplus::StringAlignmentCenter);
            for (int i = 0; i < 7; ++i) {
                float cx = 66.0f + i * 26.0f;
                auto c = floats::kPaperPresets[i].rgb;
                if (g_mgrColorFilter == i) {
                    Gdiplus::Pen sp(Gdiplus::Color(255, 245, 130, 32), 2.0f);
                    g.DrawEllipse(&sp, cx - 9.0f, 135.0f, 18.0f, 18.0f);
                }
                Gdiplus::SolidBrush cb(Gdiplus::Color(255, c.r, c.g, c.b));
                g.FillEllipse(&cb, cx - 7.0f, 137.0f, 14.0f, 14.0f);
            }

            // Sidebar Note List
            auto list = FilteredManagerNotes();
            auto* sel = SelectedManagerNote();
            Gdiplus::GraphicsState stClip = g.Save();
            g.SetClip(Gdiplus::Rect(0, kListTop, kSideW, kListBot - kListTop));
            if (list.empty()) {
                DrawUiText(g, g_mgrScope == 2 ? L"Trash is empty" : L"No matching notes", 16.0f, 260.0f, (float)(kSideW - 32), 24.0f, 9.0f, Gdiplus::Color(140, 175, 184, 198), false, Gdiplus::StringAlignmentCenter);
            } else {
                for (size_t i = 0; i < list.size(); ++i) {
                    int ry = kListTop + (int)i * kRowH - g_mgrScrollY;
                    if (ry + kRowH < kListTop || ry > kListBot) continue;
                    auto* n = list[i];
                    bool isSel = (sel && sel->id == n->id);
                    FillRoundedRect(g, 12.0f, (float)ry + 2.0f, (float)(kSideW - 24), (float)(kRowH - 6), 10.0f,
                                    isSel ? Gdiplus::Color(55, 245, 130, 32) : Gdiplus::Color(20, 255, 255, 255),
                                    isSel ? Gdiplus::Color(180, 245, 130, 32) : Gdiplus::Color(20, 255, 255, 255), 1.0f);
                    FillRoundedRect(g, 20.0f, (float)ry + 10.0f, 4.0f, 28.0f, 2.0f,
                                    Gdiplus::Color(255, n->bgColor.r, n->bgColor.g, n->bgColor.b));
                    DrawUiText(g, NoteTitleW(n), 32.0f, (float)ry + 6.0f, 184.0f, 20.0f, 9.2f, Gdiplus::Color(250, 248, 250, 255), true);
                    std::wstring meta = n->isPinned ? L"Pinned" : L"Standard";
                    if (n->isFrozen) meta += L" · Frozen";
                    if (!n->imageFile.empty()) meta += L" · Photo";
                    DrawUiText(g, meta, 32.0f, (float)ry + 26.0f, 184.0f, 16.0f, 7.6f, Gdiplus::Color(160, 186, 194, 208), false);
                }
            }
            g.Restore(stClip);

            // Sidebar Bottom: Backup & Restore
            g.DrawLine(&divPen, 12, 472, kSideW - 12, 472);
            FillRoundedRect(g, 14.0f, 480.0f, 114.0f, 28.0f, 8.0f, Gdiplus::Color(26, 255, 255, 255), Gdiplus::Color(40, 255, 255, 255), 1.0f);
            DrawUiText(g, L"Export JSON…", 14.0f, 480.0f, 114.0f, 28.0f, 8.2f, Gdiplus::Color(235, 240, 246, 252), false, Gdiplus::StringAlignmentCenter);
            FillRoundedRect(g, 136.0f, 480.0f, 116.0f, 28.0f, 8.0f, Gdiplus::Color(26, 255, 255, 255), Gdiplus::Color(40, 255, 255, 255), 1.0f);
            DrawUiText(g, L"Import JSON…", 136.0f, 480.0f, 116.0f, 28.0f, 8.2f, Gdiplus::Color(235, 240, 246, 252), false, Gdiplus::StringAlignmentCenter);

            // Right Detail Pane
            if (!sel) {
                DrawUiText(g, L"Select a note or click + to create a new floating note.", (float)(kSideW + 24), 230.0f, (float)(kW - kSideW - 48), 30.0f, 10.0f, Gdiplus::Color(150, 180, 188, 204), false, Gdiplus::StringAlignmentCenter);
            } else {
                DrawUiText(g, NoteTitleW(sel), (float)(kSideW + 20), 48.0f, 175.0f, 26.0f, 12.0f, Gdiplus::Color(255, 248, 250, 255), true);
                if (g_mgrScope == 2) {
                    FillRoundedRect(g, 454.0f, 52.0f, 88.0f, 28.0f, 8.0f, Gdiplus::Color(255, 52, 199, 89));
                    DrawUiText(g, L"Restore", 454.0f, 52.0f, 88.0f, 28.0f, 8.5f, Gdiplus::Color(255, 255, 255, 255), true, Gdiplus::StringAlignmentCenter);
                    FillRoundedRect(g, 550.0f, 52.0f, 94.0f, 28.0f, 8.0f, Gdiplus::Color(48, 239, 68, 68), Gdiplus::Color(90, 239, 68, 68), 1.0f);
                    DrawUiText(g, L"Delete Forever", 550.0f, 52.0f, 94.0f, 28.0f, 8.2f, Gdiplus::Color(255, 252, 165, 165), false, Gdiplus::StringAlignmentCenter);
                    FillRoundedRect(g, 652.0f, 52.0f, 90.0f, 28.0f, 8.0f, Gdiplus::Color(28, 255, 255, 255));
                    DrawUiText(g, L"Empty Trash", 652.0f, 52.0f, 90.0f, 28.0f, 8.2f, Gdiplus::Color(225, 235, 242, 250), false, Gdiplus::StringAlignmentCenter);
                } else {
                    FillRoundedRect(g, 468.0f, 52.0f, 100.0f, 28.0f, 8.0f, Gdiplus::Color(255, 245, 130, 32));
                    DrawUiText(g, L"Open Window", 468.0f, 52.0f, 100.0f, 28.0f, 8.6f, Gdiplus::Color(255, 255, 255, 255), true, Gdiplus::StringAlignmentCenter);
                    FillRoundedRect(g, 576.0f, 52.0f, 56.0f, 28.0f, 8.0f, Gdiplus::Color(28, 255, 255, 255));
                    DrawUiText(g, L"Copy", 576.0f, 52.0f, 56.0f, 28.0f, 8.2f, Gdiplus::Color(235, 240, 246, 252), false, Gdiplus::StringAlignmentCenter);
                    FillRoundedRect(g, 640.0f, 52.0f, 52.0f, 28.0f, 8.0f, Gdiplus::Color(28, 255, 255, 255));
                    DrawUiText(g, L"TXT", 640.0f, 52.0f, 52.0f, 28.0f, 8.2f, Gdiplus::Color(235, 240, 246, 252), false, Gdiplus::StringAlignmentCenter);
                    FillRoundedRect(g, 700.0f, 52.0f, 42.0f, 28.0f, 8.0f, Gdiplus::Color(42, 239, 68, 68));
                    DrawUiText(g, L"Del", 700.0f, 52.0f, 42.0f, 28.0f, 8.2f, Gdiplus::Color(255, 252, 165, 165), false, Gdiplus::StringAlignmentCenter);
                }

                // Tinted Note Card Frame around editor
                FillRoundedRect(g, (float)(kSideW + 20), 94.0f, (float)(kW - kSideW - 40), 320.0f, 14.0f,
                                Gdiplus::Color(255, sel->bgColor.r, sel->bgColor.g, sel->bgColor.b),
                                Gdiplus::Color(55, 255, 255, 255), 1.0f);
                Gdiplus::SolidBrush d1(Gdiplus::Color(240, 255, 95, 86));
                Gdiplus::SolidBrush d2(Gdiplus::Color(240, 255, 189, 46));
                Gdiplus::SolidBrush d3(Gdiplus::Color(240, 40, 200, 64));
                g.FillEllipse(&d1, (float)(kSideW + 34), 106.0f, 9.0f, 9.0f);
                g.FillEllipse(&d2, (float)(kSideW + 48), 106.0f, 9.0f, 9.0f);
                g.FillEllipse(&d3, (float)(kSideW + 62), 106.0f, 9.0f, 9.0f);

                // Bottom Paper & Ink Quick Bar
                FillRoundedRect(g, (float)(kSideW + 20), 428.0f, (float)(kW - kSideW - 40), 78.0f, 12.0f, Gdiplus::Color(22, 255, 255, 255), Gdiplus::Color(35, 255, 255, 255), 1.0f);
                DrawUiText(g, L"Paper", (float)(kSideW + 32), 438.0f, 44.0f, 22.0f, 8.2f, Gdiplus::Color(175, 195, 204, 218), false);
                DrawUiText(g, L"Ink", (float)(kSideW + 32), 472.0f, 44.0f, 22.0f, 8.2f, Gdiplus::Color(175, 195, 204, 218), false);
                for (int i = 0; i < 7; ++i) {
                    float cx = 342.0f + i * 28.0f;
                    auto pc = floats::kPaperPresets[i].rgb;
                    if (sel->bgColor == pc) {
                        Gdiplus::Pen sp(Gdiplus::Color(255, 245, 130, 32), 2.0f);
                        g.DrawEllipse(&sp, cx - 10.0f, 440.0f, 20.0f, 20.0f);
                    }
                    Gdiplus::SolidBrush pb(Gdiplus::Color(255, pc.r, pc.g, pc.b));
                    g.FillEllipse(&pb, cx - 8.0f, 442.0f, 16.0f, 16.0f);

                    auto ic = floats::kInkPresets[i].rgb;
                    if (sel->fgColor == ic) {
                        Gdiplus::Pen sp(Gdiplus::Color(255, 245, 130, 32), 2.0f);
                        g.DrawEllipse(&sp, cx - 10.0f, 474.0f, 20.0f, 20.0f);
                    }
                    Gdiplus::SolidBrush ib(Gdiplus::Color(255, ic.r, ic.g, ic.b));
                    g.FillEllipse(&ib, cx - 8.0f, 476.0f, 16.0f, 16.0f);
                }
                DrawUiText(g, L"Pin on top", 602.0f, 438.0f, 76.0f, 22.0f, 8.5f, Gdiplus::Color(225, 232, 240, 248), false, Gdiplus::StringAlignmentFar);
                DrawToggleSwitch(g, 688.0f, 439.0f, sel->isPinned);
                DrawUiText(g, L"Freeze", 602.0f, 472.0f, 76.0f, 22.0f, 8.5f, Gdiplus::Color(225, 232, 240, 248), false, Gdiplus::StringAlignmentFar);
                DrawToggleSwitch(g, 688.0f, 473.0f, sel->isFrozen);
            }

            BitBlt(screenDC, 0, 0, kW, kH, memDC, 0, 0, SRCCOPY);
            SelectObject(memDC, oldBmp);
            DeleteObject(memBmp);
            DeleteDC(memDC);
            EndPaint(hwnd, &ps);
            return 0;
        }
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

static void OpenNotesManagerWindow() {
    const int kW = 760, kH = 520;
    if (!g_managerHwnd || !IsWindow(g_managerHwnd)) {
        RECT work = {}; SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
        int x = work.left + (work.right - work.left - kW) / 2;
        int y = work.top + (work.bottom - work.top - kH) / 2;
        g_managerHwnd = CreateWindowExW(WS_EX_LAYERED, kManagerClass, L"Floats Notes Manager", WS_POPUP | WS_CLIPCHILDREN,
                                        x, y, kW, kH, nullptr, nullptr, g_hInst, nullptr);
        ApplyGlassBackdrop(g_managerHwnd, 18, true, 246, true);

        HDC hdc = GetDC(g_managerHwnd);
        int dpiY = GetDeviceCaps(hdc, LOGPIXELSY);
        ReleaseDC(g_managerHwnd, hdc);
        g_mgrUiFont = CreateFontW(-MulDiv(10, dpiY, 72), 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE,
                                  DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH | FF_DONTCARE, L"Segoe UI");
        g_mgrEditFont = CreateFontW(-MulDiv(12, dpiY, 72), 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE,
                                    DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH | FF_DONTCARE, L"Segoe UI");
        g_mgrSearchBrush = CreateSolidBrush(RGB(34, 38, 48));

        g_mgrSearchHwnd = CreateWindowExW(0, L"EDIT", L"", WS_CHILD | WS_VISIBLE | ES_AUTOHSCROLL,
                                          24, 58, 218, 18, g_managerHwnd, (HMENU)(UINT_PTR)kMgrSearchID, g_hInst, nullptr);
        SendMessageW(g_mgrSearchHwnd, WM_SETFONT, (WPARAM)g_mgrUiFont, TRUE);
        SendMessageW(g_mgrSearchHwnd, 0x1501 /*EM_SETCUEBANNER*/, TRUE, (LPARAM)L"Search notes or #tags…");

        g_mgrEditorHwnd = CreateWindowExW(0, L"EDIT", L"", WS_CHILD | WS_VISIBLE | ES_MULTILINE | ES_AUTOVSCROLL | ES_WANTRETURN,
                                          296, 126, 432, 276, g_managerHwnd, (HMENU)(UINT_PTR)kMgrEditorID, g_hInst, nullptr);
        SendMessageW(g_mgrEditorHwnd, WM_SETFONT, (WPARAM)g_mgrEditFont, TRUE);
    }
    ShowWindow(g_managerHwnd, SW_SHOW);
    SetForegroundWindow(g_managerHwnd);
    RefreshManagerUI(true);
}

// MARK: - Tray Host Window Proc
static LRESULT CALLBACK TrayWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    if (msg == WM_TRAYICON && (lParam == WM_RBUTTONUP || lParam == WM_LBUTTONUP)) {
        ShowTrayFlyout();
        return 0;
    }
    if (msg == WM_HOTKEY) {
        if (wParam == kHotKeyNewNote) { CreateNewNote(); return 0; }
        if (wParam == kHotKeyManager) { OpenNotesManagerWindow(); return 0; }
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

int WINAPI wWinMain(HINSTANCE hInstance, HINSTANCE, PWSTR, int) {
    g_hInst = hInstance;
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    EnableDarkModeMenus();
    g_richEditMod = LoadLibraryW(L"Msftedit.dll");

    Gdiplus::GdiplusStartupInput gdiInput;
    Gdiplus::GdiplusStartup(&g_gdiplusToken, &gdiInput, nullptr);
    InitStoragePaths();
    LoadSettings();
    g_appIcon = CreateFloatsIcon();

    auto regClass = [&](const wchar_t* name, WNDPROC proc) {
        WNDCLASSEXW wc = {};
        wc.cbSize = sizeof(wc);
        wc.lpfnWndProc = proc;
        wc.hInstance = hInstance;
        wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
        wc.lpszClassName = name;
        wc.hIcon = g_appIcon;
        RegisterClassExW(&wc);
    };

    regClass(kNoteClass, NoteWndProc);
    regClass(kTrayClass, TrayWndProc);
    regClass(kFlyoutClass, FlyoutWndProc);
    regClass(kSettingsClass, SettingsWndProc);
    regClass(kManagerClass, ManagerWndProc);

    g_trayHwnd = CreateWindowExW(0, kTrayClass, kAppName, 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr, hInstance, nullptr);
    g_nid.cbSize = sizeof(g_nid);
    g_nid.hWnd = g_trayHwnd;
    g_nid.uID = 1;
    g_nid.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
    g_nid.uCallbackMessage = WM_TRAYICON;
    g_nid.hIcon = g_appIcon;
    wcscpy(g_nid.szTip, L"Floats 2.3");
    Shell_NotifyIconW(NIM_ADD, &g_nid);
    UpdateGlobalHotkeys();

    LoadAllNotesAndTrash();
    if (g_notes.empty()) CreateNewNote();
    else for (auto& n : g_notes) if (n->isVisible) OpenNoteWindow(n.get(), false);
    UpdateTrayTooltip();

    MSG msg = {};
    while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }

    UnregisterHotKey(g_trayHwnd, kHotKeyNewNote);
    UnregisterHotKey(g_trayHwnd, kHotKeyManager);
    Shell_NotifyIconW(NIM_DELETE, &g_nid);
    SaveAllNotes();
    SaveTrash();
    SaveSettings();
    g_windows.clear();
    if (g_mgrUiFont) DeleteObject(g_mgrUiFont);
    if (g_mgrEditFont) DeleteObject(g_mgrEditFont);
    if (g_mgrSearchBrush) DeleteObject(g_mgrSearchBrush);
    if (g_mgrEditBrush) DeleteObject(g_mgrEditBrush);
    if (g_appIcon) DestroyIcon(g_appIcon);
    if (g_richEditMod) FreeLibrary(g_richEditMod);
    Gdiplus::GdiplusShutdown(g_gdiplusToken);
    CoUninitialize();
    return 0;
}

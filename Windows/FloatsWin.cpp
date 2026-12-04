// Floats 2.2 for Windows (Native Win32 + GDI+ + DWM, 64-bit, Heavily Optimized)
// Features: double-buffered flicker-free rendering, compact 150x84 free resizing,
// glowing Focus Timer (5m/15m/25m/45m + pulsing border glow), Edge-Docking Peek tabs,
// drag-and-drop + right-click Insert Image, clickable checklists, Pin/Collapse/Freeze/Duplicate,
// System Tray open-window counter & switcher, Ctrl+Shift+N global hotkey, Launch at Login,
// PNG/Text export, and local %APPDATA%\Floats\notes.json persistence.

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
#include <objidl.h>
#include <gdiplus.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <fstream>
#include <map>
#include <memory>
#include <sstream>
#include <string>
#include <vector>

#ifndef DWMWA_WINDOW_CORNER_PREFERENCE
#define DWMWA_WINDOW_CORNER_PREFERENCE 33
#endif
#ifndef DWMWCP_ROUND
#define DWMWCP_ROUND 2
#endif

static const wchar_t* kAppName = L"Floats";
static const wchar_t* kNoteClass = L"FloatsNoteWindowClass";
static const wchar_t* kTrayClass = L"FloatsTrayHostClass";
static const UINT WM_TRAYICON = WM_APP + 10;
static const int kHotKeyNewNote = 1001;
static const int kTitleBarHeight = 30;
static const int kCollapsedHeight = 36;
static const int kEditControlID = 2001;
static const UINT_PTR kSaveTimerID = 3001;
static const UINT_PTR kFocusTimerID = 3002;
static const UINT_PTR kGlowPulseTimerID = 3003;
static const UINT_PTR kEdgeSnapTimerID = 3004;
static const UINT_PTR kPeekRetractTimerID = 3005;

enum : UINT {
    IDM_NEW_NOTE = 4001,
    IDM_SHOW_ALL,
    IDM_HIDE_ALL,
    IDM_LAUNCH_LOGIN,
    IDM_EXPORT_BACKUP,
    IDM_OPEN_FOLDER,
    IDM_QUIT,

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
    IDM_NOTE_HIDE,
    IDM_NOTE_DELETE,

    IDM_PAPER_BASE = 4200,
    IDM_INK_BASE = 4220,
    IDM_FONT_BASE = 4240,
    IDM_SIZE_BASE = 4260,
    IDM_TRAY_NOTE_BASE = 4500
};

struct ColorPreset {
    const wchar_t* name;
    COLORREF rgb;
};

static const ColorPreset kPaperPresets[] = {
    { L"Yellow",     RGB(0xFF, 0xF4, 0xD6) },
    { L"White",      RGB(0xF7, 0xF8, 0xFA) },
    { L"Blue",       RGB(0xEA, 0xF3, 0xFF) },
    { L"Green",      RGB(0xEA, 0xF5, 0xEC) },
    { L"Pink",       RGB(0xFC, 0xEA, 0xF1) },
    { L"Lavender",   RGB(0xF1, 0xEC, 0xFA) },
    { L"Dark Glass", RGB(0x1F, 0x22, 0x28) }
};

static const ColorPreset kInkPresets[] = {
    { L"Charcoal", RGB(0x24, 0x24, 0x24) },
    { L"White",    RGB(0xF5, 0xF6, 0xF8) },
    { L"Blue",     RGB(0x17, 0x4E, 0xA6) },
    { L"Red",      RGB(0xA1, 0x26, 0x22) },
    { L"Green",    RGB(0x28, 0x62, 0x3A) },
    { L"Purple",   RGB(0x63, 0x3B, 0x83) },
    { L"Amber",    RGB(0xB4, 0x53, 0x09) }
};

static const wchar_t* kFontPresets[] = {
    L"Segoe UI", L"Georgia", L"Consolas", L"Calibri", L"Comic Sans MS"
};

static const int kSizePresets[] = { 12, 14, 16, 18, 20, 24, 28 };

struct NoteItem {
    std::wstring id;
    std::wstring text;
    std::wstring fontName = L"Segoe UI";
    int fontSize = 15;
    COLORREF bgColor = RGB(0xFF, 0xF4, 0xD6);
    COLORREF fgColor = RGB(0x24, 0x24, 0x24);
    std::wstring imageFile;
    bool isPinned = true;
    bool isFrozen = false;
    bool isCollapsed = false;
    bool isVisible = true;
    int dockedEdge = 0; // 0 = none, 1 = left, 2 = right
    int x = 120;
    int y = 120;
    int width = 340;
    int height = 300;
    BYTE opacity = 242;
};

struct NoteWindowState {
    NoteItem* note = nullptr;
    HWND hwnd = nullptr;
    HWND editHwnd = nullptr;
    HFONT font = nullptr;
    HBRUSH bgBrush = nullptr;
    WNDPROC origEditProc = nullptr;
    std::unique_ptr<Gdiplus::Image> loadedImage;
    std::wstring loadedImageName;

    // Focus Timer state
    int timerTotalSec = 0;
    int timerRemSec = 0;
    bool timerRunning = false;
    bool timerFinished = false;
    bool glowBright = false;

    // Edge-Docking Peek state
    bool peekExpanded = false;
    bool trackingMouse = false;
    bool suppressMoveSnap = false;
};

static HINSTANCE g_hInst = nullptr;
static HWND g_trayHwnd = nullptr;
static NOTIFYICONDATAW g_nid = {};
static HICON g_appIcon = nullptr;
static ULONG_PTR g_gdiplusToken = 0;
static std::wstring g_dataDir;
static std::wstring g_imagesDir;
static std::wstring g_notesFile;
static std::vector<std::unique_ptr<NoteItem>> g_notes;
static std::map<std::wstring, std::unique_ptr<NoteWindowState>> g_windows;

static void SaveAllNotes();
static void UpdateTrayTooltip();
static HWND OpenNoteWindow(NoteItem* note, bool activate = true);
static void DestroyNoteWindow(const std::wstring& id);
static void ShowNoteContextMenu(NoteWindowState* st, POINT screenPt);
static void ApplyNoteVisuals(NoteWindowState* st);
static void LayoutNoteChildren(NoteWindowState* st);
static void PositionDockedWindow(NoteWindowState* st, bool expanded);

// MARK: - Utilities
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

static std::wstring GenerateID() {
    GUID guid = {};
    CoCreateGuid(&guid);
    wchar_t buf[64] = {};
    swprintf(buf, 64, L"%08lX-%04hX-%04hX-%02hhX%02hhX-%02hhX%02hhX%02hhX%02hhX%02hhX%02hhX",
        guid.Data1, guid.Data2, guid.Data3,
        guid.Data4[0], guid.Data4[1], guid.Data4[2], guid.Data4[3],
        guid.Data4[4], guid.Data4[5], guid.Data4[6], guid.Data4[7]);
    return buf;
}

static bool IsLightColor(COLORREF c) {
    return (0.2126 * GetRValue(c) + 0.7152 * GetGValue(c) + 0.0722 * GetBValue(c)) > 140.0;
}

static COLORREF EffectiveTextColor(const NoteItem* note) {
    if (!note) return RGB(0x24, 0x24, 0x24);
    bool bgLight = IsLightColor(note->bgColor);
    bool fgLight = IsLightColor(note->fgColor);
    if (!bgLight && !fgLight) return RGB(0xF5, 0xF6, 0xF8);
    if (bgLight && fgLight) return RGB(0x24, 0x24, 0x24);
    return note->fgColor;
}

static std::wstring NoteTitle(const NoteItem* note) {
    if (!note) return L"New Note";
    size_t pos = note->text.find_first_of(L"\r\n");
    std::wstring first = (pos == std::wstring::npos) ? note->text : note->text.substr(0, pos);
    while (!first.empty() && (first.front() == L' ' || first.front() == L'\t')) first.erase(first.begin());
    while (!first.empty() && (first.back() == L' ' || first.back() == L'\t')) first.pop_back();
    if (!first.empty()) return first.size() > 36 ? first.substr(0, 36) + L"…" : first;
    return note->imageFile.empty() ? L"New Note" : L"Photo Note";
}

static std::string ColorToHex(COLORREF c) {
    char buf[16] = {};
    snprintf(buf, sizeof(buf), "#%02X%02X%02X", (int)GetRValue(c), (int)GetGValue(c), (int)GetBValue(c));
    return buf;
}

static COLORREF HexToColor(const std::string& hex, COLORREF fallback) {
    if (hex.size() < 6) return fallback;
    const char* p = (hex[0] == '#') ? hex.c_str() + 1 : hex.c_str();
    unsigned int val = 0;
    if (sscanf(p, "%x", &val) != 1) return fallback;
    return RGB((val >> 16) & 0xFF, (val >> 8) & 0xFF, val & 0xFF);
}

static std::string JsonEscape(const std::string& s) {
    std::string out;
    out.reserve(s.size() + 16);
    for (unsigned char c : s) {
        switch (c) {
            case '"':  out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\n': out += "\\n"; break;
            case '\r': out += "\\r"; break;
            case '\t': out += "\\t"; break;
            default:
                if (c < 0x20) {
                    char buf[8];
                    snprintf(buf, sizeof(buf), "\\u%04x", c);
                    out += buf;
                } else {
                    out.push_back((char)c);
                }
        }
    }
    return out;
}

static std::string ExtractJsonString(const std::string& obj, const std::string& key, const std::string& def = "") {
    std::string pat = "\"" + key + "\":\"";
    size_t pos = obj.find(pat);
    if (pos == std::string::npos) return def;
    pos += pat.size();
    std::string out;
    while (pos < obj.size()) {
        char c = obj[pos++];
        if (c == '\\' && pos < obj.size()) {
            char n = obj[pos++];
            if (n == 'n') out.push_back('\n');
            else if (n == 'r') out.push_back('\r');
            else if (n == 't') out.push_back('\t');
            else out.push_back(n);
        } else if (c == '"') break;
        else out.push_back(c);
    }
    return out;
}

static int ExtractJsonInt(const std::string& obj, const std::string& key, int def) {
    std::string pat = "\"" + key + "\":";
    size_t pos = obj.find(pat);
    if (pos == std::string::npos) return def;
    return atoi(obj.c_str() + pos + pat.size());
}

static bool ExtractJsonBool(const std::string& obj, const std::string& key, bool def) {
    std::string pat = "\"" + key + "\":";
    size_t pos = obj.find(pat);
    if (pos == std::string::npos) return def;
    pos += pat.size();
    if (obj.compare(pos, 4, "true") == 0) return true;
    if (obj.compare(pos, 5, "false") == 0) return false;
    return def;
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
    CreateDirectoryW(g_dataDir.c_str(), nullptr);
    CreateDirectoryW(g_imagesDir.c_str(), nullptr);
}

static void SaveNotesToPath(const std::wstring& path) {
    std::ostringstream os;
    os << "[\n";
    for (size_t i = 0; i < g_notes.size(); ++i) {
        const auto& n = *g_notes[i];
        os << "  {"
           << "\"id\":\"" << JsonEscape(WideToUtf8(n.id)) << "\","
           << "\"text\":\"" << JsonEscape(WideToUtf8(n.text)) << "\","
           << "\"fontName\":\"" << JsonEscape(WideToUtf8(n.fontName)) << "\","
           << "\"fontSize\":" << n.fontSize << ","
           << "\"bgColor\":\"" << ColorToHex(n.bgColor) << "\","
           << "\"fgColor\":\"" << ColorToHex(n.fgColor) << "\","
           << "\"imageFile\":\"" << JsonEscape(WideToUtf8(n.imageFile)) << "\","
           << "\"isPinned\":" << (n.isPinned ? "true" : "false") << ","
           << "\"isFrozen\":" << (n.isFrozen ? "true" : "false") << ","
           << "\"isCollapsed\":" << (n.isCollapsed ? "true" : "false") << ","
           << "\"isVisible\":" << (n.isVisible ? "true" : "false") << ","
           << "\"dockedEdge\":" << n.dockedEdge << ","
           << "\"x\":" << n.x << ",\"y\":" << n.y << ",\"width\":" << n.width << ",\"height\":" << n.height
           << "}" << (i + 1 < g_notes.size() ? "," : "") << "\n";
    }
    os << "]\n";

    std::string data = os.str();
    HANDLE hFile = CreateFileW(path.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (hFile != INVALID_HANDLE_VALUE) {
        DWORD written = 0;
        WriteFile(hFile, data.data(), (DWORD)data.size(), &written, nullptr);
        CloseHandle(hFile);
    }
}

static void SaveAllNotes() { SaveNotesToPath(g_notesFile); }

static void LoadAllNotes() {
    HANDLE hFile = CreateFileW(g_notesFile.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (hFile == INVALID_HANDLE_VALUE) return;
    DWORD sz = GetFileSize(hFile, nullptr);
    if (sz == INVALID_FILE_SIZE || sz == 0 || sz > 16 * 1024 * 1024) { CloseHandle(hFile); return; }
    std::string content(sz, '\0');
    DWORD read = 0;
    ReadFile(hFile, content.data(), sz, &read, nullptr);
    CloseHandle(hFile);

    size_t pos = 0;
    while (true) {
        size_t start = content.find('{', pos);
        if (start == std::string::npos) break;
        bool inStr = false;
        size_t end = start + 1;
        while (end < content.size()) {
            char c = content[end];
            if (c == '\\' && inStr) { end += 2; continue; }
            if (c == '"') inStr = !inStr;
            else if (c == '}' && !inStr) break;
            ++end;
        }
        if (end >= content.size()) break;
        std::string obj = content.substr(start, end - start + 1);
        pos = end + 1;

        auto item = std::make_unique<NoteItem>();
        item->id = Utf8ToWide(ExtractJsonString(obj, "id"));
        if (item->id.empty()) item->id = GenerateID();
        item->text = Utf8ToWide(ExtractJsonString(obj, "text"));
        std::string fn = ExtractJsonString(obj, "fontName", "Segoe UI");
        item->fontName = Utf8ToWide(fn.empty() ? "Segoe UI" : fn);
        item->fontSize = std::clamp(ExtractJsonInt(obj, "fontSize", 15), 10, 32);
        item->bgColor = HexToColor(ExtractJsonString(obj, "bgColor", "#FFF4D6"), RGB(0xFF, 0xF4, 0xD6));
        item->fgColor = HexToColor(ExtractJsonString(obj, "fgColor", "#242424"), RGB(0x24, 0x24, 0x24));
        item->imageFile = Utf8ToWide(ExtractJsonString(obj, "imageFile"));
        item->isPinned = ExtractJsonBool(obj, "isPinned", true);
        item->isFrozen = ExtractJsonBool(obj, "isFrozen", false);
        item->isCollapsed = ExtractJsonBool(obj, "isCollapsed", false);
        item->isVisible = ExtractJsonBool(obj, "isVisible", true);
        item->dockedEdge = std::clamp(ExtractJsonInt(obj, "dockedEdge", 0), 0, 2);
        item->x = ExtractJsonInt(obj, "x", 120);
        item->y = ExtractJsonInt(obj, "y", 120);
        item->width = std::clamp(ExtractJsonInt(obj, "width", 340), 150, 1400);
        item->height = std::clamp(ExtractJsonInt(obj, "height", 300), 84, 1200);
        g_notes.push_back(std::move(item));
    }
}

// MARK: - Launch at Login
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

static HICON CreateFloatsIcon() {
    const int sz = 32;
    Gdiplus::Bitmap bmp(sz, sz, PixelFormat32bppARGB);
    Gdiplus::Graphics g(&bmp);
    g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    g.Clear(Gdiplus::Color(0, 0, 0, 0));

    Gdiplus::GraphicsPath path;
    int r = 7;
    path.AddArc(2, 2, r * 2, r * 2, 180, 90);
    path.AddArc(sz - 2 - r * 2, 2, r * 2, r * 2, 270, 90);
    path.AddArc(sz - 2 - r * 2, sz - 2 - r * 2, r * 2, r * 2, 0, 90);
    path.AddArc(2, sz - 2 - r * 2, r * 2, r * 2, 90, 90);
    path.CloseFigure();

    Gdiplus::LinearGradientBrush bg(
        Gdiplus::Point(0, 0), Gdiplus::Point(sz, sz),
        Gdiplus::Color(255, 255, 224, 130), Gdiplus::Color(255, 245, 158, 11)
    );
    g.FillPath(&bg, &path);

    Gdiplus::Pen linePen(Gdiplus::Color(220, 60, 40, 10), 2.2f);
    g.DrawLine(&linePen, 8, 11, 24, 11);
    g.DrawLine(&linePen, 8, 17, 24, 17);
    g.DrawLine(&linePen, 8, 23, 18, 23);

    HICON hIcon = nullptr;
    bmp.GetHICON(&hIcon);
    return hIcon;
}

// MARK: - Focus Timer Helpers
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

// MARK: - Edge-Docking Peek Helpers
static void PositionDockedWindow(NoteWindowState* st, bool expanded) {
    if (!st || !st->note || !st->hwnd || st->note->dockedEdge == 0) return;
    HMONITOR mon = MonitorFromWindow(st->hwnd, MONITOR_DEFAULTTONEAREST);
    MONITORINFO mi = { sizeof(mi) };
    GetMonitorInfoW(mon, &mi);
    RECT work = mi.rcWork;
    RECT rc = {};
    GetWindowRect(st->hwnd, &rc);
    int w = rc.right - rc.left;
    int h = rc.bottom - rc.top;
    const int peekW = 24;

    int targetX = rc.left;
    if (st->note->dockedEdge == 1) {
        targetX = expanded ? (work.left + 8) : (work.left - w + peekW);
    } else if (st->note->dockedEdge == 2) {
        targetX = expanded ? (work.right - w - 8) : (work.right - peekW);
    }
    st->peekExpanded = expanded;
    st->suppressMoveSnap = true;
    SetWindowPos(st->hwnd, nullptr, targetX, rc.top, w, h, SWP_NOZORDER | SWP_NOACTIVATE);
    st->suppressMoveSnap = false;
}

// MARK: - Image Import & Export
static bool AttachImageFromPath(NoteWindowState* st, const std::wstring& srcPath) {
    if (!st || !st->note || st->note->isFrozen) return false;
    auto probe = std::make_unique<Gdiplus::Image>(srcPath.c_str());
    if (!probe || probe->GetLastStatus() != Gdiplus::Ok || probe->GetWidth() == 0) return false;

    std::wstring ext = L".png";
    size_t dot = srcPath.rfind(L'.');
    if (dot != std::wstring::npos && dot + 1 < srcPath.size()) ext = srcPath.substr(dot);
    std::wstring newName = GenerateID() + ext;
    std::wstring destPath = g_imagesDir + L"\\" + newName;
    if (!CopyFileW(srcPath.c_str(), destPath.c_str(), FALSE)) return false;

    if (!st->note->imageFile.empty()) DeleteFileW((g_imagesDir + L"\\" + st->note->imageFile).c_str());
    st->note->imageFile = newName;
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

    COLORREF bg = st->note->bgColor;
    COLORREF fg = EffectiveTextColor(st->note);
    g.Clear(Gdiplus::Color(255, GetRValue(bg), GetGValue(bg), GetBValue(bg)));

    int topY = 18;
    if (st->loadedImage && st->loadedImage->GetLastStatus() == Gdiplus::Ok) {
        int imgW = (int)st->loadedImage->GetWidth(), imgH = (int)st->loadedImage->GetHeight();
        double scale = std::min(1.0, std::min((double)(w - 32) / std::max(imgW, 1), (double)std::max(100, h / 2) / std::max(imgH, 1)));
        int drawW = (int)(imgW * scale), drawH = (int)(imgH * scale);
        g.DrawImage(st->loadedImage.get(), (w - drawW) / 2, topY, drawW, drawH);
        topY += drawH + 14;
    }

    Gdiplus::FontFamily fam(st->note->fontName.c_str());
    Gdiplus::Font font(&fam, (Gdiplus::REAL)st->note->fontSize, Gdiplus::FontStyleRegular, Gdiplus::UnitPoint);
    Gdiplus::SolidBrush textBrush(Gdiplus::Color(255, GetRValue(fg), GetGValue(fg), GetBValue(fg)));
    Gdiplus::RectF layoutRect(16.0f, (Gdiplus::REAL)topY, (Gdiplus::REAL)(w - 32), (Gdiplus::REAL)(h - topY - 16));
    g.DrawString(st->note->text.c_str(), -1, &font, layoutRect, nullptr, &textBrush);

    CLSID pngClsid = {};
    if (GetPngEncoderClsid(&pngClsid)) bmp.Save(fileBuf, &pngClsid, nullptr);
}

static void ExportNoteAsTXT(NoteWindowState* st) {
    if (!st || !st->note) return;
    wchar_t fileBuf[MAX_PATH] = L"FloatNote.txt";
    OPENFILENAMEW ofn = {};
    ofn.lStructSize = sizeof(ofn);
    ofn.hwndOwner = st->hwnd;
    ofn.lpstrFilter = L"Text Document (*.txt)\0*.txt\0";
    ofn.lpstrDefExt = L"txt";
    ofn.lpstrFile = fileBuf;
    ofn.nMaxFile = MAX_PATH;
    ofn.lpstrTitle = L"Export Note as Text";
    ofn.Flags = OFN_OVERWRITEPROMPT;
    if (!GetSaveFileNameW(&ofn)) return;

    std::string utf8 = WideToUtf8(st->note->text);
    HANDLE hFile = CreateFileW(fileBuf, GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (hFile != INVALID_HANDLE_VALUE) {
        DWORD w = 0;
        WriteFile(hFile, utf8.data(), (DWORD)utf8.size(), &w, nullptr);
        CloseHandle(hFile);
    }
}

// MARK: - Note Actions
static NoteItem* CreateNewNote(const NoteItem* cloneFrom = nullptr) {
    auto item = std::make_unique<NoteItem>();
    item->id = GenerateID();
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
            std::wstring newName = GenerateID() + L".png";
            if (CopyFileW((g_imagesDir + L"\\" + cloneFrom->imageFile).c_str(), (g_imagesDir + L"\\" + newName).c_str(), FALSE)) {
                item->imageFile = newName;
            }
        }
    } else {
        int idx = (int)g_notes.size();
        item->x = 120 + (idx % 8) * 32;
        item->y = 100 + (idx % 8) * 32;
    }
    NoteItem* raw = item.get();
    g_notes.insert(g_notes.begin(), std::move(item));
    SaveAllNotes();
    OpenNoteWindow(raw, true);
    UpdateTrayTooltip();
    return raw;
}

static void DeleteNoteByID(const std::wstring& id) {
    auto it = std::find_if(g_notes.begin(), g_notes.end(), [&](const auto& n) { return n->id == id; });
    if (it == g_notes.end() || (*it)->isFrozen) return;
    if (!(*it)->imageFile.empty()) DeleteFileW((g_imagesDir + L"\\" + (*it)->imageFile).c_str());
    DestroyNoteWindow(id);
    g_notes.erase(it);
    SaveAllNotes();
    UpdateTrayTooltip();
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
    if (st->bgBrush) DeleteObject(st->bgBrush);
    st->bgBrush = CreateSolidBrush(st->note->bgColor);

    if (st->font) DeleteObject(st->font);
    HDC hdc = GetDC(st->hwnd);
    int dpiY = GetDeviceCaps(hdc, LOGPIXELSY);
    ReleaseDC(st->hwnd, hdc);
    st->font = CreateFontW(-MulDiv(st->note->fontSize, dpiY, 72), 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE,
                           DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
                           CLEARTYPE_QUALITY, DEFAULT_PITCH | FF_DONTCARE, st->note->fontName.c_str());
    if (st->editHwnd) {
        SendMessageW(st->editHwnd, WM_SETFONT, (WPARAM)st->font, TRUE);
        SendMessageW(st->editHwnd, EM_SETREADONLY, st->note->isFrozen ? TRUE : FALSE, 0);
    }
    SetWindowPos(st->hwnd, st->note->isPinned ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    SetLayeredWindowAttributes(st->hwnd, 0, st->note->opacity, LWA_ALPHA);

    if (!st->note->imageFile.empty() && st->loadedImageName != st->note->imageFile) {
        auto img = std::make_unique<Gdiplus::Image>((g_imagesDir + L"\\" + st->note->imageFile).c_str());
        if (img && img->GetLastStatus() == Gdiplus::Ok) {
            st->loadedImage = std::move(img);
            st->loadedImageName = st->note->imageFile;
        }
    } else if (st->note->imageFile.empty()) {
        st->loadedImage.reset();
        st->loadedImageName.clear();
    }
    LayoutNoteChildren(st);
    InvalidateRect(st->hwnd, nullptr, FALSE);
}

static void LayoutNoteChildren(NoteWindowState* st) {
    if (!st || !st->note || !st->editHwnd) return;
    if (st->note->isCollapsed) { ShowWindow(st->editHwnd, SW_HIDE); return; }
    ShowWindow(st->editHwnd, SW_SHOW);
    RECT rc = {};
    GetClientRect(st->hwnd, &rc);
    int w = rc.right - rc.left, h = rc.bottom - rc.top;
    int topY = kTitleBarHeight + 4;
    if (st->loadedImage && st->loadedImage->GetLastStatus() == Gdiplus::Ok) {
        topY += std::clamp((h - kTitleBarHeight) / 2, 48, 220) + 8;
    }
    MoveWindow(st->editHwnd, 10, topY, std::max(w - 20, 40), std::max(h - topY - 10, 28), TRUE);
}

// MARK: - Complete Right-Click Context Menu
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

        // Focus Timer Submenu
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

        // Edge Peek Dock Submenu
        HMENU dockMenu = CreatePopupMenu();
        AppendMenuW(dockMenu, MF_STRING | (st->note->dockedEdge == 1 ? MF_CHECKED : 0), IDM_NOTE_DOCK_LEFT, L"Dock to Left Edge");
        AppendMenuW(dockMenu, MF_STRING | (st->note->dockedEdge == 2 ? MF_CHECKED : 0), IDM_NOTE_DOCK_RIGHT, L"Dock to Right Edge");
        if (st->note->dockedEdge != 0) {
            AppendMenuW(dockMenu, MF_SEPARATOR, 0, nullptr);
            AppendMenuW(dockMenu, MF_STRING, IDM_NOTE_UNDOCK, L"Undock Note");
        }
        AppendMenuW(menu, MF_POPUP, (UINT_PTR)dockMenu, L"Edge Peek Dock");

        // Style & Paper Submenu
        HMENU styleMenu = CreatePopupMenu();
        HMENU paperMenu = CreatePopupMenu();
        for (int i = 0; i < 7; ++i) AppendMenuW(paperMenu, MF_STRING | (st->note->bgColor == kPaperPresets[i].rgb ? MF_CHECKED : 0), IDM_PAPER_BASE + i, kPaperPresets[i].name);
        AppendMenuW(styleMenu, MF_POPUP, (UINT_PTR)paperMenu, L"Paper Color");

        HMENU inkMenu = CreatePopupMenu();
        for (int i = 0; i < 7; ++i) AppendMenuW(inkMenu, MF_STRING | (st->note->fgColor == kInkPresets[i].rgb ? MF_CHECKED : 0), IDM_INK_BASE + i, kInkPresets[i].name);
        AppendMenuW(styleMenu, MF_POPUP, (UINT_PTR)inkMenu, L"Text Color");

        HMENU fontMenu = CreatePopupMenu();
        for (int i = 0; i < 5; ++i) AppendMenuW(fontMenu, MF_STRING | (st->note->fontName == kFontPresets[i] ? MF_CHECKED : 0), IDM_FONT_BASE + i, kFontPresets[i]);
        AppendMenuW(styleMenu, MF_POPUP, (UINT_PTR)fontMenu, L"Font");

        HMENU sizeMenu = CreatePopupMenu();
        for (int i = 0; i < 7; ++i) {
            wchar_t lbl[16]; swprintf(lbl, 16, L"%d pt", kSizePresets[i]);
            AppendMenuW(sizeMenu, MF_STRING | (st->note->fontSize == kSizePresets[i] ? MF_CHECKED : 0), IDM_SIZE_BASE + i, lbl);
        }
        AppendMenuW(styleMenu, MF_POPUP, (UINT_PTR)sizeMenu, L"Font Size");
        AppendMenuW(menu, MF_POPUP, (UINT_PTR)styleMenu, L"Style & Paper");

        AppendMenuW(menu, MF_STRING | (st->note->isPinned ? MF_CHECKED : 0), IDM_NOTE_PIN, L"Pin Above Other Apps");
        AppendMenuW(menu, MF_STRING, IDM_NOTE_COLLAPSE, st->note->isCollapsed ? L"Expand Note" : L"Collapse to Title Bar");
        AppendMenuW(menu, MF_STRING, IDM_NOTE_FREEZE, L"Freeze Note");
        AppendMenuW(menu, MF_STRING, IDM_NOTE_DUPLICATE, L"Duplicate Note");

        HMENU exportMenu = CreatePopupMenu();
        AppendMenuW(exportMenu, MF_STRING, IDM_NOTE_EXPORT_PNG, L"Export as PNG…");
        AppendMenuW(exportMenu, MF_STRING, IDM_NOTE_EXPORT_TXT, L"Export as Text…");
        AppendMenuW(menu, MF_POPUP, (UINT_PTR)exportMenu, L"Export");

        AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
        AppendMenuW(menu, MF_STRING, IDM_NOTE_HIDE, L"Send to Background");
        AppendMenuW(menu, MF_STRING, IDM_NOTE_DELETE, L"Delete Note");
    }

    SetForegroundWindow(st->hwnd);
    UINT cmd = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, screenPt.x, screenPt.y, 0, st->hwnd, nullptr);
    DestroyMenu(menu);
    if (cmd == 0) return;

    if (cmd == IDM_NOTE_INSERT_IMAGE) PromptInsertImage(st);
    else if (cmd == IDM_NOTE_REMOVE_IMAGE) {
        if (!st->note->imageFile.empty()) {
            DeleteFileW((g_imagesDir + L"\\" + st->note->imageFile).c_str());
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
        MONITORINFO mi = { sizeof(mi) }; GetMonitorInfoW(mon, &mi);
        RECT rc = {}; GetWindowRect(st->hwnd, &rc);
        int w = rc.right - rc.left, h = rc.bottom - rc.top;
        int nx = std::clamp((int)rc.left, (int)mi.rcWork.left + 24, std::max((int)mi.rcWork.left + 24, (int)mi.rcWork.right - w - 24));
        st->suppressMoveSnap = true;
        SetWindowPos(st->hwnd, nullptr, nx, rc.top, w, h, SWP_NOZORDER | SWP_NOACTIVATE);
        st->suppressMoveSnap = false;
        SaveAllNotes();
    } else if (cmd == IDM_NOTE_PIN) { st->note->isPinned = !st->note->isPinned; ApplyNoteVisuals(st); SaveAllNotes(); }
    else if (cmd == IDM_NOTE_COLLAPSE) ToggleCollapse(st);
    else if (cmd == IDM_NOTE_FREEZE) { st->note->isFrozen = !st->note->isFrozen; ApplyNoteVisuals(st); SaveAllNotes(); }
    else if (cmd == IDM_NOTE_DUPLICATE) CreateNewNote(st->note);
    else if (cmd == IDM_NOTE_EXPORT_PNG) ExportNoteAsPNG(st);
    else if (cmd == IDM_NOTE_EXPORT_TXT) ExportNoteAsTXT(st);
    else if (cmd == IDM_NOTE_HIDE) { st->note->isVisible = false; ShowWindow(st->hwnd, SW_HIDE); SaveAllNotes(); UpdateTrayTooltip(); }
    else if (cmd == IDM_NOTE_DELETE) DeleteNoteByID(st->note->id);
    else if (cmd >= IDM_PAPER_BASE && cmd < IDM_PAPER_BASE + 7) {
        int idx = (int)(cmd - IDM_PAPER_BASE);
        st->note->bgColor = kPaperPresets[idx].rgb;
        if (idx == 6 && !IsLightColor(st->note->fgColor)) st->note->fgColor = RGB(0xF5, 0xF6, 0xF8);
        else if (idx != 6 && IsLightColor(st->note->fgColor)) st->note->fgColor = RGB(0x24, 0x24, 0x24);
        ApplyNoteVisuals(st); SaveAllNotes();
    } else if (cmd >= IDM_INK_BASE && cmd < IDM_INK_BASE + 7) { st->note->fgColor = kInkPresets[cmd - IDM_INK_BASE].rgb; ApplyNoteVisuals(st); SaveAllNotes(); }
    else if (cmd >= IDM_FONT_BASE && cmd < IDM_FONT_BASE + 5) { st->note->fontName = kFontPresets[cmd - IDM_FONT_BASE]; ApplyNoteVisuals(st); SaveAllNotes(); }
    else if (cmd >= IDM_SIZE_BASE && cmd < IDM_SIZE_BASE + 7) { st->note->fontSize = kSizePresets[cmd - IDM_SIZE_BASE]; ApplyNoteVisuals(st); SaveAllNotes(); }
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
                    SetWindowTextW(hwnd, full.c_str());
                    SendMessageW(hwnd, EM_SETSEL, selStart, selStart);
                    st->note->text = full;
                    SetTimer(st->hwnd, kSaveTimerID, 400, nullptr);
                }
            }
        }
        return res;
    }
    return CallWindowProcW(st->origEditProc, hwnd, msg, wParam, lParam);
}

// MARK: - Double-Buffered Flicker-Free Note Window Proc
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

                // Double-buffered offscreen paint for zero flicker
                HDC memDC = CreateCompatibleDC(screenDC);
                HBITMAP memBmp = CreateCompatibleBitmap(screenDC, w, h);
                HGDIOBJ oldBmp = SelectObject(memDC, memBmp);

                FillRect(memDC, &rc, st->bgBrush);
                Gdiplus::Graphics g(memDC);
                g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);

                // Subtle hairline border (or pulsing golden-coral glow when timer hits 00:00)
                if (st->timerFinished) {
                    Gdiplus::Pen glowPen(
                        st->glowBright ? Gdiplus::Color(255, 249, 115, 22) : Gdiplus::Color(160, 251, 191, 36),
                        st->glowBright ? 4.0f : 2.0f
                    );
                    g.DrawRectangle(&glowPen, 1.5f, 1.5f, (float)w - 3.0f, (float)h - 3.0f);
                } else {
                    bool light = IsLightColor(st->note->bgColor);
                    Gdiplus::Pen borderPen(light ? Gdiplus::Color(45, 0, 0, 0) : Gdiplus::Color(45, 255, 255, 255), 1.0f);
                    g.DrawRectangle(&borderPen, 0.5f, 0.5f, (float)w - 1.0f, (float)h - 1.0f);
                }

                // Hairline Focus Timer progress bar along top edge
                if (st->timerRunning || st->timerFinished) {
                    double frac = st->timerFinished ? 1.0 : (st->timerTotalSec > 0 ? (double)st->timerRemSec / st->timerTotalSec : 0.0);
                    int barW = (int)(w * std::clamp(frac, 0.0, 1.0));
                    Gdiplus::SolidBrush barBrush(st->timerFinished ? Gdiplus::Color(255, 249, 115, 22) : Gdiplus::Color(255, 56, 189, 248));
                    g.FillRectangle(&barBrush, 0, 0, barW, 3);
                }

                // Minimal macOS-inspired dots (hide / collapse)
                Gdiplus::SolidBrush closeDot(Gdiplus::Color(235, 255, 95, 86));
                Gdiplus::SolidBrush minDot(Gdiplus::Color(235, 255, 189, 46));
                g.FillEllipse(&closeDot, 10, 10, 10, 10);
                g.FillEllipse(&minDot, 26, 10, 10, 10);

                // Countdown / Time's Up pill on top-right ONLY while timer is active
                if (st->timerRunning || st->timerFinished) {
                    wchar_t tbuf[32];
                    if (st->timerFinished) wcscpy(tbuf, L"Time's Up");
                    else swprintf(tbuf, 32, L"%02d:%02d", st->timerRemSec / 60, st->timerRemSec % 60);
                    SetBkMode(memDC, TRANSPARENT);
                    SetTextColor(memDC, st->timerFinished ? RGB(249, 115, 22) : EffectiveTextColor(st->note));
                    RECT trc = { w - 82, 5, w - 10, kTitleBarHeight };
                    DrawTextW(memDC, tbuf, -1, &trc, DT_RIGHT | DT_VCENTER | DT_SINGLELINE);
                }

                if (st->note->isCollapsed) {
                    SetBkMode(memDC, TRANSPARENT);
                    SetTextColor(memDC, EffectiveTextColor(st->note));
                    RECT titleRc = { 46, 5, w - (st->timerRunning || st->timerFinished ? 86 : 12), kTitleBarHeight };
                    std::wstring title = NoteTitle(st->note);
                    DrawTextW(memDC, title.c_str(), -1, &titleRc, DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS);
                } else if (st->loadedImage && st->loadedImage->GetLastStatus() == Gdiplus::Ok) {
                    int maxW = w - 20;
                    int maxH = std::clamp((h - kTitleBarHeight) / 2, 48, 220);
                    int imgW = (int)st->loadedImage->GetWidth(), imgH = (int)st->loadedImage->GetHeight();
                    double scale = std::min(1.0, std::min((double)maxW / std::max(imgW, 1), (double)maxH / std::max(imgH, 1)));
                    int drawW = (int)(imgW * scale), drawH = (int)(imgH * scale);
                    g.DrawImage(st->loadedImage.get(), (w - drawW) / 2, kTitleBarHeight + 4 + (maxH - drawH) / 2, drawW, drawH);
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
                SetTextColor(hdc, EffectiveTextColor(st->note));
                SetBkColor(hdc, st->note->bgColor);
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

            if (pt.y <= kTitleBarHeight && pt.x >= 6 && pt.x <= 42) return HTCLIENT;
            if (st->timerFinished && pt.y <= kTitleBarHeight && pt.x >= rc.right - 84) return HTCLIENT;

            if (!st->note->isFrozen && !st->note->isCollapsed) {
                const int b = 7;
                bool l = pt.x < b, r = pt.x >= rc.right - b, t = pt.y < b, bm = pt.y >= rc.bottom - b;
                if (t && l) return HTTOPLEFT; if (t && r) return HTTOPRIGHT;
                if (bm && l) return HTBOTTOMLEFT; if (bm && r) return HTBOTTOMRIGHT;
                if (l) return HTLEFT; if (r) return HTRIGHT; if (t) return HTTOP; if (bm) return HTBOTTOM;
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
                if (st->timerFinished && pt.y <= kTitleBarHeight && pt.x >= rc.right - 84) {
                    StopFocusTimer(st);
                    return 0;
                }
                if (pt.y <= kTitleBarHeight && pt.x >= 8 && pt.x <= 22) {
                    st->note->isVisible = false; ShowWindow(hwnd, SW_HIDE); SaveAllNotes(); UpdateTrayTooltip();
                    return 0;
                }
                if (pt.y <= kTitleBarHeight && pt.x >= 24 && pt.x <= 38) {
                    ToggleCollapse(st);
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
            if (st && st->note && LOWORD(wParam) == kEditControlID && HIWORD(wParam) == EN_CHANGE) {
                int len = GetWindowTextLengthW(st->editHwnd);
                std::wstring buf(len + 1, L'\0');
                GetWindowTextW(st->editHwnd, buf.data(), len + 1);
                buf.resize(len);
                st->note->text = buf;
                SetTimer(hwnd, kSaveTimerID, 400, nullptr);
            }
            break;
        }

        case WM_TIMER: {
            if (!st) break;
            if (wParam == kSaveTimerID) {
                KillTimer(hwnd, kSaveTimerID);
                SaveAllNotes();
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
                MONITORINFO mi = { sizeof(mi) }; GetMonitorInfoW(mon, &mi);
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

static HWND OpenNoteWindow(NoteItem* note, bool activate) {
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
    DWORD cornerPref = DWMWCP_ROUND;
    DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, &cornerPref, sizeof(cornerPref));
    DragAcceptFiles(hwnd, TRUE);

    st->editHwnd = CreateWindowExW(0, L"EDIT", note->text.c_str(),
                                   WS_CHILD | WS_VISIBLE | ES_MULTILINE | ES_AUTOVSCROLL | ES_WANTRETURN,
                                   10, kTitleBarHeight + 4, std::max(note->width - 20, 40), std::max(h - kTitleBarHeight - 14, 28),
                                   hwnd, (HMENU)(UINT_PTR)kEditControlID, g_hInst, nullptr);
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

static void DestroyNoteWindow(const std::wstring& id) {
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
    swprintf(g_nid.szTip, sizeof(g_nid.szTip) / sizeof(wchar_t), L"Floats 2.2 — %d open window%s", open, open == 1 ? L"" : L"s");
    Shell_NotifyIconW(NIM_MODIFY, &g_nid);
}

static void ShowTrayMenu() {
    HMENU menu = CreatePopupMenu();
    wchar_t header[64];
    swprintf(header, 64, L"Floats 2.2 (%d open)", OpenWindowCount());
    AppendMenuW(menu, MF_STRING | MF_GRAYED, 0, header);
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING, IDM_NEW_NOTE, L"New Note (Ctrl+Shift+N)");
    AppendMenuW(menu, MF_STRING, IDM_SHOW_ALL, L"Show All Notes");
    AppendMenuW(menu, MF_STRING, IDM_HIDE_ALL, L"Hide All Notes");

    if (!g_notes.empty()) {
        HMENU winMenu = CreatePopupMenu();
        for (size_t i = 0; i < g_notes.size() && i < 40; ++i) {
            const auto& n = *g_notes[i];
            auto it = g_windows.find(n.id);
            bool open = (it != g_windows.end() && it->second && IsWindowVisible(it->second->hwnd));
            std::wstring label = (open ? L"● " : L"○ ") + NoteTitle(&n);
            AppendMenuW(winMenu, MF_STRING, IDM_TRAY_NOTE_BASE + (UINT)i, label.c_str());
        }
        AppendMenuW(menu, MF_POPUP, (UINT_PTR)winMenu, L"Windows (Active & Background)");
    }

    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING | (IsLaunchAtLoginEnabled() ? MF_CHECKED : 0), IDM_LAUNCH_LOGIN, L"Launch at Login");
    AppendMenuW(menu, MF_STRING, IDM_EXPORT_BACKUP, L"Export JSON Backup…");
    AppendMenuW(menu, MF_STRING, IDM_OPEN_FOLDER, L"Open Local Data Folder");
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING, IDM_QUIT, L"Quit Floats");

    POINT pt = {}; GetCursorPos(&pt);
    SetForegroundWindow(g_trayHwnd);
    UINT cmd = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, pt.x, pt.y, 0, g_trayHwnd, nullptr);
    DestroyMenu(menu);

    if (cmd == IDM_NEW_NOTE) CreateNewNote();
    else if (cmd == IDM_SHOW_ALL) { for (auto& n : g_notes) OpenNoteWindow(n.get(), false); SaveAllNotes(); }
    else if (cmd == IDM_HIDE_ALL) {
        for (auto& n : g_notes) {
            n->isVisible = false;
            auto it = g_windows.find(n->id);
            if (it != g_windows.end() && it->second) ShowWindow(it->second->hwnd, SW_HIDE);
        }
        SaveAllNotes(); UpdateTrayTooltip();
    } else if (cmd == IDM_LAUNCH_LOGIN) SetLaunchAtLogin(!IsLaunchAtLoginEnabled());
    else if (cmd == IDM_EXPORT_BACKUP) {
        wchar_t fileBuf[MAX_PATH] = L"Floats-Backup.json";
        OPENFILENAMEW ofn = {};
        ofn.lStructSize = sizeof(ofn); ofn.hwndOwner = g_trayHwnd;
        ofn.lpstrFilter = L"JSON Backup (*.json)\0*.json\0"; ofn.lpstrDefExt = L"json";
        ofn.lpstrFile = fileBuf; ofn.nMaxFile = MAX_PATH; ofn.lpstrTitle = L"Export JSON Backup";
        ofn.Flags = OFN_OVERWRITEPROMPT;
        if (GetSaveFileNameW(&ofn)) SaveNotesToPath(fileBuf);
    } else if (cmd == IDM_OPEN_FOLDER) ShellExecuteW(nullptr, L"open", g_dataDir.c_str(), nullptr, nullptr, SW_SHOWNORMAL);
    else if (cmd == IDM_QUIT) { SaveAllNotes(); PostQuitMessage(0); }
    else if (cmd >= IDM_TRAY_NOTE_BASE && cmd < IDM_TRAY_NOTE_BASE + g_notes.size()) {
        OpenNoteWindow(g_notes[cmd - IDM_TRAY_NOTE_BASE].get(), true); SaveAllNotes();
    }
}

static LRESULT CALLBACK TrayWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    if (msg == WM_TRAYICON && (lParam == WM_RBUTTONUP || lParam == WM_LBUTTONUP)) { ShowTrayMenu(); return 0; }
    if (msg == WM_HOTKEY && wParam == kHotKeyNewNote) { CreateNewNote(); return 0; }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

int WINAPI wWinMain(HINSTANCE hInstance, HINSTANCE, PWSTR, int) {
    g_hInst = hInstance;
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

    Gdiplus::GdiplusStartupInput gdiInput;
    Gdiplus::GdiplusStartup(&g_gdiplusToken, &gdiInput, nullptr);
    InitStoragePaths();
    g_appIcon = CreateFloatsIcon();

    WNDCLASSEXW noteWc = {};
    noteWc.cbSize = sizeof(noteWc); noteWc.lpfnWndProc = NoteWndProc;
    noteWc.hInstance = hInstance; noteWc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    noteWc.lpszClassName = kNoteClass; noteWc.hIcon = g_appIcon;
    RegisterClassExW(&noteWc);

    WNDCLASSEXW trayWc = {};
    trayWc.cbSize = sizeof(trayWc); trayWc.lpfnWndProc = TrayWndProc;
    trayWc.hInstance = hInstance; trayWc.lpszClassName = kTrayClass;
    RegisterClassExW(&trayWc);

    g_trayHwnd = CreateWindowExW(0, kTrayClass, kAppName, 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr, hInstance, nullptr);
    g_nid.cbSize = sizeof(g_nid); g_nid.hWnd = g_trayHwnd; g_nid.uID = 1;
    g_nid.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP; g_nid.uCallbackMessage = WM_TRAYICON;
    g_nid.hIcon = g_appIcon; wcscpy(g_nid.szTip, L"Floats 2.2");
    Shell_NotifyIconW(NIM_ADD, &g_nid);
    RegisterHotKey(g_trayHwnd, kHotKeyNewNote, MOD_CONTROL | MOD_SHIFT, 'N');

    LoadAllNotes();
    if (g_notes.empty()) CreateNewNote();
    else for (auto& n : g_notes) if (n->isVisible) OpenNoteWindow(n.get(), false);
    UpdateTrayTooltip();

    MSG msg = {};
    while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }

    UnregisterHotKey(g_trayHwnd, kHotKeyNewNote);
    Shell_NotifyIconW(NIM_DELETE, &g_nid);
    SaveAllNotes();
    g_windows.clear();
    if (g_appIcon) DestroyIcon(g_appIcon);
    Gdiplus::GdiplusShutdown(g_gdiplusToken);
    CoUninitialize();
    return 0;
}

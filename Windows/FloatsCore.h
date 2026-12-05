// FloatsCore.h — Shared, testable C++17 core logic for Floats 2.3 for Windows
// Zero Win32 GUI dependencies so every data model, JSON serializer/parser,
// contrast guard, inline formatting scanner, checklist handler, search/filter,
// and edge-dock calculation can be stress-tested natively in CI.

#pragma once

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <ctime>
#include <sstream>
#include <string>
#include <vector>

namespace floats {

struct RgbColor {
    uint8_t r = 0x1C;
    uint8_t g = 0x20;
    uint8_t b = 0x29;

    bool operator==(const RgbColor& o) const { return r == o.r && g == o.g && b == o.b; }
    bool operator!=(const RgbColor& o) const { return !(*this == o); }
};

struct ColorPresetSpec {
    const char* name;
    RgbColor rgb;
};

inline constexpr ColorPresetSpec kPaperPresets[7] = {
    { "Dark Glass", { 0x1C, 0x20, 0x29 } },
    { "Yellow",     { 0xFF, 0xF4, 0xD6 } },
    { "White",      { 0xF7, 0xF8, 0xFA } },
    { "Blue",       { 0xEA, 0xF3, 0xFF } },
    { "Green",      { 0xEA, 0xF5, 0xEC } },
    { "Pink",       { 0xFC, 0xEA, 0xF1 } },
    { "Lavender",   { 0xF1, 0xEC, 0xFA } }
};

inline constexpr ColorPresetSpec kInkPresets[7] = {
    { "White",    { 0xF5, 0xF6, 0xF8 } },
    { "Charcoal", { 0x24, 0x24, 0x24 } },
    { "Blue",     { 0x38, 0x98, 0xFF } },
    { "Coral",    { 0xF4, 0x5B, 0x5B } },
    { "Emerald",  { 0x34, 0xC7, 0x59 } },
    { "Violet",   { 0xA8, 0x7F, 0xFA } },
    { "Amber",    { 0xF5, 0x9E, 0x0B } }
};

inline constexpr const char* kFontPresets[6] = {
    "Segoe UI", "Calibri", "Georgia", "Consolas", "Trebuchet MS", "Comic Sans MS"
};

inline constexpr int kSizePresets[7] = { 12, 14, 16, 18, 20, 24, 28 };

inline bool IsLightRgb(RgbColor c) {
    return (0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b) > 140.0;
}

inline RgbColor EffectiveTextRgb(RgbColor bg, RgbColor fg) {
    bool bgLight = IsLightRgb(bg);
    bool fgLight = IsLightRgb(fg);
    if (!bgLight && !fgLight) return { 0xF5, 0xF6, 0xF8 };
    if (bgLight && fgLight) return { 0x24, 0x24, 0x24 };
    return fg;
}

inline std::string RgbToHex(RgbColor c) {
    char buf[16] = {};
    std::snprintf(buf, sizeof(buf), "#%02X%02X%02X", (int)c.r, (int)c.g, (int)c.b);
    return buf;
}

inline RgbColor HexToRgb(const std::string& hex, RgbColor fallback) {
    if (hex.size() < 6) return fallback;
    const char* p = (hex[0] == '#') ? hex.c_str() + 1 : hex.c_str();
    unsigned int val = 0;
    if (std::sscanf(p, "%x", &val) != 1) return fallback;
    return {
        static_cast<uint8_t>((val >> 16) & 0xFF),
        static_cast<uint8_t>((val >> 8) & 0xFF),
        static_cast<uint8_t>(val & 0xFF)
    };
}

struct AppSettings {
    int cornerRadius = 18;           // 0..28
    bool frostedGlass = true;        // translucent glass enabled by default
    int opacityPercent = 86;         // 40..100 (default 86% translucent glass)
    RgbColor defaultPaper = { 0x1C, 0x20, 0x29 }; // Dark Glass default
    RgbColor defaultInk   = { 0xF5, 0xF6, 0xF8 }; // Crisp White default
    std::string defaultFont = "Segoe UI";
    int defaultFontSize = 15;        // 10..32
    bool pinNewNotes = true;
    bool globalShortcuts = true;

    void clamp() {
        cornerRadius = std::clamp(cornerRadius, 0, 28);
        opacityPercent = std::clamp(opacityPercent, 40, 100);
        defaultFontSize = std::clamp(defaultFontSize, 10, 32);
        if (defaultFont.empty()) defaultFont = "Segoe UI";
    }

    uint8_t opacityByte() const {
        int pct = std::clamp(opacityPercent, 40, 100);
        return static_cast<uint8_t>(std::round((pct / 100.0) * 255.0));
    }
};

struct NoteRecord {
    std::string id;
    std::string text;
    std::string fontName = "Segoe UI";
    int fontSize = 15;
    RgbColor bgColor = { 0x1C, 0x20, 0x29 };
    RgbColor fgColor = { 0xF5, 0xF6, 0xF8 };
    std::string imageFile;
    bool isPinned = true;
    bool isFrozen = false;
    bool isCollapsed = false;
    bool isVisible = true;
    int dockedEdge = 0; // 0 = none, 1 = left, 2 = right
    int x = 120;
    int y = 120;
    int width = 340;
    int height = 300;
    int64_t updatedAt = 0;
    int64_t deletedAt = 0; // 0 = active, >0 = unix timestamp when moved to Trash
};

inline std::string JsonEscape(const std::string& s) {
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
                    std::snprintf(buf, sizeof(buf), "\\u%04x", c);
                    out += buf;
                } else {
                    out.push_back(static_cast<char>(c));
                }
        }
    }
    return out;
}

inline std::string ExtractJsonString(const std::string& obj, const std::string& key, const std::string& def = "") {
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
        } else if (c == '"') {
            break;
        } else {
            out.push_back(c);
        }
    }
    return out;
}

inline int64_t ExtractJsonInt64(const std::string& obj, const std::string& key, int64_t def) {
    std::string pat = "\"" + key + "\":";
    size_t pos = obj.find(pat);
    if (pos == std::string::npos) return def;
    return std::strtoll(obj.c_str() + pos + pat.size(), nullptr, 10);
}

inline int ExtractJsonInt(const std::string& obj, const std::string& key, int def) {
    return static_cast<int>(ExtractJsonInt64(obj, key, def));
}

inline bool ExtractJsonBool(const std::string& obj, const std::string& key, bool def) {
    std::string pat = "\"" + key + "\":";
    size_t pos = obj.find(pat);
    if (pos == std::string::npos) return def;
    pos += pat.size();
    if (obj.compare(pos, 4, "true") == 0) return true;
    if (obj.compare(pos, 5, "false") == 0) return false;
    return def;
}

inline std::string SerializeSettingsJson(const AppSettings& s) {
    std::ostringstream os;
    os << "{\n"
       << "  \"cornerRadius\":" << s.cornerRadius << ",\n"
       << "  \"frostedGlass\":" << (s.frostedGlass ? "true" : "false") << ",\n"
       << "  \"opacityPercent\":" << s.opacityPercent << ",\n"
       << "  \"defaultPaper\":\"" << RgbToHex(s.defaultPaper) << "\",\n"
       << "  \"defaultInk\":\"" << RgbToHex(s.defaultInk) << "\",\n"
       << "  \"defaultFont\":\"" << JsonEscape(s.defaultFont) << "\",\n"
       << "  \"defaultFontSize\":" << s.defaultFontSize << ",\n"
       << "  \"pinNewNotes\":" << (s.pinNewNotes ? "true" : "false") << ",\n"
       << "  \"globalShortcuts\":" << (s.globalShortcuts ? "true" : "false") << "\n"
       << "}\n";
    return os.str();
}

inline AppSettings ParseSettingsJson(const std::string& json) {
    AppSettings s;
    if (json.empty()) return s;
    s.cornerRadius = ExtractJsonInt(json, "cornerRadius", s.cornerRadius);
    s.frostedGlass = ExtractJsonBool(json, "frostedGlass", s.frostedGlass);
    s.opacityPercent = ExtractJsonInt(json, "opacityPercent", s.opacityPercent);
    s.defaultPaper = HexToRgb(ExtractJsonString(json, "defaultPaper", "#1C2029"), s.defaultPaper);
    s.defaultInk = HexToRgb(ExtractJsonString(json, "defaultInk", "#F5F6F8"), s.defaultInk);
    s.defaultFont = ExtractJsonString(json, "defaultFont", s.defaultFont);
    s.defaultFontSize = ExtractJsonInt(json, "defaultFontSize", s.defaultFontSize);
    s.pinNewNotes = ExtractJsonBool(json, "pinNewNotes", s.pinNewNotes);
    s.globalShortcuts = ExtractJsonBool(json, "globalShortcuts", s.globalShortcuts);
    s.clamp();
    return s;
}

inline std::string SerializeNotesJson(const std::vector<NoteRecord>& notes) {
    std::ostringstream os;
    os << "[\n";
    for (size_t i = 0; i < notes.size(); ++i) {
        const auto& n = notes[i];
        os << "  {"
           << "\"id\":\"" << JsonEscape(n.id) << "\","
           << "\"text\":\"" << JsonEscape(n.text) << "\","
           << "\"fontName\":\"" << JsonEscape(n.fontName) << "\","
           << "\"fontSize\":" << n.fontSize << ","
           << "\"bgColor\":\"" << RgbToHex(n.bgColor) << "\","
           << "\"fgColor\":\"" << RgbToHex(n.fgColor) << "\","
           << "\"imageFile\":\"" << JsonEscape(n.imageFile) << "\","
           << "\"isPinned\":" << (n.isPinned ? "true" : "false") << ","
           << "\"isFrozen\":" << (n.isFrozen ? "true" : "false") << ","
           << "\"isCollapsed\":" << (n.isCollapsed ? "true" : "false") << ","
           << "\"isVisible\":" << (n.isVisible ? "true" : "false") << ","
           << "\"dockedEdge\":" << n.dockedEdge << ","
           << "\"x\":" << n.x << ",\"y\":" << n.y << ",\"width\":" << n.width << ",\"height\":" << n.height << ","
           << "\"updatedAt\":" << n.updatedAt << ",\"deletedAt\":" << n.deletedAt
           << "}" << (i + 1 < notes.size() ? "," : "") << "\n";
    }
    os << "]\n";
    return os.str();
}

inline std::vector<NoteRecord> ParseNotesJson(const std::string& content) {
    std::vector<NoteRecord> out;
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

        // Skip outer backup wrapper object if present
        if (obj.find("\"notes\":[") != std::string::npos && obj.find("\"id\":") == std::string::npos) {
            pos = start + 1;
            continue;
        }

        NoteRecord item;
        item.id = ExtractJsonString(obj, "id");
        item.text = ExtractJsonString(obj, "text");
        std::string fn = ExtractJsonString(obj, "fontName", "Segoe UI");
        item.fontName = fn.empty() ? "Segoe UI" : fn;
        item.fontSize = std::clamp(ExtractJsonInt(obj, "fontSize", 15), 10, 32);
        std::string bgHex = ExtractJsonString(obj, "bgColor", "");
        if (bgHex.empty()) bgHex = ExtractJsonString(obj, "backgroundHex", "#1C2029");
        item.bgColor = HexToRgb(bgHex, { 0x1C, 0x20, 0x29 });
        std::string fgHex = ExtractJsonString(obj, "fgColor", "");
        if (fgHex.empty()) fgHex = ExtractJsonString(obj, "colorHex", "#F5F6F8");
        item.fgColor = HexToRgb(fgHex, { 0xF5, 0xF6, 0xF8 });
        item.imageFile = ExtractJsonString(obj, "imageFile");
        item.isPinned = ExtractJsonBool(obj, "isPinned", true);
        item.isFrozen = ExtractJsonBool(obj, "isFrozen", false);
        item.isCollapsed = ExtractJsonBool(obj, "isCollapsed", false);
        item.isVisible = ExtractJsonBool(obj, "isVisible", true);
        item.dockedEdge = std::clamp(ExtractJsonInt(obj, "dockedEdge", 0), 0, 2);
        item.x = ExtractJsonInt(obj, "x", 120);
        item.y = ExtractJsonInt(obj, "y", 120);
        item.width = std::clamp(ExtractJsonInt(obj, "width", 340), 150, 1400);
        item.height = std::clamp(ExtractJsonInt(obj, "height", 300), 84, 1200);
        item.updatedAt = ExtractJsonInt64(obj, "updatedAt", 0);
        item.deletedAt = ExtractJsonInt64(obj, "deletedAt", 0);
        out.push_back(std::move(item));
    }
    return out;
}

// Case-insensitive ASCII substring search for Notes Manager
inline bool ContainsCaseInsensitive(const std::string& haystack, const std::string& needle) {
    if (needle.empty()) return true;
    auto toLower = [](unsigned char c) { return static_cast<char>(std::tolower(c)); };
    std::string h(haystack.size(), '\0'), n(needle.size(), '\0');
    std::transform(haystack.begin(), haystack.end(), h.begin(), toLower);
    std::transform(needle.begin(), needle.end(), n.begin(), toLower);
    return h.find(n) != std::string::npos;
}

// Compute docked X coordinate for left (1) or right (2) edge peek
inline int ComputeDockedX(int edge, bool expanded, int workLeft, int workRight, int winWidth, int peekWidth = 24) {
    if (edge == 1) return expanded ? (workLeft + 8) : (workLeft - winWidth + peekWidth);
    if (edge == 2) return expanded ? (workRight - winWidth - 8) : (workRight - peekWidth);
    return workLeft + 40;
}

// Smart Inline Formatting span descriptor (UTF-16 code unit offsets for RichEdit)
enum class InlineSpanKind { Heading1, Heading2, InlineCode, BulletAccent, CheckedStrike };

struct InlineFormatSpan {
    size_t start = 0;
    size_t length = 0;
    InlineSpanKind kind = InlineSpanKind::Heading1;
};

inline std::vector<InlineFormatSpan> ScanInlineFormatting(const std::wstring& text) {
    std::vector<InlineFormatSpan> spans;
    size_t n = text.size();
    size_t pos = 0;

    while (pos < n) {
        size_t lineEnd = pos;
        while (lineEnd < n && text[lineEnd] != L'\n' && text[lineEnd] != L'\r') ++lineEnd;
        size_t lineLen = lineEnd - pos;

        // Leading whitespace
        size_t lead = 0;
        while (lead < lineLen && (text[pos + lead] == L' ' || text[pos + lead] == L'\t')) ++lead;
        size_t rem = lineLen - lead;

        if (rem >= 2 && text[pos + lead] == L'#' && text[pos + lead + 1] == L' ') {
            spans.push_back({ pos, lineLen, InlineSpanKind::Heading1 });
        } else if (rem >= 3 && text[pos + lead] == L'#' && text[pos + lead + 1] == L'#' && text[pos + lead + 2] == L' ') {
            spans.push_back({ pos, lineLen, InlineSpanKind::Heading2 });
        } else if (rem >= 2 && text[pos + lead] == L'☑' && text[pos + lead + 1] == L' ') {
            spans.push_back({ pos, lineLen, InlineSpanKind::CheckedStrike });
        } else if (rem >= 2 && (text[pos + lead] == L'-' || text[pos + lead] == L'•') && text[pos + lead + 1] == L' ') {
            spans.push_back({ pos + lead, 2, InlineSpanKind::BulletAccent });
        }

        // Inline `code` spans within line
        size_t i = pos;
        while (i < lineEnd) {
            if (text[i] == L'`') {
                size_t close = text.find(L'`', i + 1);
                if (close != std::wstring::npos && close < lineEnd && close > i + 1) {
                    spans.push_back({ i, close - i + 1, InlineSpanKind::InlineCode });
                    i = close + 1;
                    continue;
                }
            }
            ++i;
        }

        // Advance past \r\n or \n or \r
        pos = lineEnd;
        if (pos < n && text[pos] == L'\r') ++pos;
        if (pos < n && text[pos] == L'\n') ++pos;
    }
    return spans;
}

// Prune trashed notes older than 30 days
inline size_t PruneExpiredTrash(std::vector<NoteRecord>& trash, int64_t nowUnixSec) {
    constexpr int64_t kThirtyDaysSec = 30LL * 24 * 60 * 60;
    size_t before = trash.size();
    trash.erase(std::remove_if(trash.begin(), trash.end(), [&](const NoteRecord& n) {
        return n.deletedAt > 0 && (nowUnixSec - n.deletedAt) > kThirtyDaysSec;
    }), trash.end());
    return before - trash.size();
}

} // namespace floats

// WindowsCoreTests.cpp — Comprehensive C++17 automated tests for Floats 2.3 Windows core
#include "../Windows/FloatsCore.h"

#include <cassert>
#include <iostream>
#include <string>
#include <vector>

using namespace floats;

static int g_passed = 0;

static void check(bool cond, const char* msg) {
    if (!cond) {
        std::cerr << "FAIL: " << msg << "\n";
        std::exit(1);
    }
    ++g_passed;
}

int main() {
    // 1. Default Translucent Glass Settings
    {
        AppSettings def;
        check(def.frostedGlass == true, "frosted glass is enabled by default");
        check(def.opacityPercent == 86, "default opacity is 86% translucent");
        check(def.opacityByte() == 219, "86% maps to alpha 219");
        check(def.cornerRadius == 18, "default corner radius is 18px");
        check(def.defaultPaper == kPaperPresets[0].rgb, "default paper is Dark Glass");
        check(def.defaultInk == kInkPresets[0].rgb, "default ink is crisp White");
        check(def.pinNewNotes == true, "new notes pinned by default");
        check(def.globalShortcuts == true, "global shortcuts enabled by default");
    }

    // 2. Settings JSON Round-Trip & Clamping
    {
        AppSettings s;
        s.cornerRadius = 999;
        s.opacityPercent = 5;
        s.defaultFontSize = 100;
        s.frostedGlass = false;
        s.defaultPaper = kPaperPresets[3].rgb;
        s.defaultInk = kInkPresets[1].rgb;
        s.defaultFont = "Consolas";
        s.pinNewNotes = false;
        s.globalShortcuts = false;
        s.clamp();
        check(s.cornerRadius == 28, "cornerRadius clamped to 28");
        check(s.opacityPercent == 40, "opacityPercent clamped to 40");
        check(s.defaultFontSize == 32, "defaultFontSize clamped to 32");

        std::string json = SerializeSettingsJson(s);
        AppSettings back = ParseSettingsJson(json);
        check(back.cornerRadius == 28, "parsed cornerRadius matches");
        check(back.opacityPercent == 40, "parsed opacityPercent matches");
        check(back.frostedGlass == false, "parsed frostedGlass matches");
        check(back.defaultPaper == kPaperPresets[3].rgb, "parsed defaultPaper matches");
        check(back.defaultInk == kInkPresets[1].rgb, "parsed defaultInk matches");
        check(back.defaultFont == "Consolas", "parsed defaultFont matches");
        check(back.defaultFontSize == 32, "parsed defaultFontSize matches");
        check(back.pinNewNotes == false, "parsed pinNewNotes matches");
        check(back.globalShortcuts == false, "parsed globalShortcuts matches");
    }

    // 3. Contrast Guard across all 7x7 paper/ink combinations
    {
        for (int p = 0; p < 7; ++p) {
            for (int k = 0; k < 7; ++k) {
                RgbColor eff = EffectiveTextRgb(kPaperPresets[p].rgb, kInkPresets[k].rgb);
                bool bgLight = IsLightRgb(kPaperPresets[p].rgb);
                bool fgLight = IsLightRgb(eff);
                check(bgLight != fgLight, "effective text always contrasts with paper");
            }
        }
    }

    // 4. Notes JSON Round-Trip (100 stress iterations + special chars + macOS backup schema)
    {
        std::vector<NoteRecord> batch;
        for (int i = 0; i < 100; ++i) {
            NoteRecord n;
            n.id = "NOTE-" + std::to_string(i);
            n.text = "# Title " + std::to_string(i) + "\n- item \"quoted\" \\ path\n`code` #work";
            n.fontName = kFontPresets[i % 6];
            n.fontSize = 12 + (i % 16);
            n.bgColor = kPaperPresets[i % 7].rgb;
            n.fgColor = kInkPresets[i % 7].rgb;
            n.isPinned = (i % 2 == 0);
            n.isFrozen = (i % 5 == 0);
            n.isCollapsed = (i % 7 == 0);
            n.dockedEdge = i % 3;
            n.x = 50 + i * 3;
            n.y = 80 + i * 2;
            n.width = 150 + i;
            n.height = 84 + i;
            n.updatedAt = 1700000000LL + i;
            batch.push_back(n);
        }
        std::string json = SerializeNotesJson(batch);
        auto parsed = ParseNotesJson(json);
        check(parsed.size() == 100, "100 notes serialized and parsed");
        for (int i = 0; i < 100; ++i) {
            check(parsed[i].id == batch[i].id, "id round-trip");
            check(parsed[i].text == batch[i].text, "text with quotes/newlines/slashes round-trip");
            check(parsed[i].bgColor == batch[i].bgColor, "bgColor round-trip");
            check(parsed[i].fgColor == batch[i].fgColor, "fgColor round-trip");
            check(parsed[i].isPinned == batch[i].isPinned, "isPinned round-trip");
            check(parsed[i].isFrozen == batch[i].isFrozen, "isFrozen round-trip");
            check(parsed[i].dockedEdge == batch[i].dockedEdge, "dockedEdge round-trip");
        }

        // macOS backup compatibility (backgroundHex + colorHex + outer archive wrapper)
        std::string macBackup = "{\"schemaVersion\":2,\"notes\":[{\"id\":\"MAC-1\",\"text\":\"Hello from Mac\",\"backgroundHex\":\"#1C2029\",\"colorHex\":\"#F5F6F8\"}]}";
        auto macParsed = ParseNotesJson(macBackup);
        check(macParsed.size() == 1 && macParsed[0].id == "MAC-1", "imports macOS FloatsBackupArchive JSON");
        check(macParsed[0].text == "Hello from Mac", "macOS backup text preserved");
    }

    // 5. Smart Inline Formatting Scanner
    {
        std::wstring sample = L"# Main Heading\r\n## Sub Heading\r\n- Bullet with `inline_code`\r\n☑ Completed task\r\nPlain `unclosed";
        auto spans = ScanInlineFormatting(sample);
        bool hasH1 = false, hasH2 = false, hasBullet = false, hasCode = false, hasChecked = false;
        for (const auto& sp : spans) {
            if (sp.kind == InlineSpanKind::Heading1) hasH1 = true;
            if (sp.kind == InlineSpanKind::Heading2) hasH2 = true;
            if (sp.kind == InlineSpanKind::BulletAccent) hasBullet = true;
            if (sp.kind == InlineSpanKind::InlineCode) hasCode = true;
            if (sp.kind == InlineSpanKind::CheckedStrike) hasChecked = true;
        }
        check(hasH1, "detects # Heading1");
        check(hasH2, "detects ## Heading2");
        check(hasBullet, "detects - bullet");
        check(hasCode, "detects `inline_code`");
        check(hasChecked, "detects ☑ checked strikethrough");
        check(spans.size() == 5, "ignores unclosed backtick");
    }

    // 6. Edge-Docking Peek Geometry
    {
        check(ComputeDockedX(1, false, 0, 1920, 340, 24) == -316, "left edge tucked leaves 24px peek");
        check(ComputeDockedX(1, true, 0, 1920, 340, 24) == 8, "left edge expanded sits at +8px");
        check(ComputeDockedX(2, false, 0, 1920, 340, 24) == 1896, "right edge tucked leaves 24px peek");
        check(ComputeDockedX(2, true, 0, 1920, 340, 24) == 1572, "right edge expanded sits at -8px");
    }

    // 7. 30-Day Trash Auto-Pruning & Case-Insensitive Search
    {
        int64_t now = 1765000000LL;
        std::vector<NoteRecord> trash;
        NoteRecord recent; recent.id = "R"; recent.deletedAt = now - 10LL * 86400; trash.push_back(recent);
        NoteRecord expired; expired.id = "E"; expired.deletedAt = now - 35LL * 86400; trash.push_back(expired);
        size_t pruned = PruneExpiredTrash(trash, now);
        check(pruned == 1 && trash.size() == 1 && trash[0].id == "R", "prunes >30d trash and keeps recent trash");
        check(ContainsCaseInsensitive("Meeting #ProjectAlpha", "#projectalpha"), "case-insensitive tag search matches");
        check(!ContainsCaseInsensitive("Meeting #ProjectAlpha", "#beta"), "non-matching search rejected");
    }

    std::cout << "PASS: WindowsCoreTests (" << g_passed << " assertions)\n";
    return 0;
}

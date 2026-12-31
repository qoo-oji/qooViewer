---
paths:
  - "qooViewer/Views/**"
---

**Text, tooltips, highlights**
- `.toolTip(_:)`, never `.help`; pass text as `String.LocalizationValue`. A truncatable name shows its full text on hover (AppKit lists: `allowsExpansionToolTips`).
- A `Menu`'s `label:` holds exactly one `Text`. Menu images need `.labelStyle(.titleAndIcon)` or `NSMenu.add` in `MenuNode.swift`.
- Selection and current-item colour comes from `SelectionEmphasis`, never `Color.accentColor`; drop targets and state colours stay accent.
- New Home control rows and left panes get `.dimsInInactiveWindow()`; content does not.

**On the five frosted surfaces (`PanelSurface`)**, decide the outline in the same change:

| Element | Use |
|---|---|
| bare text / icons | `.panelOutlinedContent()` |
| own opaque background (check it is opaque), image | nothing |
| faint ground without text | `.panelOutlinedFrame(in:)` |
| native control that smears | `.panelControlWell()` |
| accent-tinted state | `.panelOutlinedAccent(in:)` |

Menus, sheets, alerts and popovers need nothing. Check with the panel filled 100%: light + black, dark + white.

Why, history, measurements: `.claude/notes/ui-and-privacy-conventions.md` — search it by name only when changing one of these rules or when one seems wrong.

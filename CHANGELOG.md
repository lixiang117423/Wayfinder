# Changelog

All notable changes to **Wayfinder** are documented in this file.

## [Unreleased]

### Added
- Tab-bar absolute path readout (`TabBarPathDisplayView` + `SystemIntegrationService.abbreviatePathFromEnd`): displays the active tab's full POSIX absolute path in the open space of the tab strip, automatically showing as many complete trailing directory levels (`…/parent/current`) as fit when narrow, with hover tooltip and single-click copy.
- Modern Chrome-inspired top chrome + native translucent glass sidebar (`LiquidGlassStyles.swift` + `AppAppearanceStyle.liquidGlass` default): compact unified toolbar, Chrome-style connected active tabs seamlessly merged into a crisp Omnibox address bar & matching search pill, circular hover nav buttons, native `behindWindow` translucent sidebar/inspector, floating Liquid Glass toasts/drop pills, and `.scrollEdgeEffectStyle(.soft)` edge fading, with Reduce Transparency fallback and live switcher in Settings (`Cmd+,`).
- Mutually exclusive one-click recursive Tree Expand/Collapse toggle (`FileSystemService.collectTreeExpansion` BFS engine with symlink-cycle protection & safety caps): shows only `一键展开` when collapsed and only `一键收起` once expanded (single-line pill, never wraps), accessible from top toolbar (`Cmd+Opt+E`), each pane's list header, View menu, and blank-area context menu.
- Raycast-style search engine (`SearchEngine` + `FuzzySearchScorer`): multi-token & fuzzy subsequence matching, recency + relevance ranking, Whole-Mac Spotlight search (`Cmd+Opt+F`), `fd`-accelerated subfolder search with native fallback, and "Jump to Containing Folder" for search hits.
- One-click Raycast File Search handoff (`Cmd+Shift+F` and search bar button via official `raycast://extensions/raycast/file-search/search-files` deeplink when Raycast is installed).

### Changed
- Hidden Recent Folders, Locations, Tags, and Folder Tree sidebar sections by default (showing only Quick Access), with toggles available in Settings (`Cmd+,`).
- Removed redundant trailing color dot on colored Quick Access sidebar rows while keeping colored folder icons and selection tints.

## [0.1.0] - 2026-12-19

### Added
- Native macOS file manager (SwiftUI + AppKit, macOS 14+, Apple Silicon) packaged as `.app` and `.dmg`.
- Dual-pane + multi-tab workspace with closed-tab recovery (`Cmd+Shift+T`), session persistence, per-folder view memory, and cross-pane multi-file drag-and-drop.
- Expandable/collapsible tree list view in both main panes (`▸`/`▾`, `←`/`→` keyboard navigation, indent guides, Collapse All).
- Intuitive macOS + Explorer hybrid interactions: `Space` native Quick Look (`QLPreviewPanel` with full responder chain), `Return`/`F2` rename (stem pre-selected), double-click empty space to go up, type-ahead filename jump, real Cut/Copy/Paste (`Cmd+X`/`C`/`V`), and global Undo/Redo (`Cmd+Z`/`Cmd+Shift+Z`).
- Stable `dev + inode` `FileID`, incremental directory diff, 5-way collapsible grouping, APFS `copyfile` clone copy, safe cross-volume move, side-by-side conflict resolution dialog, and regex/numbering batch rename.
- Enhanced breadcrumb path bar with per-level subfolder menus, breadcrumb drag-and-drop, `Tab` path auto-completion, and history dropdown.
- Customizable Quick Access sidebar with free drag-to-reorder, drag-to-pin, custom alias renaming, and Google Calendar 11-color folder palette; collapsible Recent Folders, Locations (with eject), Finder Tags, and Folder Tree.
- Three-mode search (Filter / Subfolders / Spotlight `mdfind`), quick filter chips, right preview inspector (images, PDF, code/text, permissions, Finder tags, MD5/SHA-256 checksums), top toolbar AirDrop button, built-in archive extraction on double-click, and live Chinese/English UI switching (Chinese default).

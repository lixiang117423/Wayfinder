# Changelog

All notable changes to **Wayfinder** are documented in this file.

## [Unreleased]

### Added
- Data-safety hardening & async transfer engine:
  - Upgraded cross-volume move integrity verification (`CrossVolumeVerificationMode`: Standard size + mtime + recursive directory item/byte summary, plus optional Strict streaming SHA-256 mode in Settings for NAS transfers); source is never removed if verification fails.
  - Moved batch copy/move queue off `@MainActor` with live transfer speed (`MB/s`), per-task Cancel, failed-items listing, and 1-click Retry Failed in the status bar task panel.
  - Bound internal Cut clipboard to `NSPasteboard.changeCount` (`FileClipboard.resolvePaste`) so external clipboard overwrites safely degrade/cancel Cut rather than moving stale files.
  - Added UndoStack external-modification conflict guards, startup `NSFileViewer` crash-recovery sentinel (auto-restores Finder if a previous launch failed), Settings recovery guide, active search backend indicator (`fd` vs Native fallback), tree-truncation warning badge (`已截断`), marquee-end double-click guard, iCloud placeholder badge, `Option+←/→/↑` navigation aliases, and forward-`Delete` to Trash.
  - Added real-filesystem integration test suite (`FileOperationSafetyTests.swift`) covering conflict matrix, cross-volume verification, undo guards, clipboard overwrite safety, special/Unicode/symlink/permission-denied handling, tree caps, and native search fallback.
- Right-pane Downloads lock (`AppPreferences.lockRightPaneToDownloads`, enabled by default with 1-click `已锁定下载` / unlock toggle in the right pane tab bar, Settings `Cmd+,`, and View menu): keeps the right pane pinned to `~/Downloads` across launches and sessions, automatically routing sidebar clicks, double-clicked subfolders, and path jumps to the left pane while preserving full preview, drag-out, tree expand, search, rename, and extraction inside Downloads.
- Finder-style rubber-band marquee drag-selection in both List View and Icon Grid View (`MarqueeSelectionMath` + `ItemFrameRegistry`): drag from empty space, grid gaps, or trailing/date/size/kind columns of unselected rows to multi-select smoothly in real time (supports `Cmd` toggle & `Shift` add), while preserving cross-pane drag-and-drop from icons/filenames and selected rows.
- Tab-bar absolute path readout (`TabBarPathDisplayView` + `SystemIntegrationService.abbreviatePathFromEnd`): displays the active tab's full POSIX absolute path in the open space of the tab strip, automatically showing as many complete trailing directory levels (`…/parent/current`) as fit when narrow, with hover tooltip and single-click copy.

### Performance
- Eliminated ~300 ms single-click lag by replacing paired SwiftUI double-tap gestures with instant `CACurrentMediaTime()` / `NSEvent.doubleClickInterval` tap disambiguation across rows, grid tiles, and empty space.
- Cached `TabState` derived lists (`displayedItems`, `groupedSections`, `flattenedTreeRows`, `visibleItems`, `visibleItemByID`) and pre-formatted dates/sizes so clicking or scrolling no longer re-sorts directories or allocates `DateFormatter`/`ByteCountFormatter` per row.
- Moved directory navigation and watcher refreshes (`reloadAsync`) off `@MainActor` with generation-guarded background tasks, and removed expensive list-wide animations on bulk tree expand/collapse.
- Modern Chrome-inspired top chrome + native translucent glass sidebar (`LiquidGlassStyles.swift` + `AppAppearanceStyle.liquidGlass` default): compact unified toolbar, Chrome-style connected active tabs seamlessly merged into a crisp Omnibox address bar & matching search pill, circular hover nav buttons, native `behindWindow` translucent sidebar/inspector, floating Liquid Glass toasts/drop pills, and `.scrollEdgeEffectStyle(.soft)` edge fading, with Reduce Transparency fallback and live switcher in Settings (`Cmd+,`).
- Mutually exclusive one-click recursive Tree Expand/Collapse toggle (`FileSystemService.collectTreeExpansion` BFS engine with symlink-cycle protection & safety caps): shows only `一键展开` when collapsed and only `一键收起` once expanded (single-line pill, never wraps), accessible from top toolbar (`Cmd+Opt+E`), each pane's list header, View menu, and blank-area context menu.
- Raycast-style search engine (`SearchEngine` + `FuzzySearchScorer`): multi-token & fuzzy subsequence matching, recency + relevance ranking, Whole-Mac Spotlight search (`Cmd+Opt+F`), `fd`-accelerated subfolder search with native fallback, and "Jump to Containing Folder" for search hits.
- One-click Raycast File Search handoff (`Cmd+Shift+F` and search bar button via official `raycast://extensions/raycast/file-search/search-files` deeplink when Raycast is installed).

### Changed
- Fixed `IconCache` folder icon pollution where the first rendered custom-icon folder (e.g., an Adobe Illustrator folder) overwrote the shared generic folder icon cache key; generic folders and extensions now fetch clean `UTType` system icons while custom/system folders cache independently by path.
- Moved "Move to Trash (移到废纸篓)" to the 2nd item in the file context menu (immediately after "Copy Path / 复制路径").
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

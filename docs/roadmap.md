# Featherview v1 roadmap

`docs/spec.md` says what v1 is. This file splits it into five milestones, each shippable and
testable on its own. Each milestone gets its own detailed plan in `docs/superpowers/plans/`,
written (superpowers:writing-plans) when the previous milestone is merged, so it can use the real
interfaces instead of guessed ones. Run a milestone's plan wave by wave with the `plan-wave`
workflow.

Plans of done milestones are in git history only: `git show 5dcca24:<plan path>` (milestones 1–21),
`git show ba4b62f:<plan path>` (22–25).

Milestones marked **observe first** have reference-viewer behaviour not yet recorded in
`docs/parity.md`; run the `observe-reference` skill for those items before writing the plan.

| # | Milestone | Plan | Status |
|---|---|---|---|
| 1 | Core viewer and batch | `docs/superpowers/plans/2026-10-15-featherview-v1.md` | done |
| 2 | Viewer complete | `docs/superpowers/plans/2026-10-16-milestone-2-viewer-complete.md` | done |
| 3 | Formats and Save As | `docs/superpowers/plans/2026-10-16-milestone-3-formats-save-as.md` | done |
| 4 | Batch complete | `docs/superpowers/plans/2026-10-17-milestone-4-batch-complete.md` | done |
| 5 | WebP output | `docs/superpowers/plans/2026-10-16-milestone-5-webp.md` | done |
| 6 | Languages | `docs/superpowers/plans/2026-10-18-milestone-6-languages.md` | done |
| 7 | App formats | `docs/superpowers/plans/2026-10-17-milestone-7-app-formats.md` | done |
| 8 | Finder previews | `docs/superpowers/plans/2026-10-19-milestone-8-finder-previews.md` | done |
| 9 | Animation (v2) | `docs/superpowers/plans/2026-10-22-milestone-9-animation.md` | done |
| 10 | Document icon (v2) | `docs/superpowers/plans/2026-10-22-document-icon.md` | done |
| 11 | Viewer conveniences (v2) | `docs/superpowers/plans/2026-10-22-milestone-11-viewer-conveniences.md` | done |
| 12 | Zoom modes and flip (v2) | `docs/superpowers/plans/2026-10-22-milestone-12-zoom-modes-flip.md` | done |
| 13 | Thumbnail grid (v2) | `docs/superpowers/plans/2026-10-22-milestone-13-thumbnails.md` | done |
| 14 | Slideshow (v2) | `docs/superpowers/plans/2026-10-22-milestone-14-slideshow.md` | done |
| 15 | Compare images (v2) | `docs/superpowers/plans/2026-10-22-milestone-15-compare.md` | done |
| 16 | Batch extras (v2) | `docs/superpowers/plans/2026-10-22-milestone-16-batch-extras.md` | done |
| 17 | JPEG XL writing (v2) | `docs/superpowers/plans/2026-10-22-milestone-17-jpeg-xl-writing.md` | done |
| 18 | Quick wins (v2): Refresh, random image, desktop placement, grid tooltips | `docs/superpowers/plans/2026-10-22-milestone-18-quick-wins.md` | done |
| 19 | Simplify: decisions from the app into tested Core types, catalog format, duplicates | `docs/superpowers/plans/2026-10-22-milestone-19-simplify.md` | done |
| 20 | Hardening: fuzzing, sanitizers, real files through every write path, Intel, crash reports | `docs/superpowers/plans/2026-10-23-milestone-20-hardening.md` | done |
| 21 | Grid columns that fill the window, right-click menu, drag out | `docs/superpowers/plans/2026-10-25-milestone-21-grid-columns-menu-drag.md` | done |
| — | Automatic updates through Sparkle (spec "Updates") | no plan; commits 0949b8d, a5f9bd3 | done |
| — | First open on every account (spec "Distribution"): disk image background stored in its `.DS_Store`, "Read Me First" file with the Terminal line, Homebrew cask `postflight`, website card | no plan; branch `release-0.12.1` (3a5da45, a046241, 796c52b), merged into main | done, shipped in 0.12.1: tested on this Mac as a standard user with a quarantined image (Finder copy with admin prompt, line without admin, launch without prompt) and a quarantined Homebrew install into `~/Applications`. Not needed since releases are notarized: file, `postflight` and card are gone |
| 22 | Photos library: browse albums, drops from Photos, batch from and into the library | `docs/superpowers/plans/2026-10-26-milestone-22-photos-library.md` | done: tasks 1–10. Screen check (release, this Mac's library of 3,686): one Photos prompt on first Open from Photos; sheet keys, counts, Library at the newest picture; arrows, Home, grid, info panel with place, 100 % zoom, ⌘C, Save As, F8; an iCloud-only picture shows a fitted preview, "Downloading from iCloud…", then sharpens; Delete shows Photos' prompt, Don't Allow keeps the picture. Opening the library to its first picture ~240 ms, next p50 ~14 ms, p95 ~135 ms (`featherview-bench photos`). Fixed in the check: sheet keys went to the viewer. Shipped in 0.13.0; in 0.13.1 an iCloud-only picture's preview is the largest one Photos keeps locally (768 × 1024 on this library, was 64 × 48), 3 ms more at p50 |
| 23 | Info panel: histogram, exposure card, foldable groups, place names, all metadata, keyboard focus and VoiceOver (runs before 22) | `docs/superpowers/plans/2026-10-28-milestone-23-info-panel.md` | done, shipped in 0.12.0: place names in the app's language; screen check: `Navigate` with the panel open over 200 12 MP JPEGs p50 19.9 ms, p95 21.9 ms; first place 75–79 ms after the panel opens, cold; keyboard, All Metadata keys, VoiceOver tree, German light, Arabic dark, Increase Contrast, Reduce Motion (groups fold as a cut) |
| 24 | Huge pictures: own readers for 8-bit RGB PSD/PSB and huge TIFF at the size needed, zoom by parts | `docs/superpowers/plans/2026-10-30-milestone-24-huge-pictures.md` | done: screen check on heic1502a.psb and both Hubble TIFFs: shipped in 0.13.0; first image 525 ms after launch (PSB; about 2 s from double-click on a first, uncached opening, app launch included), parts at 100 % 36–60 ms (PSB) and 119–148 ms (TIFF) while panning, app footprint at most 327 MB; 12 MP JPEG `Navigate` p50 21 ms, p95 24 ms |
| 25 | Photoshop layers: files without a stored composite drawn from their layers, every blend mode, groups, masks, fills, adjustment layers (runs before 22) | `docs/superpowers/plans/2026-10-30-milestone-25-photoshop-layers.md` | done: tasks 1–9. Oracle: 104 of 108 unique comparable files within target (96.3 %, target ≥ 95 %); over, with `shortcut:` comments: Brightness/Contrast's curve, Hue/Saturation on near greys, gradients mixed in Photoshop's working space, noise gradients' generator (none described in Adobe's spec). Fit decode of the 12 MP, 30-layer file ~292 ms (budget < 500 ms). Screen check (release): all 55 corpus files without a composite show a picture, none blank or failing; grid shows all; files with layer effects show without them; first image 399–400 ms after launch; slowest fit decode in the folder 16 ms. Finder and Quick Look: PSB through our extensions (macOS's own thumbnailer draws none; Quick Look keeps its earlier pick of extension until the next login), PSD stays macOS's (a failure isn't handed on to another extension, FB25383955) |
| — | 1.0: polish and hardening. No new features until 1.0: fixes from early users, a simplify pass per area over the milestones that never had one (Core/Formats, Core/Imaging, Core/Viewer+Batch+App, the app, bench and extensions), stability, memory and speed on more real-world files, translations checked by a second AI (Codex), corrections from native speakers welcome in Discussions; signed and notarized releases (the first year's fee is sponsored). After 1.0, features by request in Discussions | no plan file; items run one by one | in progress: simplify pass done for all five areas (each branch reviewed independently, no behaviour change; it found an exposure-time crash in All Metadata, fixed with a test). Real-world files, two passes over the maintainer's own (1,305 photos; then 4,818 PNG, WebP, GIF, ICO, AVIF, BMP, HEIC, PSD and JPEG): no crash, no leak; HDR iPhone HEICs and 8-bit HEICs without a gain map now open in about half the time or less; old-style JPEG-in-TIFF (old scanners), which ImageIO can't read, now opens through its embedded JPEG stream. Camera raws (29 samples from 16 makers, raw.pixls.us): all open that macOS reads; Fujifilm, Sony, Panasonic, Olympus/OM, Leica and Hasselblad now render through Core Image at the size needed (a Fujifilm folder: peak 4.1 → 1.6 GB, not prefetched ~950 → ~40 ms). Translations of all 29 languages checked by Codex and corrected. Pidgin (West Africa) added as the 31st language, reviewed by the maintainer. Seen on screen against 0.14.0: same pictures, the scanner TIFF opens, About lines up. JPEG XR: jxrlib 1.4.8 vendored (fixes a crash on damaged files, GHSA-q62j-h5pj-6328); the fuzz check showed four own patches unneeded, dropped. Shipped in 0.14.1. libjxl 0.13.0, jxrlib 1.5.0 and Sparkle 2.11.1 for their security fixes, shipped in 0.15.0. Signed and notarized releases, View › Enlarge Small Images to Fit: shipped in 0.16.0. Open: 1.0; heavy DNGs (phones, drones) still peak at 1.2–1.6 GB each through ImageIO (known limit, not blocking) |
| — | Editions from one code base (spec "Distribution"): the download and a sandboxed App Store edition, built and checked by `scripts/bundle.sh <config> all` | no plan; `Resources/Editions/` | the download is signed and notarized since 0.16.0; the App Store edition is built and checked on screen, and its first build (0.16.0, 13) was followed by build 14, in review since 2 January 2027 (`docs/signing.md`); the texts no longer ask for a first-open step, and the disk image holds only the app and the Applications link; open: release it by hand once approved, with the price section on the website |

## Next version (after v2)

Ideas from the maintainer's QA that no spec covers yet; each gets a plan and a spec section first.

- Live Text (idea, after 1.0; [Discussions #7](https://github.com/featherview/featherview/discussions/7)):
  text in the shown picture can be selected and copied like in Preview, with links, phone numbers,
  addresses and dates active. macOS's own VisionKit analysis, on the device; it starts only once the
  user stays on a picture (never while flipping through or prefetching), runs off the main thread on
  the screen-size decode, and stays out of the browsing, launch and memory budgets.

- Accessibility pass for the whole app (planned): the info panel has full keyboard focus and VoiceOver
  (M23); toolbar, grid, batch window, sheets and Settings follow its pattern. Goal: every feature below meets
  Apple's criteria and can be declared on the App Store page, which starts with Dark Interface and Reduced Motion.
  - VoiceOver: every common task, from opening to batch converting, by ear and keyboard alone.
  - Voice Control: every control has a name that can be spoken.
  - Differentiate Without Color: no state shown by colour only (selection, tags, histogram, difference view).
  - Sufficient Contrast: text and controls measured in light and dark, and with Increase Contrast.
  - Larger Text: 200 % text size; macOS has no system-wide setting for it, so first find out what it takes.

- More formats (milestone after 1.0; plan and spec section first): Adobe Illustrator (.ai) saved PDF-compatible
  (Illustrator's default) through the PDF path, with pages, sharp zoom and Finder previews; EPS by its embedded
  preview (the TIFF in a DOS EPS header; macOS can't convert PostScript since Sonoma); CorelDRAW (.cdr) by its
  embedded preview only (zip-based files store one, older RIFF files a preview chunk; rendering the drawing would
  need libcdr, MPL, and the format is huge); DPX and Cineon film scans. Maybe JPEG-LS through CharLS (BSD-3) if
  asked for. Not planned: DjVu (only GPL decoders), ECW and MrSID (proprietary), CAD (DWG, DXF, HPGL, CGM), FLIF.

- WMF/EMF (idea, after 1.0, only if users ask in Discussions): Windows metafiles, which macOS can't read.
  They are recorded GDI drawing calls, not pixels, so an own reader is a small GDI interpreter (lines,
  polygons, brushes, clipping, raster operations, embedded bitmaps, text in Windows fonts), WMF and EMF/EMF+
  together, drawn as vectors through Core Graphics at the needed size, with Finder previews. A partial
  drawing (missing text or fills) is worse than "Can't open …", so it ships only once real clip art draws right.

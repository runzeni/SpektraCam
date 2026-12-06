# Changelog

## 1.2

App Store update (build 13) for iPhone and iPad.

- **Camera EZ Mode & As-Shot metering**: select any saved Formula (or the bundled `rxnCaption` and `rxnBW` starter Formulae) inside the viewfinder with optional **Apply Frame** brightline film-gate guides and **Apply Darkroom**, capturing at 12 MP and developing/exporting directly to Apple Photos in the background (keeping the negative in Library by default, or saving to Photos/App only); added **As Shot** metering (default for new edits) preserving native linear DNG `baselineExposure` and camera EV bias, persistent EV bias and format / `48 MP` memory across lens switches, and subtle shutter/lens/export haptics.
- **Spectral Date & Data Back**: added `Darkroom → Date` exposing narrowband `586–630 nm` LED spectra directly onto the virtual emulsion before halation and grain, featuring calibrated `Micro 7-Seg`, `Classic 7-Seg`, `5×7 Matrix`, and `Autoboy` planar mesa/dot ROM (`rxnGlyph 1.0.0`) with classic caption presets, `135` and `120` film-rebate EXIF shooting data imprints, vertical camera hold orientation, and native zoomed Loupe rendering; refined halation multiplier range to `0×–20×`; added `1 × 1`, `4 × 5`, `11 × 14`, and `A4` Clean Print paper sizes.
- **Built-in LUTs & Unified Formula Previews**: bundled 4 read-only starter 3D LUTs (`rxnExpired`, `rxnInsta`, `rxnX-Pro`, `rxnYellow`) alongside the built-in `rxnCaption` and `rxnBW` Formulae with Favorite / Hide / Restore support; unified the Editor info panel's Formula strip with Photo view's live-rendered preview tiles; fixed slider interaction teardown so Editor and Darkroom reliably refine back to full `2160 px` preview quality.
- **Faster Library, Culling & Viewer**: rebuilt gallery on `UICollectionView` with exact-height scrolling and stepped `2 / 3 / 5`-column pinch zoom, `LibrarySchemaV4` **Starred (`★`)** filtering and batch actions, `Date Captured` vs. `Date Added` sorting, native Viewer bottom toolbar, and toolbar-anchored delete confirmations.
- **History, Scoped Resets & Export Privacy**: persistent per-photo Undo/Redo history (`PhotoHistoryStore`) with memory-adaptive step limits, scoped resets (`Reset Crop`, `Reset Editor Edits`, `Reset Darkroom Edits`, `Revert to Original`), one-tap canvas `B&W` toggle, cropped Before/After option, image-only ROI histogram (excluding borders/edges), live-rendered Formula Card photo picker, bundled `Inter` (`SIL OFL 1.1`) typography, and lossless **Hide location** GPS toggle on Export.

## 1.1

App Store update (build 12) for iPhone and iPad.

- **iOS & iPadOS 17.0+ support & adaptive precision**: lowered minimum deployment target from iOS 26.0 to iOS / iPadOS 17.0 with native fallbacks for Liquid Glass, toolbars, bipolar sliders, Metal math precision, and reverse geocoding; added **Rendering pipeline** (`Automatic`, `32-bit float`, `16-bit float`) in Info → Settings to halve working memory on lower-memory devices while preserving 32-bit internal FFT/IIR photochemical math.
- **Camera capture & speed**: added regular `HEIC` / `JPEG` capture (`12 MP` / `Max`) for non-RAW phones, iPads, and secondary lenses while keeping `Apple ProRAW` and `Bayer RAW` as defaults on RAW-capable cameras; two-phase overlapping shutter unlock, lossless JPEG-XL ProRAW writing (iOS 18+), CPU embedded-thumbnail import, and unified portrait/iPad/iPhone Duo controls with live histogram.
- **Darkroom, Film frames & Burn**: calibrated 135 (`Full frame`, `Half frame` with `KS` / `BH` perforations) and 120 (`6 × 4.5`, `6 × 6`, `6 × 7`, `6 × 9`) gates with a unified **Film frame** picker in Crop; consistent surface handling (`Clean`, `Lab scan`, `Old camera`, `Light leak`) across Film Edge and Clean Print; fast continuous full-strip roll-start **Burn** across all routes; fine dust/holder lint; and steady native-patch Darkroom loupe.
- **Editor, Formulae & Recently Deleted**: direct tap-to-enter numeric parameter input, calibrated `±10` S-curve scale, accurate active-LUT and `Original` Formula process readouts, **30-day Recently Deleted** recovery in Info, compact 375 pt toolbar fix, and high-to-low Export presets.

## 1.0

First App Store release (build 11) for iPhone and iPad.

- Adaptive iPhone, iPad and iPhone Duo workspace across Library, Viewer, Editor, Darkroom and Camera.
- Formulae: save reusable looks by part (Look, Exposure, Darkroom; crop and rotation excluded), apply to one or multiple photos with undo, and manage Formulae alongside `.cube` 3D LUTs.
- Formula sharing: export `.rnformula` files (with or without LUT files), copy `#`-fragment links, or render 1080 × 1350 QR Formula Cards; preview before importing from Files, a card image or a link.
- Accent color switch in About (Magenta, Orange, Blue, Black & White) and direct original RAW export.
- Abbreviated `F·` / `K·` profile aliases, simulation disclaimers and bundled licenses in English and Simplified Chinese.

## 0.3

Darkroom improvements.

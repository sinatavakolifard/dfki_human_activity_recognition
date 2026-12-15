# HAR App branding assets

**Concept.** A white running figure streams three coloured sensor waveforms behind it, one each for the x, y and z axes of the phone's motion sensors. Together they mean "a body in motion, captured as data". There is no text and no logo, and every stroke is thick enough to survive 29 px.

## Colors

| Use | Hex |
|---|---|
| Theme seed / main background (`lib/theme.dart`) | `#1B6AC6` |
| Background gradient (top-left → seed → bottom-right) | `#2A7BD8` → `#1B6AC6` → `#134F99` |
| Figure | `#FFFFFF` |
| Wave x (amber) | `#FFC56B` |
| Wave y (teal) | `#7FE3D2` |
| Wave z (light blue) | `#A9D2FF` |
| Splash background, light mode | `#1B6AC6` |
| Splash background, dark mode | `#0D2B52` |

For a single solid color, such as an adaptive background color resource, use `#1B6AC6`.

## Files → where they go

| File | Use |
|---|---|
| `icon_full.svg` | Source for the full-square icon. It shows the visible region of the adaptive canvas, with the background |
| `icon_1024.png` | iOS App Store / AppIcon 1024 (RGB, no alpha, square corners) and the legacy Android launcher source (e.g. `flutter_launcher_icons` `image_path`) |
| `play_store_512.png` | Google Play listing icon 512×512 (RGB, opaque) |
| `icon_foreground.svg` / `adaptive_foreground_432.png` | Adaptive icon foreground (432 px = 108 dp @4x, transparent, glyph inside the 264 px safe circle) |
| `icon_background.svg` / `adaptive_background_432.png` | Adaptive icon background (full-bleed gradient). You can use solid `#1B6AC6` instead |
| `icon_monochrome.svg` / `adaptive_monochrome_432.png` | Android 13+ themed icon (white on transparent, same geometry as the foreground) |
| `splash_android12_1152.png` | Android 12+ `windowSplashScreenAnimatedIcon` (1152×1152, transparent, content inside the central 768 px circle) |
| `splash_logo.svg` / `splash_logo_768.png` | Centred splash logo for iOS LaunchScreen and pre-Android-12 splash (transparent) |
| `preview.png` | Contact sheet: sizes 512–29 px, circle and squircle masks, themed icon, light and dark splash |

Suggested `flutter_native_splash` values: `color: "#1B6AC6"`, `color_dark: "#0D2B52"`, `image: assets/branding/splash_logo_768.png`, `android_12: image: assets/branding/splash_android12_1152.png, color: "#1B6AC6"` (dark `#0D2B52`).

The PNGs are rendered from the SVGs with `rsvg-convert`. The alpha channel is stripped (RGB) for `icon_1024.png`, `play_store_512.png` and `adaptive_background_432.png`.

# Gemini Aura 4K Overlay (OBS HUD & Full Stage Suite)

> **4K Liquid-Glass Obsidian Live Broadcast HUD & Full-Screen Stage Package for OBS Studio**

---

## Key Highlights

* **Dual-Mode Dynamic Architecture**
  * **Lightweight Mode (`lite` / `light`)**: Suspended top capsule HUD (`1960px × 88px` idle; expands smoothly to `2500px × 88px` when music is playing). Minimal, distraction-free, and ideal for full-screen gameplay without window borders.
  * **Full Stage Mode (`full`)**: Scaled 4K Game Viewport Frame (`3388px × 1906px`, strict 16:9, ~88.2% 4K scale) paired with a right-aligned broadcast bottom dock (`104px` height, `860px` idle / `640px` music-active notice marquee, `800px` unified music bay, bold `40px` typography, and `70px` studio rolling master clock). Consistent `50px` margins align the top canvas edge, right canvas edge, gap above the dock, and bottom canvas edge.

* **Unified Single-Bar Liquid Glass Styling**
  * Clean single-bar chassis with subtle theme-tinted `1.5px` glowing vertical hairline dividers separating bays (no nested translucent inner boxes).
  * Built-in Liquid Glass optical layer (`--glass-refraction`) and live adjustable bar transparency (`--overlay-opacity`, default `0.68`).
  * Pairs with [`liquid-glass.shader`](liquid-glass.shader) (`obs-shaderfilter`) for **true 60fps GPU background video refraction** with spherical-cap Snell bending, RGB chromatic dispersion, Fresnel edge glint, and automatic live OBS transform tracking.

* **Smart OBS Scene Auto-Switching**
  * Integrates native OBS Studio CEF Browser Source API (`window.obsstudio`) and `obsSceneChanged` / `obsTransitionStarted` events.
  * Automatically switches to **Full Mode** if the scene name contains `[full]` (e.g., `Gaming [full]`).
  * Automatically switches to **Lite Mode** if the scene name contains `[lite]` or `[light]` (e.g., `Just Chatting [lite]`).

* **28px Solid Obsidian & Conic Rainbow Bezel**
  * The Full Mode game frame features an `18px` solid obsidian chassis plus a `10px` outer glowing conic rainbow rim (`28px` total composite bezel).
  * Overlaps the perimeter of square 16:9 game captures underneath, masking sharp 90-degree corners.

* **Zero-Dependency NetEase Cloud Music Bay & Real-Time 6-Band Audio VU**
  * Integrated natively inside the main HUD / Bottom Dock as a single fused Music Bay: **`[🎵 音乐]` pill badge + spinning circular vinyl album cover + song title & full multi-artist resolution (or optional synced lyrics) + 6-band chromatic VU equalizer**.
  * Smooth 2-phase liquid curtain animation enters when music starts and collapses cleanly when paused or stopped (with 650ms debounce and frozen layout during collapse).
  * Smart text scrolling: lyrics perform a single ease-in-out pass timed to the line's remaining singing duration with dynamic edge fade masks; long song titles use a calm ping-pong glide.
  * Driven by a single built-in OBS Studio Lua script ([`obs-ncm-bridge.lua`](obs-ncm-bridge.lua)) — **no Python or third-party software required**:
    * Reads NetEase Cloud Music 3.x playback via Windows SMTC (even when minimized to the system tray), resolves full multi-artist metadata, album cover art, and exact track versions from local NetEase `playingList` with API fallback, and fetches LRC + translated lyrics.
    * Captures live desktop audio via C# Windows Core Audio WASAPI Loopback + 1024-point Hann-windowed FFT (`45Hz–14.5kHz`, 12 logarithmic bands aggregated into the 6-band chromatic VU meter over SSE), falling back to harmonic wave simulation when standalone.

* **Bespoke Full-Screen Festive Atmospheres**
  * Custom-crafted across the 4K canvas with specialized Full Mode geometry:
    * **Chinese New Year (`newyear`)**: Flanking red palace lanterns with gold tassels and auspicious clouds framing the top corners of the game viewport, plus shimmering gold foil dust.
    * **Halloween Night (`halloween`)**: Top-left spiderweb with bobbing spider on the game frame corner, flying bats, and a carved glowing Jack-o'-Lantern perched atop the bottom dock (zero clutter in the bottom-left).
    * **Romantic Sakura (`romantic`)**: Full-screen Hanafubuki falling cherry blossom shower with multi-tone notched petals, 3D tumbling physics, and warm rose starlight bokeh.
    * **Holiday Garland Lights (`lights`)**: Draping garland wave string lights over the HUD and bottom dock.
    * **Winter Frost & Snow (`snow` / `both`)**: Multi-plane snowfall with crystalline icicles on the top corners of the game frame.

---

## Layout Architecture & Geometry

### 1. Full Stage Mode (`mode-full`)

```text
+------------------------------------------------------------------------------------------------------+
|  [Left Sidebar: 402px Margin]    [Top Margin: 50px Equal Margin]    [Right Margin: 50px Equal]      |
|                                  +-----------------------------------------------------------------+ |
|  - 100% Reserved for:            |  [Top Flanking Decor: Lanterns / Cobweb / Frost]                | |
|    * Camera / Facecam Box        |                                                                 | |
|    * VTuber Avatar Model         |            88.2% 4K GAME VIEWPORT DISPLAY AREA                  | |
|    * Live Chat Stream Box        |                      (3388 × 1906)                              | |
|                                  |              * 18px Solid Obsidian Chassis Bezel                | |
|                                  |              * 10px Outer Gemini Rainbow Conic Rim              | |
|                                  |                                             [Jack-o'-Lantern]   | |
|                                  +-----------------------------------------------------------------+ |
|                                  [Breathing Margin: Equal 50px Gap Above Info Bar]                   |
|  [Bottom-Left: 100% Clean Space] +-----------------------------------------------------------------+ |
|  - Spacious Streamer Zone        | Notice | Game | Domain | Music (Cover + Song/Lyrics + 6-VU) |Clock|
|    (Zero Decor Clutter)          +-----------------------------------------------------------------+ |
|                                  [Breathing Margin: Equal 50px Gap Below Info Bar]                   |
+------------------------------------------------------------------------------------------------------+
```

| Region / Parameter | Dimension (4K Canvas: 3840 × 2160) | Purpose & Design Rationale |
| :--- | :--- | :--- |
| **Game Viewport** | `3388px × 1906px` (Strict 16:9) | 88.2% scale of 4K, positioned at `top: 50px; right: 50px;` |
| **Top & Right Margins** | `50px` top, `50px` right | Equidistant breathing margins aligning with the bottom dock |
| **Left Sidebar Margin** | `402px` width (`0px` to `402px`) | Dedicated zone for webcam, VTuber avatar model, or chat box |
| **Bottom Margin Zone** | `204px` height (`1956px` to `2160px`) | Houses the right-aligned dock; bottom-left stays clean |
| **Bottom Dock Bar** | Height `104px`, docked at `bottom: 50px; right: 50px;` | Visually centered vertically with `50px` margins above and below |
| **Notice Marquee** | Width `860px` (idle) / `640px` (music active), Font `40px` | Bold `40px` typography across domain, game title, and notices |
| **Unified Music Bay** | Width `800px` (auto-collapses to `0px` when idle) | `[🎵 音乐]` badge + spinning vinyl cover + wide song/lyrics + 6-band VU |
| **Clock Roller** | Height `76px`, Font `70px` | Studio master clock with rolling digit physics |

---

### 2. Lightweight Mode (`mode-light` / `mode-lite`)

* **Position**: Suspended top-center at `top: 28px; left: 50%; transform: translateX(-50%);`.
* **Dimensions**: `1960px × 88px` idle; expands smoothly to `2500px × 88px` when music is active (Unified Music Bay `700px`).
* **Bay Order**: `Domain | Music (Badge + Cover + Song/Lyrics + 6-Band VU) | Game | Notice | Clock`.
* **Best For**: Full-screen immersion games (FPS, AAA open-world titles, esports) without window borders.

---

## Themes & Atmosphere Gallery

| Key | Theme Name | Stage Visual Elements | Particle & Atmosphere FX |
| :--- | :--- | :--- | :--- |
| `none` | Standard Aura | Obsidian glass + rotating Gemini rainbow rim | 0 CPU (Canvas animation loop sleeps automatically) |
| `lights` | Holiday Lights | 5-swag Bezier garland wave string lights over HUD | Warm filament glow |
| `snow` | Winter Snowfall | Screen top corner ice frost and crystalline icicles | Multi-plane gentle snowfall |
| `both` | Lights + Snow | Garland wave string lights + corner icicles | Gentle snowfall |
| `newyear` | Chinese New Year | Flanking swinging red silk palace lanterns + golden auspicious clouds | Shimmering gold foil diamonds & rising red embers |
| `halloween` | Halloween Night | Top-left cobweb with bobbing spider + flying bats + glowing Jack-o'-Lantern on the bottom dock | Zero-CPU particle loop |
| `romantic` | Romantic Sakura | Branch-free stage framing for clean game visibility | 3D Hanafubuki falling sakura petals & starlight bokeh |

---

## Control & Configuration Methods

### 1. OBS Scene Name Auto-Detection (Recommended)

Rename your OBS Studio scenes to include `[full]` or `[lite]`:
* `Main Game [full]` (or `[full]`, `【full】`, `[全量]`, `【全量】`) switches to **Full Stage Mode**.
* `Chatting [lite]` (or `[light]`, `【lite】`, `【light】`, `[轻量]`, `【轻量】`) switches to **Lightweight Top Capsule HUD**.

> **OBS Permission Tip**:  
> In OBS Studio Browser Source properties, set **Page permissions** to **"Read access to user information"** or higher to enable native `obsSceneChanged` and `obsTransitionStarted` events for instant switching.

---

### 2. OBS Custom CSS Live Parameters

In OBS Studio, right-click your Browser Source -> **Properties** -> **Custom CSS**:

```css
:root {
  /* Layout Mode: "light" (or "lite") | "full" */
  --layout-mode: "full";

  /* Optional Scene Name Override (Alternative to OBS API) */
  --obs-scene-name: "Gaming [full]";

  /* Thematic Atmosphere Effect:
     "none" | "lights" | "snow" | "both" | "newyear" | "halloween" | "romantic" */
  --theme-effect: "newyear";

  /* Brand domain / Channel label (supports Chinese & English, alias --band-domain) */
  --brand-domain: "keita.cc";

  /* Broadcast / Game Title (supports 【游戏】/【观影】/【杂谈】 category prefixes, alias --game-title) */
  --title: "【游戏】黑神话：悟空";

  /* Notice marquee items separated by || */
  --notices: "没啥说的了，都来我家喝酒吧^^b";

  /* NetEase Cloud Music Display: "auto" (show when playing) | "on" | "off" */
  --music: "auto";

  /* Synced Lyrics Display: "auto" (follow OBS script) | "single" | "bilingual" | "off" */
  --music-lyrics: "auto";

  /* Local bridge endpoint (default: native obs-ncm-bridge.lua; also supports OBS Tuna http://127.0.0.1:1608/) */
  --music-api: "http://127.0.0.1:18630/now-playing";

  /* Lyric timing offset in ms */
  --music-offset: "0";

  /* Overall overlay background opacity: 0.0 (transparent) to 1.0 (solid obsidian), alias --bg-opacity */
  --overlay-opacity: 0.68;

  /* Liquid glass CSS/SVG optical refraction & caustic intensity: 0.0 (off) to 1.0 (full) */
  --glass-refraction: 1;

  /* VU meter mode: "auto" (real WASAPI FFT when bridge runs) | "real" | "simulated" */
  --vu-mode: "auto";
}
```

---

### 3. URL Query Parameters

```text
https://obs.keita.cc/?mode=full&effect=newyear&domain=keita.cc&title=【游戏】黑神话：悟空
```

Supported query keys:
* `mode`: `full` | `light` | `lite`
* `scene`: e.g. `Apex+[full]`
* `effect`: `none` | `lights` | `snow` | `both` | `newyear` | `halloween` | `romantic`
* `domain`: e.g. `keita.cc` (aliases: `brand`, `band`)
* `title`: e.g. `【游戏】黑神话：悟空` (alias: `game`)
* `notice`: `Notice+One||Notice+Two`
* `daylang`: `zh` | `en` (alias: `lang`)
* `music`: `auto` | `on` (`1`) | `off` (`0`)
* `lyrics`: `auto` | `single` (`1`) | `bilingual` (`2`) | `off` (`0`)
* `musicApi`: e.g. `http://127.0.0.1:18630/now-playing`
* `musicOffset`: integer offset in milliseconds (e.g. `-300` or `500`)
* `vu`: `auto` | `real` | `simulated`
* `opacity`: `0.0`–`1.0` or `0`–`100` (overall bar background opacity)
* `song`, `artist`, `cover`, `lyric`, `lyricTrans`: manual preview override fields

---

### 4. Real-Time Web Controller

Open [`controller.html`](controller.html) in any browser window:
* Switch between **Lightweight Mode** and **Full Stage Mode** or simulate OBS `[full]` / `[lite]` scene names with 1-click chips.
* Adjust **Overlay Background Opacity**, Game Title, Notices, Theme Effects, Music Display, Lyrics Mode, Bridge URL, Lyric Offset, and **Reset Lyric Clock (00:00)** live via `BroadcastChannel` without reloading OBS.
* Test the Music Bay offline using built-in Preview Override fields.

---

### 5. In-Browser Quick Settings Drawer

* Press **`C`** on the overlay page to toggle the quick settings drawer.
* Live-edit Layout Mode, Overlay Opacity slider, Game Title, Notices, Theme Effects, Music/Lyrics toggles, and Lyric Clock Sync.

---

## Quick Setup in OBS Studio

1. Add a **Browser Source** to your scene.
2. Set **URL** to your deployed URL (e.g. `https://obs.keita.cc`) or local path to `index.html`.
3. Set Canvas Dimensions:
   * **Width**: `3840`
   * **Height**: `2160`
   * **FPS**: `60`
4. In Full Mode, place your **Game Capture** or **Window Capture** **underneath** the Browser Source:
   * Position at `(X = 402, Y = 50)`.
   * Size `3388 × 1906`.
   * The `18px` obsidian frame overlaps the capture boundary, cleanly masking square corners.
5. Recommended Browser Source options:
   * Check **Shutdown source when not visible**.
   * Check **Refresh browser when scene becomes active**.

---

## NetEase Cloud Music & Audio FFT Bridge Setup (Zero Extra Software)

Because OBS Browser Sources run in a sandboxed Chromium process, a webpage alone cannot read Windows media state, system audio FFT, or OBS scene-item transforms. This repository includes a single self-contained native OBS Studio Lua script: [`obs-ncm-bridge.lua`](obs-ncm-bridge.lua) (**uses OBS's built-in Lua runtime — Python is NOT required**).

1. In OBS Studio, open **Tools -> Scripts** (`工具 -> 脚本`).
2. Click **`+`** and add [`obs-ncm-bridge.lua`](obs-ncm-bridge.lua).
3. Configure directly in OBS Script Properties:
   * **Enable Bridge** (`enabled`): Launches a hidden Windows PowerShell/C# loopback bridge with zero console window and terminates cleanly when OBS closes.
   * **Lyrics Display** (`lyrics_mode`): **Off**, **Single Line**, or **Bilingual (Original + Translation)**.
   * **Lyric Offset (ms)** (`lyric_offset_ms`): Fine-tune lyric timing from `-5000ms` to `+5000ms`.
   * **NetEase Only** (`ncm_only`): Monitors `cloudmusic.exe` via Windows SMTC (works even when minimized to tray); uncheck to monitor any Windows SMTC player.
   * **Real-Time Audio FFT** (`real_spectrum`): Captures system audio via WASAPI Loopback + 1024-pt FFT and streams spectrum frames over SSE to the 6-band VU equalizer.
   * **Auto-Sync Glass** (`auto_sync_glass`): Continuously tracks the live OBS scene-item transform (position, scale, crop, flip, `[lite]`/`[full]` switches, and music-bar width animations) and syncs exact UV coordinates to the Liquid Glass shader filter.
   * **Shader Filter Name** (`shader_filter_name`): Filter name on your background source (default: `User-defined shader`; also auto-matches common Chinese/English names).
   * **Local Port** (`port`): Local HTTP/SSE port (default `18630`).
4. Keep your Browser Source pointed to `https://obs.keita.cc/` or local `index.html` — it automatically connects to `http://127.0.0.1:18630/now-playing` and `http://127.0.0.1:18630/spectrum-stream`.

> **Sync Note**: NetEase Cloud Music 3.x does not expose live seek timestamps to Windows SMTC. Lyric timing locks automatically to `00:00` on track changes (handling pause/resume and repeat). If OBS launches mid-song, wait for the next track or click **Reset Lyric Clock to 00:00** in OBS Scripts, `controller.html`, or the Quick Drawer (`C`).

---

## True Background Video Liquid Glass Refraction (`obs-shaderfilter`)

Because OBS Browser Sources render into an isolated offscreen texture, CSS `backdrop-filter` cannot sample pixels from underlying game/video captures. To refract, disperse, and frost the **real live video behind the overlay** at 60fps on GPU, this repository provides [`liquid-glass.shader`](liquid-glass.shader) for `obs-shaderfilter` (plus [`liquid-glass.effect`](liquid-glass.effect) for StreamFX Shader builds).

1. Install the free open-source **[obs-shaderfilter](https://obsproject.com/forum/resources/obs-shaderfilter.1736/)** plugin in OBS Studio.
2. Right-click your **Background Video / Game Capture / Background Scene** (placed beneath the Browser Source — **not** on the Browser Source itself) -> **Filters** (`滤镜`) -> **`+`** -> **User-defined shader**.
3. Check **Load shader text from file** (`从文件加载着色器文本`) and select [`liquid-glass.shader`](liquid-glass.shader).
4. Leave **Layout Preset** on its default **`自动完美匹配 Overlay (Auto-Sync)`** (`layout_preset = 3`). With [`obs-ncm-bridge.lua`](obs-ncm-bridge.lua) running (`Auto-Sync Glass` enabled), the refraction mask automatically matches the exact overlay capsule size, rounded corners, and position in real time — even when you scale, drag, crop, flip the overlay in OBS, switch between `[lite]` and `[full]` scenes, or expand/collapse the Music Bay.
5. Lower the Browser Source's `--overlay-opacity` to `0.25–0.42` in Custom CSS (or via the `C` drawer / `controller.html` slider) so the refracted, RGB-dispersed, frosted background video shines clearly through the glass bar.
6. Optional shader tuning sliders:
   * `refraction_strength` (default `58px`): Spherical-cap Snell lens bending at the glass rim.
   * `bevel_thickness` (default `34px`): Width of the curved optical lens bevel.
   * `chromatic_dispersion` (default `14px`): Prism RGB channel separation along the curved rim.
   * `blur_radius` (default `7px`): Frosted glass blur inside the interior (curved rim stays optically crisp).
   * `glass_saturation` (`1.42`), `edge_specular` (`0.22`), `liquid_ripple` (`2.4`).

---

## LAPLACE Chat Remote Template (Liquid Glass)

This repository includes a matching **LAPLACE Chat** remote CSS template ([`chat/gemini-aura-glass.css`](chat/gemini-aura-glass.css)) built to the [`laplace.live/chat/templates`](https://laplace.live/chat/templates) Remote Template specification (`@layer remote-css`, metadata header, `480×384` preview thumbnail, and CORS headers via [`_headers`](_headers)).

* **Remote Template URL (Cloudflare Pages)**: `https://obs-overlay.keita.cc/chat/gemini-aura-glass.css`
* **Interactive Preview**: `https://obs-overlay.keita.cc/chat/preview.html`
* **Design & Features**:
  * Floating pill-capsule Liquid Glass chat bubbles with curved specular meniscus highlights, diagonal prismatic refraction rims, and anchored circular glass-halo avatars.
  * Sized cleanly for the `402px` left sidebar in Full Stage Mode while scaling to any OBS Browser Source width.
  * Distinct Liquid Glass tiers for Captain (`guard-level--3`, glacial cyan), Commander (`guard-level--2`, amethyst lavender), Governor (`guard-level--1`, imperial rose-gold), Moderator (`is-admin`, mint glass), and Streamer (`is-owner`, animated Gemini Conic Rainbow Rim).
  * Styled two-zone Liquid Glass SuperChats, Gift pills, Guard Toasts, Sticky pills, and centered System/Enter micro-pills, plus `linear()` spring entrance animations respecting `prefers-reduced-motion` and `.reduced-motion`.
* **Usage in LAPLACE Chat**:
  1. Open LAPLACE Chat configurator -> **Template / Remote Template** (`远程模版`).
  2. Paste `https://obs-overlay.keita.cc/chat/gemini-aura-glass.css`.
  3. Optionally fine-tune tokens inside LAPLACE's **Custom CSS** (`@layer custom-css`):

```css
@layer custom-css {
  :root {
    --aura-glass-alpha: 0.44;    /* 0.25 (brighter crystal) ~ 0.65 (deeper obsidian) */
    --aura-blur: 20px;           /* Frosted glass blur radius */
    --aura-bubble-radius: 24px;  /* Capsule corner radius */
    --aura-avatar-size: 38px;    /* Circular avatar diameter */
  }
}
```

---

## License & Open Source

Crafted with CSS3, SVG vectors, Canvas 2D, HLSL (`obs-shaderfilter`), native OBS Studio Lua, and OBS CEF APIs.  
Available on GitHub: [`https://github.com/zhui-zi/obs-overlay`](https://github.com/zhui-zi/obs-overlay)

# Gemini Aura 4K Overlay (OBS HUD & Full Stage Suite)

> **4K Skeuomorphic Obsidian Live Broadcast HUD & Full-Screen Stage Package for OBS Studio**

---

## 🌟 Key Highlights

* 🌓 **Dual-Mode Dynamic Architecture**
  * **Lightweight Mode (`lite` / `light`)**: Pinned suspended top capsule HUD (`2250px × 88px`), minimal, distraction-free, and sleek. Perfect for full-screen immersion gaming where no window frames are needed.
  * **Full Stage Mode (`full`)**: Scaled 4K Game Viewport Frame (`3388px × 1906px`, strict 16:9, ~88.2% 4K scale) with a compact broadcast-grade bottom dock bar (`104px` height, `1040px` notice marquee, bold `40px` typography, `48px` VU meter, and `70px` studio rolling master clock). Equidistant `50px` breathing margins consistently aligned across the top canvas edge, right canvas edge, gap above the dock, and bottom canvas edge.

* 🎬 **Smart OBS Scene Auto-Switching**
  * Integrates native OBS Studio CEF Browser Source API (`window.obsstudio`) and `obsSceneChanged` / `obsTransitionStarted` events.
  * Automatically switches to **Full Mode** if the scene name contains `[full]` (e.g., `Gaming [full]`).
  * Automatically switches to **Lite Mode** if the scene name contains `[lite]` or `[light]` (e.g., `Just Chatting [lite]`).

* 🛡️ **28px Solid Obsidian & Conic Rainbow Bezel**
  * The Full Mode game frame features an 18px thick solid obsidian chassis plus a 10px outer glowing conic rainbow rim (28px total composite bezel).
  * Overlaps the outer perimeter of square 16:9 game captures underneath, **100% eliminating and masking sharp 90-degree square corners**.

* 📊 **12-Band Continuous Chromatic VU Equalizer (Real-Time Audio FFT)**
  * Continuous horizontal gradient across all 12 bars matching the outer frame (Cyan ➔ Lavender ➔ Rose ➔ Amber), eliminating single-bar isolated blocky colors.
  * Dual-layer vertical glass shine with floating crystal transient peak needles and gravitational falloff physics.
  * Driven in real time by a 1024-point WASAPI Loopback FFT inside `obs-ncm-bridge.lua` (12 logarithmic musical frequency bands from `45Hz` to `14.5kHz` with adaptive auto-gain), seamlessly falling back to harmonic wave simulation when standalone.

* 🎵 **Zero-Dependency NetEase Cloud Music Now Playing & Optional Synced Lyrics**
  * Integrated natively as a matching bay directly inside the main HUD / Bottom Dock bar alongside the Title & Notice bays — **no separate floating window**, automatically hidden when nothing is playing.
  * Displays currently playing **Song Name + Artist** from NetEase Cloud Music (even when minimized to the system tray) via a single built-in OBS Lua script (`obs-ncm-bridge.lua`) — **no external third-party software required**.
  * Optional real-time synchronized lyrics (**Off**, **Single Line**, or **Bilingual Original + Translation**) fetched directly from NetEase Cloud Music LRC API with millisecond client-side clock interpolation.

* 🎆 **Bespoke Full-Screen Festive Atmospheres**
  * Stages are custom-crafted across the entire 4K broadcast screen, with specialized layout geometry in Full Mode:
    * **Chinese New Year (`newyear`)**: Flanking grand red palace lanterns with gold tassels and auspicious clouds framing the top corners of the game viewport, plus shimmering gold foil dust.
    * **Halloween Night (`halloween`)**: Top-left spiderweb with bobbing spider on the game frame corner, atmospheric flying bats across the screen, and a carved glowing Jack-o'-Lantern perched on top of the bottom dock bar (completely clear of game capture viewports and zero clutter in the bottom-left).
    * **Romantic Sakura (`romantic`)**: Full-screen pure Hanafubuki falling cherry blossom shower with realistic multi-tone notched sakura petals, multi-axis 3D tumbling flutter physics, and warm rose starlight bokeh (branch-free, completely unobstructed game view).
    * **Holiday Garland Lights (`lights`)**: Cozy draping garland wave string lights over HUD & bottom dock.
    * **Winter Frost & Snow (`snow` / `both`)**: Multi-plane snowfall with crystalline icicles freezing the top corners of the game frame.

---

## 📐 Layout Architecture & Geometry

### 1. Full Stage Mode (`mode-full`)

```text
+------------------------------------------------------------------------------------------------+
|  [Left Sidebar: 402px Margin]    [Top Margin: 50px Equal Margin]  [Right Margin: 50px Equal]  |
|                                  +-----------------------------------------------------------+ |
|  - 100% Reserved for:            |  [Top Flanking Decor: Lanterns / Branches / Cobweb / Frost] |
|    * Camera / Facecam Box        |                                                           | |
|    * VTuber Avatar Model         |           88.2% 4K GAME VIEWPORT DISPLAY AREA             | |
|    * Live Chat Stream Box        |                     (3388 × 1906)                         | |
|                                  |             * 18px Solid Obsidian Chassis Bezel           | |
|                                  |             * 10px Outer Gemini Rainbow Conic Rim         | |
|                                  |                                       [🎃 Jack-o'-Lantern]| |
|                                  +-----------------------------------------------------------+ |
|                                  [Breathing Margin: Equal 50px Gap Above Info Bar]             |
|  [Bottom-Left: 100% Clean Space] +-----------------------------------------------------------+ |
|  - Spacious Streamer Zone        | [Marquee (1040px)] [Game (40px)] [Domain/VU] [Clock(70px)] | |
|    (Zero Decor Clutter)          +-----------------------------------------------------------+ |
|                                  [Breathing Margin: Equal 50px Gap Below Info Bar]             |
+------------------------------------------------------------------------------------------------+
```

| Region / Parameter | Dimension (4K Canvas: 3840 × 2160) | Purpose & Design Rationale |
| :--- | :--- | :--- |
| **Game Viewport** | `3388px × 1906px` (Strict 16:9) | 88.2% scale of 4K, positioned at `top: 50px; right: 50px;` |
| **Top & Right Margins** | `50px` top, `50px` right | Unified equidistant 50px breathing margins aligning with bottom dock |
| **Left Sidebar Margin** | `402px` width (`0px` to `402px`) | Dedicated zone reserved for webcam, VTuber avatar model, or chat stream box |
| **Bottom Margin Zone** | `204px` height (`1956px` to `2160px`) | Houses the compact right-aligned dock; bottom-left is 100% clean |
| **Bottom Dock Bar** | Height `104px`, docked at `bottom: 50px; right: 50px;` | Perfectly centered vertically with equal `50px` breathing margins above and below |
| **Notice Marquee** | Width `1040px`, Font `40px` | Bold `40px` typography across domain, game title, and notices |
| **Clock Roller** | Height `76px`, Font `70px` | Giant studio master clock with rolling digit physics |
| **Atmosphere Stages** | Custom framing around Game Viewport & Dock | Zero decor in bottom-left; lanterns, web, and frost frame the game viewport |

---

### 2. Lightweight Mode (`mode-light` / `mode-lite`)

* **Position**: Pinned suspended top-center at `top: 28px; left: 50%; transform: translateX(-50%);`.
* **Dimensions**: `2250px × 88px` (~2/3 4K screen width).
* **Best For**: Full-screen immersion games (FPS, AAA open-world titles, esports) without window borders.

---

## 🎨 Themes & Atmosphere Gallery

| Key | Theme Name | Stage Visual Elements | Particle & Atmosphere FX |
| :--- | :--- | :--- | :--- |
| `none` | Standard Aura | Obsidian glass + rotating Gemini rainbow rim | 0 CPU (Canvas animation loop sleeps automatically) |
| `lights` | Holiday Lights | 5-swag Bezier garland wave string lights over HUD | Clean warm filament glow |
| `snow` | Winter Snowfall | Screen top corner ice frost and crystalline icicles | Multi-plane gentle snowfall |
| `both` | Lights + Snow | Garland wave string lights + corner icicles | Gentle snowfall |
| `newyear` | Chinese New Year | Flanking swinging red silk palace lanterns + golden auspicious clouds | Shimmering gold foil diamonds & rising red celebratory embers |
| `halloween` | Halloween Night | Top-left cobweb with bobbing spider + flying bats + enlarged glowing Jack-o'-Lantern perched on the bottom dock | Clean distraction-free atmosphere (0 CPU particle loop) |
| `romantic` | Romantic Sakura | Pure branch-free stage framing for clean game broadcast visibility | True 3D Hanafubuki falling sakura shower with multi-tone notched petals & starlight bokeh |

---

## ⚙️ Control & Configuration Methods

### 1. OBS Scene Name Auto-Detection (Recommended)

Rename your OBS Studio scenes to include `[full]` or `[lite]`:
* `Main Game [full]` (or `[full]`, `【full】`, `[全量]`, `【全量】`) ➔ Overlay instantly transforms into **Full Stage Mode** with expanded game frame.
* `Chatting [lite]` (or `[light]`, `【lite】`, `【light】`, `[轻量]`, `【轻量】`) ➔ Overlay instantly transforms into **Lightweight Top Capsule HUD**.

> **💡 OBS Permission Tip**:  
> In OBS Studio Browser Source properties, ensure **Page permissions** is set to **"Read access to user information"** or higher. This grants native event access (`obsSceneChanged`, `obsTransitionStarted`) for zero-latency instant switching.

---

### 2. OBS Custom CSS Live Parameters

In OBS Studio, right-click your Browser Source ➔ **Properties** ➔ **Custom CSS**:

```css
:root {
  /* Layout Mode: "light" (or "lite") | "full" */
  --layout-mode: "full";

  /* Optional Scene Name Override (Alternative to OBS API) */
  --obs-scene-name: "Gaming [full]";

  /* Thematic Atmosphere Effect:
     "none" | "lights" | "snow" | "both" | "newyear" | "halloween" | "romantic" */
  --theme-effect: "newyear";

  /* Brand domain / Channel label (left bay, fully supports Chinese & English typography) */
  --brand-domain: "keita.cc"; /* or Chinese e.g. "追子的直播间", alias --band-domain */

  /* Broadcast / Game Title (Supports 【游戏】/【观影】/【杂谈】 category prefixes) */
  --title: "【游戏】黑神话：悟空"; /* or --game-title */

  /* Notice marquee items separated by || */
  --notices: "没啥说的了，都来我家喝酒吧^^b";

  /* NetEase Cloud Music Display: "auto" (show when playing) | "on" | "off" */
  --music: "auto";

  /* Synced Lyrics Display: "auto" (follow OBS script) | "single" | "bilingual" | "off" */
  --music-lyrics: "auto";

  /* Optional local bridge endpoint (default: native obs-ncm-bridge.lua; also supports OBS Tuna http://127.0.0.1:1608/) */
  --music-api: "http://127.0.0.1:18630/now-playing";

  /* Optional lyric timing offset in ms */
  --music-offset: "0";

  /* Overall overlay background opacity: 0.0 (transparent) to 1.0 (solid obsidian) */
  --overlay-opacity: 0.68;

  /* Liquid glass optical refraction & caustic intensity: 0.0 (off) to 1.0 (full) */
  --glass-refraction: 1;

  /* Optional VU meter mode: "auto" (real WASAPI FFT when bridge runs) | "real" | "simulated" */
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
* `domain`: e.g. `keita.cc`
* `title`: e.g. `【游戏】黑神话：悟空` (or `game`)
* `notice`: `Notice+One||Notice+Two`
* `music`: `auto` | `on` (`1`) | `off` (`0`)
* `lyrics`: `auto` | `single` (`1`) | `bilingual` (`2`) | `off` (`0`)
* `musicApi`: e.g. `http://127.0.0.1:18630/now-playing`
* `musicOffset`: integer offset in milliseconds (e.g. `-300` or `500`)
* `opacity`: `0.0`–`1.0` or `0`–`100` (overall bar background transparency)

---

### 4. Real-Time Web Controller

Open [`controller.html`](file:///C:/Users/keita/.gemini/antigravity/scratch/obs-skeuomorphic-overlay/controller.html) in any browser window:
* Switch between **Lightweight Mode** and **Full Stage Mode** with live broadcast synchronization.
* Simulate OBS scene names (`[full]` / `[lite]`) with 1-click preset chips.
* Update Game Title, Notices, and Theme Effects on the fly via `BroadcastChannel` with zero OBS reload needed.

---

### 5. In-Browser Quick Settings Drawer

* Press keyboard shortcut **`C`** on the overlay page to open/close the quick settings drawer.
* Switch Layout Mode, change active game title, update marquee notices, or pick visual effects in 1 second.

---

## 🚀 Quick Setup in OBS Studio

1. In OBS Studio, add a **Browser Source** to your scene.
2. Set **URL** to your deployed web URL (e.g. `https://obs.keita.cc`) or local absolute file path to `index.html`.
3. Set Canvas Dimensions:
   * **Width**: `3840`
   * **Height**: `2160`
   * **FPS**: `60`
4. In Full Mode, add your **Game Capture** or **Window Capture** and place it **underneath** the browser source in the source list:
   * Position game capture at $(X = 402\text{px}, Y = 50\text{px})$.
   * Set game capture size to `3388 × 1906`.
   * The 18px obsidian frame will overlap the game boundaries, seamlessly hiding all sharp square corners!
5. Recommended settings:
   * Check **Shutdown source when not visible**.
   * Check **Refresh browser when scene becomes active**.

---

## 🎵 NetEase Cloud Music Setup (Zero Extra Software)

Because OBS Browser Sources run in a sandboxed Chromium environment, a webpage alone cannot read Windows system media state. To avoid installing any third-party apps, this repository includes a single self-contained native OBS Studio Lua script: [`obs-ncm-bridge.lua`](obs-ncm-bridge.lua).

1. In OBS Studio, open **Tools ➔ Scripts** (`工具 ➔ 脚本`).
2. Click **`+`** and add `obs-ncm-bridge.lua` from this repository.
3. Configure directly inside OBS Script Properties:
   * **Enable Bridge**: Starts automatically with OBS and terminates cleanly when OBS closes (no console window, no background processes left behind).
   * **Lyrics Display**: Choose **Off**, **Single Line**, or **Bilingual (Original + Translation)**.
   * **Lyric Offset (ms)**: Fine-tune lyric timing from `-5000ms` to `+5000ms`.
   * **NetEase Only**: Monitors `cloudmusic.exe` via Windows SMTC (works even when NetEase Cloud Music is minimized to the tray). Uncheck to monitor any Windows SMTC player.
4. Keep your Browser Source pointing to `https://obs.keita.cc/` or local `index.html` — it automatically connects to `http://127.0.0.1:18630/now-playing` and reveals the integrated Music Bay inside the main bar whenever a song is playing (and hides it cleanly when paused or stopped).

> **Sync Note**: NetEase Cloud Music 3.x does not publish seek timestamps to Windows SMTC. Lyric timing automatically locks to `00:00` on every track change (and handles pause/resume and single-track repeat). If you launch OBS mid-song, either wait for the next track or click **Reset Lyric Clock (00:00)** in OBS Scripts or the Quick Drawer (`C`).

---

## 🫧 True Background Video Liquid Glass Refraction (OBS `obs-shaderfilter` Shader)

Because OBS Browser Sources render in an isolated offscreen Chromium texture, CSS `backdrop-filter` cannot read pixels from underlying game/video captures. To refract and blur the **real live video behind the overlay** at 60fps on GPU, this repository includes a ready-to-use `obs-shaderfilter` shader: [`liquid-glass.shader`](liquid-glass.shader) (plus [`liquid-glass.effect`](liquid-glass.effect) for StreamFX Shader builds).

1. Install the free open-source **[obs-shaderfilter](https://obsproject.com/forum/resources/obs-shaderfilter.1736/)** plugin in OBS Studio.
2. Right-click your **Background Video / Game Capture / Background Scene** (placed beneath the Browser Source — NOT on the Browser Source itself) ➔ **Filters** (`滤镜`) ➔ **`+`** ➔ **User-defined shader**.
3. Check **Load shader text from file** (`从文件加载着色器文本`) and select [`liquid-glass.shader`](liquid-glass.shader).
4. Pick your **Layout Preset** (`轻量模式顶部胶囊` / `全量模式底部栏` / `整源裁剪模式`) and adjust `Capsule Width` (`bar_width`), `Refraction Strength`, `Chromatic Dispersion`, and `Frosted Blur Radius` to taste.
5. Lower the Browser Source's `--overlay-opacity` to `0.25–0.42` in Custom CSS (or via the `C` drawer slider) so the live refracted, RGB-dispersed, frosted video shines clearly through the glass bar.

---

## 📄 License & Open Source

Crafted with high-precision CSS3, SVG vectors, Canvas 2D, and native OBS Studio CEF APIs.  
Available on GitHub: [`https://github.com/zhui-zi/obs-overlay`](https://github.com/zhui-zi/obs-overlay)

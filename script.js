/**
 * Gemini Aura 4K Overlay Core Engine
 * Capabilities:
 * - Realtime digital clock & calendar display
 * - Dynamic simulated VU audio meter animation
 * - Seamless infinite marquee track with dual-buffer auto-cloning
 * - Live CSS variable inspection for OBS Studio Custom CSS hot-reloading
 * - URL query parameter parser
 * - Realtime BroadcastChannel inter-window synchronization
 * - In-browser quick setting drawer
 */

const state = {
  brandDomain: "keita.cc",
  gameTitle: "【游戏】黑神话：悟空",
  notices: [
    "没啥说的了，都来我家喝酒吧^^b"
  ],
  themeEffect: "none", // Options: "none" | "lights" | "snow" | "both" | "newyear" | "halloween" | "romantic"
  layoutMode: "light",  // Options: "light" (Top Capsule HUD) | "full" (85% Game Frame + Bottom Dock)
  dayLang: "zh",        // Options: "zh" (周日, 周一...) | "en" (SUN, MON...)
  overlayOpacity: 0.68, // Range: 0.0 (transparent) to 1.0 (solid obsidian)
  currentNoticeIndex: 0,
  musicMode: "auto",        // Options: "auto" | "on" | "off"
  lyricsPreference: "auto", // Options: "auto" (follow OBS script) | "single" | "bilingual" | "off"
  musicApi: "http://127.0.0.1:18630/now-playing",
  musicOffsetMs: 0,
  vuMode: "auto", // Options: "auto" (real WASAPI FFT when bridge active, fallback to sim) | "real" | "simulated"
  realSpectrum: {
    active: false,
    bands: new Float32Array(12).fill(0.06),
    lastFrameAt: 0
  },
  music: {
    active: false,
    status: "stopped",
    title: "",
    artist: "",
    album: "",
    songId: "",
    coverUrl: "",
    durationMs: 0,
    positionMs: 0,
    anchorPerfNow: 0,
    timelineMode: "unsynced",
    bridgeLyricsMode: "single",
    bridgeOffsetMs: 0,
    lyrics: [],
    lyricsStatus: "idle",
    manualOverride: false,
    manualLyric: "",
    manualTrans: ""
  }
};

// Cross-tab broadcast channel
const channel = new BroadcastChannel('obs_overlay_sync');
let atmosphereInstance = null;

// Lifecycle initialization
document.addEventListener('DOMContentLoaded', () => {
  initAtmosphere();
  initObsSceneAutoSwitch();
  initObsCustomCssListener();
  initUrlParams();
  initClock();
  initVuMeter();
  initNotices();
  initSyncListener();
  initDrawer();
  initMusicBridge();
});

// Realtime OBS Custom CSS variable watcher
let lastCssValues = {
  domain: undefined,
  title: undefined,
  notices: undefined,
  effect: undefined,
  mode: undefined,
  scene: undefined,
  music: undefined,
  musicLyrics: undefined,
  musicApi: undefined,
  musicOffset: undefined,
  vuMode: undefined,
  overlayOpacity: undefined
};

function parseOpacityValue(raw) {
  if (raw === null || raw === undefined) return null;
  const s = String(raw).trim().replace(/^["']|["']$/g, '');
  if (!s) return null;
  const isPct = s.endsWith('%');
  const num = parseFloat(isPct ? s.slice(0, -1) : s);
  if (Number.isNaN(num)) return null;
  const normalized = (isPct || num > 1) ? num / 100 : num;
  return Math.max(0, Math.min(1, normalized));
}

function setOverlayOpacity(raw) {
  const val = parseOpacityValue(raw);
  if (val === null) return;
  state.overlayOpacity = val;
  document.documentElement.style.setProperty('--overlay-opacity', val.toFixed(2));
}

function readObsCustomCss() {
  const rootStyle = getComputedStyle(document.documentElement);
  
  // 1. --brand-domain (or alias --band-domain)
  let rawDomain = rootStyle.getPropertyValue('--brand-domain') || rootStyle.getPropertyValue('--band-domain');
  if (rawDomain !== null && rawDomain !== undefined) {
    let cleanDomain = rawDomain.trim().replace(/^["']|["']$/g, '');
    if (cleanDomain !== lastCssValues.domain) {
      lastCssValues.domain = cleanDomain;
      state.brandDomain = cleanDomain;
    }
  }

  // 2. --title (or fallback --game-title)
  let rawTitle = rootStyle.getPropertyValue('--title') || rootStyle.getPropertyValue('--game-title');
  if (rawTitle) {
    let cleanTitle = rawTitle.trim().replace(/^["']|["']$/g, '');
    if (cleanTitle && cleanTitle !== lastCssValues.title) {
      lastCssValues.title = cleanTitle;
      state.gameTitle = cleanTitle;
    }
  }

  // 3. --notices or --game-notice
  let rawNotices = rootStyle.getPropertyValue('--notices') || rootStyle.getPropertyValue('--game-notice');
  if (rawNotices) {
    let cleanNotices = rawNotices.trim().replace(/^["']|["']$/g, '');
    if (cleanNotices && cleanNotices !== lastCssValues.notices) {
      lastCssValues.notices = cleanNotices;
      const parsed = cleanNotices.split('||').map(s => s.trim()).filter(Boolean);
      if (parsed.length > 0) {
        state.notices = parsed;
        renderSeamlessNotices();
      }
    }
  }

  // 4. --theme-effect
  let rawEffect = rootStyle.getPropertyValue('--theme-effect');
  if (rawEffect) {
    let cleanEffect = rawEffect.trim().replace(/^["']|["']$/g, '').toLowerCase();
    if (cleanEffect && cleanEffect !== lastCssValues.effect) {
      lastCssValues.effect = cleanEffect;
      if (cleanEffect !== state.themeEffect) {
        setThemeEffect(cleanEffect);
      }
    }
  }

  // 5. --layout-mode
  let rawMode = rootStyle.getPropertyValue('--layout-mode');
  if (rawMode) {
    let cleanMode = rawMode.trim().replace(/^["']|["']$/g, '').toLowerCase();
    if (cleanMode && cleanMode !== lastCssValues.mode) {
      lastCssValues.mode = cleanMode;
      if (cleanMode !== state.layoutMode) {
        setLayoutMode(cleanMode);
      }
    }
  }

  // 6. --obs-scene-name or --scene (manual CSS override for scene name)
  let rawScene = rootStyle.getPropertyValue('--obs-scene-name') || rootStyle.getPropertyValue('--scene');
  if (rawScene) {
    let cleanScene = rawScene.trim().replace(/^["']|["']$/g, '');
    if (cleanScene && cleanScene !== lastCssValues.scene) {
      lastCssValues.scene = cleanScene;
      evaluateSceneName(cleanScene);
    }
  }

  // 7. --day-lang
  let rawDayLang = rootStyle.getPropertyValue('--day-lang');
  if (rawDayLang) {
    let cleanDayLang = rawDayLang.trim().replace(/^["']|["']$/g, '').toLowerCase();
    if (cleanDayLang) state.dayLang = cleanDayLang;
  }

  // 8. --music ("auto" | "on" | "off")
  let rawMusic = rootStyle.getPropertyValue('--music');
  if (rawMusic) {
    let cleanMusic = rawMusic.trim().replace(/^["']|["']$/g, '').toLowerCase();
    if (cleanMusic && cleanMusic !== lastCssValues.music) {
      lastCssValues.music = cleanMusic;
      state.musicMode = normalizeMusicMode(cleanMusic);
      renderMusicIsland();
    }
  }

  // 9. --music-lyrics ("auto" | "single" | "on" | "bilingual" | "off")
  let rawLyrics = rootStyle.getPropertyValue('--music-lyrics');
  if (rawLyrics) {
    let cleanLyrics = rawLyrics.trim().replace(/^["']|["']$/g, '').toLowerCase();
    if (cleanLyrics && cleanLyrics !== lastCssValues.musicLyrics) {
      lastCssValues.musicLyrics = cleanLyrics;
      state.lyricsPreference = normalizeLyricsMode(cleanLyrics);
      renderMusicIsland();
    }
  }

  // 10. --music-api
  let rawMusicApi = rootStyle.getPropertyValue('--music-api');
  if (rawMusicApi) {
    let cleanApi = rawMusicApi.trim().replace(/^["']|["']$/g, '');
    if (cleanApi && cleanApi !== lastCssValues.musicApi) {
      lastCssValues.musicApi = cleanApi;
      state.musicApi = cleanApi;
    }
  }

  // 11. --music-offset
  let rawMusicOffset = rootStyle.getPropertyValue('--music-offset');
  if (rawMusicOffset) {
    let cleanOffset = rawMusicOffset.trim().replace(/^["']|["']$/g, '');
    if (cleanOffset !== '' && cleanOffset !== lastCssValues.musicOffset) {
      lastCssValues.musicOffset = cleanOffset;
      const parsedOffset = parseInt(cleanOffset, 10);
      if (!Number.isNaN(parsedOffset)) {
        state.musicOffsetMs = parsedOffset;
      }
    }
  }

  // 12. --vu-mode ("auto" | "real" | "simulated")
  let rawVuMode = rootStyle.getPropertyValue('--vu-mode');
  if (rawVuMode) {
    let cleanVuMode = rawVuMode.trim().replace(/^["']|["']$/g, '').toLowerCase();
    if (cleanVuMode && cleanVuMode !== lastCssValues.vuMode) {
      lastCssValues.vuMode = cleanVuMode;
      if (['auto', 'real', 'simulated'].includes(cleanVuMode)) {
        state.vuMode = cleanVuMode;
      }
    }
  }

  // 13. --overlay-opacity or --bg-opacity (0.0 ~ 1.0 or 0% ~ 100%)
  let rawBgOpacity = rootStyle.getPropertyValue('--bg-opacity');
  let rawOpacity = (rawBgOpacity && rawBgOpacity.trim()) ? rawBgOpacity : rootStyle.getPropertyValue('--overlay-opacity');
  if (rawOpacity) {
    let cleanOpacity = rawOpacity.trim().replace(/^["']|["']$/g, '');
    if (cleanOpacity !== '' && cleanOpacity !== lastCssValues.overlayOpacity) {
      lastCssValues.overlayOpacity = cleanOpacity;
      const parsedOp = parseOpacityValue(cleanOpacity);
      if (parsedOp !== null) {
        state.overlayOpacity = parsedOp;
        if (rawBgOpacity && rawBgOpacity.trim()) {
          document.documentElement.style.setProperty('--overlay-opacity', parsedOp.toFixed(2));
        }
      }
    }
  }

  updateDisplay();
}

function initObsCustomCssListener() {
  readObsCustomCss();
  window.addEventListener('load', readObsCustomCss);

  const observer = new MutationObserver(() => {
    readObsCustomCss();
  });
  observer.observe(document.head, { childList: true, subtree: true, characterData: true });

  setInterval(readObsCustomCss, 1200);
}

// URL query parameter parser
function initUrlParams() {
  const params = new URLSearchParams(window.location.search);
  
  if (params.has('domain')) state.brandDomain = params.get('domain');
  else if (params.has('brand')) state.brandDomain = params.get('brand');
  else if (params.has('band')) state.brandDomain = params.get('band');
  if (params.has('title')) state.gameTitle = params.get('title');
  else if (params.has('game')) state.gameTitle = params.get('game');
  
  if (params.has('notice')) {
    const customNotices = params.get('notice').split('||').map(s => s.trim()).filter(Boolean);
    if (customNotices.length > 0) {
      state.notices = customNotices;
      renderSeamlessNotices();
    }
  }

  if (params.has('effect')) {
    setThemeEffect(params.get('effect').toLowerCase());
  }

  if (params.has('mode')) {
    setLayoutMode(params.get('mode').toLowerCase());
  }

  if (params.has('scene')) {
    evaluateSceneName(params.get('scene'));
  }

  if (params.has('daylang')) {
    state.dayLang = params.get('daylang').toLowerCase();
  } else if (params.has('lang')) {
    state.dayLang = params.get('lang').toLowerCase();
  }

  if (params.has('music')) {
    state.musicMode = normalizeMusicMode(params.get('music'));
  }
  if (params.has('lyrics')) {
    state.lyricsPreference = normalizeLyricsMode(params.get('lyrics'));
  }
  if (params.has('musicApi')) {
    const apiUrl = params.get('musicApi').trim();
    if (apiUrl) state.musicApi = apiUrl;
  }
  if (params.has('musicOffset')) {
    const offsetVal = parseInt(params.get('musicOffset'), 10);
    if (!Number.isNaN(offsetVal)) state.musicOffsetMs = offsetVal;
  }
  if (params.has('vu')) {
    const v = params.get('vu').trim().toLowerCase();
    if (['auto', 'real', 'simulated'].includes(v)) state.vuMode = v;
  }
  if (params.has('opacity')) {
    setOverlayOpacity(params.get('opacity'));
  }
  if (params.has('song')) {
    state.music.manualOverride = true;
    state.music.active = true;
    state.music.status = 'playing';
    state.music.title = params.get('song').trim();
    state.music.artist = (params.get('artist') || '').trim();
    state.music.coverUrl = (params.get('cover') || '').trim();
    state.music.manualLyric = (params.get('lyric') || '').trim();
    state.music.manualTrans = (params.get('lyricTrans') || '').trim();
  }

  updateDisplay();
}

// Category badge definitions for Game Title
const CATEGORY_BADGE_CONFIG = {
  '游戏': {
    badgeClass: 'badge-game',
    iconSvg: `<svg class="game-badge-icon badge-icon-game" viewBox="0 0 24 24" fill="none">
      <path class="gamepad-chassis" d="M6.5 6.5h11a5.5 5.5 0 0 1 5.4 6.6l-1.2 5.5A2.8 2.8 0 0 1 19 20.8h-.2a3 3 0 0 1-2.9-2.2l-.7-2.6H8.8l-.7 2.6a3 3 0 0 1-2.9 2.2H5a2.8 2.8 0 0 1-2.7-2.2L1.1 13.1A5.5 5.5 0 0 1 6.5 6.5z" fill="rgba(56, 189, 248, 0.22)" stroke="#38bdf8" stroke-width="1.5" stroke-linejoin="round"/>
      <path class="gamepad-dpad" d="M6 10.5v3M4.5 12h3" stroke="#e0f2fe" stroke-width="1.5" stroke-linecap="round"/>
      <circle class="gamepad-btn btn-top" cx="17.5" cy="10.5" r="1" fill="#f43f5e"/>
      <circle class="gamepad-btn btn-left" cx="16" cy="12" r="1" fill="#38bdf8"/>
      <circle class="gamepad-btn btn-right" cx="19" cy="12" r="1" fill="#4ade80"/>
      <circle class="gamepad-btn btn-bottom" cx="17.5" cy="13.5" r="1" fill="#facc15"/>
    </svg>`
  },
  '观影': {
    badgeClass: 'badge-movie',
    iconSvg: `<svg class="game-badge-icon badge-icon-movie" viewBox="0 0 24 24" fill="none">
      <rect x="3" y="10" width="18" height="10" rx="2" fill="rgba(251, 191, 36, 0.2)" stroke="#fbbf24" stroke-width="1.5"/>
      <line x1="3" y1="14" x2="21" y2="14" stroke="rgba(251, 191, 36, 0.4)" stroke-width="1"/>
      <circle cx="7" cy="17" r="1" fill="#fde68a"/>
      <line x1="11" y1="17" x2="17" y2="17" stroke="#fde68a" stroke-width="1.2" stroke-linecap="round"/>
      <g class="clapper-arm">
        <path d="M3 6.5h18l-1.5 3.5H3z" fill="rgba(251, 191, 36, 0.3)" stroke="#fbbf24" stroke-width="1.4" stroke-linejoin="round"/>
        <line x1="6.5" y1="6.5" x2="8.5" y2="10" stroke="#fef08a" stroke-width="1.4"/>
        <line x1="11.5" y1="6.5" x2="13.5" y2="10" stroke="#fef08a" stroke-width="1.4"/>
        <line x1="16.5" y1="6.5" x2="18.5" y2="10" stroke="#fef08a" stroke-width="1.4"/>
      </g>
    </svg>`
  },
  '杂谈': {
    badgeClass: 'badge-chat',
    iconSvg: `<svg class="game-badge-icon badge-icon-chat" viewBox="0 0 24 24" fill="none">
      <path class="chat-bubble-back" d="M14 4h-4a6 6 0 0 0-6 6c0 1.9.9 3.6 2.3 4.7L5.5 18l3.6-1.2c.3.1.6.1.9.1h4a6 6 0 0 0 6-6 6 6 0 0 0-6-6z" fill="rgba(52, 211, 153, 0.15)" stroke="rgba(52, 211, 153, 0.5)" stroke-width="1.2" stroke-linejoin="round"/>
      <g class="chat-bubble-front">
        <path d="M14 8h-4a5 5 0 0 0-5 5c0 1.6.7 3 1.9 3.9L6 20l3.1-1c.3.1.6.1.9.1h4a5 5 0 0 0 5-5 5 5 0 0 0-5-5z" fill="rgba(52, 211, 153, 0.28)" stroke="#34d399" stroke-width="1.4" stroke-linejoin="round"/>
        <circle class="chat-dot chat-dot-1" cx="9.5" cy="13" r="1.1" fill="#ecfdf5"/>
        <circle class="chat-dot chat-dot-2" cx="12" cy="13" r="1.1" fill="#ecfdf5"/>
        <circle class="chat-dot chat-dot-3" cx="14.5" cy="13" r="1.1" fill="#ecfdf5"/>
      </g>
    </svg>`
  }
};

function parseTitleCategory(rawTitle) {
  if (!rawTitle) return { hasCategory: false, cleanTitle: '' };
  const str = String(rawTitle).trim();
  const match = str.match(/^\s*[【\[](游戏|观影|杂谈)[】\]]\s*(.*)$/);
  if (!match) {
    return { hasCategory: false, cleanTitle: str };
  }
  const category = match[1];
  const remaining = match[2].trim();
  return {
    hasCategory: true,
    category,
    cleanTitle: remaining || category,
    config: CATEGORY_BADGE_CONFIG[category]
  };
}

// DOM renderer
function updateDisplay() {
  const elDomain = document.getElementById('brandDomain');
  const elDomainBay = document.querySelector('.brand-domain-bay');
  const elTitle = document.getElementById('gameTitle');
  const elBadge = document.getElementById('gameBadge');
  const elBadgeIcon = document.getElementById('gameBadgeIcon');
  const elBadgeText = document.getElementById('gameBadgeText');

  const rawDomain = state.brandDomain ? String(state.brandDomain).trim() : '';
  const isDomainEmpty = !rawDomain || rawDomain.toLowerCase() === 'none';

  document.body.classList.toggle('domain-empty', isDomainEmpty);
  if (elDomainBay) {
    elDomainBay.classList.toggle('hidden', isDomainEmpty);
    elDomainBay.style.display = isDomainEmpty ? 'none' : 'flex';
  }
  if (elDomain) {
    elDomain.textContent = isDomainEmpty ? '' : rawDomain;
  }

  const parsed = parseTitleCategory(state.gameTitle);

  if (parsed.hasCategory && parsed.config) {
    if (elBadge) {
      elBadge.className = `game-badge ${parsed.config.badgeClass}`;
      elBadge.style.display = 'inline-flex';
    }
    if (elBadgeIcon) {
      elBadgeIcon.innerHTML = parsed.config.iconSvg;
    }
    if (elBadgeText) {
      elBadgeText.textContent = parsed.category;
    }
    if (elTitle) {
      elTitle.textContent = parsed.cleanTitle;
    }
  } else {
    if (elBadge) {
      elBadge.style.display = 'none';
      elBadge.className = 'game-badge';
    }
    if (elTitle) {
      elTitle.textContent = parsed.cleanTitle;
    }
  }
}

// Clock & calendar tick with vertical roll ticker animation
function initClock() {
  const elClock = document.getElementById('clockDigits');
  const elSeconds = document.getElementById('clockSeconds');
  const elCalendar = document.getElementById('dateCalendar');
  const elDay = document.getElementById('dateDay');

  const daysOfWeekZh = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'];
  const daysOfWeekEn = ['SUN', 'MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT'];
  let lastTimeStr = '';
  let lastSecStr = '';

  function rollTo(element, newValue, duration = 300) {
    if (!element) return;
    let track = element.querySelector('.roll-track');
    if (!track) {
      const currentVal = element.textContent.trim();
      element.innerHTML = `<div class="roll-track"><span class="roll-item">${currentVal}</span></div>`;
      track = element.querySelector('.roll-track');
    }

    const currentItem = track.firstElementChild;
    if (currentItem && currentItem.textContent === newValue) return;

    // Append incoming number below
    const nextItem = document.createElement('span');
    nextItem.className = 'roll-item';
    nextItem.textContent = newValue;
    track.appendChild(nextItem);

    // Smooth vertical roll transition
    track.style.transition = `transform ${duration}ms cubic-bezier(0.18, 0.9, 0.25, 1)`;
    track.style.transform = 'translateY(-50%)';

    const onEnd = () => {
      track.removeEventListener('transitionend', onEnd);
      track.style.transition = 'none';
      track.style.transform = 'translateY(0)';
      if (track.children.length > 1) {
        track.removeChild(track.children[0]);
      }
    };
    track.addEventListener('transitionend', onEnd, { once: true });
  }

  function tick() {
    const now = new Date();
    
    const hh = String(now.getHours()).padStart(2, '0');
    const mm = String(now.getMinutes()).padStart(2, '0');
    const ss = String(now.getSeconds()).padStart(2, '0');
    const timeStr = `${hh}:${mm}`;

    if (ss !== lastSecStr) {
      lastSecStr = ss;
      rollTo(elSeconds, ss, 280);
    }

    if (timeStr !== lastTimeStr) {
      lastTimeStr = timeStr;
      rollTo(elClock, timeStr, 400);
    }

    const month = String(now.getMonth() + 1).padStart(2, '0');
    const day = String(now.getDate()).padStart(2, '0');
    if (elCalendar) elCalendar.textContent = `${month}.${day}`;
    const days = state.dayLang === 'en' ? daysOfWeekEn : daysOfWeekZh;
    if (elDay) elDay.textContent = days[now.getDay()];
  }

  tick();
  setInterval(tick, 250); // Sample at 4Hz for zero-latency response
}

// Audio spectrum VU meter: uses real-time WASAPI 12-band FFT from OBS bridge when active,
// falling back smoothly to organic harmonic wave simulation when standalone.
function initVuMeter() {
  const fills = document.querySelectorAll('.vu-bar-fill');
  const peaks = document.querySelectorAll('.vu-bar-peak');
  if (!fills || fills.length === 0) return;

  const barCount = fills.length;
  const currentScales = new Float32Array(barCount).fill(0.12);
  const targetScales = new Float32Array(barCount).fill(0.12);
  const peakScales = new Float32Array(barCount).fill(0.12);
  const peakHoldCounters = new Int16Array(barCount).fill(0);

  let phase = 0;
  let beatTimer = 0;

  function isRealSpectrumLive() {
    if (state.vuMode === 'simulated') return false;
    return state.realSpectrum.active && (performance.now() - state.realSpectrum.lastFrameAt) < 800;
  }

  function sampleRealBand(barIndex) {
    const src = state.realSpectrum.bands;
    const srcLen = src.length;
    const start = Math.floor((barIndex * srcLen) / barCount);
    const end = Math.max(start + 1, Math.floor(((barIndex + 1) * srcLen) / barCount));
    let sum = 0;
    let peak = 0;
    for (let k = start; k < end; k++) {
      const v = src[k] || 0;
      sum += v;
      if (v > peak) peak = v;
    }
    const avg = sum / (end - start);
    return peak * 0.65 + avg * 0.35;
  }

  function updateTargets() {
    if (isRealSpectrumLive()) {
      for (let i = 0; i < barCount; i++) {
        targetScales[i] = Math.max(0.06, Math.min(0.98, sampleRealBand(i)));
      }
      return;
    }

    if (state.vuMode === 'real') {
      for (let i = 0; i < barCount; i++) {
        targetScales[i] = 0.06;
      }
      return;
    }

    phase += 0.08;
    beatTimer++;
    const beat = Math.sin(beatTimer * 0.05) > 0.72 ? 0.35 : 0;

    for (let i = 0; i < barCount; i++) {
      // Frequency weighting: heavy resonant bass on left, agile flutter on right
      const freqFactor = 1 - (i / barCount) * 0.42;
      const wave1 = Math.sin(phase + i * 0.58);
      const wave2 = Math.cos(phase * 1.5 + i * 0.88);
      const noise = (Math.random() - 0.5) * 0.22;

      const energy = (wave1 * 0.34 + wave2 * 0.24 + noise + 0.48) * freqFactor + beat;
      targetScales[i] = Math.max(0.1, Math.min(0.96, energy));
    }
  }

  setInterval(updateTargets, 33);

  function renderLoop() {
    const realLive = isRealSpectrumLive();
    const attack = realLive ? 0.48 : 0.32;
    const decay = realLive ? 0.16 : 0.088;

    for (let i = 0; i < barCount; i++) {
      const target = realLive
        ? Math.max(0.06, Math.min(0.98, sampleRealBand(i)))
        : targetScales[i];
      const current = currentScales[i];

      // Fast attack (rise), smooth damped decay (fall)
      const lerpFactor = target > current ? attack : decay;
      currentScales[i] += (target - current) * lerpFactor;
      const cur = currentScales[i];

      fills[i].style.transform = `scaleY(${cur.toFixed(3)})`;

      if (peaks[i]) {
        if (cur > peakScales[i]) {
          peakScales[i] = cur;
          peakHoldCounters[i] = realLive ? 10 : 12;
        } else {
          if (peakHoldCounters[i] > 0) {
            peakHoldCounters[i]--;
          } else {
            // Gravitational fall
            peakScales[i] = Math.max(cur, peakScales[i] - (realLive ? 0.02 : 0.016));
          }
        }
        const maxH = document.body.classList.contains('mode-full') ? 48 : 32;
        const peakPx = Math.min(maxH - 2.5, Math.max(2.5, peakScales[i] * maxH));
        peaks[i].style.bottom = `${peakPx.toFixed(1)}px`;
      }
    }
    requestAnimationFrame(renderLoop);
  }

  requestAnimationFrame(renderLoop);
}

// Infinite seamless marquee renderer
function renderSeamlessNotices() {
  const elTrack = document.getElementById('noticeTrack');
  if (!elTrack) return;

  const notices = state.notices && state.notices.length > 0 
    ? state.notices 
    : ["✨ Welcome to the stream!"];

  function makeItemHtml(text) {
    return `<span class="notice-item">${text}<span class="notice-separator"><svg class="sparkle-icon" viewBox="0 0 24 24"><path d="M12 0C12 6.627 6.627 12 0 12c6.627 0 12 5.373 12 12 0-6.627 5.373-12 12-12-6.627 0-12-5.373-12-12z"/></svg></span></span>`;
  }

  let baseHtml = notices.map(makeItemHtml).join('');

  if (notices.length < 3) {
    baseHtml = baseHtml + baseHtml;
  }

  // Dual-buffer cloning: Track A + Track B for seamless loop
  elTrack.innerHTML = baseHtml + baseHtml;

  requestAnimationFrame(() => {
    const totalWidth = elTrack.scrollWidth;
    const halfWidth = totalWidth / 2;
    // Maintain a smooth translation velocity (~65px/s)
    const duration = Math.max(18, halfWidth / 65);
    elTrack.style.animationDuration = `${duration}s`;
  });
}

function initNotices() {
  renderSeamlessNotices();
}

// Inter-window BroadcastChannel listener
function initSyncListener() {
  channel.onmessage = (event) => {
    const data = event.data;
    if (!data) return;

    if (data.brandDomain !== undefined) state.brandDomain = data.brandDomain;
    if (data.gameTitle !== undefined) state.gameTitle = data.gameTitle;
    if (data.notices && Array.isArray(data.notices)) {
      state.notices = data.notices;
      renderSeamlessNotices();
    }
    if (data.themeEffect !== undefined) {
      setThemeEffect(data.themeEffect);
    }
    if (data.layoutMode !== undefined) {
      setLayoutMode(data.layoutMode);
    }
    if (data.sceneName !== undefined) {
      lastEvaluatedScene = '';
      evaluateSceneName(data.sceneName);
    }
    if (data.overlayOpacity !== undefined) {
      setOverlayOpacity(data.overlayOpacity);
    }
    if (data.musicMode !== undefined) {
      state.musicMode = normalizeMusicMode(data.musicMode);
    }
    if (data.lyricsPreference !== undefined) {
      state.lyricsPreference = normalizeLyricsMode(data.lyricsPreference);
    }
    if (data.musicApi !== undefined && String(data.musicApi).trim()) {
      state.musicApi = String(data.musicApi).trim();
    }
    if (data.musicOffsetMs !== undefined) {
      const parsed = parseInt(data.musicOffsetMs, 10);
      if (!Number.isNaN(parsed)) state.musicOffsetMs = parsed;
    }
    if (data.musicPreview !== undefined) {
      if (data.musicPreview && data.musicPreview.title) {
        state.music.manualOverride = true;
        state.music.active = true;
        state.music.status = data.musicPreview.status || 'playing';
        state.music.title = data.musicPreview.title;
        state.music.artist = data.musicPreview.artist || '';
        state.music.coverUrl = data.musicPreview.coverUrl || '';
        state.music.manualLyric = data.musicPreview.lyric || '';
        state.music.manualTrans = data.musicPreview.trans || '';
      } else {
        state.music.manualOverride = false;
        state.music.manualLyric = '';
        state.music.manualTrans = '';
      }
    }
    if (data.musicControlAction === 'reset') {
      sendBridgeControl('reset');
    }

    updateDisplay();
    renderMusicIsland();
  };
}

// In-browser quick setting drawer
function initDrawer() {
  const drawer = document.getElementById('quickDrawer');
  if (!drawer) return;

  window.addEventListener('keydown', (e) => {
    if (e.target.tagName === 'INPUT' || e.target.tagName === 'TEXTAREA' || e.target.tagName === 'SELECT') return;
    if (e.key.toLowerCase() === 'c') {
      drawer.classList.toggle('active');
      if (drawer.classList.contains('active')) {
        const inputDomain = document.getElementById('inputDomain');
        if (inputDomain) inputDomain.value = state.brandDomain;
        document.getElementById('inputGame').value = state.gameTitle;
        document.getElementById('inputNotice').value = state.notices.join(' || ');
        const selectEffect = document.getElementById('inputEffect');
        if (selectEffect) selectEffect.value = state.themeEffect;
        const selectMode = document.getElementById('inputMode');
        if (selectMode) selectMode.value = state.layoutMode;
        const selectMusic = document.getElementById('inputMusic');
        if (selectMusic) selectMusic.value = state.musicMode === 'off' ? 'off' : 'auto';
        const selectLyrics = document.getElementById('inputLyrics');
        if (selectLyrics) selectLyrics.value = state.lyricsPreference;
        const inputMusicApi = document.getElementById('inputMusicApi');
        if (inputMusicApi) inputMusicApi.value = state.musicApi;
        const inputMusicOffset = document.getElementById('inputMusicOffset');
        if (inputMusicOffset) inputMusicOffset.value = String(state.musicOffsetMs);
        const inputOpacity = document.getElementById('inputOverlayOpacity');
        const inputOpacityVal = document.getElementById('inputOpacityVal');
        if (inputOpacity) {
          const pct = Math.round((state.overlayOpacity ?? 0.68) * 100);
          inputOpacity.value = String(pct);
          if (inputOpacityVal) inputOpacityVal.textContent = `${pct}%`;
        }
      }
    }
  });

  const inputOpacityLive = document.getElementById('inputOverlayOpacity');
  const inputOpacityValLive = document.getElementById('inputOpacityVal');
  if (inputOpacityLive) {
    inputOpacityLive.addEventListener('input', (e) => {
      const pct = Number(e.target.value);
      if (inputOpacityValLive) inputOpacityValLive.textContent = `${pct}%`;
      setOverlayOpacity(pct / 100);
    });
  }

  const btnApply = document.getElementById('btnDrawerApply');
  const btnClose = document.getElementById('btnDrawerClose');
  const btnSyncLyrics = document.getElementById('btnDrawerSyncLyrics');

  if (btnSyncLyrics) {
    btnSyncLyrics.addEventListener('click', () => {
      sendBridgeControl('reset');
    });
  }

  if (btnApply) {
    btnApply.addEventListener('click', () => {
      const inputDomain = document.getElementById('inputDomain');
      if (inputDomain && inputDomain.value.trim()) {
        state.brandDomain = inputDomain.value.trim();
      }
      state.gameTitle = document.getElementById('inputGame').value;
      
      const noticesRaw = document.getElementById('inputNotice').value;
      if (noticesRaw) {
        state.notices = noticesRaw.split('||').map(s => s.trim()).filter(Boolean);
        renderSeamlessNotices();
      }

      const selectEffect = document.getElementById('inputEffect');
      if (selectEffect) {
        setThemeEffect(selectEffect.value);
      }

      const selectMode = document.getElementById('inputMode');
      if (selectMode) {
        setLayoutMode(selectMode.value);
      }

      const selectMusic = document.getElementById('inputMusic');
      if (selectMusic) {
        state.musicMode = normalizeMusicMode(selectMusic.value);
      }

      const selectLyrics = document.getElementById('inputLyrics');
      if (selectLyrics) {
        state.lyricsPreference = normalizeLyricsMode(selectLyrics.value);
      }

      const inputMusicApi = document.getElementById('inputMusicApi');
      if (inputMusicApi && inputMusicApi.value.trim()) {
        state.musicApi = inputMusicApi.value.trim();
      }

      const inputMusicOffset = document.getElementById('inputMusicOffset');
      if (inputMusicOffset) {
        const parsed = parseInt(inputMusicOffset.value, 10);
        if (!Number.isNaN(parsed)) state.musicOffsetMs = parsed;
      }
      
      updateDisplay();
      renderMusicIsland();
      drawer.classList.remove('active');
    });
  }

  if (btnClose) {
    btnClose.addEventListener('click', () => drawer.classList.remove('active'));
  }
}

// ================= Multi-Theme Hanging Decor & Bespoke Stage FX =================
function initHangingDecor(theme) {
  const container = document.getElementById('festiveLights');
  if (!container) return;

  container.innerHTML = '';
  // Garland string lights are specifically tailored for 'lights' and 'both'
  if (theme !== 'lights' && theme !== 'both') return;

  const swagCount = 5;
  const bulbsPerSwag = 7;
  const totalItems = swagCount * bulbsPerSwag;
  const maxSag = 24;

  // 1. Build SVG Swag Wire across the top overlay
  const wireSvg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  wireSvg.setAttribute('class', 'festive-wire-svg');
  wireSvg.setAttribute('viewBox', '0 0 1000 48');
  wireSvg.setAttribute('preserveAspectRatio', 'none');

  let pathD = 'M 0,6';
  const swagWidthRatio = 1000 / swagCount;
  for (let s = 0; s < swagCount; s++) {
    const startX = s * swagWidthRatio;
    const endX = (s + 1) * swagWidthRatio;
    const midX = (startX + endX) / 2;
    pathD += ` Q ${midX},${6 + maxSag} ${endX},6`;
  }

  const wirePath = document.createElementNS('http://www.w3.org/2000/svg', 'path');
  wirePath.setAttribute('d', pathD);
  wirePath.setAttribute('class', 'festive-wire-path');
  wireSvg.appendChild(wirePath);
  container.appendChild(wireSvg);

  // 2. Build Cozy Glass Bulbs
  const track = document.createElement('div');
  track.className = 'festive-bulbs-track';

  const lightColors = ['color-gold', 'color-ruby', 'color-emerald', 'color-sapphire', 'color-amethyst'];

  for (let i = 0; i < totalItems; i++) {
    const posInSwag = (i % bulbsPerSwag) / (bulbsPerSwag - 1);
    const sagY = Math.sin(posInSwag * Math.PI) * maxSag;
    const delay = `${-(i * 0.22).toFixed(2)}s`;

    const socket = document.createElement('div');
    socket.style.top = `${sagY.toFixed(1)}px`;
    socket.style.animationDelay = delay;

    const colorClass = lightColors[i % lightColors.length];
    socket.className = `festive-bulb-socket ${colorClass}`;
    socket.innerHTML = `
      <div class="bulb-wire"></div>
      <div class="bulb-cap"></div>
      <div class="bulb-glass" style="animation-delay: ${-(i * 0.35).toFixed(2)}s;"></div>
    `;

    track.appendChild(socket);
  }

  container.appendChild(track);
}

class AtmosphereParticleFX {
  constructor(canvas) {
    this.canvas = canvas;
    this.ctx = canvas.getContext('2d');
    this.particles = [];
    this.active = false;
    this.animId = null;
    this.mode = 'none';
    this.tick = 0;
    this.resize();
    window.addEventListener('resize', () => this.resize());
  }

  resize() {
    this.canvas.width = 3840;
    this.canvas.height = 2160;
  }

  setMode(mode) {
    this.mode = mode;
    if (['snow', 'both', 'newyear', 'romantic'].includes(mode)) {
      this.start();
    } else {
      this.stop();
    }
  }

  start() {
    this.active = true;
    this.particles = [];
    this.tick = 0;

    let count = 90;
    if (this.mode === 'romantic') count = 140;
    else if (this.mode === 'newyear') count = 110;

    for (let i = 0; i < count; i++) {
      if (this.mode === 'romantic') {
        // Multi-layered Falling Sakura Petals (Hanafubuki) & Soft Starlight Bokeh
        const isSparkle = i % 7 === 0;
        const depth = Math.random(); // 0: far/small/gentle, 1: foreground/large
        const baseW = 11 + depth * 15; // 11 to 26px
        const baseH = 15 + depth * 19; // 15 to 34px
        this.particles.push({
          x: Math.random() * 3840,
          y: Math.random() * 2160,
          w: baseW,
          h: baseH,
          depth: depth,
          speedY: 0.9 + depth * 1.6 + Math.random() * 0.4,
          speedX: 0.6 + depth * 0.9 + Math.random() * 0.5,
          swayAmp: 1.4 + depth * 1.8,
          windPhase: Math.random() * Math.PI * 2,
          windSpeed: Math.random() * 0.022 + 0.01,
          rotZ: Math.random() * Math.PI * 2,
          rotSpeedZ: (Math.random() - 0.5) * 0.045,
          pitchAngle: Math.random() * Math.PI * 2,
          pitchSpeed: Math.random() * 0.038 + 0.016,
          rollAngle: Math.random() * Math.PI * 2,
          rollSpeed: Math.random() * 0.028 + 0.012,
          alpha: (0.42 + depth * 0.5) * (Math.random() * 0.3 + 0.7),
          colorTier: i % 3,
          isSparkle: isSparkle
        });
      } else if (this.mode === 'newyear') {
        // Golden Foil Flecks & Celebration Embers
        const isEmber = i % 3 === 0;
        this.particles.push({
          x: Math.random() * 3840,
          y: Math.random() * 2160,
          size: isEmber ? Math.random() * 3 + 1.5 : Math.random() * 6 + 3,
          speedY: isEmber ? -(Math.random() * 1.4 + 0.8) : (Math.random() * 1.6 + 1.0),
          speedX: (Math.random() - 0.5) * 1.2,
          rot: Math.random() * Math.PI * 2,
          rotSpeed: (Math.random() - 0.5) * 0.05,
          alpha: Math.random() * 0.7 + 0.3,
          isEmber: isEmber,
          color: isEmber 
            ? (i % 2 === 0 ? '#ef4444' : '#f59e0b') 
            : (i % 4 === 0 ? '#fde047' : '#fbbf24')
        });
      } else {
        // Winter Snowfall
        this.particles.push({
          x: Math.random() * 3840,
          y: Math.random() * 2160,
          radius: Math.random() * 2.8 + 1.2,
          speedY: Math.random() * 1.4 + 0.8,
          alpha: Math.random() * 0.65 + 0.3,
          windPhase: Math.random() * Math.PI * 2,
          windSpeed: Math.random() * 0.015 + 0.008
        });
      }
    }

    if (!this.animId) {
      this.render();
    }
  }

  stop() {
    this.active = false;
    if (this.animId) {
      cancelAnimationFrame(this.animId);
      this.animId = null;
    }
    this.ctx.clearRect(0, 0, this.canvas.width, this.canvas.height);
  }

  render() {
    if (!this.active) return;
    const ctx = this.ctx;
    this.tick++;
    ctx.clearRect(0, 0, 3840, 2160);

    for (let i = 0; i < this.particles.length; i++) {
      const p = this.particles[i];

      if (this.mode === 'romantic') {
        p.windPhase += p.windSpeed;
        p.rotZ += p.rotSpeedZ;
        p.pitchAngle += p.pitchSpeed;
        p.rollAngle += p.rollSpeed;

        // Flutter effect: falls slightly faster when slicing the wind, drifts slower when flat
        const flutter = 0.8 + 0.4 * Math.abs(Math.sin(p.pitchAngle));
        p.y += p.speedY * flutter;
        p.x += p.speedX + Math.sin(p.windPhase) * p.swayAmp;

        if (p.y > 2190) {
          p.y = -30;
          p.x = Math.random() * 3840;
        }
        if (p.x > 3880) p.x = -30;
        else if (p.x < -30) p.x = 3880;

        ctx.save();
        ctx.translate(p.x, p.y);
        ctx.rotate(p.rotZ);

        if (p.isSparkle) {
          // Warm romantic starlight dust / ambient blossom pollen
          ctx.beginPath();
          ctx.arc(0, 0, 2.2 + p.depth * 1.5, 0, Math.PI * 2);
          ctx.fillStyle = `rgba(254, 205, 211, ${p.alpha * 0.9})`;
          ctx.shadowColor = '#fb7185';
          ctx.shadowBlur = 12;
          ctx.fill();
        } else {
          // 3D Pitch & Roll True Sakura Petal with Notched Tip
          const scaleY = Math.cos(p.pitchAngle);
          const scaleX = Math.cos(p.rollAngle);
          ctx.scale(Math.abs(scaleX) < 0.12 ? 0.12 : scaleX, Math.abs(scaleY) < 0.12 ? 0.12 : scaleY);

          const hw = p.w * 0.5;
          const hh = p.h * 0.5;

          ctx.beginPath();
          ctx.moveTo(0, hh);
          // Left lobe curving out and up to notch tip
          ctx.bezierCurveTo(-hw * 0.92, hh * 0.58, -hw * 1.08, -hh * 0.22, -hw * 0.45, -hh);
          // Heart-shaped notch indent
          ctx.quadraticCurveTo(0, -hh * 0.65, hw * 0.45, -hh);
          // Right lobe curving down to base
          ctx.bezierCurveTo(hw * 1.08, -hh * 0.22, hw * 0.92, hh * 0.58, 0, hh);
          ctx.closePath();

          // Delicate multi-tone blossom gradient
          const grad = ctx.createLinearGradient(0, hh, 0, -hh);
          if (p.colorTier === 0) {
            grad.addColorStop(0, `rgba(255, 241, 242, ${p.alpha * 0.95})`);
            grad.addColorStop(0.45, `rgba(251, 207, 232, ${p.alpha * 0.9})`);
            grad.addColorStop(1, `rgba(244, 114, 182, ${p.alpha})`);
          } else if (p.colorTier === 1) {
            grad.addColorStop(0, `rgba(255, 255, 255, ${p.alpha})`);
            grad.addColorStop(0.5, `rgba(254, 226, 226, ${p.alpha * 0.9})`);
            grad.addColorStop(1, `rgba(251, 113, 133, ${p.alpha * 0.88})`);
          } else {
            grad.addColorStop(0, `rgba(253, 232, 238, ${p.alpha * 0.92})`);
            grad.addColorStop(0.5, `rgba(244, 63, 94, ${p.alpha * 0.86})`);
            grad.addColorStop(1, `rgba(225, 29, 72, ${p.alpha * 0.95})`);
          }

          ctx.fillStyle = grad;
          ctx.shadowColor = 'rgba(251, 113, 133, 0.4)';
          ctx.shadowBlur = p.depth > 0.6 ? 10 : 5;
          ctx.fill();
        }
        ctx.restore();

      } else if (this.mode === 'newyear') {
        p.rot += p.rotSpeed;
        p.y += p.speedY;
        p.x += p.speedX + Math.sin(this.tick * 0.02 + i) * 0.4;

        if (p.isEmber) {
          if (p.y < -20) {
            p.y = 2180;
            p.x = Math.random() * 3840;
          }
        } else {
          if (p.y > 2180) {
            p.y = -20;
            p.x = Math.random() * 3840;
          }
        }
        if (p.x > 3860) p.x = -20;
        else if (p.x < -20) p.x = 3860;

        ctx.save();
        ctx.translate(p.x, p.y);
        ctx.rotate(p.rot);

        ctx.beginPath();
        if (p.isEmber) {
          ctx.arc(0, 0, p.size, 0, Math.PI * 2);
          ctx.fillStyle = p.color;
          ctx.shadowColor = p.color;
          ctx.shadowBlur = 12;
        } else {
          // Gilded gold foil diamond
          ctx.rect(-p.size * 0.5, -p.size * 0.5, p.size, p.size * 0.7);
          ctx.fillStyle = p.color;
          ctx.shadowColor = '#f59e0b';
          ctx.shadowBlur = 8;
        }
        ctx.fill();
        ctx.restore();

      } else {
        // Winter Snowfall
        p.windPhase += p.windSpeed;
        p.y += p.speedY;
        p.x += Math.sin(p.windPhase) * 0.85;

        if (p.y > 2180) {
          p.y = -20;
          p.x = Math.random() * 3840;
        }
        if (p.x > 3860) p.x = -20;
        else if (p.x < -20) p.x = 3860;

        ctx.beginPath();
        ctx.arc(p.x, p.y, p.radius, 0, Math.PI * 2);
        ctx.fillStyle = `rgba(255, 255, 255, ${p.alpha})`;
        ctx.shadowColor = 'rgba(255, 255, 255, 0.7)';
        ctx.shadowBlur = 6;
        ctx.fill();
      }
    }

    this.animId = requestAnimationFrame(() => this.render());
  }
}

function initAtmosphere() {
  const canvas = document.getElementById('snowCanvas');
  if (canvas) {
    atmosphereInstance = new AtmosphereParticleFX(canvas);
  }
  initHangingDecor(state.themeEffect);
}

function setThemeEffect(effect) {
  const valid = ['none', 'lights', 'snow', 'both', 'newyear', 'halloween', 'romantic'];
  const mode = valid.includes(effect) ? effect : 'none';
  state.themeEffect = mode;

  document.body.classList.remove(
    'effect-lights', 'effect-snow', 'effect-both',
    'effect-newyear', 'effect-halloween', 'effect-romantic'
  );
  if (mode !== 'none') {
    document.body.classList.add(`effect-${mode}`);
  }

  initHangingDecor(mode);

  if (atmosphereInstance) {
    atmosphereInstance.setMode(mode);
  }

  const selectEl = document.getElementById('inputEffect');
  if (selectEl) selectEl.value = mode;
}

function setLayoutMode(mode) {
  if (!mode) return;
  const normalized = (mode.toLowerCase() === 'full') ? 'full' : 'light';

  // Guard against redundant DOM class thrashing and animation resets
  if (state.layoutMode === normalized && 
      document.body.classList.contains(`mode-${normalized}`)) {
    return;
  }

  state.layoutMode = normalized;

  document.body.classList.remove('mode-light', 'mode-full', 'mode-lite');
  document.body.classList.add(`mode-${normalized}`);
  if (normalized === 'light') {
    document.body.classList.add('mode-lite');
  }

  const selectEl = document.getElementById('inputMode');
  if (selectEl) selectEl.value = normalized;
}

let lastEvaluatedScene = '';

// Universal extractor supporting multiple OBS browser source event shapes & strings
function extractSceneName(data) {
  if (!data) return null;
  if (typeof data === 'string') return data.trim();
  if (typeof data === 'object') {
    const candidate = data.name || data.sceneName || data.current_program_scene ||
      (data.detail ? (typeof data.detail === 'string' ? data.detail : (data.detail.name || data.detail.sceneName)) : null) ||
      data.scene;
    if (typeof candidate === 'string') return candidate.trim();
  }
  return null;
}

// Evaluate scene name for automatic mode switching with zero-latency & anti-jitter
function evaluateSceneName(nameInput) {
  const sceneName = extractSceneName(nameInput);
  if (!sceneName) return;

  if (sceneName === lastEvaluatedScene) return;
  lastEvaluatedScene = sceneName;

  const lower = sceneName.toLowerCase();

  // Full mode markers: [full], 【full】, [全量], 【全量】, (full), （full）
  const isFull = lower.includes('[full]') || lower.includes('【full】') || 
                 lower.includes('[全量]') || lower.includes('【全量】') ||
                 lower.includes('(full)') || lower.includes('（full）');

  // Lite mode markers: [lite], 【lite】, [light], 【light】, [轻量], 【轻量】, (lite), （lite）
  const isLite = lower.includes('[lite]') || lower.includes('【lite】') || 
                 lower.includes('[light]') || lower.includes('【light】') ||
                 lower.includes('[轻量]') || lower.includes('【轻量】') ||
                 lower.includes('(lite)') || lower.includes('（lite）');

  if (isFull && !isLite) {
    setLayoutMode('full');
  } else if (isLite && !isFull) {
    setLayoutMode('light');
  }
}

// OBS Studio Native Scene Auto-Switch Engine
function initObsSceneAutoSwitch() {
  let obsCallbacksHooked = false;

  function hookObsStudioCallbacks() {
    if (obsCallbacksHooked || !window.obsstudio) return;
    obsCallbacksHooked = true;
    try {
      window.obsstudio.onSceneChange = function(scene) {
        const name = extractSceneName(scene);
        if (name) evaluateSceneName(name);
        else checkNativeScene();
      };
      window.obsstudio.onActiveChange = function() {
        checkNativeScene();
        setTimeout(checkNativeScene, 50);
      };
      window.obsstudio.onVisibilityChange = function() {
        checkNativeScene();
        setTimeout(checkNativeScene, 50);
      };
    } catch (e) {
      // Ignored if restricted
    }
  }

  function checkNativeScene() {
    if (window.obsstudio) {
      hookObsStudioCallbacks();
      if (typeof window.obsstudio.getCurrentScene === 'function') {
        try {
          window.obsstudio.getCurrentScene((scene) => {
            const name = extractSceneName(scene);
            if (name) {
              evaluateSceneName(name);
            }
          });
        } catch (e) {
          // Safe failover
        }
      }
    }
  }

  // 1. High-frequency bootstrap probes (0ms, 25ms, 60ms, 120ms, 250ms, 500ms, 1000ms)
  // Guarantees instant mode resolution as soon as OBS injects window.obsstudio
  [0, 25, 60, 120, 250, 500, 1000].forEach((delay) => {
    setTimeout(checkNativeScene, delay);
  });
  window.addEventListener('load', checkNativeScene);

  // 2. Real-time OBS Studio scene changed event (instantaneous event-driven response)
  window.addEventListener('obsSceneChanged', (event) => {
    const name = extractSceneName(event);
    if (name) {
      evaluateSceneName(name);
    } else {
      checkNativeScene();
    }
  });

  // 3. OBS transition & visibility lifecycle triggers (catches cutovers on transition start, cut & end)
  const lifecycleEvents = [
    'obsTransitionStarted',
    'obsTransitionEnded',
    'obsSourceVisibleChanged',
    'obsSourceActiveChanged',
    'obsSceneListChanged'
  ];
  lifecycleEvents.forEach((evtName) => {
    window.addEventListener(evtName, (event) => {
      const name = extractSceneName(event);
      if (name) {
        evaluateSceneName(name);
      }
      checkNativeScene();
      setTimeout(checkNativeScene, 40);
      setTimeout(checkNativeScene, 120);
      setTimeout(checkNativeScene, 260);
    });
  });

  // 4. Fast polling safeguard (250ms interval for near-instant fallback without CPU overhead)
  setInterval(checkNativeScene, 250);
}

// ================= NetEase Cloud Music & Optional Synced Lyrics Engine =================

function normalizeMusicMode(raw) {
  const val = String(raw || 'auto').trim().toLowerCase();
  if (val === '0' || val === 'off' || val === 'false' || val === 'none' || val === 'hide') return 'off';
  if (val === '1' || val === 'on' || val === 'true' || val === 'show') return 'on';
  return 'auto';
}

function normalizeLyricsMode(raw) {
  const val = String(raw || 'auto').trim().toLowerCase();
  if (val === '0' || val === 'off' || val === 'false' || val === 'none' || val === 'hide') return 'off';
  if (val === '2' || val === 'bilingual' || val === 'dual' || val === 'trans' || val === 'both') return 'bilingual';
  if (val === '1' || val === 'on' || val === 'true' || val === 'single' || val === 'show') return 'single';
  return 'auto';
}

// Runtime probe for discrete display transitions (guards Firefox bug 1882408)
let supportsDisplayTransition;
function canTransitionDisplay() {
  if (supportsDisplayTransition !== undefined) return supportsDisplayTransition;
  if (!window.CSS?.supports?.('transition-behavior', 'allow-discrete') || !document.body) {
    return false;
  }
  const probe = document.createElement('div');
  probe.style.cssText = 'transition: display 1s allow-discrete !important; display: block;';
  document.body.appendChild(probe);
  getComputedStyle(probe).display;
  probe.style.display = 'none';
  supportsDisplayTransition = getComputedStyle(probe).display === 'block';
  probe.remove();
  return supportsDisplayTransition;
}

function showAnimatedElement(el) {
  if (!el) return;
  el.removeAttribute('data-closing');
  if (el.hidden) {
    el.hidden = false;
  }
}

async function hideAnimatedElement(el) {
  if (!el || el.hidden || el.hasAttribute('data-closing')) return;
  if (canTransitionDisplay()) {
    el.hidden = true;
    return;
  }
  el.setAttribute('data-closing', '');
  const animations = typeof el.getAnimations === 'function' ? el.getAnimations() : [];
  if (animations.length > 0) {
    await Promise.race([
      Promise.allSettled(animations.map((a) => a.finished)),
      new Promise((r) => setTimeout(r, 600))
    ]);
  }
  if (el.hasAttribute('data-closing')) {
    el.removeAttribute('data-closing');
    el.hidden = true;
  }
}

let musicScrollObserver = null;

function applyOverflowScroll(viewportEl, innerEl, mode, preferredDurationSec, forceRestart) {
  if (!viewportEl || !innerEl) return;
  const viewW = viewportEl.clientWidth;
  const contentW = innerEl.scrollWidth;
  if (viewW <= 0) return;

  const overflow = Math.ceil(contentW - viewW);
  if (overflow > 3) {
    const dist = overflow + 8;
    let dur;
    if (mode === 'track') {
      // Calm ping-pong: two slow glides (~28px/s) plus generous start & end holds (min 14s cycle)
      const travelSec = (dist / 28) * 2;
      dur = Math.max(14.0, Math.min(32.0, travelSec / 0.5));
    } else {
      // Single-pass lyric scroll matched strictly to this line's remaining singing duration
      if (preferredDurationSec && preferredDurationSec > 0) {
        dur = Math.max(1.8, Math.min(14.0, preferredDurationSec));
      } else {
        dur = Math.max(2.6, Math.min(9.0, (dist / 48) / 0.74));
      }
    }

    const durStr = `${dur.toFixed(2)}s`;
    innerEl.style.setProperty('--scroll-dist', `-${dist}px`);
    innerEl.style.setProperty('--scroll-duration', durStr);
    viewportEl.style.setProperty('--scroll-duration', durStr);

    if (forceRestart && viewportEl.classList.contains('is-scrolling')) {
      viewportEl.classList.remove('is-scrolling');
      void viewportEl.offsetWidth;
    }
    viewportEl.classList.add('is-scrolling');
  } else {
    viewportEl.classList.remove('is-scrolling');
    innerEl.style.removeProperty('--scroll-dist');
    innerEl.style.removeProperty('--scroll-duration');
    viewportEl.style.removeProperty('--scroll-duration');
  }
}

let lastLyricSlotDurationSec = null;

function refreshMusicScrollStates(restartTrack = false, restartLyric = false) {
  requestAnimationFrame(() => {
    applyOverflowScroll(
      document.getElementById('musicTrackViewport'),
      document.getElementById('musicTrackText'),
      'track',
      null,
      restartTrack
    );
    applyOverflowScroll(
      document.getElementById('musicLyricViewport'),
      document.getElementById('musicLyricScroll'),
      'lyric',
      lastLyricSlotDurationSec,
      restartLyric
    );
  });
}

function initMusicTruncationObserver() {
  if (typeof ResizeObserver === 'undefined') return;
  musicScrollObserver = new ResizeObserver(() => {
    refreshMusicScrollStates(false, false);
  });
  const trackVp = document.getElementById('musicTrackViewport');
  const lyricVp = document.getElementById('musicLyricViewport');
  if (trackVp) musicScrollObserver.observe(trackVp);
  if (lyricVp) musicScrollObserver.observe(lyricVp);
}

function getEffectiveLyricsMode() {
  if (state.lyricsPreference !== 'auto') {
    return state.lyricsPreference;
  }
  return normalizeLyricsMode(state.music.bridgeLyricsMode || 'single');
}

function getInterpolatedMusicPositionMs() {
  const m = state.music;
  if (!m.active || m.timelineMode === 'unsynced') return 0;
  let pos = m.positionMs || 0;
  if (m.status === 'playing' && m.anchorPerfNow > 0) {
    pos += Math.max(0, performance.now() - m.anchorPerfNow);
  }
  if (m.timelineMode === 'tracked' && m.durationMs > 2000 && pos > m.durationMs + 1500) {
    pos = pos % m.durationMs;
  }
  return Math.max(0, pos + (m.bridgeOffsetMs || 0) + (state.musicOffsetMs || 0));
}

function findActiveLyricEntry(lyrics, timeMs) {
  if (!Array.isArray(lyrics) || lyrics.length === 0) return null;
  let low = 0;
  let high = lyrics.length - 1;
  let foundIdx = -1;
  while (low <= high) {
    const mid = (low + high) >> 1;
    if (lyrics[mid].t <= timeMs) {
      foundIdx = mid;
      low = mid + 1;
    } else {
      high = mid - 1;
    }
  }
  if (foundIdx < 0) return null;
  return { idx: foundIdx, line: lyrics[foundIdx] };
}

let lastRenderedLyricKey = '';

function renderMusicLyricsTick() {
  const m = state.music;
  const panel = document.getElementById('musicPanel');
  const lyricsRow = document.getElementById('musicLyricsRow');
  const lyricLineEl = document.getElementById('musicLyricLine');
  const lyricTransEl = document.getElementById('musicLyricTrans');
  if (!panel || !lyricsRow || !lyricLineEl || !lyricTransEl) return;

  // Keep current layout frozen intact while closing so lyrics never jump before the bay dissolves
  if (!panel.classList.contains('is-open')) return;

  const isPlaying = m.active && Boolean(m.title) && m.status === 'playing';
  if (!isPlaying && !m.manualOverride) return;

  const effectiveMode = getEffectiveLyricsMode();
  const shouldShowLyrics = state.musicMode !== 'off' && effectiveMode !== 'off';

  if (!shouldShowLyrics) {
    panel.classList.remove('has-lyrics');
    hideAnimatedElement(lyricsRow);
    lastRenderedLyricKey = '';
    return;
  }

  let mainText = '';
  let transText = '';
  let isHint = false;
  let slotDurationSec = null;

  if (m.manualOverride) {
    mainText = m.manualLyric || '';
    transText = effectiveMode === 'bilingual' ? (m.manualTrans || '') : '';
    if (!mainText) {
      panel.classList.remove('has-lyrics');
      hideAnimatedElement(lyricsRow);
      return;
    }
  } else if (m.lyricsStatus === 'loading') {
    mainText = '正在加载歌词…';
    isHint = true;
  } else if (m.lyricsStatus === 'nolyric') {
    mainText = '纯音乐 · 请欣赏';
    isHint = true;
  } else if (!Array.isArray(m.lyrics) || m.lyrics.length === 0) {
    panel.classList.remove('has-lyrics');
    hideAnimatedElement(lyricsRow);
    lastRenderedLyricKey = '';
    return;
  } else if (m.timelineMode === 'unsynced') {
    mainText = '切歌或重播后自动同步歌词';
    isHint = true;
  } else {
    const posMs = getInterpolatedMusicPositionMs();
    const active = findActiveLyricEntry(m.lyrics, posMs);
    if (active && active.line) {
      mainText = active.line.text || '';
      transText = effectiveMode === 'bilingual' ? (active.line.trans || '') : '';
      const nextLine = m.lyrics[active.idx + 1];
      if (nextLine && nextLine.t > posMs) {
        // Match exact remaining singing duration until the next line arrives
        slotDurationSec = Math.max(1.8, Math.min(14.0, (nextLine.t - posMs - 120) / 1000));
      } else if (nextLine && nextLine.t > active.line.t) {
        slotDurationSec = Math.max(1.8, Math.min(14.0, (nextLine.t - active.line.t - 120) / 1000));
      }
    } else {
      mainText = '♪ …';
      isHint = true;
    }
  }

  panel.classList.add('has-lyrics');
  showAnimatedElement(lyricsRow);

  const nextKey = `${isHint ? 'H' : 'L'}|${mainText}|${transText}`;
  if (nextKey !== lastRenderedLyricKey) {
    lastRenderedLyricKey = nextKey;
    lastLyricSlotDurationSec = slotDurationSec;
    lyricLineEl.textContent = mainText;
    lyricLineEl.classList.toggle('is-hint', isHint);

    // Subtle compositor entrance pulse on lyric line changes
    lyricLineEl.classList.remove('lyric-enter');
    void lyricLineEl.offsetWidth;
    lyricLineEl.classList.add('lyric-enter');

    if (transText) {
      lyricTransEl.textContent = transText;
      lyricTransEl.hidden = false;
    } else {
      lyricTransEl.textContent = '';
      lyricTransEl.hidden = true;
    }

    refreshMusicScrollStates(false, true);
  }
}

let lastRenderedTrackKey = '';
let lastRenderedCoverUrl = '';
let musicHideTimer = null;

function openMusicPanel(panel) {
  panel.setAttribute('aria-hidden', 'false');
  panel.classList.add('is-open', 'is-playing');
  document.body.classList.add('music-active');
}

function closeMusicPanel(panel) {
  panel.setAttribute('aria-hidden', 'true');
  panel.classList.remove('is-open', 'is-playing');
  document.body.classList.remove('music-active');
}

function renderMusicIsland() {
  const panel = document.getElementById('musicPanel');
  if (!panel) return;

  const m = state.music;
  // Auto-hide whenever nothing is actively playing (with brief debounce to prevent track-switch flicker)
  const shouldBeVisible = state.musicMode !== 'off' && m.active && Boolean(m.title) && m.status === 'playing';

  if (!shouldBeVisible) {
    if (state.musicMode === 'off') {
      if (musicHideTimer) { clearTimeout(musicHideTimer); musicHideTimer = null; }
      lastRenderedTrackKey = '';
      closeMusicPanel(panel);
      return;
    }
    if (panel.classList.contains('is-open') && !musicHideTimer) {
      musicHideTimer = setTimeout(() => {
        musicHideTimer = null;
        const stillStopped = !(state.musicMode !== 'off' && state.music.active && Boolean(state.music.title) && state.music.status === 'playing');
        if (stillStopped) {
          lastRenderedTrackKey = '';
          closeMusicPanel(panel);
        }
      }, 650);
    }
    return;
  }

  if (musicHideTimer) {
    clearTimeout(musicHideTimer);
    musicHideTimer = null;
  }

  openMusicPanel(panel);

  const titleEl = document.getElementById('musicTitle');
  const artistEl = document.getElementById('musicArtist');
  const sepEl = document.getElementById('musicArtistSep');

  const trackKey = `${m.title}|||${m.artist || ''}`;
  const trackChanged = trackKey !== lastRenderedTrackKey;
  lastRenderedTrackKey = trackKey;

  if (titleEl && titleEl.textContent !== m.title) {
    titleEl.textContent = m.title;
  }
  const hasArtist = Boolean(m.artist && m.artist.trim());
  if (artistEl) {
    artistEl.textContent = hasArtist ? m.artist : '';
    artistEl.hidden = !hasArtist;
  }
  if (sepEl) {
    sepEl.hidden = !hasArtist;
  }

  const coverImg = document.getElementById('musicCoverImg');
  const noteFallback = document.getElementById('musicNoteFallback');
  const discShell = document.getElementById('musicDiscShell');

  if (coverImg && noteFallback && discShell) {
    const nextCover = m.coverUrl || '';
    if (nextCover !== lastRenderedCoverUrl) {
      lastRenderedCoverUrl = nextCover;
      if (nextCover) {
        coverImg.onload = () => {
          coverImg.hidden = false;
          noteFallback.hidden = true;
          discShell.classList.add('has-cover');
        };
        coverImg.onerror = () => {
          coverImg.hidden = true;
          noteFallback.hidden = false;
          discShell.classList.remove('has-cover');
        };
        coverImg.src = nextCover;
      } else {
        coverImg.removeAttribute('src');
        coverImg.hidden = true;
        noteFallback.hidden = false;
        discShell.classList.remove('has-cover');
      }
    }
  }

  renderMusicLyricsTick();
  refreshMusicScrollStates(trackChanged, false);
}

function applyBridgePayload(payload) {
  if (!payload || typeof payload !== 'object') return;
  if (state.music.manualOverride) return;

  const m = state.music;
  const nowPerf = performance.now();

  if (payload.source === 'obs-ncm-bridge') {
    m.active = Boolean(payload.active && payload.title);
    m.status = payload.status || 'stopped';
    m.title = payload.title || '';
    m.artist = payload.artist || '';
    m.album = payload.album || '';
    m.songId = payload.songId || '';
    m.coverUrl = payload.coverUrl || '';
    m.durationMs = Number(payload.durationMs) || 0;
    m.positionMs = Number(payload.positionMs) || 0;
    m.anchorPerfNow = nowPerf;
    m.timelineMode = payload.timelineMode || 'unsynced';
    m.bridgeLyricsMode = payload.lyricsMode || 'single';
    m.bridgeOffsetMs = Number(payload.lyricOffsetMs) || 0;
    m.lyricsStatus = payload.lyricsStatus || 'idle';
    m.lyrics = Array.isArray(payload.lyrics) ? payload.lyrics : [];
  } else if (payload.title !== undefined) {
    // Compatibility fallback for OBS Tuna Webserver JSON schema
    const statusLower = String(payload.status || '').toLowerCase();
    m.active = Boolean(payload.title) && statusLower !== 'stopped';
    m.status = statusLower === 'playing' ? 'playing' : (statusLower === 'paused' ? 'paused' : 'stopped');
    m.title = String(payload.title || '');
    m.artist = Array.isArray(payload.artists)
      ? payload.artists.filter(Boolean).join(' / ')
      : String(payload.artist || '');
    m.coverUrl = payload.cover_url || payload.coverUrl || '';
    m.durationMs = Number(payload.duration) || 0;
    m.positionMs = Number(payload.progress) || 0;
    m.anchorPerfNow = nowPerf;
    m.timelineMode = m.durationMs > 0 ? 'smtc' : 'unsynced';
    m.lyrics = [];
    m.lyricsStatus = 'nolyric';
  }

  renderMusicIsland();
}

function sendBridgeControl(action, extraQuery = '') {
  try {
    const base = new URL(state.musicApi);
    const controlUrl = `${base.origin}/control?action=${encodeURIComponent(action)}${extraQuery}`;
    fetch(controlUrl, { cache: 'no-store' }).catch(() => {});
  } catch (e) {
    // Ignore malformed API URL
  }
}

function initMusicBridge() {
  initMusicTruncationObserver();
  renderMusicIsland();

  let failCount = 0;

  async function pollOnce() {
    if (state.musicMode === 'off' || state.music.manualOverride) {
      setTimeout(pollOnce, 1200);
      return;
    }

    const controller = typeof AbortController !== 'undefined' ? new AbortController() : null;
    const timeoutId = controller ? setTimeout(() => controller.abort(), 1400) : null;

    try {
      const resp = await fetch(state.musicApi, {
        cache: 'no-store',
        signal: controller ? controller.signal : undefined
      });
      if (timeoutId) clearTimeout(timeoutId);
      if (!resp.ok) throw new Error('bridge_http_error');
      const data = await resp.json();
      failCount = 0;
      applyBridgePayload(data);
    } catch (err) {
      if (timeoutId) clearTimeout(timeoutId);
      failCount = Math.min(failCount + 1, 10);
      if (failCount >= 3 && state.music.active && !state.music.manualOverride) {
        state.music.active = false;
        state.music.status = 'stopped';
        renderMusicIsland();
      }
    }

    const nextDelay = failCount === 0 ? 600 : (failCount < 3 ? 1200 : 2500);
    setTimeout(pollOnce, nextDelay);
  }

  pollOnce();
  initSpectrumStream();
  initOverlayBoundsSync();
  setInterval(renderMusicLyricsTick, 100);
}

// Stream live pixel-exact .overlay-container geometry to obs-ncm-bridge.lua
// so liquid-glass.shader auto-locks onto exact position, width, height & radius (even during animations)
function initOverlayBoundsSync() {
  const container = document.querySelector('.overlay-container');
  if (!container) return;

  let lastSentKey = '';
  let lastSentAt = 0;
  let rafTrackingUntil = 0;
  let rafId = null;

  function reportBounds(force = false) {
    const now = performance.now();
    if (!force && now - lastSentAt < 32) return;

    const rect = container.getBoundingClientRect();
    if (rect.width < 10 || rect.height < 10) return;

    const bodyW = document.body.clientWidth || 3840;
    const bodyH = document.body.clientHeight || 2160;
    const scaleX = 3840 / bodyW;
    const scaleY = 2160 / bodyH;

    const w = rect.width * scaleX;
    const h = rect.height * scaleY;
    const cx = (rect.left + rect.width * 0.5) * scaleX;
    const cy = (rect.top + rect.height * 0.5) * scaleY;
    const cs = getComputedStyle(container);
    const r = (parseFloat(cs.borderTopLeftRadius) || 20) * scaleX;

    const key = `${cx.toFixed(1)},${cy.toFixed(1)},${w.toFixed(1)},${h.toFixed(1)},${r.toFixed(1)}`;
    if (!force && key === lastSentKey) return;

    lastSentKey = key;
    lastSentAt = now;

    try {
      const base = new URL(state.musicApi);
      const url = `${base.origin}/overlay-bounds?cx=${cx.toFixed(1)}&cy=${cy.toFixed(1)}&w=${w.toFixed(1)}&h=${h.toFixed(1)}&r=${r.toFixed(1)}`;
      fetch(url, { cache: 'no-store' }).catch(() => {});
    } catch (e) {
      // Ignore malformed API URL
    }
  }

  function pumpTracking() {
    reportBounds(false);
    if (performance.now() < rafTrackingUntil) {
      rafId = requestAnimationFrame(pumpTracking);
    } else {
      rafId = null;
      reportBounds(false);
    }
  }

  function trackForMs(durationMs) {
    rafTrackingUntil = Math.max(rafTrackingUntil, performance.now() + durationMs);
    if (!rafId) {
      rafId = requestAnimationFrame(pumpTracking);
    }
  }

  if (typeof ResizeObserver !== 'undefined') {
    const ro = new ResizeObserver(() => {
      reportBounds(false);
      trackForMs(250);
    });
    ro.observe(container);
  }

  const mo = new MutationObserver(() => {
    trackForMs(750);
  });
  mo.observe(document.body, { attributes: true, attributeFilter: ['class'] });

  container.addEventListener('transitionstart', () => trackForMs(750));
  container.addEventListener('transitionend', () => reportBounds(false));

  const musicPanel = document.getElementById('musicPanel');
  if (musicPanel) {
    musicPanel.addEventListener('transitionstart', () => trackForMs(750));
    musicPanel.addEventListener('transitionend', () => reportBounds(false));
  }

  // Initial reports + lightweight periodic resync for newly added shader filters
  setTimeout(() => reportBounds(true), 120);
  setTimeout(() => reportBounds(true), 600);
  setInterval(() => reportBounds(true), 3000);
}

// Persistent 30Hz SSE stream from obs-ncm-bridge.lua for real-time 12-band WASAPI FFT spectrum
function initSpectrumStream() {
  if (typeof EventSource === 'undefined') return;
  let es = null;
  let currentUrl = '';
  let reconnectTimer = null;

  function getSpectrumUrl() {
    try {
      const base = new URL(state.musicApi);
      return `${base.origin}/spectrum-stream`;
    } catch (e) {
      return '';
    }
  }

  function closeStream() {
    if (es) {
      es.close();
      es = null;
    }
    state.realSpectrum.active = false;
  }

  function connect() {
    if (reconnectTimer) {
      clearTimeout(reconnectTimer);
      reconnectTimer = null;
    }
    if (state.vuMode === 'simulated') {
      closeStream();
      reconnectTimer = setTimeout(connect, 2000);
      return;
    }

    const url = getSpectrumUrl();
    if (!url) {
      reconnectTimer = setTimeout(connect, 3000);
      return;
    }

    closeStream();
    currentUrl = url;

    try {
      es = new EventSource(url);
      es.onmessage = (event) => {
        if (!event.data || event.data === 'null') {
          state.realSpectrum.active = false;
          return;
        }
        try {
          const bands = JSON.parse(event.data);
          if (Array.isArray(bands) && bands.length >= 12) {
            for (let i = 0; i < 12; i++) {
              state.realSpectrum.bands[i] = Number(bands[i]) || 0;
            }
            state.realSpectrum.active = true;
            state.realSpectrum.lastFrameAt = performance.now();
          }
        } catch (parseErr) {
          // Ignore malformed frame
        }
      };
      es.onerror = () => {
        closeStream();
        reconnectTimer = setTimeout(connect, 2500);
      };
    } catch (err) {
      closeStream();
      reconnectTimer = setTimeout(connect, 3000);
    }
  }

  // Reconnect automatically if user changes --music-api dynamically
  setInterval(() => {
    const expected = getSpectrumUrl();
    if (es && expected && expected !== currentUrl) {
      connect();
    }
  }, 2000);

  connect();
}

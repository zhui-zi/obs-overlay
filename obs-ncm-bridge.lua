--[[
  OBS Studio Native Bridge for NetEase Cloud Music (SMTC + Synced Lyrics)
  Zero external software required: add directly in OBS -> Tools -> Scripts.
  Exposes a local CORS-enabled JSON endpoint at http://127.0.0.1:<port>/now-playing
  for Gemini Aura OBS Overlay (https://github.com/zhui-zi/obs-overlay).
]]

local obs = obslua

local cfg = {
  enabled = true,
  port = 18630,
  lyrics_mode = "single", -- "off" | "single" | "bilingual"
  lyric_offset_ms = 0,
  ncm_only = true,
  reset_nonce = 0,
}

local bridge_state = {
  running = false,
  port = nil,
  proc_handle = nil,
  ps1_path = nil,
  cfg_path = nil,
}

-- Optional LuaJIT FFI for silent Win32 process creation (zero console flash)
local has_ffi, ffi = pcall(require, "ffi")
local win32_ready = false

if has_ffi and ffi.os == "Windows" then
  local ok_def = pcall(function()
    ffi.cdef[[
      typedef void* HANDLE;
      typedef unsigned long DWORD;
      typedef unsigned short WORD;
      typedef int BOOL;
      typedef unsigned char BYTE;
      typedef wchar_t WCHAR;

      typedef struct _STARTUPINFOW {
        DWORD  cb;
        WCHAR* lpReserved;
        WCHAR* lpDesktop;
        WCHAR* lpTitle;
        DWORD  dwX;
        DWORD  dwY;
        DWORD  dwXSize;
        DWORD  dwYSize;
        DWORD  dwXCountChars;
        DWORD  dwYCountChars;
        DWORD  dwFillAttribute;
        DWORD  dwFlags;
        WORD   wShowWindow;
        WORD   cbReserved2;
        BYTE*  lpReserved2;
        HANDLE hStdInput;
        HANDLE hStdOutput;
        HANDLE hStdError;
      } STARTUPINFOW;

      typedef struct _PROCESS_INFORMATION {
        HANDLE hProcess;
        HANDLE hThread;
        DWORD  dwProcessId;
        DWORD  dwThreadId;
      } PROCESS_INFORMATION;

      DWORD GetCurrentProcessId(void);
      int MultiByteToWideChar(unsigned int CodePage, DWORD dwFlags, const char* lpMultiByteStr, int cbMultiByte, WCHAR* lpWideCharStr, int cchWideChar);
      BOOL CreateProcessW(
        const WCHAR* lpApplicationName,
        WCHAR* lpCommandLine,
        void* lpProcessAttributes,
        void* lpThreadAttributes,
        BOOL bInheritHandles,
        DWORD dwCreationFlags,
        void* lpEnvironment,
        const WCHAR* lpCurrentDirectory,
        STARTUPINFOW* lpStartupInfo,
        PROCESS_INFORMATION* lpProcessInformation
      );
      BOOL TerminateProcess(HANDLE hProcess, unsigned int uExitCode);
      BOOL CloseHandle(HANDLE hObject);
      DWORD WaitForSingleObject(HANDLE hHandle, DWORD dwMilliseconds);
    ]]
  end)
  win32_ready = ok_def
end

local function utf8_to_wide(str)
  local CP_UTF8 = 65001
  local len = ffi.C.MultiByteToWideChar(CP_UTF8, 0, str, -1, nil, 0)
  if len <= 0 then return nil end
  local buf = ffi.new("WCHAR[?]", len)
  ffi.C.MultiByteToWideChar(CP_UTF8, 0, str, -1, buf, len)
  return buf
end

local function get_temp_dir()
  local dir = os.getenv("TEMP") or os.getenv("TMP") or "."
  dir = dir:gsub("[\\/]+$", "")
  return dir
end

local function write_text_file(path, content)
  local f, err = io.open(path, "wb")
  if not f then
    obs.script_log(obs.LOG_WARNING, "[NCM Bridge] Failed to write " .. tostring(path) .. ": " .. tostring(err))
    return false
  end
  f:write(content)
  f:close()
  return true
end

local function json_bool(v)
  return v and "true" or "false"
end

local function write_config_file(port, shutdown_flag)
  local cfg_path = get_temp_dir() .. "\\obs-ncm-bridge-config-" .. tostring(port) .. ".json"
  local payload = string.format(
    '{"enabled":%s,"lyricsMode":"%s","lyricOffsetMs":%d,"ncmOnly":%s,"resetNonce":%d,"shutdown":%s}',
    json_bool(cfg.enabled),
    tostring(cfg.lyrics_mode or "single"),
    math.floor(cfg.lyric_offset_ms or 0),
    json_bool(cfg.ncm_only),
    math.floor(cfg.reset_nonce or 0),
    json_bool(shutdown_flag == true)
  )
  write_text_file(cfg_path, payload)
  return cfg_path
end

-- Embedded Windows built-in PowerShell + WinRT SMTC + NetEase Lyrics HTTP Bridge
local PS_BRIDGE_SCRIPT = [==[
param(
  [int]$Port = 18630,
  [string]$ConfigPath = "",
  [int]$ParentPid = 0
)

$ErrorActionPreference = "SilentlyContinue"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# Thread-safe lightweight local HTTP server with millisecond playback clock
Add-Type -Language CSharp @"
using System;
using System.IO;
using System.Net;
using System.Text;
using System.Threading;
using System.Diagnostics;

public class ObsNcmHttpServer {
    private HttpListener _listener;
    private Thread _thread;
    private volatile bool _running = false;
    private readonly object _lock = new object();

    public bool Active = false;
    public string Status = "stopped";
    public string AppId = "";
    public string Title = "";
    public string Artist = "";
    public string Album = "";
    public string SongId = "";
    public string CoverUrl = "";
    public long DurationMs = 0;
    public long BasePositionMs = 0;
    public long AnchorTick = 0;
    public string TimelineMode = "unsynced";
    public string LyricsMode = "single";
    public long LyricOffsetMs = 0;
    public long RuntimeNudgeMs = 0;
    public string LyricsJson = "[]";
    public string LyricsStatus = "idle";
    public long UpdatedAtMs = 0;
    public volatile bool ShutdownRequested = false;

    private static readonly double TickToMs = 1000.0 / Stopwatch.Frequency;

    public bool Start(int port) {
        try {
            _listener = new HttpListener();
            _listener.Prefixes.Add("http://127.0.0.1:" + port + "/");
            _listener.Start();
            _running = true;
            _thread = new Thread(ListenLoop);
            _thread.IsBackground = true;
            _thread.Start();
            return true;
        } catch {
            return false;
        }
    }

    public void Stop() {
        _running = false;
        try { if (_listener != null) _listener.Stop(); } catch {}
        try { if (_listener != null) _listener.Close(); } catch {}
    }

    public void SetConfig(string lyricsMode, long offsetMs) {
        lock (_lock) {
            if (!string.IsNullOrEmpty(lyricsMode)) LyricsMode = lyricsMode;
            LyricOffsetMs = offsetMs;
            UpdatedAtMs = GetUnixMs();
        }
    }

    public void ResetClockToZero() {
        lock (_lock) {
            BasePositionMs = 0;
            AnchorTick = Stopwatch.GetTimestamp();
            RuntimeNudgeMs = 0;
            if (Active) TimelineMode = "tracked";
            UpdatedAtMs = GetUnixMs();
        }
    }

    public void SetTrack(bool active, string status, string appId, string title, string artist, string album,
                         string songId, string coverUrl, long durationMs, long basePosMs, string timelineMode,
                         string lyricsJson, string lyricsStatus) {
        lock (_lock) {
            Active = active;
            Status = status ?? "stopped";
            AppId = appId ?? "";
            Title = title ?? "";
            Artist = artist ?? "";
            Album = album ?? "";
            SongId = songId ?? "";
            CoverUrl = coverUrl ?? "";
            DurationMs = durationMs;
            BasePositionMs = basePosMs;
            AnchorTick = Stopwatch.GetTimestamp();
            TimelineMode = timelineMode ?? "unsynced";
            if (lyricsJson != null) LyricsJson = lyricsJson;
            if (lyricsStatus != null) LyricsStatus = lyricsStatus;
            UpdatedAtMs = GetUnixMs();
        }
    }

    public void UpdatePlaybackState(string status, long smtcPosMs, long smtcDurationMs, bool hasSmtcTimeline) {
        lock (_lock) {
            long currentPos = ComputePositionLocked();
            if (hasSmtcTimeline) {
                BasePositionMs = smtcPosMs;
                if (smtcDurationMs > 0) DurationMs = smtcDurationMs;
                TimelineMode = "smtc";
            } else {
                BasePositionMs = currentPos;
            }
            Status = status ?? "stopped";
            AnchorTick = Stopwatch.GetTimestamp();
            UpdatedAtMs = GetUnixMs();
        }
    }

    public void UpdateLyrics(string songId, string coverUrl, long durationMs, string lyricsJson, string lyricsStatus) {
        lock (_lock) {
            if (!string.IsNullOrEmpty(songId)) SongId = songId;
            if (!string.IsNullOrEmpty(coverUrl)) CoverUrl = coverUrl;
            if (durationMs > 0) DurationMs = durationMs;
            if (lyricsJson != null) LyricsJson = lyricsJson;
            if (lyricsStatus != null) LyricsStatus = lyricsStatus;
            UpdatedAtMs = GetUnixMs();
        }
    }

    private long ComputePositionLocked() {
        if (!Active) return 0;
        if (TimelineMode == "unsynced") return 0;
        long pos = BasePositionMs;
        if (Status == "playing" && AnchorTick > 0) {
            long elapsed = (long)((Stopwatch.GetTimestamp() - AnchorTick) * TickToMs);
            if (elapsed > 0) pos += elapsed;
        }
        if (TimelineMode == "tracked" && DurationMs > 2000 && pos > DurationMs + 1500) {
            pos = pos % DurationMs;
        }
        return pos < 0 ? 0 : pos;
    }

    private static long GetUnixMs() {
        return (long)(DateTime.UtcNow - new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc)).TotalMilliseconds;
    }

    private static string Esc(string s) {
        if (string.IsNullOrEmpty(s)) return "";
        var sb = new StringBuilder(s.Length + 8);
        for (int i = 0; i < s.Length; i++) {
            char c = s[i];
            switch (c) {
                case '\\': sb.Append("\\\\"); break;
                case '"': sb.Append("\\\""); break;
                case '\r': sb.Append("\\r"); break;
                case '\n': sb.Append("\\n"); break;
                case '\t': sb.Append("\\t"); break;
                default:
                    if (c < 0x20) sb.AppendFormat("\\u{0:x4}", (int)c);
                    else sb.Append(c);
                    break;
            }
        }
        return sb.ToString();
    }

    private string BuildNowPlayingJson() {
        lock (_lock) {
            long pos = ComputePositionLocked();
            long totalOffset = LyricOffsetMs + RuntimeNudgeMs;
            var sb = new StringBuilder(512 + (LyricsJson != null ? LyricsJson.Length : 0));
            sb.Append("{\"ok\":true,\"source\":\"obs-ncm-bridge\"");
            sb.Append(",\"active\":").Append(Active ? "true" : "false");
            sb.Append(",\"status\":\"").Append(Esc(Status)).Append("\"");
            sb.Append(",\"appId\":\"").Append(Esc(AppId)).Append("\"");
            sb.Append(",\"title\":\"").Append(Esc(Title)).Append("\"");
            sb.Append(",\"artist\":\"").Append(Esc(Artist)).Append("\"");
            sb.Append(",\"album\":\"").Append(Esc(Album)).Append("\"");
            sb.Append(",\"songId\":\"").Append(Esc(SongId)).Append("\"");
            sb.Append(",\"coverUrl\":\"").Append(Esc(CoverUrl)).Append("\"");
            sb.Append(",\"durationMs\":").Append(DurationMs);
            sb.Append(",\"positionMs\":").Append(pos);
            sb.Append(",\"timelineMode\":\"").Append(Esc(TimelineMode)).Append("\"");
            sb.Append(",\"lyricsMode\":\"").Append(Esc(LyricsMode)).Append("\"");
            sb.Append(",\"lyricOffsetMs\":").Append(totalOffset);
            sb.Append(",\"lyricsStatus\":\"").Append(Esc(LyricsStatus)).Append("\"");
            sb.Append(",\"lyrics\":").Append(string.IsNullOrEmpty(LyricsJson) ? "[]" : LyricsJson);
            sb.Append(",\"updatedAt\":").Append(UpdatedAtMs);
            sb.Append("}");
            return sb.ToString();
        }
    }

    private void ListenLoop() {
        while (_running) {
            HttpListenerContext ctx = null;
            try {
                ctx = _listener.GetContext();
            } catch {
                if (!_running) break;
                continue;
            }
            try {
                var req = ctx.Request;
                var resp = ctx.Response;
                resp.Headers.Add("Access-Control-Allow-Origin", "*");
                resp.Headers.Add("Access-Control-Allow-Methods", "GET, POST, OPTIONS");
                resp.Headers.Add("Access-Control-Allow-Headers", "Content-Type");
                resp.Headers.Add("Access-Control-Allow-Private-Network", "true");
                resp.Headers.Add("Cache-Control", "no-store, no-cache, must-revalidate");

                if (req.HttpMethod == "OPTIONS") {
                    resp.StatusCode = 204;
                    resp.Close();
                    continue;
                }

                string path = (req.Url.AbsolutePath ?? "/").ToLowerInvariant();
                string body = "{\"ok\":true}";

                if (path == "/now-playing" || path == "/state" || path == "/") {
                    body = BuildNowPlayingJson();
                } else if (path == "/health") {
                    body = "{\"ok\":true,\"pid\":" + Process.GetCurrentProcess().Id + "}";
                } else if (path == "/control") {
                    string action = req.QueryString["action"] ?? "";
                    if (action == "reset") {
                        ResetClockToZero();
                        body = "{\"ok\":true,\"action\":\"reset\"}";
                    } else if (action == "nudge") {
                        long delta = 0;
                        long.TryParse(req.QueryString["delta"] ?? "0", out delta);
                        lock (_lock) { RuntimeNudgeMs += delta; }
                        body = "{\"ok\":true,\"action\":\"nudge\",\"delta\":" + delta + "}";
                    } else {
                        body = "{\"ok\":false,\"error\":\"unknown_action\"}";
                    }
                } else if (path == "/shutdown") {
                    ShutdownRequested = true;
                    body = "{\"ok\":true,\"shutdown\":true}";
                } else {
                    resp.StatusCode = 404;
                    body = "{\"ok\":false,\"error\":\"not_found\"}";
                }

                byte[] bytes = Encoding.UTF8.GetBytes(body);
                resp.ContentType = "application/json; charset=utf-8";
                resp.ContentLength64 = bytes.Length;
                resp.OutputStream.Write(bytes, 0, bytes.Length);
                resp.Close();
            } catch {
                try { if (ctx != null) ctx.Response.Close(); } catch {}
            }
        }
    }
}
"@

# WinRT SMTC bridge helpers
[void][Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media.Control, ContentType = WindowsRuntime]
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
  $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
})[0]

function Await-WinRT($WinRtTask, $ResultType) {
  $asTask = $asTaskGeneric.MakeGenericMethod($ResultType)
  $netTask = $asTask.Invoke($null, @($WinRtTask))
  if (-not $netTask.Wait(1500)) { return $null }
  return $netTask.Result
}

function Normalize-Key([string]$s) {
  if ([string]::IsNullOrWhiteSpace($s)) { return "" }
  return ($s.ToLowerInvariant() -replace '[\s\(\)\[\]\uFF08\uFF09\u3010\u3011\-_/\u00B7,\uFF0C\.\u3002''"\u201C\u201D]', '')
}

function Normalize-CoverUrl([string]$u) {
  if ([string]::IsNullOrWhiteSpace($u)) { return "" }
  $url = $u -replace '^http://', 'https://'
  if ($url -notmatch '\?param=') { $url = $url + "?param=128y128" }
  return $url
}

function Fetch-Utf8Text([string]$url) {
  $wc = New-Object System.Net.WebClient
  $wc.Encoding = [System.Text.Encoding]::UTF8
  $wc.Headers.Add("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36")
  $wc.Headers.Add("Referer", "https://music.163.com/")
  try {
    return $wc.DownloadString($url)
  } catch {
    return $null
  } finally {
    $wc.Dispose()
  }
}

# Local NetEase playingList cache for instant exact song ID / duration / cover lookup
$script:playingListCache = @()
$script:playingListMtime = [DateTime]::MinValue
$script:playingListPath = Join-Path $env:LOCALAPPDATA "NetEase\CloudMusic\webdata\file\playingList"

function Refresh-PlayingListCache {
  if (-not (Test-Path $script:playingListPath)) { return }
  $item = Get-Item $script:playingListPath -ErrorAction SilentlyContinue
  if (-not $item) { return }
  if ($item.LastWriteTimeUtc -eq $script:playingListMtime) { return }
  $script:playingListMtime = $item.LastWriteTimeUtc
  try {
    $raw = [System.IO.File]::ReadAllText($script:playingListPath, [System.Text.Encoding]::UTF8)
    $parsed = $raw | ConvertFrom-Json
    if ($parsed -and $parsed.list) {
      $script:playingListCache = $parsed.list
    }
  } catch {}
}

function Find-TrackInPlayingList([string]$title, [string]$artist) {
  Refresh-PlayingListCache
  if (-not $script:playingListCache -or $script:playingListCache.Count -eq 0) { return $null }
  $nt = Normalize-Key $title
  $na = Normalize-Key $artist
  $fallback = $null

  foreach ($entry in $script:playingListCache) {
    $tr = $entry.track
    if (-not $tr -or -not $tr.name) { continue }
    $candTitle = Normalize-Key $tr.name
    if ($candTitle -ne $nt) { continue }
    $candArtists = ""
    if ($tr.artists) {
      $candArtists = Normalize-Key (($tr.artists | ForEach-Object { $_.name }) -join "")
    }
    if (-not $na -or ($candArtists -and ($candArtists.Contains($na) -or $na.Contains($candArtists)))) {
      return @{
        songId = [string]$tr.id
        durationMs = [long]($tr.duration)
        coverUrl = Normalize-CoverUrl ([string]$tr.album.picUrl)
        album = [string]$tr.album.name
      }
    }
    if (-not $fallback) {
      $fallback = @{
        songId = [string]$tr.id
        durationMs = [long]($tr.duration)
        coverUrl = Normalize-CoverUrl ([string]$tr.album.picUrl)
        album = [string]$tr.album.name
      }
    }
  }
  return $fallback
}

function Search-NetEaseSong([string]$title, [string]$artist) {
  $query = if ($artist) { "$title $artist" } else { $title }
  $encoded = [uri]::EscapeDataString($query)
  $raw = Fetch-Utf8Text "https://music.163.com/api/search/get/web?s=$encoded&type=1&limit=5"
  if (-not $raw) { return $null }
  try {
    $json = $raw | ConvertFrom-Json
    $songs = $json.result.songs
    if (-not $songs -or $songs.Count -eq 0) { return $null }

    $nt = Normalize-Key $title
    $na = Normalize-Key $artist
    $best = $songs[0]
    foreach ($s in $songs) {
      $st = Normalize-Key $s.name
      $sa = if ($s.artists) { Normalize-Key (($s.artists | ForEach-Object { $_.name }) -join "") } else { "" }
      if ($st -eq $nt -and (-not $na -or $sa.Contains($na) -or $na.Contains($sa))) {
        $best = $s
        break
      }
    }
    $pic = ""
    if ($best.album -and $best.album.picUrl) { $pic = Normalize-CoverUrl ([string]$best.album.picUrl) }
    elseif ($best.artists -and $best.artists.Count -gt 0 -and $best.artists[0].img1v1Url) { $pic = Normalize-CoverUrl ([string]$best.artists[0].img1v1Url) }
    return @{
      songId = [string]$best.id
      durationMs = [long]($best.duration)
      coverUrl = $pic
      album = if ($best.album) { [string]$best.album.name } else { "" }
    }
  } catch {
    return $null
  }
}

function Parse-LrcLines([string]$lrcText) {
  $items = New-Object System.Collections.ArrayList
  if ([string]::IsNullOrWhiteSpace($lrcText)) { return $items }
  $lines = $lrcText -split "`r?`n"
  $tsRegex = [regex]'\[(\d{1,3}):(\d{2})(?:[\.:](\d{1,3}))?\]'

  foreach ($line in $lines) {
    $matches = $tsRegex.Matches($line)
    if ($matches.Count -eq 0) { continue }
    $text = $tsRegex.Replace($line, "").Trim()
    if ([string]::IsNullOrWhiteSpace($text)) { continue }
    foreach ($m in $matches) {
      $min = [int]$m.Groups[1].Value
      $sec = [int]$m.Groups[2].Value
      $fracRaw = $m.Groups[3].Value
      $ms = 0
      if ($fracRaw) {
        if ($fracRaw.Length -eq 1) { $ms = [int]$fracRaw * 100 }
        elseif ($fracRaw.Length -eq 2) { $ms = [int]$fracRaw * 10 }
        else { $ms = [int]($fracRaw.Substring(0, 3)) }
      }
      $totalMs = ($min * 60 + $sec) * 1000 + $ms
      [void]$items.Add([PSCustomObject]@{ t = [long]$totalMs; text = $text })
    }
  }
  return $items | Sort-Object t
}

function Escape-JsonStr([string]$s) {
  if ([string]::IsNullOrEmpty($s)) { return "" }
  $s = $s.Replace('\', '\\').Replace('"', '\"').Replace("`r", '\r').Replace("`n", '\n').Replace("`t", '\t')
  return $s
}

function Fetch-NetEaseLyrics([string]$songId) {
  if ([string]::IsNullOrWhiteSpace($songId)) {
    return @{ status = "nolyric"; json = "[]" }
  }
  $raw = Fetch-Utf8Text "https://music.163.com/api/song/lyric?id=$songId&lv=1&tv=1"
  if (-not $raw) {
    return @{ status = "error"; json = "[]" }
  }
  try {
    $resp = $raw | ConvertFrom-Json
    if ($resp.nolyric -eq $true -or -not $resp.lrc -or [string]::IsNullOrWhiteSpace($resp.lrc.lyric)) {
      return @{ status = "nolyric"; json = "[]" }
    }
    $mainLines = @(Parse-LrcLines $resp.lrc.lyric)
    if ($mainLines.Count -eq 0) {
      return @{ status = "nolyric"; json = "[]" }
    }
    $transLines = @()
    if ($resp.tlyric -and -not [string]::IsNullOrWhiteSpace($resp.tlyric.lyric)) {
      $transLines = @(Parse-LrcLines $resp.tlyric.lyric)
    }

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("[")
    for ($i = 0; $i -lt $mainLines.Count; $i++) {
      $ml = $mainLines[$i]
      $trText = ""
      if ($transLines.Count -gt 0) {
        foreach ($tl in $transLines) {
          if ([Math]::Abs($tl.t - $ml.t) -le 60) {
            $trText = $tl.text
            break
          }
        }
      }
      if ($i -gt 0) { [void]$sb.Append(",") }
      [void]$sb.Append('{"t":').Append($ml.t).Append(',"text":"').Append((Escape-JsonStr $ml.text)).Append('"')
      if ($trText) {
        [void]$sb.Append(',"trans":"').Append((Escape-JsonStr $trText)).Append('"')
      }
      [void]$sb.Append("}")
    }
    [void]$sb.Append("]")
    return @{ status = "ok"; json = $sb.ToString() }
  } catch {
    return @{ status = "error"; json = "[]" }
  }
}

# Start HTTP server (try graceful shutdown of stale listener on same port first)
$server = New-Object ObsNcmHttpServer
if (-not $server.Start($Port)) {
  try { Invoke-WebRequest -Uri "http://127.0.0.1:$Port/shutdown" -TimeoutSec 1 -UseBasicParsing | Out-Null } catch {}
  Start-Sleep -Milliseconds 350
  if (-not $server.Start($Port)) { exit 1 }
}

$mgr = Await-WinRT ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]::RequestAsync()) ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager])
if (-not $mgr) {
  $server.Stop()
  exit 1
}

$lyricCache = @{}
$ncmOnly = $true
$lastCfgMtime = [DateTime]::MinValue
$lastResetNonce = -1
$hasSeenTrack = $false
$lastTrackKey = ""
$lastStatus = ""
$lastSmtcPosMs = -1
$tick = 0

try {
  while (-not $server.ShutdownRequested) {
    $tick++

    # 1. Watchdog: exit cleanly if parent OBS process is no longer alive
    if ($ParentPid -gt 0 -and ($tick % 10 -eq 0)) {
      $parentProc = Get-Process -Id $ParentPid -ErrorAction SilentlyContinue
      if (-not $parentProc) { break }
    }

    # 2. Live config hot-reload from OBS Lua script
    if ($ConfigPath -and (Test-Path $ConfigPath)) {
      $ci = Get-Item $ConfigPath -ErrorAction SilentlyContinue
      if ($ci -and $ci.LastWriteTimeUtc -ne $lastCfgMtime) {
        $lastCfgMtime = $ci.LastWriteTimeUtc
        try {
          $cjson = [System.IO.File]::ReadAllText($ConfigPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
          if ($cjson.shutdown -eq $true) { break }
          $ncmOnly = [bool]$cjson.ncmOnly
          $server.SetConfig([string]$cjson.lyricsMode, [long]$cjson.lyricOffsetMs)
          if ($lastResetNonce -ge 0 -and [int]$cjson.resetNonce -ne $lastResetNonce) {
            $server.ResetClockToZero()
          }
          $lastResetNonce = [int]$cjson.resetNonce
        } catch {}
      }
    }

    # 3. Query Windows SMTC sessions
    $sessions = $mgr.GetSessions()
    $targetSession = $null
    $fallbackSession = $null

    foreach ($s in $sessions) {
      $aid = [string]$s.SourceAppUserModelId
      if ($aid -match "cloudmusic") {
        $targetSession = $s
        break
      }
      if (-not $ncmOnly) {
        $pbTmp = $s.GetPlaybackInfo()
        if ($pbTmp -and $pbTmp.PlaybackStatus -eq [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionPlaybackStatus]::Playing) {
          if (-not $fallbackSession) { $fallbackSession = $s }
        }
      }
    }
    if (-not $targetSession -and -not $ncmOnly) {
      $targetSession = if ($fallbackSession) { $fallbackSession } else { $mgr.GetCurrentSession() }
    }

    if (-not $targetSession) {
      if ($lastTrackKey -ne "") {
        $lastTrackKey = ""
        $lastStatus = "stopped"
        $server.SetTrack($false, "stopped", "", "", "", "", "", "", 0, 0, "unsynced", "[]", "idle")
      }
      Start-Sleep -Milliseconds 300
      continue
    }

    $props = Await-WinRT ($targetSession.TryGetMediaPropertiesAsync()) ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties])
    $pb = $targetSession.GetPlaybackInfo()
    $tl = $targetSession.GetTimelineProperties()

    $title = if ($props -and $props.Title) { $props.Title.Trim() } else { "" }
    $artist = if ($props -and $props.Artist) { $props.Artist.Trim() } else { "" }
    $album = if ($props -and $props.AlbumTitle) { $props.AlbumTitle.Trim() } else { "" }
    $appId = [string]$targetSession.SourceAppUserModelId

    if ([string]::IsNullOrWhiteSpace($title)) {
      if ($lastTrackKey -ne "") {
        $lastTrackKey = ""
        $lastStatus = "stopped"
        $server.SetTrack($false, "stopped", $appId, "", "", "", "", "", 0, 0, "unsynced", "[]", "idle")
      }
      Start-Sleep -Milliseconds 300
      continue
    }

    $statusStr = "stopped"
    if ($pb) {
      if ($pb.PlaybackStatus -eq [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionPlaybackStatus]::Playing) {
        $statusStr = "playing"
      } elseif ($pb.PlaybackStatus -eq [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionPlaybackStatus]::Paused) {
        $statusStr = "paused"
      }
    }

    $hasSmtcTimeline = $false
    $smtcPosMs = 0L
    $smtcDurMs = 0L
    if ($tl -and $tl.EndTime.TotalMilliseconds -gt 1000) {
      $hasSmtcTimeline = $true
      $smtcDurMs = [long]$tl.EndTime.TotalMilliseconds
      $smtcPosMs = [long]$tl.Position.TotalMilliseconds
      if ($statusStr -eq "playing" -and $tl.LastUpdatedTime.Year -gt 2000) {
        $delta = ([DateTimeOffset]::UtcNow - $tl.LastUpdatedTime).TotalMilliseconds
        if ($delta -gt 0 -and $delta -lt $smtcDurMs) {
          $smtcPosMs += [long]$delta
        }
      }
    }

    $trackKey = "$title|||$artist"
    if ($trackKey -ne $lastTrackKey) {
      $isInitialTrack = -not $hasSeenTrack
      $hasSeenTrack = $true
      $lastTrackKey = $trackKey
      $lastStatus = $statusStr
      $lastSmtcPosMs = $smtcPosMs

      $tlMode = if ($hasSmtcTimeline) { "smtc" } elseif ($isInitialTrack) { "unsynced" } else { "tracked" }
      $initPos = if ($hasSmtcTimeline) { $smtcPosMs } else { 0L }

      # Push title & artist immediately so overlay updates with zero network delay
      $server.SetTrack($true, $statusStr, $appId, $title, $artist, $album, "", "", $smtcDurMs, $initPos, $tlMode, "[]", "loading")

      # Resolve songId, duration, cover art, and lyrics
      if ($lyricCache.ContainsKey($trackKey)) {
        $cached = $lyricCache[$trackKey]
        $server.UpdateLyrics($cached.songId, $cached.coverUrl, $cached.durationMs, $cached.lyricsJson, $cached.lyricsStatus)
      } else {
        $meta = Find-TrackInPlayingList $title $artist
        if (-not $meta) {
          $meta = Search-NetEaseSong $title $artist
        }
        $songId = if ($meta) { $meta.songId } else { "" }
        $dur = if ($meta -and $meta.durationMs -gt 0) { $meta.durationMs } else { $smtcDurMs }
        $cov = if ($meta) { $meta.coverUrl } else { "" }
        $lrcRes = Fetch-NetEaseLyrics $songId

        if ($lyricCache.Count -gt 120) { $lyricCache.Clear() }
        $lyricCache[$trackKey] = @{
          songId = $songId
          coverUrl = $cov
          durationMs = $dur
          lyricsJson = $lrcRes.json
          lyricsStatus = $lrcRes.status
        }
        $server.UpdateLyrics($songId, $cov, $dur, $lrcRes.json, $lrcRes.status)
      }
    } elseif ($statusStr -ne $lastStatus -or ($hasSmtcTimeline -and [Math]::Abs($smtcPosMs - $lastSmtcPosMs) -gt 1500)) {
      $lastStatus = $statusStr
      $lastSmtcPosMs = $smtcPosMs
      $server.UpdatePlaybackState($statusStr, $smtcPosMs, $smtcDurMs, $hasSmtcTimeline)
    }

    Start-Sleep -Milliseconds 200
  }
} finally {
  $server.Stop()
}
]==]

local function stop_bridge()
  if bridge_state.port then
    write_config_file(bridge_state.port, true)
  end

  if win32_ready and bridge_state.proc_handle ~= nil then
    -- Give bridge up to 400ms to close HttpListener gracefully
    ffi.C.WaitForSingleObject(bridge_state.proc_handle, 400)
    ffi.C.TerminateProcess(bridge_state.proc_handle, 0)
    ffi.C.CloseHandle(bridge_state.proc_handle)
    bridge_state.proc_handle = nil
  end

  bridge_state.running = false
  bridge_state.port = nil
end

local function start_bridge()
  stop_bridge()
  if not cfg.enabled then return end

  local port = cfg.port or 18630
  local temp_dir = get_temp_dir()
  local ps1_path = temp_dir .. "\\obs-ncm-bridge-" .. tostring(port) .. ".ps1"
  local cfg_path = write_config_file(port, false)

  if not write_text_file(ps1_path, "\239\187\191" .. PS_BRIDGE_SCRIPT) then
    return
  end

  bridge_state.ps1_path = ps1_path
  bridge_state.cfg_path = cfg_path
  bridge_state.port = port

  local parent_pid = 0
  if win32_ready then
    parent_pid = tonumber(ffi.C.GetCurrentProcessId()) or 0
  end

  local cmd = string.format(
    'powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "%s" -Port %d -ConfigPath "%s" -ParentPid %d',
    ps1_path, port, cfg_path, parent_pid
  )

  if win32_ready then
    local CREATE_NO_WINDOW = 0x08000000
    local si = ffi.new("STARTUPINFOW")
    si.cb = ffi.sizeof("STARTUPINFOW")
    local pi = ffi.new("PROCESS_INFORMATION")
    local wcmd = utf8_to_wide(cmd)

    local ok = ffi.C.CreateProcessW(
      nil, wcmd, nil, nil, 0, CREATE_NO_WINDOW, nil, nil, si, pi
    )
    if ok ~= 0 then
      ffi.C.CloseHandle(pi.hThread)
      bridge_state.proc_handle = pi.hProcess
      bridge_state.running = true
      obs.script_log(obs.LOG_INFO, string.format("[NCM Bridge] Started on http://127.0.0.1:%d/now-playing (PID %d)", port, tonumber(pi.dwProcessId)))
    else
      obs.script_log(obs.LOG_ERROR, "[NCM Bridge] Failed to start hidden bridge process via CreateProcessW")
    end
  else
    -- Non-FFI fallback
    os.execute('start "" /B ' .. cmd)
    bridge_state.running = true
    obs.script_log(obs.LOG_INFO, string.format("[NCM Bridge] Started (fallback mode) on http://127.0.0.1:%d/now-playing", port))
  end
end

-- ==================== OBS Script Lifecycle Callbacks ====================

function script_description()
  return [[<h2>NetEase Cloud Music Native Bridge (obs-overlay)</h2>
<p>Zero-dependency OBS Lua script that reads NetEase Cloud Music playback via Windows SMTC (even when minimized to tray) and fetches synchronized NetEase LRC lyrics automatically.</p>
<p><b>Endpoint:</b> <code>http://127.0.0.1:18630/now-playing</code></p>
<p><b>Note:</b> NetEase Cloud Music 3.x does not report live seek time to Windows SMTC; lyric sync locks in automatically on the next track switch, or click <b>Reset Lyric Clock (00:00)</b> when starting a track.</p>]]
end

function script_defaults(settings)
  obs.obs_data_set_default_bool(settings, "enabled", true)
  obs.obs_data_set_default_string(settings, "lyrics_mode", "single")
  obs.obs_data_set_default_int(settings, "lyric_offset_ms", 0)
  obs.obs_data_set_default_bool(settings, "ncm_only", true)
  obs.obs_data_set_default_int(settings, "port", 18630)
end

local function on_reset_sync_clicked(props, prop)
  cfg.reset_nonce = cfg.reset_nonce + 1
  if bridge_state.port then
    write_config_file(bridge_state.port, false)
    obs.script_log(obs.LOG_INFO, "[NCM Bridge] Lyric clock reset to 00:00")
  end
  return false
end

local function on_restart_clicked(props, prop)
  obs.script_log(obs.LOG_INFO, "[NCM Bridge] Restarting bridge service...")
  start_bridge()
  return false
end

function script_properties()
  local props = obs.obs_properties_create()
  obs.obs_properties_add_bool(props, "enabled", "启用网易云音乐显示 (Enable Bridge)")

  local lm = obs.obs_properties_add_list(
    props, "lyrics_mode", "歌词显示模式 (Lyrics Display)",
    obs.OBS_COMBO_TYPE_LIST, obs.OBS_COMBO_FORMAT_STRING
  )
  obs.obs_property_list_add_string(lm, "关闭歌词 (Off)", "off")
  obs.obs_property_list_add_string(lm, "单行歌词 (Single Line)", "single")
  obs.obs_property_list_add_string(lm, "双语歌词：原文 + 翻译 (Bilingual)", "bilingual")

  obs.obs_properties_add_int_slider(props, "lyric_offset_ms", "歌词时间微调 ms (Lyric Offset)", -5000, 5000, 100)
  obs.obs_properties_add_bool(props, "ncm_only", "仅监听网易云音乐 (NetEase Only)")
  obs.obs_properties_add_int(props, "port", "本地端口 (Local Port)", 1024, 65535, 1)

  obs.obs_properties_add_button(props, "btn_reset_sync", "从头同步歌词 (Reset Lyric Clock to 00:00)", on_reset_sync_clicked)
  obs.obs_properties_add_button(props, "btn_restart", "重启桥接服务 (Restart Bridge)", on_restart_clicked)
  return props
end

function script_update(settings)
  local new_enabled = obs.obs_data_get_bool(settings, "enabled")
  local new_port = obs.obs_data_get_int(settings, "port")
  if new_port < 1024 or new_port > 65535 then new_port = 18630 end

  cfg.lyrics_mode = obs.obs_data_get_string(settings, "lyrics_mode")
  if cfg.lyrics_mode == "" then cfg.lyrics_mode = "single" end
  cfg.lyric_offset_ms = obs.obs_data_get_int(settings, "lyric_offset_ms")
  cfg.ncm_only = obs.obs_data_get_bool(settings, "ncm_only")

  local need_restart = (new_enabled ~= bridge_state.running) or (new_enabled and new_port ~= bridge_state.port)
  cfg.enabled = new_enabled
  cfg.port = new_port

  if need_restart then
    if cfg.enabled then
      start_bridge()
    else
      stop_bridge()
    end
  elseif bridge_state.running and bridge_state.port then
    write_config_file(bridge_state.port, false)
  end
end

function script_load(settings)
  script_update(settings)
end

function script_unload()
  stop_bridge()
end

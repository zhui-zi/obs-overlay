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
  real_spectrum = true,
  auto_sync_glass = true,
  shader_filter_name = "User-defined shader",
  reset_nonce = 0,
}

local bridge_state = {
  running = false,
  port = nil,
  proc_handle = nil,
  ps1_path = nil,
  cfg_path = nil,
  bounds_path = nil,
  page_bounds = nil,
  last_applied_map = {},
  shader_synced_logged = false,
  last_sync_err = "",
  timer_active = false,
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
    '{"enabled":%s,"lyricsMode":"%s","lyricOffsetMs":%d,"ncmOnly":%s,"realSpectrum":%s,"resetNonce":%d,"shutdown":%s}',
    json_bool(cfg.enabled),
    tostring(cfg.lyrics_mode or "single"),
    math.floor(cfg.lyric_offset_ms or 0),
    json_bool(cfg.ncm_only),
    json_bool(cfg.real_spectrum),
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
  [string]$BoundsPath = "",
  [int]$ParentPid = 0
)

$ErrorActionPreference = "SilentlyContinue"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# Thread-safe lightweight local HTTP server with millisecond playback clock & real WASAPI 12-band FFT spectrum
Add-Type -Language CSharp @"
using System;
using System.IO;
using System.Net;
using System.Text;
using System.Threading;
using System.Diagnostics;
using System.Globalization;
using System.Runtime.InteropServices;

public class WasapiSpectrumAnalyzer {
    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
    private class MMDeviceEnumeratorCom {}

    [Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IMMDeviceEnumerator {
        int EnumAudioEndpoints(int dataFlow, int dwStateMask, out IntPtr ppDevices);
        int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice ppEndpoint);
    }

    [Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IMMDevice {
        int Activate(ref Guid iid, int dwClsCtx, IntPtr pActivationParams, [MarshalAs(UnmanagedType.IUnknown)] out object ppInterface);
    }

    [Guid("1CB9AD4C-DBFA-4c32-B178-C2F568A703B2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IAudioClient {
        int Initialize(int ShareMode, uint StreamFlags, long hnsBufferDuration, long hnsPeriodicity, IntPtr pFormat, IntPtr AudioSessionGuid);
        int GetBufferSize(out uint pNumBufferFrames);
        int GetStreamLatency(out long phnsLatency);
        int GetCurrentPadding(out uint pNumPaddingFrames);
        int IsFormatSupported(int ShareMode, IntPtr pFormat, out IntPtr ppClosestMatch);
        int GetMixFormat(out IntPtr ppDeviceFormat);
        int GetDevicePeriod(out long phnsDefaultDevicePeriod, out long phnsMinimumDevicePeriod);
        int Start();
        int Stop();
        int Reset();
        int SetEventHandle(IntPtr eventHandle);
        int GetService(ref Guid riid, [MarshalAs(UnmanagedType.IUnknown)] out object ppv);
    }

    [Guid("C8ADBD64-E71E-48a0-A4DE-185C395CD317"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IAudioCaptureClient {
        int GetBuffer(out IntPtr ppData, out uint pNumFramesToRead, out uint pdwFlags, out ulong pu64DevicePosition, out ulong pu64QPCPosition);
        int ReleaseBuffer(uint NumFramesRead);
        int GetNextPacketSize(out uint pNumFramesInNextPacket);
    }

    [DllImport("ole32.dll")]
    private static extern void CoTaskMemFree(IntPtr pv);

    [DllImport("ole32.dll")]
    private static extern int CoInitializeEx(IntPtr pvReserved, uint dwCoInit);

    [DllImport("ole32.dll")]
    private static extern void CoUninitialize();

    private static readonly Guid IID_IAudioClient = new Guid("1CB9AD4C-DBFA-4c32-B178-C2F568A703B2");
    private static readonly Guid IID_IAudioCaptureClient = new Guid("C8ADBD64-E71E-48a0-A4DE-185C395CD317");
    private static readonly Guid KSDATAFORMAT_SUBTYPE_IEEE_FLOAT = new Guid("00000003-0000-0010-8000-00aa00389b71");

    private const int FftSize = 1024;
    private const int BandCount = 12;
    private static readonly double[] BandEdgesHz = new double[] {
        45, 95, 155, 245, 380, 580, 890, 1360, 2100, 3200, 4900, 7600, 14500
    };

    private volatile bool _running = false;
    public volatile bool Enabled = true;
    public volatile bool CaptureActive = false;

    private Thread _thread;
    private readonly object _lock = new object();
    private readonly double[] _bands = new double[BandCount];
    private readonly double[] _hann = new double[FftSize];
    private readonly double[] _ring = new double[FftSize];
    private int _ringPos = 0;

    public WasapiSpectrumAnalyzer() {
        for (int i = 0; i < FftSize; i++) {
            _hann[i] = 0.5 * (1.0 - Math.Cos(2.0 * Math.PI * i / (FftSize - 1)));
        }
    }

    public void Start() {
        if (_running) return;
        _running = true;
        _thread = new Thread(CaptureLoop);
        _thread.IsBackground = true;
        _thread.Start();
    }

    public void Stop() {
        _running = false;
    }

    public string FormatBandsArray() {
        var sb = new StringBuilder(96);
        sb.Append('[');
        lock (_lock) {
            for (int i = 0; i < BandCount; i++) {
                if (i > 0) sb.Append(',');
                sb.Append(_bands[i].ToString("0.000", CultureInfo.InvariantCulture));
            }
        }
        sb.Append(']');
        return sb.ToString();
    }

    private void DecayToSilence() {
        lock (_lock) {
            for (int i = 0; i < BandCount; i++) {
                _bands[i] *= 0.78;
                if (_bands[i] < 0.004) _bands[i] = 0.0;
            }
        }
    }

    private static void ComputeFft(double[] real, double[] imag) {
        int n = real.Length;
        for (int i = 1, j = 0; i < n; i++) {
            int bit = n >> 1;
            for (; (j & bit) != 0; bit >>= 1) j ^= bit;
            j ^= bit;
            if (i < j) {
                double tr = real[i]; real[i] = real[j]; real[j] = tr;
                double ti = imag[i]; imag[i] = imag[j]; imag[j] = ti;
            }
        }
        for (int len = 2; len <= n; len <<= 1) {
            double ang = -2.0 * Math.PI / len;
            double wlenR = Math.Cos(ang);
            double wlenI = Math.Sin(ang);
            int half = len >> 1;
            for (int i = 0; i < n; i += len) {
                double wR = 1.0, wI = 0.0;
                for (int j = 0; j < half; j++) {
                    int u = i + j;
                    int v = u + half;
                    double vR = real[v] * wR - imag[v] * wI;
                    double vI = real[v] * wI + imag[v] * wR;
                    real[v] = real[u] - vR;
                    imag[v] = imag[u] - vI;
                    real[u] += vR;
                    imag[u] += vI;
                    double nextWR = wR * wlenR - wI * wlenI;
                    wI = wR * wlenI + wI * wlenR;
                    wR = nextWR;
                }
            }
        }
    }

    private void CaptureLoop() {
        CoInitializeEx(IntPtr.Zero, 0); // COINIT_MULTITHREADED
        double[] fftR = new double[FftSize];
        double[] fftI = new double[FftSize];
        double[] smoothBands = new double[BandCount];
        double agcPeak = 0.025;

        try {
            while (_running) {
                if (!Enabled) {
                    CaptureActive = false;
                    DecayToSilence();
                    Thread.Sleep(200);
                    continue;
                }

                IAudioClient client = null;
                IAudioCaptureClient cap = null;
                try {
                    var enumerator = (IMMDeviceEnumerator)new MMDeviceEnumeratorCom();
                    IMMDevice device;
                    int hr = enumerator.GetDefaultAudioEndpoint(0, 0, out device);
                    if (hr != 0 || device == null) {
                        CaptureActive = false;
                        DecayToSilence();
                        Thread.Sleep(1000);
                        continue;
                    }

                    object clientObj;
                    Guid iidClient = IID_IAudioClient;
                    hr = device.Activate(ref iidClient, 23, IntPtr.Zero, out clientObj);
                    if (hr != 0 || clientObj == null) {
                        CaptureActive = false;
                        Thread.Sleep(1000);
                        continue;
                    }
                    client = (IAudioClient)clientObj;

                    IntPtr fmtPtr;
                    hr = client.GetMixFormat(out fmtPtr);
                    if (hr != 0 || fmtPtr == IntPtr.Zero) {
                        Thread.Sleep(1000);
                        continue;
                    }

                    ushort wFormatTag = (ushort)Marshal.ReadInt16(fmtPtr, 0);
                    ushort nChannels = (ushort)Marshal.ReadInt16(fmtPtr, 2);
                    int sampleRate = Marshal.ReadInt32(fmtPtr, 4);
                    ushort bitsPerSample = (ushort)Marshal.ReadInt16(fmtPtr, 14);
                    bool isFloat = (wFormatTag == 3);
                    if (wFormatTag == 0xFFFE) {
                        byte[] guidBytes = new byte[16];
                        Marshal.Copy(IntPtr.Add(fmtPtr, 24), guidBytes, 0, 16);
                        isFloat = (new Guid(guidBytes) == KSDATAFORMAT_SUBTYPE_IEEE_FLOAT);
                    }

                    // AUDCLNT_SHAREMODE_SHARED = 0, AUDCLNT_STREAMFLAGS_LOOPBACK = 0x00020000
                    hr = client.Initialize(0, 0x00020000, 1000000, 0, fmtPtr, IntPtr.Zero);
                    CoTaskMemFree(fmtPtr);
                    if (hr != 0 || nChannels == 0 || sampleRate <= 0) {
                        Thread.Sleep(1000);
                        continue;
                    }

                    object capObj;
                    Guid iidCap = IID_IAudioCaptureClient;
                    hr = client.GetService(ref iidCap, out capObj);
                    if (hr != 0 || capObj == null) {
                        Thread.Sleep(1000);
                        continue;
                    }
                    cap = (IAudioCaptureClient)capObj;

                    hr = client.Start();
                    if (hr != 0) {
                        Thread.Sleep(1000);
                        continue;
                    }

                    CaptureActive = true;
                    int silentTicks = 0;
                    float[] floatBuf = new float[8192];
                    short[] pcm16Buf = new short[8192];

                    while (_running && Enabled) {
                        uint pkt = 0;
                        hr = cap.GetNextPacketSize(out pkt);
                        if (hr != 0) break; // Device invalidated or stopped -> reconnect

                        bool gotAudio = false;
                        while (pkt > 0 && _running && Enabled) {
                            IntPtr dataPtr;
                            uint frames, flags;
                            ulong dp, qp;
                            hr = cap.GetBuffer(out dataPtr, out frames, out flags, out dp, out qp);
                            if (hr != 0) { pkt = 0; break; }

                            int totalSamples = (int)(frames * nChannels);
                            bool isSilentFlag = (flags & 2) != 0;

                            if (isSilentFlag) {
                                for (int f = 0; f < frames; f++) {
                                    _ring[_ringPos] = 0.0;
                                    _ringPos = (_ringPos + 1) & (FftSize - 1);
                                }
                            } else if (isFloat && bitsPerSample == 32) {
                                if (floatBuf.Length < totalSamples) floatBuf = new float[totalSamples];
                                Marshal.Copy(dataPtr, floatBuf, 0, totalSamples);
                                double invCh = 1.0 / nChannels;
                                for (int f = 0, idx = 0; f < frames; f++) {
                                    double sum = 0;
                                    for (int c = 0; c < nChannels; c++) sum += floatBuf[idx++];
                                    _ring[_ringPos] = sum * invCh;
                                    _ringPos = (_ringPos + 1) & (FftSize - 1);
                                }
                                gotAudio = true;
                            } else if (!isFloat && bitsPerSample == 16) {
                                if (pcm16Buf.Length < totalSamples) pcm16Buf = new short[totalSamples];
                                Marshal.Copy(dataPtr, pcm16Buf, 0, totalSamples);
                                double invCh = 1.0 / (nChannels * 32768.0);
                                for (int f = 0, idx = 0; f < frames; f++) {
                                    double sum = 0;
                                    for (int c = 0; c < nChannels; c++) sum += pcm16Buf[idx++];
                                    _ring[_ringPos] = sum * invCh;
                                    _ringPos = (_ringPos + 1) & (FftSize - 1);
                                }
                                gotAudio = true;
                            }

                            cap.ReleaseBuffer(frames);
                            hr = cap.GetNextPacketSize(out pkt);
                            if (hr != 0) break;
                        }

                        if (!gotAudio) {
                            silentTicks++;
                            if (silentTicks >= 4) {
                                agcPeak = Math.Max(0.012, agcPeak * 0.96);
                                for (int b = 0; b < BandCount; b++) smoothBands[b] *= 0.78;
                                DecayToSilence();
                            }
                            Thread.Sleep(22);
                            continue;
                        }

                        silentTicks = 0;
                        double rmsSq = 0;
                        for (int i = 0; i < FftSize; i++) {
                            double s = _ring[(_ringPos + i) & (FftSize - 1)];
                            rmsSq += s * s;
                            fftR[i] = s * _hann[i];
                            fftI[i] = 0.0;
                        }
                        double rms = Math.Sqrt(rmsSq / FftSize);
                        if (rms < 0.00025) {
                            for (int b = 0; b < BandCount; b++) smoothBands[b] *= 0.75;
                            DecayToSilence();
                            Thread.Sleep(22);
                            continue;
                        }

                        ComputeFft(fftR, fftI);

                        double binHz = (double)sampleRate / FftSize;
                        double frameMax = 0.0;
                        double[] rawBands = new double[BandCount];

                        for (int b = 0; b < BandCount; b++) {
                            int lo = Math.Max(1, (int)Math.Floor(BandEdgesHz[b] / binHz));
                            int hi = Math.Min((FftSize / 2) - 1, (int)Math.Ceiling(BandEdgesHz[b + 1] / binHz));
                            if (hi < lo) hi = lo;

                            double sumPow = 0.0;
                            int cnt = 0;
                            for (int k = lo; k <= hi; k++) {
                                double mag = Math.Sqrt(fftR[k] * fftR[k] + fftI[k] * fftI[k]) / (FftSize * 0.5);
                                sumPow += mag * mag;
                                cnt++;
                            }
                            double bandRms = cnt > 0 ? Math.Sqrt(sumPow / cnt) : 0.0;
                            // Pink-spectrum tilt compensation so mids/highs stay visually expressive
                            double centerHz = Math.Sqrt(BandEdgesHz[b] * BandEdgesHz[b + 1]);
                            double tilt = Math.Pow(centerHz / 120.0, 0.36);
                            double weighted = bandRms * tilt;
                            rawBands[b] = weighted;
                            if (weighted > frameMax) frameMax = weighted;
                        }

                        // Adaptive Auto-Gain Control: tracks quiet BGM and loud music smoothly
                        if (frameMax > agcPeak) {
                            agcPeak = agcPeak * 0.65 + frameMax * 0.35;
                        } else {
                            agcPeak = Math.Max(0.010, agcPeak * 0.992);
                        }

                        lock (_lock) {
                            for (int b = 0; b < BandCount; b++) {
                                double norm = rawBands[b] / (agcPeak * 1.05);
                                // Perceptual log compression for punchy musical response
                                double curved = Math.Log10(1.0 + norm * 9.0);
                                double clamped = Math.Max(0.04, Math.Min(0.98, curved));
                                double alpha = clamped > smoothBands[b] ? 0.58 : 0.24;
                                smoothBands[b] += (clamped - smoothBands[b]) * alpha;
                                _bands[b] = smoothBands[b];
                            }
                        }

                        Thread.Sleep(22);
                    }
                } catch {
                    CaptureActive = false;
                    DecayToSilence();
                    Thread.Sleep(1000);
                } finally {
                    try { if (client != null) client.Stop(); } catch {}
                    try { if (cap != null) Marshal.ReleaseComObject(cap); } catch {}
                    try { if (client != null) Marshal.ReleaseComObject(client); } catch {}
                }
            }
        } finally {
            CaptureActive = false;
            CoUninitialize();
        }
    }
}

public class ObsNcmHttpServer {
    private HttpListener _listener;
    private Thread _thread;
    private volatile bool _running = false;
    private readonly object _lock = new object();
    public readonly WasapiSpectrumAnalyzer Spectrum = new WasapiSpectrumAnalyzer();
    private int _sseClients = 0;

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
    public string BoundsFilePath = "";
    private string _lastBoundsPayload = "";

    private static readonly double TickToMs = 1000.0 / Stopwatch.Frequency;

    public bool Start(int port) {
        try {
            _listener = new HttpListener();
            _listener.Prefixes.Add("http://127.0.0.1:" + port + "/");
            _listener.Start();
            _running = true;
            Spectrum.Start();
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
        Spectrum.Stop();
        try { if (_listener != null) _listener.Stop(); } catch {}
        try { if (_listener != null) _listener.Close(); } catch {}
    }

    public void SetConfig(string lyricsMode, long offsetMs, bool realSpectrum) {
        lock (_lock) {
            if (!string.IsNullOrEmpty(lyricsMode)) LyricsMode = lyricsMode;
            LyricOffsetMs = offsetMs;
            Spectrum.Enabled = realSpectrum;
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

    public void UpdateTrackMetadata(string songId, string artist, string coverUrl, long durationMs, string lyricsJson, string lyricsStatus) {
        lock (_lock) {
            if (!string.IsNullOrEmpty(songId)) SongId = songId;
            if (!string.IsNullOrEmpty(artist)) Artist = artist;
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
            var captured = ctx;
            ThreadPool.QueueUserWorkItem(_ => HandleRequest(captured));
        }
    }

    private void HandleRequest(HttpListenerContext ctx) {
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
                return;
            }

            string path = (req.Url.AbsolutePath ?? "/").ToLowerInvariant();

            if (path == "/spectrum-stream") {
                if (Interlocked.Increment(ref _sseClients) > 8) {
                    Interlocked.Decrement(ref _sseClients);
                    resp.StatusCode = 503;
                    resp.Close();
                    return;
                }
                try {
                    resp.ContentType = "text/event-stream; charset=utf-8";
                    resp.SendChunked = true;
                    var stream = resp.OutputStream;
                    while (_running && !ShutdownRequested) {
                        string line = Spectrum.Enabled && Spectrum.CaptureActive
                            ? "data: " + Spectrum.FormatBandsArray() + "\n\n"
                            : "data: null\n\n";
                        byte[] chunk = Encoding.UTF8.GetBytes(line);
                        stream.Write(chunk, 0, chunk.Length);
                        stream.Flush();
                        Thread.Sleep(33);
                    }
                } catch {
                    // Client disconnected
                } finally {
                    Interlocked.Decrement(ref _sseClients);
                    try { resp.Close(); } catch {}
                }
                return;
            }

            string body = "{\"ok\":true}";

            if (path == "/now-playing" || path == "/state" || path == "/") {
                body = BuildNowPlayingJson();
            } else if (path == "/spectrum") {
                body = "{\"ok\":true,\"enabled\":" + (Spectrum.Enabled ? "true" : "false")
                    + ",\"active\":" + (Spectrum.CaptureActive ? "true" : "false")
                    + ",\"bands\":" + Spectrum.FormatBandsArray() + "}";
            } else if (path == "/overlay-bounds") {
                double cx = 0, cy = 0, w = 0, h = 0, r = 20;
                bool okCx = double.TryParse(req.QueryString["cx"] ?? "", NumberStyles.Float, CultureInfo.InvariantCulture, out cx);
                bool okCy = double.TryParse(req.QueryString["cy"] ?? "", NumberStyles.Float, CultureInfo.InvariantCulture, out cy);
                bool okW = double.TryParse(req.QueryString["w"] ?? "", NumberStyles.Float, CultureInfo.InvariantCulture, out w);
                bool okH = double.TryParse(req.QueryString["h"] ?? "", NumberStyles.Float, CultureInfo.InvariantCulture, out h);
                double.TryParse(req.QueryString["r"] ?? "20", NumberStyles.Float, CultureInfo.InvariantCulture, out r);
                if (okCx && okCy && okW && okH && w > 10 && h > 10 && !string.IsNullOrEmpty(BoundsFilePath)) {
                    string line = string.Format(CultureInfo.InvariantCulture, "{0:0.0},{1:0.0},{2:0.0},{3:0.0},{4:0.0}", cx, cy, w, h, r);
                    lock (_lock) {
                        if (line != _lastBoundsPayload) {
                            _lastBoundsPayload = line;
                            try { File.WriteAllText(BoundsFilePath, line, Encoding.ASCII); } catch {}
                        }
                    }
                    body = "{\"ok\":true}";
                } else {
                    body = "{\"ok\":false,\"error\":\"invalid_bounds\"}";
                }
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
  return ($s.ToLowerInvariant() -replace '[\s\(\)\[\]\uFF08\uFF09\u3010\u3011\-_/\u00B7,\uFF0C\.\u3002''"\u201C\u201D&\u3001]', '')
}

function Split-ArtistTokens([string]$s) {
  if ([string]::IsNullOrWhiteSpace($s)) { return @() }
  $parts = $s -split '\s*(?:/|,|\u3001|&|;|\bfeat\.?|\bft\.?)\s*'
  $tokens = @()
  foreach ($p in $parts) {
    $k = Normalize-Key $p
    if ($k) { $tokens += $k }
  }
  return $tokens
}

function Format-ArtistDisplay([string]$s) {
  if ([string]::IsNullOrWhiteSpace($s)) { return "" }
  $parts = $s -split '\s*(?:/|\u3001|;)\s*' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
  if ($parts.Count -gt 1) { return ($parts -join " / ") }
  return $s.Trim()
}

function Match-ArtistsDetail($smtcTokens, $candArtistNames) {
  if (-not $smtcTokens -or $smtcTokens.Count -eq 0) {
    return @{ matched = $true; score = 10; hits = 0 }
  }
  if (-not $candArtistNames -or $candArtistNames.Count -eq 0) {
    return @{ matched = $false; score = 0; hits = 0 }
  }
  $candTokens = @()
  foreach ($n in $candArtistNames) {
    $k = Normalize-Key ([string]$n)
    if ($k) { $candTokens += $k }
  }
  if ($candTokens.Count -eq 0) {
    return @{ matched = $false; score = 0; hits = 0 }
  }
  $candAll = ($candTokens -join "")
  $hits = 0
  $score = 0

  # Strong bonus when the primary (first) artist matches exactly
  if ($candTokens[0] -eq $smtcTokens[0]) {
    $score += 40
  }

  foreach ($st in $smtcTokens) {
    $bestTokScore = 0
    foreach ($ct in $candTokens) {
      if ($ct -eq $st) {
        $bestTokScore = 50
        break
      } elseif ($ct.Contains($st) -or $st.Contains($ct)) {
        if ($bestTokScore -lt 15) { $bestTokScore = 15 }
      }
    }
    if ($bestTokScore -eq 0 -and $candAll -and ($candAll.Contains($st) -or $st.Contains($candAll))) {
      $bestTokScore = 10
    }
    if ($bestTokScore -gt 0) {
      $hits++
      $score += $bestTokScore
    }
  }

  # Slight bonus when artist count matches exactly
  if ($hits -gt 0 -and $candTokens.Count -eq $smtcTokens.Count) {
    $score += 10
  }

  return @{ matched = ($hits -gt 0); score = $score; hits = $hits }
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

function Find-TrackInPlayingList([string]$title, [string]$artist, [string]$album = "") {
  Refresh-PlayingListCache
  if (-not $script:playingListCache -or $script:playingListCache.Count -eq 0) { return $null }
  $nt = Normalize-Key $title
  $naAlbum = Normalize-Key $album
  $smtcTokens = @(Split-ArtistTokens $artist)
  $bestMeta = $null
  $bestScore = -1

  # Scan all entries (never early-break) so duplicate song titles pick the exact version
  foreach ($entry in $script:playingListCache) {
    $tr = $entry.track
    if (-not $tr -or -not $tr.name) { continue }
    $candTitle = Normalize-Key ([string]$tr.name)
    $titleScore = 0
    if ($candTitle -eq $nt) {
      $titleScore = 100
      if ([string]$tr.name -ceq $title) { $titleScore += 25 }
    } elseif ($nt.Length -ge 2 -and ($candTitle.StartsWith($nt) -or $nt.StartsWith($candTitle))) {
      $titleScore = 60
    } else {
      continue
    }

    $artistNames = @()
    if ($tr.artists) {
      $artistNames = @($tr.artists | ForEach-Object { [string]$_.name } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    }
    $aRes = Match-ArtistsDetail $smtcTokens $artistNames
    $albumBonus = 0
    if ($naAlbum -and $tr.album -and $tr.album.name) {
      $candAlb = Normalize-Key ([string]$tr.album.name)
      if ($candAlb -eq $naAlbum) { $albumBonus = 45 }
      elseif ($candAlb.Contains($naAlbum) -or $naAlbum.Contains($candAlb)) { $albumBonus = 20 }
    }
    $totalScore = $titleScore + $aRes.score + $albumBonus

    if ($totalScore -gt $bestScore) {
      $bestScore = $totalScore
      $bestMeta = @{
        songId = [string]$tr.id
        artist = ($artistNames -join " / ")
        artistMatched = $aRes.matched
        durationMs = [long]($tr.duration)
        coverUrl = Normalize-CoverUrl ([string]$tr.album.picUrl)
        album = [string]$tr.album.name
      }
    }
  }
  return $bestMeta
}

function Search-NetEaseSong([string]$title, [string]$artist, [string]$album = "") {
  $cleanArtist = ($artist -replace '[/,\u3001&;]+', ' ').Trim()
  $query = if ($cleanArtist) { "$title $cleanArtist" } else { $title }
  $encoded = [uri]::EscapeDataString($query)
  $raw = Fetch-Utf8Text "https://music.163.com/api/search/get/web?s=$encoded&type=1&limit=8"
  if (-not $raw) { return $null }
  try {
    $json = $raw | ConvertFrom-Json
    $songs = $json.result.songs
    if (-not $songs -or $songs.Count -eq 0) {
      # Retry with title + first artist only if multi-artist query returned empty
      $firstArtist = ($cleanArtist -split '\s+')[0]
      if ($firstArtist -and $firstArtist -ne $cleanArtist) {
        $encoded2 = [uri]::EscapeDataString("$title $firstArtist")
        $raw2 = Fetch-Utf8Text "https://music.163.com/api/search/get/web?s=$encoded2&type=1&limit=5"
        if ($raw2) {
          $json2 = $raw2 | ConvertFrom-Json
          $songs = $json2.result.songs
        }
      }
    }
    if (-not $songs -or $songs.Count -eq 0) { return $null }

    $nt = Normalize-Key $title
    $naAlbum = Normalize-Key $album
    $smtcTokens = @(Split-ArtistTokens $artist)
    $best = $songs[0]
    $bestScore = -1
    $bestMatched = $false

    foreach ($s in $songs) {
      $st = Normalize-Key ([string]$s.name)
      $tScore = 10
      if ($st -eq $nt) {
        $tScore = 100
        if ([string]$s.name -ceq $title) { $tScore += 25 }
      } elseif ($nt.Length -ge 2 -and ($st.Contains($nt) -or $nt.Contains($st))) {
        $tScore = 60
      }
      $aNames = if ($s.artists) { @($s.artists | ForEach-Object { [string]$_.name } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) } else { @() }
      $aRes = Match-ArtistsDetail $smtcTokens $aNames
      $albumBonus = 0
      if ($naAlbum -and $s.album -and $s.album.name) {
        $candAlb = Normalize-Key ([string]$s.album.name)
        if ($candAlb -eq $naAlbum) { $albumBonus = 45 }
      }
      $score = $tScore + $aRes.score + $albumBonus
      if ($score -gt $bestScore) {
        $bestScore = $score
        $best = $s
        $bestMatched = $aRes.matched
      }
    }

    $bestArtists = if ($best.artists) { (@($best.artists | ForEach-Object { [string]$_.name } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) -join " / ") } else { "" }
    $pic = ""
    if ($best.album -and $best.album.picUrl) { $pic = Normalize-CoverUrl ([string]$best.album.picUrl) }
    elseif ($best.artists -and $best.artists.Count -gt 0 -and $best.artists[0].img1v1Url) { $pic = Normalize-CoverUrl ([string]$best.artists[0].img1v1Url) }
    return @{
      songId = [string]$best.id
      artist = $bestArtists
      artistMatched = $bestMatched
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
$server.BoundsFilePath = $BoundsPath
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
          $realSpec = if ($null -ne $cjson.realSpectrum) { [bool]$cjson.realSpectrum } else { $true }
          $server.SetConfig([string]$cjson.lyricsMode, [long]$cjson.lyricOffsetMs, $realSpec)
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

      # Push title & formatted SMTC artist immediately so overlay updates with zero network delay
      $initialArtist = Format-ArtistDisplay $artist
      $server.SetTrack($true, $statusStr, $appId, $title, $initialArtist, $album, "", "", $smtcDurMs, $initPos, $tlMode, "[]", "loading")

      # Resolve full multi-artist list, songId, duration, cover art, and lyrics
      if ($lyricCache.ContainsKey($trackKey)) {
        $cached = $lyricCache[$trackKey]
        $server.UpdateTrackMetadata($cached.songId, $cached.artist, $cached.coverUrl, $cached.durationMs, $cached.lyricsJson, $cached.lyricsStatus)
      } else {
        $meta = Find-TrackInPlayingList $title $artist $album
        if (-not $meta) {
          $meta = Search-NetEaseSong $title $artist $album
        }
        $songId = if ($meta) { $meta.songId } else { "" }
        $fullArtist = if ($meta -and $meta.artistMatched -and -not [string]::IsNullOrWhiteSpace($meta.artist)) { $meta.artist } else { $initialArtist }
        $dur = if ($meta -and $meta.durationMs -gt 0) { $meta.durationMs } else { $smtcDurMs }
        $cov = if ($meta -and $meta.artistMatched) { $meta.coverUrl } else { "" }
        $lrcRes = Fetch-NetEaseLyrics $songId

        if ($lyricCache.Count -gt 120) { $lyricCache.Clear() }
        $lyricCache[$trackKey] = @{
          songId = $songId
          artist = $fullArtist
          coverUrl = $cov
          durationMs = $dur
          lyricsJson = $lrcRes.json
          lyricsStatus = $lrcRes.status
        }
        $server.UpdateTrackMetadata($songId, $fullArtist, $cov, $dur, $lrcRes.json, $lrcRes.status)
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

-- ==================== Exact OBS Scene-Transform Matrix Auto-Sync for liquid-glass.shader ====================
-- Maps live webpage capsule bounds -> Browser Source OBS Transform (pos/scale/bounds/crop/flip)
-- -> OBS Canvas -> Target Shader Source Inverse Transform (handles scale, move, crop & horizontal flip!)

local function mat2d_identity()
  return { a = 1, b = 0, c = 0, d = 1, tx = 0, ty = 0 }
end

local function mat2d_from_obs(m)
  return { a = m.x.x, b = m.y.x, c = m.x.y, d = m.y.y, tx = m.t.x, ty = m.t.y }
end

local function mat2d_mul(parent_m, child_m)
  return {
    a  = parent_m.a * child_m.a  + parent_m.b * child_m.c,
    b  = parent_m.a * child_m.b  + parent_m.b * child_m.d,
    c  = parent_m.c * child_m.a  + parent_m.d * child_m.c,
    d  = parent_m.c * child_m.b  + parent_m.d * child_m.d,
    tx = parent_m.a * child_m.tx + parent_m.b * child_m.ty + parent_m.tx,
    ty = parent_m.c * child_m.tx + parent_m.d * child_m.ty + parent_m.ty,
  }
end

local function mat2d_apply(m, x, y)
  return m.a * x + m.b * y + m.tx, m.c * x + m.d * y + m.ty
end

local function mat2d_invert_apply(m, x, y)
  local det = m.a * m.d - m.b * m.c
  if math.abs(det) < 1e-6 then return nil, nil end
  local dx, dy = x - m.tx, y - m.ty
  return (m.d * dx - m.b * dy) / det, (-m.c * dx + m.a * dy) / det
end

local function get_item_local_matrix(item, src)
  -- Primary: exact OBS draw transform matrix (handles pos, scale, flip, rot, crop, bounds, align)
  if obs.matrix4 ~= nil and obs.obs_sceneitem_get_draw_transform ~= nil then
    local ok, res = pcall(function()
      local raw_m = obs.matrix4()
      obs.obs_sceneitem_get_draw_transform(item, raw_m)
      return mat2d_from_obs(raw_m)
    end)
    if ok and res ~= nil then
      return res
    end
  end

  -- Fallback: compute exact 2D affine matrix from pos / scale / crop / bounds / alignment
  local pos = obs.vec2()
  local scl = obs.vec2()
  local bnd = obs.vec2()
  local crop = obs.obs_sceneitem_crop()
  obs.obs_sceneitem_get_pos(item, pos)
  obs.obs_sceneitem_get_scale(item, scl)
  obs.obs_sceneitem_get_bounds(item, bnd)
  obs.obs_sceneitem_get_crop(item, crop)
  local btype = obs.obs_sceneitem_get_bounds_type(item)
  local align = obs.obs_sceneitem_get_alignment(item)
  local balign = obs.obs_sceneitem_get_bounds_alignment(item)

  local sw = math.max(1, obs.obs_source_get_width(src) - crop.left - crop.right)
  local sh = math.max(1, obs.obs_source_get_height(src) - crop.top - crop.bottom)
  local sx, sy = scl.x, scl.y
  local eff_w, eff_h = math.abs(sw * sx), math.abs(sh * sy)
  local box_w, box_h = eff_w, eff_h
  local inner_ox, inner_oy = 0, 0

  if btype ~= obs.OBS_BOUNDS_NONE and bnd.x > 0 and bnd.y > 0 then
    box_w, box_h = bnd.x, bnd.y
    local sign_x = (scl.x < 0) and -1 or 1
    local sign_y = (scl.y < 0) and -1 or 1
    if btype == obs.OBS_BOUNDS_STRETCH then
      sx = (bnd.x / sw) * sign_x
      sy = (bnd.y / sh) * sign_y
    elseif btype == obs.OBS_BOUNDS_SCALE_INNER or btype == obs.OBS_BOUNDS_SCALE_OUTER then
      local rx = bnd.x / sw
      local ry = bnd.y / sh
      local r = (btype == obs.OBS_BOUNDS_SCALE_INNER) and math.min(rx, ry) or math.max(rx, ry)
      sx = r * sign_x
      sy = r * sign_y
    elseif btype == obs.OBS_BOUNDS_SCALE_TO_WIDTH then
      local r = bnd.x / sw
      sx = r * sign_x
      sy = r * sign_y
    elseif btype == obs.OBS_BOUNDS_SCALE_TO_HEIGHT then
      local r = bnd.y / sh
      sx = r * sign_x
      sy = r * sign_y
    end
    eff_w, eff_h = math.abs(sw * sx), math.abs(sh * sy)

    local bh_align = balign % 4 -- 1=left, 2=right, 0=center
    local bv_align = math.floor(balign / 4) -- 1=top, 2=bottom, 0=center
    if bh_align == 2 then inner_ox = box_w - eff_w
    elseif bh_align ~= 1 then inner_ox = (box_w - eff_w) * 0.5 end
    if bv_align == 2 then inner_oy = box_h - eff_h
    elseif bv_align ~= 1 then inner_oy = (box_h - eff_h) * 0.5 end
  end

  local h_align = align % 4 -- 1=left, 2=right, 0=center
  local v_align = math.floor(align / 4) -- 1=top, 2=bottom, 0=center
  local box_x0 = pos.x
  local box_y0 = pos.y
  if h_align == 2 then box_x0 = pos.x - box_w
  elseif h_align ~= 1 then box_x0 = pos.x - box_w * 0.5 end
  if v_align == 2 then box_y0 = pos.y - box_h
  elseif v_align ~= 1 then box_y0 = pos.y - box_h * 0.5 end

  local tx = box_x0 + inner_ox + ((sx < 0) and eff_w or 0)
  local ty = box_y0 + inner_oy + ((sy < 0) and eff_h or 0)
  return { a = sx, b = 0, c = 0, d = sy, tx = tx, ty = ty }
end

local function collect_scene_items(scene, parent_m, out_list, lists_to_release)
  local items = obs.obs_scene_enum_items(scene)
  if items == nil then return end
  table.insert(lists_to_release, items)
  for _, item in ipairs(items) do
    local visible = obs.obs_sceneitem_visible(item)
    local src = obs.obs_sceneitem_get_source(item)
    if src ~= nil then
      local local_m = get_item_local_matrix(item, src)
      local world_m = mat2d_mul(parent_m, local_m)

      if obs.obs_sceneitem_is_group(item) then
        if visible then
          local grp_items = obs.obs_sceneitem_group_enum_items(item)
          if grp_items ~= nil then
            table.insert(lists_to_release, grp_items)
            for _, gitem in ipairs(grp_items) do
              local gvis = obs.obs_sceneitem_visible(gitem)
              local gsrc = obs.obs_sceneitem_get_source(gitem)
              if gsrc ~= nil then
                local gworld = mat2d_mul(world_m, get_item_local_matrix(gitem, gsrc))
                local gcrop = obs.obs_sceneitem_crop()
                obs.obs_sceneitem_get_crop(gitem, gcrop)
                table.insert(out_list, {
                  item = gitem,
                  src = gsrc,
                  visible = gvis,
                  world_m = gworld,
                  crop_l = gcrop.left,
                  crop_t = gcrop.top,
                  crop_r = gcrop.right,
                  crop_b = gcrop.bottom,
                })
              end
            end
          end
        end
      else
        local crop = obs.obs_sceneitem_crop()
        obs.obs_sceneitem_get_crop(item, crop)
        table.insert(out_list, {
          item = item,
          src = src,
          visible = visible,
          world_m = world_m,
          crop_l = crop.left,
          crop_t = crop.top,
          crop_r = crop.right,
          crop_b = crop.bottom,
        })
      end
    end
  end
end

local function is_overlay_browser_source(src)
  if obs.obs_source_get_id(src) ~= "browser_source" then return false end
  local s = obs.obs_source_get_settings(src)
  if s == nil then return false end
  local url = string.lower(obs.obs_data_get_string(s, "url") or "")
  local lfile = string.lower(obs.obs_data_get_string(s, "local_file") or "")
  local bw = obs.obs_data_get_int(s, "width")
  local bh = obs.obs_data_get_int(s, "height")
  obs.obs_data_release(s)

  if string.find(url, "obs%-overlay") or string.find(url, "obs%.keita") or string.find(lfile, "obs%-overlay") then
    return true
  end
  return (bw == 3840 and bh == 2160)
end

local function apply_to_single_filter(flt, key_prefix, bx, by, bw, bh, br)
  if flt == nil then return 0 end
  if obs.obs_source_get_id(flt) ~= "shader_filter" then return 0 end
  local s = obs.obs_source_get_settings(flt)
  if s == nil then return 0 end
  local updated = 0
  local file_name = obs.obs_data_get_string(s, "shader_file_name") or ""
  if string.find(string.lower(file_name), "liquid%-glass") then
    local flt_key = key_prefix .. "|" .. (obs.obs_source_get_name(flt) or "")
    local sig = string.format("%.1f,%.1f,%.1f,%.1f,%.1f", bx, by, bw, bh, br)
    if bridge_state.last_applied_map[flt_key] ~= sig then
      bridge_state.last_applied_map[flt_key] = sig
      obs.obs_data_set_int(s, "layout_preset", 3)
      obs.obs_data_set_double(s, "box_x", bx)
      obs.obs_data_set_double(s, "box_y", by)
      obs.obs_data_set_double(s, "bar_width", bw)
      obs.obs_data_set_double(s, "bar_height", bh)
      obs.obs_data_set_double(s, "corner_radius", br)
      obs.obs_source_update(flt, s)
      updated = 1
    end
  end
  obs.obs_data_release(s)
  return updated
end

local function update_liquid_glass_filters_on_source(src, key_prefix, bx, by, bw, bh, br)
  if src == nil then return 0 end
  local updated = 0

  -- Prefer obs_source_get_filter_by_name (100% supported in all obslua versions)
  local candidates = {
    cfg.shader_filter_name or "User-defined shader",
    "User-defined shader",
    "User-defined shader 2",
    "用户自定义着色器",
    "Liquid Glass",
    "液态玻璃",
    "liquid-glass",
  }
  local seen = {}
  for _, name in ipairs(candidates) do
    if name and name ~= "" and not seen[name] then
      seen[name] = true
      local flt = obs.obs_source_get_filter_by_name(src, name)
      if flt ~= nil then
        updated = updated + apply_to_single_filter(flt, key_prefix, bx, by, bw, bh, br)
        obs.obs_source_release(flt)
      end
    end
  end
  return updated
end

local function read_page_bounds(scene_name)
  if bridge_state.bounds_path then
    local f = io.open(bridge_state.bounds_path, "rb")
    if f then
      local content = f:read("*a")
      f:close()
      if content and content ~= "" then
        local cx, cy, w, h, r = content:match("^([%d%.%-]+),([%d%.%-]+),([%d%.%-]+),([%d%.%-]+),([%d%.%-]+)")
        cx, cy, w, h, r = tonumber(cx), tonumber(cy), tonumber(w), tonumber(h), tonumber(r)
        if cx and cy and w and h and r and w > 10 and h > 10 then
          bridge_state.page_bounds = { cx = cx, cy = cy, w = w, h = h, r = r }
        end
      end
    end
  end

  if bridge_state.page_bounds then
    return bridge_state.page_bounds
  end

  -- Smart fallback before Browser Source sends its first live report
  local lower = string.lower(scene_name or "")
  local is_full = string.find(lower, "%[full%]") or string.find(lower, "【full】")
  if is_full then
    return { cx = 2590, cy = 2058, w = 2400, h = 104, r = 26 }
  end
  return { cx = 1920, cy = 72, w = 1960, h = 88, r = 20 }
end

local function sync_liquid_glass_bounds_inner()
  if not bridge_state.running or not cfg.auto_sync_glass then return end

  local scene_src = obs.obs_frontend_get_current_scene()
  if scene_src == nil then return end
  local scene_name = obs.obs_source_get_name(scene_src) or ""
  local scene = obs.obs_scene_from_source(scene_src)
  if scene == nil then
    for _, lst in ipairs(lists_to_release) do
    obs.sceneitem_list_release(lst)
  end
  obs.obs_source_release(scene_src)
    return
  end

  local pb = read_page_bounds(scene_name)
  local entries = {}
  local lists_to_release = {}
  collect_scene_items(scene, mat2d_identity(), entries, lists_to_release)

  -- 1. Find the visible Overlay Browser Source in the active scene
  local ov_entry = nil
  for _, e in ipairs(entries) do
    if e.visible and is_overlay_browser_source(e.src) then
      ov_entry = e
      break
    end
  end

  -- 2. Transform webpage capsule rect into exact OBS Canvas coordinates
  local can_x0, can_y0, can_x1, can_y1
  local can_r = pb.r

  if ov_entry ~= nil then
    local bw = obs.obs_source_get_width(ov_entry.src)
    local bh = obs.obs_source_get_height(ov_entry.src)
    if bw <= 0 then bw = 3840 end
    if bh <= 0 then bh = 2160 end

    local sx = bw / 3840.0
    local sy = bh / 2160.0
    local lx0 = (pb.cx - pb.w * 0.5) * sx - ov_entry.crop_l
    local ly0 = (pb.cy - pb.h * 0.5) * sy - ov_entry.crop_t
    local lx1 = (pb.cx + pb.w * 0.5) * sx - ov_entry.crop_l
    local ly1 = (pb.cy + pb.h * 0.5) * sy - ov_entry.crop_t

    local ax, ay = mat2d_apply(ov_entry.world_m, lx0, ly0)
    local bx, by = mat2d_apply(ov_entry.world_m, lx1, ly0)
    local cx, cy = mat2d_apply(ov_entry.world_m, lx0, ly1)
    local dx, dy = mat2d_apply(ov_entry.world_m, lx1, ly1)

    can_x0 = math.min(ax, bx, cx, dx)
    can_y0 = math.min(ay, by, cy, dy)
    can_x1 = math.max(ax, bx, cx, dx)
    can_y1 = math.max(ay, by, cy, dy)

    local ov_scale_y = math.sqrt(ov_entry.world_m.b * ov_entry.world_m.b + ov_entry.world_m.d * ov_entry.world_m.d)
    can_r = pb.r * sy * ov_scale_y
  else
    can_x0 = pb.cx - pb.w * 0.5
    can_y0 = pb.cy - pb.h * 0.5
    can_x1 = pb.cx + pb.w * 0.5
    can_y1 = pb.cy + pb.h * 0.5
  end

  local total_updated = 0

  -- 3. Map OBS Canvas rect into each scene item's own pre-transform shader UV space (handles move/scale/crop/flip!)
  for idx, e in ipairs(entries) do
    local sw = obs.obs_source_get_width(e.src)
    local sh = obs.obs_source_get_height(e.src)
    if sw > 0 and sh > 0 then
      local p1x, p1y = mat2d_invert_apply(e.world_m, can_x0, can_y0)
      local p2x, p2y = mat2d_invert_apply(e.world_m, can_x1, can_y0)
      local p3x, p3y = mat2d_invert_apply(e.world_m, can_x0, can_y1)
      local p4x, p4y = mat2d_invert_apply(e.world_m, can_x1, can_y1)
      if p1x and p2x and p3x and p4x then
        local u0 = (math.min(p1x, p2x, p3x, p4x) + e.crop_l) / sw
        local v0 = (math.min(p1y, p2y, p3y, p4y) + e.crop_t) / sh
        local u1 = (math.max(p1x, p2x, p3x, p4x) + e.crop_l) / sw
        local v1 = (math.max(p1y, p2y, p3y, p4y) + e.crop_t) / sh

        local ref_x = ((u0 + u1) * 0.5) * 3840.0
        local ref_y = ((v0 + v1) * 0.5) * 2160.0
        local ref_w = math.max(10.0, (u1 - u0) * 3840.0)
        local ref_h = math.max(10.0, (v1 - v0) * 2160.0)
        local bg_scale_y = math.sqrt(e.world_m.b * e.world_m.b + e.world_m.d * e.world_m.d)
        local ref_r = (bg_scale_y > 1e-4) and ((can_r / bg_scale_y) / sh * 2160.0) or pb.r

        local key_prefix = scene_name .. "|item|" .. (obs.obs_source_get_name(e.src) or tostring(idx))
        total_updated = total_updated + update_liquid_glass_filters_on_source(e.src, key_prefix, ref_x, ref_y, ref_w, ref_h, ref_r)
      end
    end
  end

  -- 4. Also support liquid-glass.shader attached directly to the Scene itself
  local ovi = obs.obs_video_info()
  if obs.obs_get_video_info(ovi) and ovi.base_width > 0 and ovi.base_height > 0 then
    local sx = 3840.0 / ovi.base_width
    local sy = 2160.0 / ovi.base_height
    local ref_x = ((can_x0 + can_x1) * 0.5) * sx
    local ref_y = ((can_y0 + can_y1) * 0.5) * sy
    local ref_w = math.max(10.0, (can_x1 - can_x0) * sx)
    local ref_h = math.max(10.0, (can_y1 - can_y0) * sy)
    local ref_r = can_r * sy
    total_updated = total_updated + update_liquid_glass_filters_on_source(scene_src, scene_name .. "|scene", ref_x, ref_y, ref_w, ref_h, ref_r)
  end

  for _, lst in ipairs(lists_to_release) do
    obs.sceneitem_list_release(lst)
  end
  obs.obs_source_release(scene_src)

  if total_updated > 0 and not bridge_state.shader_synced_logged then
    bridge_state.shader_synced_logged = true
    obs.script_log(obs.LOG_INFO, string.format(
      "[NCM Bridge] Live OBS transform sync active on scene [%s] (canvas=%.0f,%.0f %.0fx%.0f)",
      scene_name, (can_x0 + can_x1) * 0.5, (can_y0 + can_y1) * 0.5, can_x1 - can_x0, can_y1 - can_y0
    ))
  end
end

local function sync_liquid_glass_bounds()
  local ok, err = pcall(sync_liquid_glass_bounds_inner)
  if not ok then
    local msg = tostring(err)
    if msg ~= bridge_state.last_sync_err then
      bridge_state.last_sync_err = msg
      obs.script_log(obs.LOG_WARNING, "[NCM Bridge] Glass sync error: " .. msg)
    end
  end
end

local function stop_bridge()
  if bridge_state.timer_active then
    obs.timer_remove(sync_liquid_glass_bounds)
    bridge_state.timer_active = false
  end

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
  bridge_state.bounds_path = nil
  bridge_state.page_bounds = nil
  bridge_state.last_applied_map = {}
  bridge_state.shader_synced_logged = false
end

local function start_bridge()
  stop_bridge()
  if not cfg.enabled then return end

  local port = cfg.port or 18630
  local temp_dir = get_temp_dir()
  local ps1_path = temp_dir .. "\\obs-ncm-bridge-" .. tostring(port) .. ".ps1"
  local cfg_path = write_config_file(port, false)
  local bounds_path = temp_dir .. "\\obs-ncm-bounds-" .. tostring(port) .. ".txt"

  if not write_text_file(ps1_path, "\239\187\191" .. PS_BRIDGE_SCRIPT) then
    return
  end

  bridge_state.ps1_path = ps1_path
  bridge_state.cfg_path = cfg_path
  bridge_state.bounds_path = bounds_path
  bridge_state.port = port

  local parent_pid = 0
  if win32_ready then
    parent_pid = tonumber(ffi.C.GetCurrentProcessId()) or 0
  end

  local cmd = string.format(
    'powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "%s" -Port %d -ConfigPath "%s" -BoundsPath "%s" -ParentPid %d',
    ps1_path, port, cfg_path, bounds_path, parent_pid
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
      obs.timer_add(sync_liquid_glass_bounds, 40)
      bridge_state.timer_active = true
      obs.script_log(obs.LOG_INFO, string.format("[NCM Bridge] Started on http://127.0.0.1:%d/now-playing (PID %d)", port, tonumber(pi.dwProcessId)))
    else
      obs.script_log(obs.LOG_ERROR, "[NCM Bridge] Failed to start hidden bridge process via CreateProcessW")
    end
  else
    -- Non-FFI fallback
    os.execute('start "" /B ' .. cmd)
    bridge_state.running = true
    obs.timer_add(sync_liquid_glass_bounds, 40)
    bridge_state.timer_active = true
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
  obs.obs_data_set_default_bool(settings, "real_spectrum", true)
  obs.obs_data_set_default_bool(settings, "auto_sync_glass", true)
  obs.obs_data_set_default_string(settings, "shader_filter_name", "User-defined shader")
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
  obs.obs_properties_add_bool(props, "real_spectrum", "启用真实音乐频谱 (Real-Time Audio FFT)")
  obs.obs_properties_add_bool(props, "auto_sync_glass", "液态玻璃自动追踪悬浮窗位置/缩放 (Auto-Sync Glass)")
  obs.obs_properties_add_text(props, "shader_filter_name", "液态玻璃滤镜名称 (Shader Filter Name)", obs.OBS_TEXT_DEFAULT)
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
  cfg.real_spectrum = obs.obs_data_get_bool(settings, "real_spectrum")
  cfg.auto_sync_glass = obs.obs_data_get_bool(settings, "auto_sync_glass")
  local fname = obs.obs_data_get_string(settings, "shader_filter_name")
  cfg.shader_filter_name = (fname and fname ~= "") and fname or "User-defined shader"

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

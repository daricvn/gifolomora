# Screen recording

Screen Record runs only on Windows. Dart orchestration lives in `lib/features/screen_record/` and `lib/core/services/record/`; native support lives in `windows/runner/`. Tool records selected monitor to temp segments, then opens result in Video Studio.

## Capture and audio

`FfmpegCommand.screenCapture` uses FFmpeg `gdigrab` through `gm_shim.dll`; recorder has dedicated workers outside conversion pool. Pause/resume records separate MKV segments because FFmpeg has no pause operation. Stop cancels cleanly; concat-demuxer stream-copy joins segments. FFmpeg and controller enforce 10-minute cap.

If a recording worker exits unexpectedly, the recorder stops audio capture and attempts to recover usable footage. Gifolomora explains the interruption and opens recovered footage in Video Studio when available.

Optional microphone capture uses `dshow`. FFmpeg has no WASAPI input on Windows, so `windows/runner/audio_loopback.cpp` captures system audio to WAV per segment; finalization muxes it with video and optional microphone audio.

## Control and native UI

`screen_retriever` identifies displays by raw Win32 device names because plugin's Windows display IDs are not unique. `RecordTarget` converts logical monitor geometry to physical pixels for gdigrab. Global hotkeys run only on home/record scopes or during recording; `RecordSettingsService` persists settings.

Native recording indicator is transparent, click-through, and capture-excluded; it covers recorded monitor. `NativeWindowChannel` carries indicator and audio-device calls. Stop hides indicator in `finally`. Controller sends finished file to `/video-studio`; off-Windows, route redirects home.

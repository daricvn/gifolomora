"""Opt-in Windows smoke: python test/native/gm_frame_probe_smoke.py DLL FFMPEG_BIN."""
import ctypes as c
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

dll, bindir = map(lambda x: str(Path(x).resolve()), sys.argv[1:3])
os.add_dll_directory(bindir)
lib = c.CDLL(dll)
lib.gm_frame_probe_open.argtypes = [c.c_char_p, c.POINTER(c.c_void_p)] + [c.POINTER(c.c_int)] * 4
lib.gm_frame_probe_next.argtypes = [c.c_void_p, c.POINTER(c.c_uint8), c.c_int, c.POINTER(c.c_int64), c.POINTER(c.c_int64)]
lib.gm_frame_probe_close.argtypes = [c.c_void_p]
lib.gm_frame_writer_open.argtypes = [c.c_char_p, c.c_int, c.c_int, c.c_int, c.c_int, c.POINTER(c.c_void_p)]
lib.gm_frame_writer_write.argtypes = [c.c_void_p, c.POINTER(c.c_uint8), c.c_int, c.c_int64, c.c_int64]
lib.gm_frame_writer_finish.argtypes = [c.c_void_p]
lib.gm_frame_writer_abort.argtypes = [c.c_void_p]
assert lib.gm_frame_probe_open(None, None, None, None, None, None) < 0
assert lib.gm_frame_probe_next(None, None, 0, None, None) < 0

with tempfile.TemporaryDirectory(prefix='gm_frame_probe_') as tmp:
    source, video, output = (str(Path(tmp) / name) for name in ('input.rgb', 'vfr.mkv', 'output.mov'))
    frame_size = 17 * 13 * 3
    pixels = bytes((i * 73 + i // 11) % 256 for i in range(frame_size * 4))
    Path(source).write_bytes(pixels)
    subprocess.run([str(Path(bindir) / 'ffmpeg.exe'), '-v', 'error', '-y', '-f', 'rawvideo',
        '-pixel_format', 'rgb24', '-video_size', '17x13', '-framerate', '10', '-i', source,
        '-vf', "settb=1/1000,setpts='if(eq(N,0),0,if(eq(N,1),100,if(eq(N,2),300,600)))'",
        '-fps_mode', 'passthrough', '-c:v', 'ffv1', '-pix_fmt', 'gbrp', video], check=True)
    probe = json.loads(subprocess.check_output([str(Path(bindir) / 'ffprobe.exe'), '-v', 'error',
        '-select_streams', 'v:0', '-show_frames', '-show_streams', '-of', 'json', video]))
    frames = probe['frames']
    handle = c.c_void_p()
    width, height, num, den = (c.c_int() for _ in range(4))
    assert lib.gm_frame_probe_open(os.fsencode(video), c.byref(handle), c.byref(width),
        c.byref(height), c.byref(num), c.byref(den)) == 0
    try:
        assert (width.value, height.value) == (17, 13)
        assert f'{num.value}/{den.value}' == probe['streams'][0]['time_base']
        got = []
        for index, expected in enumerate(frames):
            buffer = (c.c_uint8 * frame_size)()
            pts, duration = c.c_int64(), c.c_int64()
            assert lib.gm_frame_probe_next(handle, buffer, frame_size, c.byref(pts), c.byref(duration)) == 1
            assert bytes(buffer) == pixels[index * frame_size:(index + 1) * frame_size]
            # Missing timestamps remain AV_NOPTS_VALUE, never silently zero.
            assert pts.value == int(expected.get('best_effort_timestamp', -(1 << 63)))
            assert duration.value == int(expected.get('duration', expected.get('pkt_duration', 0)))
            got.append(pts.value)
        assert got == [0, 100, 300, 600]
        assert lib.gm_frame_probe_next(handle, buffer, frame_size, c.byref(pts), c.byref(duration)) == 0
    finally:
        lib.gm_frame_probe_close(handle)
    # MOV supports a contiguous VFR timeline with exact fractional-rate ticks.
    writer = c.c_void_p()
    assert lib.gm_frame_writer_open(os.fsencode(output), 17, 13, 1, 30000, c.byref(writer)) == 0
    timing = [(0, 1001), (1001, 2002), (3003, 3003), (6006, 1001)]
    try:
        for i, (pts, duration) in enumerate(timing):
            buffer = (c.c_uint8 * frame_size).from_buffer_copy(
                pixels[i * frame_size:(i + 1) * frame_size])
            assert lib.gm_frame_writer_write(writer, buffer, frame_size, pts, duration) == 0
        rc = lib.gm_frame_writer_finish(writer)
        writer = None
        assert rc == 0
    finally:
        if writer:
            lib.gm_frame_writer_abort(writer)

    metadata = json.loads(subprocess.check_output([str(Path(bindir) / 'ffprobe.exe'),
        '-v', 'error', '-select_streams', 'v:0', '-show_streams', '-of', 'json', output]))
    assert metadata['streams'][0]['duration_ts'] == 7007

    assert lib.gm_frame_probe_open(os.fsencode(output), c.byref(handle), c.byref(width),
        c.byref(height), c.byref(num), c.byref(den)) == 0
    try:
        assert (width.value, height.value, num.value, den.value) == (17, 13, 1, 30000)
        for i, expected in enumerate(timing):
            buffer = (c.c_uint8 * frame_size)()
            pts, duration = c.c_int64(), c.c_int64()
            assert lib.gm_frame_probe_next(handle, buffer, frame_size, c.byref(pts), c.byref(duration)) == 1
            assert (pts.value, duration.value) == expected, (pts.value, duration.value, expected)
            assert bytes(buffer) == pixels[i * frame_size:(i + 1) * frame_size]
        assert lib.gm_frame_probe_next(handle, buffer, frame_size, c.byref(pts), c.byref(duration)) == 0
    finally:
        lib.gm_frame_probe_close(handle)

    # Non-contiguous tracks must fail rather than silently stretching samples.
    writer = c.c_void_p()
    assert lib.gm_frame_writer_open(os.fsencode(output), 17, 13, 1, 30000, c.byref(writer)) == 0
    try:
        assert lib.gm_frame_writer_write(writer, buffer, frame_size, 0, 1001) == 0
        assert lib.gm_frame_writer_write(writer, buffer, frame_size, 2002, 1001) < 0
    finally:
        assert lib.gm_frame_writer_finish(writer) < 0
print('FFV1 decode and PNG/MOV VFR timing and RGB round-trip passed')

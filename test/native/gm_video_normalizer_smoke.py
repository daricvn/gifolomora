"""Windows native probe: gm_video_normalizer_smoke.py DLL FFmpeg-bin-directory [x265.exe]."""

import ctypes as c
import msvcrt
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'scripts'))
from generate_video_hdr_luts import bt709_transfer, hlg_to_linear, pq_to_linear

dll, bindir = (Path(value).resolve() for value in sys.argv[1:3])
dll_directory = os.add_dll_directory(str(bindir))
lib = c.CDLL(str(dll))
options_type = c.c_int32 * 12
info_type = c.c_int64 * 17
lib.gm_video_normalizer_open.argtypes = [
    c.c_void_p, c.c_void_p, c.POINTER(options_type), c.POINTER(c.c_void_p),
    c.POINTER(info_type), c.c_char_p, c.c_int,
]
lib.gm_video_normalizer_next.argtypes = [
    c.c_void_p, c.c_void_p, c.c_int, c.POINTER(c.c_int64), c.POINTER(c.c_int64),
    c.c_char_p, c.c_int,
]
lib.gm_video_normalizer_seek.argtypes = [c.c_void_p, c.c_int64, c.c_char_p, c.c_int]
lib.gm_video_normalizer_frame_format.argtypes = [c.c_void_p]
lib.gm_video_normalizer_frame_format.restype = c.c_uint32
lib.gm_video_normalizer_close.argtypes = [c.c_void_p]
lib.gm_video_normalizer_close.restype = None


def ffmpeg(*args):
    return subprocess.check_output([
        str(bindir / 'ffmpeg.exe'), '-nostdin', '-hide_banner', '-loglevel', 'error',
        '-y', *(str(arg) for arg in args),
    ])


class Probe:
    def __init__(self, path, *, width=0, height=0, video=-1, audio=-1,
                 crop=(0, 0, 0, 0), turns=0):
        self.file = path.open('rb')
        self.error = c.create_string_buffer(8192)
        self.handle = c.c_void_p()
        info = info_type()
        options = options_type(1, video, audio, *crop, width, height, turns, 0, 0)
        try:
            self.result = lib.gm_video_normalizer_open(
                msvcrt.get_osfhandle(self.file.fileno()), None, c.byref(options),
                c.byref(self.handle), c.byref(info), self.error, len(self.error),
            )
        except Exception:
            self.file.close()
            raise
        self.info = (c.c_int32 * 30).from_buffer_copy(info)
        self.playback_zero, self.stream_start = info[15:17]
        self.frame_size = width * height * 3

    def __enter__(self):
        return self

    def __exit__(self, *_):
        lib.gm_video_normalizer_close(self.handle)
        self.file.close()

    @property
    def diagnostic(self):
        return self.error.value.decode('utf-8', errors='replace')

    def next(self, pixels=False):
        size = self.frame_size if pixels else 0
        assert self.result == 0, self.diagnostic
        buffer = (c.c_uint8 * size)() if pixels else None
        pts, duration = c.c_int64(), c.c_int64()
        result = lib.gm_video_normalizer_next(
            self.handle, buffer, size, c.byref(pts), c.byref(duration),
            self.error, len(self.error),
        )
        assert result in (0, 1), self.diagnostic
        return (pts.value, duration.value, bytes(buffer) if pixels else b'') if result else None

    def seek(self, pts):
        result = lib.gm_video_normalizer_seek(self.handle, pts, self.error, len(self.error))
        assert result == 0, self.diagnostic


def scan(path):
    with Probe(path) as probe:
        assert probe.result == 0, probe.diagnostic
        frames = []
        while (frame := probe.next()) is not None:
            frames.append(frame[:2])
        return frames


def hdr_reference(y, cb, cr, pq):
    luma, u, v = (y - 64) / 876, (cb - 512) / 896, (cr - 512) / 896
    red = luma + 1.4746 * v
    blue = luma + 1.8814 * u
    green = (luma - 0.2627 * red - 0.0593 * blue) / 0.6780
    nonlinear = [min(1, max(0, channel)) for channel in (red, green, blue)]
    linear = list(map(pq_to_linear, nonlinear)) if pq else hlg_to_linear(*nonlinear)
    signal = max(linear)
    peak = 100 if pq else 10
    knee = 0.3
    if signal > knee:
        a = -knee * knee * (peak - 1) / (knee * knee - 2 * knee + peak)
        b = (knee * knee - 2 * knee * peak + peak) / (peak - 1)
        mapped = (b + knee) ** 2 / (b - a) * (signal + a) / (signal + b)
        linear = [channel * mapped / signal for channel in linear]
    matrix = ((1.660491, -0.587641, -0.072850),
              (-0.124550, 1.132900, -0.008349),
              (-0.018151, -0.100579, 1.118730))
    transformed = [sum(a * b for a, b in zip(row, linear)) for row in matrix]
    return tuple(round(255 * bt709_transfer(min(1, max(0, value))))
                 for value in transformed)


def hdr_fixture(directory, transfer, name, pixel_format, encoder):
    width, height, bar = 80, 32, 16
    bars = [(64, 512, 512), (509, 512, 512), (723, 512, 512),
            (940, 512, 512), (500, 450, 590)]
    square_chroma = pixel_format == 'yuv444p10le'
    samples = []
    for component in range(3):
        subsample = 1 if component == 0 or square_chroma else 2
        row = [color[component] for color in bars for _ in range(bar // subsample)]
        samples.extend(row * (height // subsample))
    source = directory / 'hdr-pattern.yuv'
    source.write_bytes(struct.pack(f'<{len(samples)}H', *samples) * 3)
    file = directory / name
    if encoder == 'x265':
        if len(sys.argv) < 4:
            return
        elementary = directory / 'hdr-test.hevc'
        subprocess.run([
            sys.argv[3], '--input', str(source), '--input-res', f'{width}x{height}',
            '--input-depth', '10', '--output-depth', '10', '--fps', '10', '--lossless',
            '--colorprim', 'bt2020', '--transfer', transfer, '--colormatrix', 'bt2020nc',
            '--range', 'limited', '--pools', 'none', '--frame-threads', '1',
            '--ctu', '32', '--bframes', '0', '--log-level', 'error', '--output', str(elementary),
        ], check=True)
        ffmpeg('-i', elementary, '-c', 'copy', '-tag:v', 'hvc1', file)
    else:
        codec, *options = encoder
        ffmpeg('-f', 'rawvideo', '-pix_fmt', pixel_format, '-video_size', f'{width}x{height}',
               '-framerate', '10', '-i', source, '-c:v', codec, '-threads', '1', *options,
               '-color_trc', transfer, '-colorspace', 'bt2020nc',
               '-color_primaries', 'bt2020', '-color_range', 'tv', file)
    timing = scan(file)
    assert len(timing) == 3, (name, timing)
    with Probe(file, width=40, height=16) as probe:
        assert probe.result == 0, (name, probe.diagnostic)
        for position in timing:
            frame = probe.next(pixels=True)
            assert frame[:2] == position
            for index, color in enumerate(bars):
                offset = (8 * 40 + index * 8 + 4) * 3
                actual = frame[2][offset:offset + 3]
                expected = hdr_reference(*color, transfer == 'smpte2084')
                assert max(abs(a - b) for a, b in zip(actual, expected)) <= 4, (
                    name, transfer, index, list(actual), expected
                )
        assert probe.next(pixels=True) is None


with tempfile.TemporaryDirectory(prefix='gm_video_normalizer_') as directory:
    root = Path(directory)
    source = root / 'source.rgb'
    frame_size = 17 * 13 * 3
    pixels = bytes((i * 73 + i // 11) % 256 for i in range(frame_size * 4))
    source.write_bytes(pixels)
    vfr = root / 'matroska_disguised.mp4'
    ffmpeg('-f', 'rawvideo', '-pixel_format', 'rgb24', '-video_size', '17x13',
           '-framerate', '10', '-i', source, '-vf',
           "settb=1/1000,setpts='if(eq(N,0),0,if(eq(N,1),100,if(eq(N,2),300,600)))'",
           '-fps_mode', 'passthrough', '-c:v', 'ffv1', '-pix_fmt', 'gbrp', '-f', 'matroska', vfr)
    pts = scan(vfr)
    assert [frame[0] for frame in pts] == [0, 100, 300, 600], pts
    with Probe(vfr, width=17, height=13) as probe:
        assert probe.result == 0, probe.diagnostic
        assert list(probe.info[:4]) == [17, 13, 1, 1000]
        for index, timings in enumerate(pts):
            frame = probe.next(pixels=True)
            assert frame[:2] == timings
            assert frame[2] == pixels[index * frame_size:(index + 1) * frame_size]
        assert probe.next(pixels=True) is None
        probe.seek(300)
        assert probe.next(pixels=True)[0] <= 300
        assert probe.next(pixels=False)[0] <= 600

    for name, codec, extra in [
        ('video.mp4', 'libx264', []),
        ('video.mov', 'libx264', ['-output_ts_offset', '3']),
        ('video.avi', 'mpeg4', []),
        ('video.webm', 'libvpx', []),
    ]:
        fixture = root / name
        ffmpeg('-f', 'lavfi', '-i', 'testsrc2=size=160x96:rate=10',
               '-frames:v', '4', '-c:v', codec, '-threads', '1', *extra, fixture)
        timeline = scan(fixture)
        assert len(timeline) == 4
        assert len({pts for pts, _ in timeline}) == 4
        with Probe(fixture, width=80, height=48) as probe:
            assert probe.result == 0, probe.diagnostic
            if name.endswith('.mov'):
                assert probe.playback_zero == 3000000, probe.playback_zero
            first = probe.next(pixels=True)
            assert first[:2] == timeline[0]
            assert len(first[2]) == 80 * 48 * 3

    rotated = root / 'rotated.mov'
    if b'-display_rotation' in ffmpeg('-h', 'full'):
        ffmpeg('-display_rotation:v:0', '90', '-i', root / 'video.mov', '-c', 'copy', rotated)
    else:
        ffmpeg('-i', root / 'video.mov', '-metadata:s:v:0', 'rotate=90', '-c', 'copy', rotated)
    with Probe(rotated, width=96, height=160) as probe:
        assert probe.result == 0, probe.diagnostic
        assert probe.info[11] in (1, 3), probe.info[11]
        reference = ffmpeg('-i', rotated, '-frames:v', '1', '-pix_fmt', 'rgb24',
                           '-threads', '1', '-f', 'rawvideo', '-')
        normalized = probe.next(pixels=True)[2]
        assert len(normalized) == len(reference)
        assert sum(abs(a - b) for a, b in zip(normalized, reference)) / len(reference) < 5

    tracks = root / 'tracks.mkv'
    ffmpeg('-f', 'lavfi', '-i', 'testsrc2=size=48x32:rate=10',
           '-f', 'lavfi', '-i', 'testsrc2=size=96x48:rate=10',
           '-f', 'lavfi', '-i', 'sine=frequency=440:sample_rate=48000',
           '-map', '2:a', '-map', '0:v', '-map', '1:v',
           '-disposition:v:0', '0', '-disposition:v:1', 'default',
           '-t', '0.4', '-c:v', 'ffv1', '-c:a', 'pcm_s16le', tracks)
    with Probe(tracks) as probe:
        assert probe.result == 0, probe.diagnostic
        assert (probe.info[0], probe.info[4], probe.info[5], probe.info[6]) == (96, 2, 0, 1)
    with Probe(tracks, video=1, audio=-2) as probe:
        assert probe.result == 0, probe.diagnostic
        assert (probe.info[0], probe.info[4], probe.info[5]) == (48, 1, -1)
    with Probe(tracks, video=0) as probe:
        assert probe.result == -20005 and 'unresolved' in probe.diagnostic, probe.diagnostic

    covered = root / 'cover-with-video.mp4'
    ffmpeg('-f', 'lavfi', '-i', 'color=c=red:size=24x24', '-frames:v', '1',
           '-threads', '1', root / 'cover.png')
    ffmpeg('-i', root / 'video.mp4', '-i', root / 'cover.png',
           '-map', '0:v', '-map', '1:v', '-c', 'copy',
           '-disposition:v:1', 'attached_pic', covered)
    with Probe(covered) as probe:
        assert probe.result == 0, probe.diagnostic
        assert probe.info[0] == 160
    with Probe(covered, video=1) as probe:
        assert probe.result == -20005 and 'unresolved' in probe.diagnostic, probe.diagnostic

    leading = root / 'leading-audio.mov'
    ffmpeg('-f', 'lavfi', '-i', 'sine=frequency=440:sample_rate=48000', '-itsoffset', '1',
           '-f', 'lavfi', '-i', 'testsrc2=size=80x48:rate=10',
           '-t', '1.4', '-map', '0:a', '-map', '1:v', '-c:a', 'pcm_s16le',
           '-fps_mode', 'passthrough', '-c:v', 'libx264', '-threads', '1', leading)
    with Probe(leading) as probe:
        assert probe.result == 0, probe.diagnostic
        assert probe.playback_zero == 0
        pts = probe.next()[0]
        assert pts * probe.info[2] == probe.info[3], pts

    interlaced = root / 'interlaced.mkv'
    ffmpeg('-f', 'lavfi', '-i', 'testsrc2=size=96x64:rate=20',
           '-vf', 'tinterlace=interleave_top,setsar=2/1', '-flags', '+ildct+ilme',
           '-frames:v', '4', '-c:v', 'mpeg2video', '-threads', '1', interlaced)
    timings = scan(interlaced)
    with Probe(interlaced, width=64, height=32, crop=(17, 3, 128, 48)) as probe:
        assert probe.result == 0, probe.diagnostic
        assert list(probe.info[9:11]) == [2, 1]
        assert probe.next()[:2] == timings[0]
        for timing in timings[1:]:
            frame = probe.next(pixels=True)
            assert frame[:2] == timing
            assert len(frame[2]) == 64 * 32 * 3
        assert probe.next(pixels=True) is None

    # Changing geometry must retain every frame, including the previous
    # graph's buffered deinterlace output, and start a new format generation.
    for width in (64, 96):
        ffmpeg('-f', 'lavfi', '-i', f'color=white:size={width}x48:rate=20',
               '-vf', 'tinterlace=interleave_top', '-flags', '+ildct+ilme',
               '-frames:v', '4', '-c:v', 'libx264', '-x264-params', 'tff=1',
               '-threads', '1', root / f'format-{width}.mp4')
    concat = root / 'formats.txt'
    concat.write_text("file 'format-64.mp4'\nfile 'format-96.mp4'\n", encoding='ascii')
    changing = root / 'changing.mkv'
    ffmpeg('-f', 'concat', '-safe', '1', '-i', concat, '-c', 'copy', changing)
    timings = scan(changing)
    assert len(timings) == 8, timings
    with Probe(changing, width=64, height=48) as probe:
        assert probe.result == 0, probe.diagnostic
        for index, timing in enumerate(timings):
            frame = probe.next(pixels=True)
            assert frame[:2] == timing
            flags = lib.gm_video_normalizer_frame_format(probe.handle)
            assert flags & 0x40000000 and flags & 0x3fffffff == (index >= 4)
            assert frame[2][(24 * 64 + 32) * 3] > 220
        assert probe.next(pixels=True) is None

    # A normal concat playlist works in FFmpeg but cannot open referenced
    # files through the staged decoder.
    concat.write_text("ffconcat version 1.0\nfile 'format-64.mp4'\n", encoding='ascii')
    with Probe(concat) as probe:
        assert probe.result < 0 and 'demuxer probe' in probe.diagnostic, probe.diagnostic

    high_res = root / 'lowres.avi'
    ffmpeg('-f', 'lavfi', '-i', 'testsrc2=size=1920x1080:rate=10',
           '-frames:v', '2', '-c:v', 'mpeg4', '-threads', '1', high_res)
    with Probe(high_res, width=160, height=90) as probe:
        assert probe.result == 0, probe.diagnostic
        assert probe.info[24] > 0
        assert probe.next(pixels=True)

    for transfer in ('smpte2084', 'arib-std-b67'):
        hdr_fixture(root, transfer, 'hdr420.mkv', 'yuv420p10le', ('ffv1',))
        hdr_fixture(root, transfer, 'hdr444.mkv', 'yuv444p10le', ('ffv1',))
        hdr_fixture(root, transfer, 'hdr-vp9.webm', 'yuv420p10le',
                    ('libvpx-vp9', '-lossless', '1'))
        hdr_fixture(root, transfer, 'hdr-av1.webm', 'yuv420p10le',
                    ('libaom-av1', '-crf', '0', '-cpu-used', '8'))
        hdr_fixture(root, transfer, 'hdr-h264.mov', 'yuv420p10le',
                    ('libx264', '-qp', '0', '-preset', 'ultrafast'))
        hdr_fixture(root, transfer, 'hdr-hevc.mp4', 'yuv420p10le', 'x265')

    pq = root / 'unqualified-pq.mkv'
    ffmpeg('-f', 'lavfi', '-i', 'testsrc2=size=96x48:rate=10',
           '-frames:v', '2', '-c:v', 'ffv1', '-pix_fmt', 'yuv420p10le',
           '-color_trc', 'smpte2084', '-colorspace', 'bt2020nc', '-color_primaries', 'bt709', pq)
    with Probe(pq) as probe:
        assert probe.result == -20004 and 'HDR tone mapping requires BT.2020' in probe.diagnostic, probe.diagnostic

    encrypted = root / 'encrypted.mp4'
    ffmpeg('-i', root / 'video.mp4', '-c', 'copy', '-encryption_scheme', 'cenc-aes-ctr',
           '-encryption_key', '0123456789abcdef0123456789abcdef',
           '-encryption_kid', 'abcdef0123456789abcdef0123456789', encrypted)
    with Probe(encrypted) as probe:
        result = probe.result
        if result == 0:
            pts, duration = c.c_int64(), c.c_int64()
            result = lib.gm_video_normalizer_next(probe.handle, None, 0,
                c.byref(pts), c.byref(duration), probe.error, len(probe.error))
        assert result == -20006 and 'Encrypted' in probe.diagnostic, probe.diagnostic

    corrupt = root / 'bad.mov'
    corrupt.write_bytes(b'invalid media')
    with Probe(corrupt) as probe:
        assert probe.result < 0 and 'demuxer probe' in probe.diagnostic, probe.diagnostic
        assert str(root) not in probe.diagnostic

    missing_decoder = root / 'no-decoder.mkv'
    data = vfr.read_bytes()
    assert b'V_MS/VFW/FOURCC' in data
    missing_decoder.write_bytes(data.replace(b'V_MS/VFW/FOURCC', b'V_UNKNOWN_CODEC', 1))
    with Probe(missing_decoder) as probe:
        assert probe.result < 0 and 'Decoder not found' in probe.diagnostic, probe.diagnostic

print('Windows normalizer passed: picker demuxers, VFR/seek, exact RGB, transform, '
      'track selection, interlaced anamorphic crop, lowres, PQ/HLG reference pixels, '
      'unqualified HDR, encrypted and corrupt inputs.')

"""Exercise the bundled FFmpeg's candidate HDR filters on reference pixels.

Usage: python test/native/gm_video_color_reference.py path/to/ffmpeg.exe
"""

from pathlib import Path
import struct
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'scripts'))
from generate_video_hdr_luts import hlg_to_linear, pq_to_linear, write_luts

FFMPEG = Path(sys.argv[1]).resolve()
GAMUT = (
    (1.660491, -0.587641, -0.072850),
    (-0.124550, 1.132900, -0.008349),
    (-0.018151, -0.100579, 1.118730),
)
GAMUT_FILTER = (
    'colorchannelmixer=' + ':'.join(
        f'{out}{inp}={value}' for out, row in zip('rgb', GAMUT)
        for inp, value in zip('rgb', row)
    )
)


def convert(directory, values, graph, input_format='gbrpf32le'):
    if input_format == 'gbrpf32le':
        width = len(values[0])
        data = [pixel[plane] for plane in (1, 2, 0) for row in values for pixel in row]
        source = struct.pack(f'<{len(data)}f', *data)
    else:
        width = len(values[0]) // 2
        source = struct.pack(f'<{sum(map(len, values))}H', *sum(values, ()))
    result = subprocess.run(
        [str(FFMPEG), '-v', 'error', '-filter_threads', '1', '-f', 'rawvideo',
         '-pix_fmt', input_format, '-video_size', f'{width}x2', '-i', 'pipe:0',
         '-vf', graph, '-frames:v', '1', '-c:v', 'rawvideo', '-threads', '1',
         '-pix_fmt', 'gbrpf32le', '-f', 'rawvideo', 'pipe:1'],
        cwd=directory, input=source, capture_output=True,
    )
    assert result.returncode == 0, result.stderr.decode(errors='replace')
    samples = struct.unpack(f'<{width * 6}f', result.stdout)
    return [(samples[2 * width * 2 + i], samples[i], samples[width * 2 + i])
            for i in range(width)]


def close(actual, expected, tolerance):
    for values, reference in zip(actual, expected, strict=True):
        assert max(abs(a - b) for a, b in zip(values, reference, strict=True)) < tolerance, (
            values, reference, tolerance
        )


def neutral(values):
    row = [(value, value, value) for value in values]
    return [row, row]


def tone(peak):
    return f',tonemap=mobius:param=0.3:peak={peak}:desat=0'


with tempfile.TemporaryDirectory(prefix='gm_color_reference_') as temp:
    directory = Path(temp)
    write_luts(directory)
    pq = 'lut1d=gm-video-pq.cube,setparams=color_trc=linear'
    hlg = 'lut3d=gm-video-hlg.cube:interp=tetrahedral,setparams=color_trc=linear'

    # 0, 100, 1,000 and 10,000 nits represented as PQ.
    codes = neutral((0.0, 0.5080784215, 0.7518270962, 1.0))
    close(convert(directory, codes, pq), neutral((0, 1, 10, 100))[0], 0.001)
    tail = f',{GAMUT_FILTER},lut1d=gm-video-bt709.cube,setparams=color_trc=bt709'
    close(convert(directory, codes, pq + tone(100) + tail),
          neutral((0.0, 0.80711, 0.97857, 1.0))[0], 0.001)

    close(convert(directory, neutral((0.0, 0.5, 0.75, 1.0)), hlg),
          neutral((0.0, 0.50697, 2.03152, 10.0))[0], 0.002)
    chromatic = (0.75, 0.5, 0.25)
    close(convert(directory, [[chromatic] * 4] * 2, hlg),
          [hlg_to_linear(*chromatic)] * 4, 0.001)
    close(convert(directory, [[(0.5, 0.25, 0.25)] * 4] * 2, GAMUT_FILTER),
          [(0.665123, 0.218863, 0.245462)] * 4, 0.001)

    # Limited-range YUV444P10 -> RGB float should feed the same PQ reference.
    y = (64, 509, 723, 940)
    uv = (512,) * 8
    limited_pq = ((y * 2), uv, uv)
    prefix = 'scale=in_color_matrix=bt2020:in_range=limited:out_range=full,format=gbrpf32le,'
    # FFmpeg 6.0 swscale maps limited-range white to about 255/256 here.
    # Pin the measured path to these format and reference checks.
    gain = 'colorchannelmixer=rr=1.0039215686:gg=1.0039215686:bb=1.0039215686,'
    expected = tuple(pq_to_linear((code - 64) / 876) for code in y)
    close(convert(directory, limited_pq, prefix + gain + pq, 'yuv444p10le'),
          neutral(expected)[0], 0.01)

print('FFmpeg HDR filter reference passed: PQ and HLG levels, highlights and BT.2020 gamut conversion.')

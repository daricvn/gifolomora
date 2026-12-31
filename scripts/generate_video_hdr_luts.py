"""Write app-owned transfer tables for the Windows video decoder."""

import math
from pathlib import Path
import sys


TABLE_SIZE = 4096
HLG_SIZE = 33


def pq_to_linear(value):
    # ST 2084 absolute output in units of 100 cd/m².
    power = value ** (32 / 2523)
    return 100 * (max(power - 3424 / 4096, 0) /
                  (2413 / 128 - 2392 / 128 * power)) ** (16384 / 2610)


def hlg_to_linear(red, green, blue):
    # BT.2100 reference display at 1,000 cd/m² and system gamma 1.2.
    def scene(value):
        if value <= 0.5:
            return value * value / 3
        return (math.exp((value - 0.55991073) / 0.17883277) + 0.28466892) / 12

    rgb = [scene(value) for value in (red, green, blue)]
    luminance = sum(channel * weight for channel, weight in
                    zip(rgb, (0.2627, 0.6780, 0.0593)))
    return [10 * channel * luminance ** 0.2 for channel in rgb]


def bt709_transfer(value):
    return 4.5 * value if value < 0.018 else 1.099 * value ** 0.45 - 0.099


def write_1d(path, transform):
    with path.open('w', encoding='ascii', newline='\n') as table:
        print(f'LUT_1D_SIZE {TABLE_SIZE}', file=table)
        for index in range(TABLE_SIZE):
            value = f'{transform(index / (TABLE_SIZE - 1)):.9f}'
            print(value, value, value, file=table)


def write_luts(directory):
    directory.mkdir(parents=True, exist_ok=True)
    write_1d(directory / 'gm-video-pq.cube', pq_to_linear)
    write_1d(directory / 'gm-video-bt709.cube', bt709_transfer)
    with (directory / 'gm-video-hlg.cube').open('w', encoding='ascii', newline='\n') as table:
        print(f'LUT_3D_SIZE {HLG_SIZE}', file=table)
        grid = [index / (HLG_SIZE - 1) for index in range(HLG_SIZE)]
        for blue in grid:
            for green in grid:
                for red in grid:
                    rgb = hlg_to_linear(red, green, blue)
                    print(' '.join(f'{channel:.9f}' for channel in rgb), file=table)


if __name__ == '__main__':
    write_luts(Path(sys.argv[1]))

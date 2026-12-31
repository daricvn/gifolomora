"""Offline NanoVSR-226k v1.0 export. Run with Python 3.13, torch 2.10.0,
onnx 1.20.1, numpy 2.4.3 and a checkout of the pinned upstream commit.
Usage: python scripts/export_nanovsr.py UPSTREAM_DIR CHECKPOINT OUTPUT [9|15]
"""
import hashlib
import os
from pathlib import Path
import runpy
import subprocess
import sys
import types

SOURCE = '6b9ec0159f533eb07d03bddaf3130136b932aae1'
CHECKPOINT = 'be3df12f2a0d99d9699656aa4a85a51c119663aa84c7040ac6580a0215d0b00e'
EXPECTED = {
    '9': 'dff97db97799ef291e02b20312ab379ed651ec41e58b8797e93bbc60df0f6958',
    '15': '4960c8626304ef82f6a63ed1a9093441813e399ea60462567382398c6e92c489',
}
if len(sys.argv) not in (4, 5):
    raise SystemExit('Expected UPSTREAM_DIR CHECKPOINT OUTPUT [9|15]')
window_size = sys.argv[4] if len(sys.argv) == 5 else '9'
if window_size not in EXPECTED:
    raise SystemExit('Expected a temporal window of 9 or 15')
source, checkpoint, output = (Path(p).resolve() for p in sys.argv[1:4])
revision = subprocess.check_output(['git', '-C', str(source), 'rev-parse', 'HEAD'], text=True).strip()
if revision != SOURCE or subprocess.check_output(['git', '-C', str(source), 'status', '--porcelain', '--untracked-files=no'], text=True).strip():
    raise SystemExit('Upstream checkout must be clean and at pinned revision')
if hashlib.sha256(checkpoint.read_bytes()).hexdigest() != CHECKPOINT:
    raise SystemExit('Checkpoint hash mismatch')
import torch, onnx, numpy
if (torch.__version__.split('+')[0], onnx.__version__, numpy.__version__) != ('2.10.0', '1.20.1', '2.4.3'):
    raise SystemExit('Incorrect dependency versions')
# Upstream utils imports cv2, but export only uses checkpoint helpers.
sys.modules['cv2'] = types.ModuleType('cv2')
sys.path.insert(0, str(source))
original = torch.onnx.export
def legacy(*args, **kwargs):
    kwargs['dynamo'] = False
    return original(*args, **kwargs)
torch.onnx.export = legacy
os.chdir(source)
sys.argv = [
    'export_onnx.py', '--checkpoint', str(checkpoint), '--output', str(output),
    '--num_frames', window_size, '--height', '8', '--width', '8', '--dynamic_spatial',
]
runpy.run_path(str(source / 'export_onnx.py'), run_name='__main__')
digest = hashlib.sha256(output.read_bytes()).hexdigest()
print('Output SHA-256:', digest)
if digest != EXPECTED[window_size]:
    raise SystemExit('Output differs from pinned Windows export; investigate before use')

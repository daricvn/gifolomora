"""Isolated DirectML probe; requires onnxruntime-directml==1.22.0 and numpy.

NuGet SHA256:
Microsoft.ML.OnnxRuntime.DirectML 1.22.0:
29f9872d786236b79aa83f94482f3a17c14297e4833768d6d0ed4883ee732e60
Microsoft.AI.DirectML 1.15.4:
4e7cb7ddce8cf837a7a75dc029209b520ca0101470fcdf275c1f49736a3615b9
The Python wheel contains its own DirectML.dll; it does not test those NuGet DLLs.
"""
import argparse
import collections
import hashlib
import json
import os
import time

import numpy as np
import onnxruntime as ort
from directml_dxgi_probe import adapters

parser = argparse.ArgumentParser()
parser.add_argument('--model', required=True)
parser.add_argument('--output-dir', required=True)
parser.add_argument('--width', type=int, default=8)
parser.add_argument('--height', type=int, default=8)
args = parser.parse_args()
if args.width < 1 or args.height < 1:
    parser.error('dimensions must be positive')
os.makedirs(args.output_dir, exist_ok=True)
with open(args.model, 'rb') as f:
    print('model_sha256', hashlib.file_digest(f, 'sha256').hexdigest(), flush=True)
print('ort', ort.__version__, 'providers', ort.get_available_providers(), flush=True)
if ort.__version__ != '1.22.0' or 'DmlExecutionProvider' not in ort.get_available_providers():
    raise RuntimeError('Expected ONNX Runtime DirectML 1.22.0')
cpu_session = ort.InferenceSession(args.model, providers=['CPUExecutionProvider'])
window = cpu_session.get_inputs()[0].shape[1]
del cpu_session
x = np.random.default_rng(7).random((1, window, 3, args.height, args.width), dtype=np.float32)

def run(name, providers):
    options = ort.SessionOptions()
    options.log_severity_level = 3
    options.enable_profiling = True
    options.profile_file_prefix = os.path.join(args.output_dir, name)
    options.execution_mode = ort.ExecutionMode.ORT_SEQUENTIAL
    options.enable_mem_pattern = False
    started = time.perf_counter()
    session = ort.InferenceSession(args.model, sess_options=options, providers=providers)
    if providers[0] != 'CPUExecutionProvider' and session.get_providers()[0] != 'DmlExecutionProvider':
        raise RuntimeError('DML provider not active')
    output = session.run(None, {session.get_inputs()[0].name: x})[0]
    profile = session.end_profiling()
    with open(profile, encoding='utf-8') as f:
        events = json.load(f)
    ops = collections.Counter(((event.get('args') or {}).get('provider'),
                               (event.get('args') or {}).get('op_name'))
                              for event in events if (event.get('args') or {}).get('provider'))
    print(name, 'seconds', round(time.perf_counter() - started, 3), 'shape', output.shape,
          'DML Conv', ops[('DmlExecutionProvider', 'Conv')],
          'DML fused Conv', ops[('DmlExecutionProvider', 'DmlFusedConv')],
          'CPU nodes', sum(v for (provider, _), v in ops.items() if provider == 'CPUExecutionProvider'), flush=True)
    return output

cpu = run('cpu', ['CPUExecutionProvider'])
for index, name, vendor, device, software in adapters():
    print('adapter', index, name, f'{vendor:04x}:{device:04x}', 'software', software, flush=True)
    if software:
        continue
    gpu = run(f'dml-{index}', [('DmlExecutionProvider', {'device_id': str(index)})])
    print('adapter', index, 'max_abs_error', float(np.max(np.abs(cpu - gpu))), flush=True)


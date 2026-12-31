import ctypes as c
from ctypes import wintypes as w

class GUID(c.Structure):
    _fields_ = [('data1', w.DWORD), ('data2', w.WORD), ('data3', w.WORD), ('data4', c.c_ubyte * 8)]
class LUID(c.Structure):
    _fields_ = [('low', w.DWORD), ('high', w.LONG)]
class DESC(c.Structure):
    _fields_ = [('description', w.WCHAR * 128), ('vendor', w.UINT), ('device', w.UINT), ('subsys', w.UINT), ('revision', w.UINT), ('dedicated_video', c.c_size_t), ('dedicated_system', c.c_size_t), ('shared_system', c.c_size_t), ('luid', LUID), ('flags', w.UINT)]

def invoke(ptr, index, restype, *types):
    table = c.cast(ptr, c.POINTER(c.POINTER(c.c_void_p))).contents
    return c.WINFUNCTYPE(restype, c.c_void_p, *types)(table[index])

def adapters():
    guid = GUID(0x770aae78,0xf26f,0x4dba,(c.c_ubyte*8)(0xa8,0x29,0x25,0x3c,0x83,0xd1,0xb3,0x87))
    factory = c.c_void_p()
    dxgi = c.WinDLL('dxgi.dll')
    hr = dxgi.CreateDXGIFactory1(c.byref(guid), c.byref(factory))
    if hr < 0: raise OSError(f'CreateDXGIFactory1: {hr:#x}')
    try:
        enum = invoke(factory, 12, w.LONG, w.UINT, c.POINTER(c.c_void_p))
        for i in range(64):
            adapter = c.c_void_p()
            hr = enum(factory, i, c.byref(adapter))
            if hr != 0: break
            try:
                desc = DESC()
                hr = invoke(adapter, 10, w.LONG, c.POINTER(DESC))(adapter, c.byref(desc))
                if hr != 0: raise OSError(f'GetDesc1: {hr:#x}')
                yield i, desc.description, desc.vendor, desc.device, bool(desc.flags & 2)
            finally: invoke(adapter, 2, w.ULONG)(adapter)
    finally: invoke(factory, 2, w.ULONG)(factory)

if __name__ == '__main__':
    for i, name, vendor, device, software in adapters():
        print(f'{i}: {name} vendor={vendor:04x} device={device:04x} software={software}')

"""Run offline Lua integration tests through the installed Lua 5.4 library."""
import ctypes
import ctypes.util
from pathlib import Path
import os

os.chdir(Path(__file__).resolve().parent)
library = ctypes.util.find_library("lua5.4")
if not library:
    raise SystemExit("Install the Lua 5.4 shared library to run the offline tests.")
lib = ctypes.CDLL(library)
lib.luaL_newstate.restype = ctypes.c_void_p
lib.luaL_openlibs.argtypes = [ctypes.c_void_p]
lib.luaL_loadfilex.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_char_p]
lib.lua_pcallk.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_longlong, ctypes.c_void_p]
lib.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.POINTER(ctypes.c_size_t)]
lib.lua_tolstring.restype = ctypes.c_char_p
lib.lua_close.argtypes = [ctypes.c_void_p]
state = lib.luaL_newstate()
try:
    lib.luaL_openlibs(state)
    code = lib.luaL_loadfilex(state, b"test_v2.lua", None)
    if code == 0:
        code = lib.lua_pcallk(state, 0, -1, 0, 0, None)
    if code:
        raise RuntimeError(lib.lua_tolstring(state, -1, None).decode())
finally:
    lib.lua_close(state)

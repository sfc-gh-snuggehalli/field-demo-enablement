"""
Backward-compatible shim: the simulator's settings now live in source_ofs/demo_config.py,
shared with the notebooks, the ML Jobs and (by name) the Command Center app.
"""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', 'source_ofs'))

from demo_config import *  # noqa: E402,F401,F403
from demo_config import ML_SCHEMA as SCHEMA  # noqa: E402,F401

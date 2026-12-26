#!/usr/bin/env python3

import subprocess

VERSION_LEN = 32

try:
    describe = subprocess.check_output(["git", "describe", "--tags","--long"])
    describe = describe.strip().decode()
except subprocess.CalledProcessError:
    describe = 'NO_VERSION'
version_string = ("midiori "+describe+"\x00").encode('shift_jis')
assert len(version_string) <= VERSION_LEN
version_string += b"\x00"*(VERSION_LEN - len(version_string))
print(f"wire [31:0][7:0] VERSION_STRING = {{", end='')
print(', '.join([f"8'h{b:02x}" for b in reversed(version_string)]) + '};')

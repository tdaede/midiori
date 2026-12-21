#!/usr/bin/env python3

import subprocess

try:
    describe = subprocess.check_output(["git", "describe", "--tags","--long"])
    describe = describe.strip().decode()
except subprocess.CalledProcessError:
    describe = 'NO_VERSION'
version_string = ("midiori "+describe+"\x00").encode('shift_jis')
print(f"wire [7:0] VERSION_STRING [0:{len(version_string)-1}] = '{{", end='')
print(', '.join([f"8'h{b:02x}" for b in version_string]) + '};')

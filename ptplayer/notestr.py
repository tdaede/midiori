#!/usr/bin/env python3

NOTES = ["C-", "C#", "D-", "D#", "E-", "F-",
         "F#", "G-", "G#", "A-", "A#", "B-"]

for i in range(36):
    octave, note = divmod(i, 12)
    print(f'\tdc.b \'{NOTES[note]}{octave + 1} \'')

#!/usr/bin/env python3

import re
import sys


def process(f):
    comment = re.compile(r'^\s*;')
    r_ifeq = re.compile(r'(\s*)ifeq(.*)$')
    r_ifne = re.compile(r'(\s*)ifne(.*)$')
    r_equ = re.compile(r'(\S+)(\s+)equ(.*)$')
    r_rsreset = re.compile(r'^(\s*)rsreset')
    r_rs = re.compile(r'(\S+)(\s+)rs\.([bwl])(\s+)(\S+)')
    r_macro = re.compile(r'(\S+)\s+macro(.*)$')
    r_endm = re.compile(r'\s*endm(.*)$')
    r_local = re.compile(r'^\.(\d+):(.*)$')
    r_label = re.compile(r'^\S+:')
    r_localref = re.compile(r'\.(\d+)')
    labels = set()
    rsdefs = {}
    rsoff = 0
    for l in f:
        if comment.search(l):
            print(l, end='')
            continue

        # modify labels before syntax conversion
        if (x := r_label.search(l)):
            if (x := r_local.search(l)):
                labels.add(x.group(1))
                # remove leading '.' from local
                l = l[1:]
            else:
                # globals reset local state
                labels.clear()

        if (f := list(r_localref.finditer(l))):
            n = ''
            last = 0
            for m in f:
                s = m.span()
                assert s[0] != 0
                n += l[last:s[0]]
                if m.group(1) in labels:
                    n += f'{m.group(1)}b'
                else:
                    n += f'{m.group(1)}f'
            l = n + l[s[1]:]

        if (x := r_ifeq.search(l)):
            print(f'{x.group(1)}.if{x.group(2)}==0')
        elif (x := r_ifne.search(l)):
            print(f'{x.group(1)}.if{x.group(2)}!=0')
        #elif (x := r_equ.search(l)):
        #    print(f'\t.set\t{x.group(1)},{x.group(3)}')
        elif (x := r_rsreset.search(l)):
            rsoff = 0
            print('; rsreset')
        elif (x := r_rs.search(l)):
            rsdefs[x.group(1)] = rsoff
            try:
                eltcount = int(x.group(5))
            except ValueError:
                eltcount = rsdefs[x.group(5)]
            print(f'{x.group(1)}\t.equ\t{rsoff}')
            match x.group(3):
                case "b":
                    rsoff += eltcount
                case "w":
                    rsoff += 2*eltcount
                case "l":
                    rsoff += 4*eltcount
                case _:
                    raise ValueError
        elif (x := r_macro.search(l)):
            print(f'{x.group(1)}\t.macro{x.group(2)}')
        elif (x := r_endm.search(l)):
            print(f'\t.endm{x.group(1)}')
        else:
            print(l, end='')
    print(rsdefs, file=sys.stderr)

if len(sys.argv) < 2:
    process(sys.stdin)
else:
    for s in sys.argv[1:]:
        with open(s) as f:
            process(f)

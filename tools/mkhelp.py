import sys
s = open(sys.argv[1]).read()
out = bytearray()
for line in s.split('\n')[:-1]:
    L = line.replace('{ESC}', '\x01').replace('{UP}', '\x02').replace('{POUND}', '\x03')
    assert len(L) <= 40, (len(L), line)
    for ch in L:
        c = ord(ch)
        if ch == '\x01': out.append(0x5f)
        elif ch == '\x02': out.append(0x5e)
        elif ch == '\x03': out.append(0x5c)
        elif 'a' <= ch <= 'z': out.append(c - 0x20)
        elif 'A' <= ch <= 'Z': out.append(c + 0x80)
        else: out.append(c)
    out.append(13)
open(sys.argv[2], 'wb').write(out)

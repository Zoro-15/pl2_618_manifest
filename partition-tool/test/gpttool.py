#!/usr/bin/env python3
"""Synthesize and check Mi A1 GPT images for the partition tool tests (no sgdisk).

  gpttool.py make BASE_PRIMARY BASE_BACKUP LAYOUT IMG [--p52-empty] [--mutate KIND]
      Sparse 62.5 GB image whose GPT is the base dump with entries 25, 26, 49,
      50, 51, 52 replaced by LAYOUT. Types, GUIDs and attributes are taken from
      the base by name (as the phone has them); partitions the base lacks get
      deterministic made-up values. --p52-empty keeps the unnamed 0-0 entry 52.
      --mutate makes a deliberately bad table for negative tests.
  gpttool.py check BEFORE AFTER LAYOUT
      AFTER is exactly LAYOUT made from BEFORE: fixed entries byte-identical,
      variable entries exactly the layout, type/GUID/attributes kept by name,
      new ones Linux type + fresh GUID, CRCs valid, arrays identical, MBR and
      header fields unchanged, nothing outside the GPT areas.
  gpttool.py unchanged A B
  gpttool.py layout IMG          print the variable entries

Run with python3 -I. Reads and writes regular files only.
"""
import os, struct, sys, uuid, zlib

SECTOR = 512
DISK = 122142720
END = DISK - 34
BACKUP_LBA = DISK - 33
LINUX = '0fc63daf-8483-4772-8e79-3d69d8477de4'
VAR = (25, 26, 49, 50, 51, 52)

LAYOUTS = {
    'stock': [(25, 'system_a', 1185792, 7477247), (26, 'system_b', 7477248, 13768703),
              (49, 'userdata', 14550032, END)],
    'treble-system': [(25, 'system_a', 1185792, 6248447), (50, 'vendor_a', 6248448, 7477247),
                      (26, 'system_b', 7477248, 12539903), (51, 'vendor_b', 12539904, 13768703),
                      (49, 'userdata', 14550032, END)],
    'treble-userdata': [(25, 'system_a', 1185792, 7477247), (26, 'system_b', 7477248, 13768703),
                        (50, 'vendor_a', 14550032, 15778832), (51, 'vendor_b', 15778834, 17007633),
                        (49, 'userdata', 17007634, END)],
    '4gb': [(25, 'system_a', 14550032, 22938639), (26, 'system_b', 22938640, 31327247),
            (49, 'userdata', 31327248, END)],
    '4gb-treble-system': [(50, 'vendor_a', 6248448, 7477247), (51, 'vendor_b', 12539904, 13768703),
                          (25, 'system_a', 14550032, 22938639), (26, 'system_b', 22938640, 31327247),
                          (49, 'userdata', 31327248, END)],
    '4gb-treble-userdata': [(50, 'vendor_a', 14550032, 15778832), (51, 'vendor_b', 15778834, 17007633),
                            (25, 'system_a', 17007634, 25396241), (26, 'system_b', 25396242, 33784849),
                            (49, 'userdata', 33784850, END)],
    'reclaim': [(26, 'system_b', 1185792, 9574399), (50, 'vendor_a', 9574400, 10803199),
                (51, 'vendor_b', 10803200, 12031999), (25, 'system_a', 14551040, 22939647),
                (49, 'userdata', 22939648, END)],
    'super': [(26, 'system_b', 1185792, 1187839), (25, 'system_a', 1187840, 1189887),
              (50, 'super', 1189888, 13893631), (49, 'userdata', 14551040, END)],
    # Tissot Manager dual-boot: treble-userdata with userdata split in two
    'dual-boot': [(25, 'system_a', 1185792, 7477247), (26, 'system_b', 7477248, 13768703),
                  (50, 'vendor_a', 14550032, 15778832), (51, 'vendor_b', 15778834, 17007633),
                  (49, 'userdata_a', 17007634, 69575163), (52, 'userdata_b', 69575168, END)],
}


def crc(b):
    return zlib.crc32(b) & 0xffffffff


def parse_entry(e):
    t, u, f, l, a = struct.unpack('<16s16sQQQ', e[:56])
    return dict(raw=e, type=str(uuid.UUID(bytes_le=t)), guid=str(uuid.UUID(bytes_le=u)),
                first=f, last=l, attr=a, name=e[56:128].decode('utf-16le').rstrip('\0'),
                empty=t == b'\0' * 16)


def entry(typ, guid, first, last, attr, name):
    return (uuid.UUID(typ).bytes_le + uuid.UUID(guid).bytes_le +
            struct.pack('<QQQ', first, last, attr) + name.encode('utf-16le').ljust(72, b'\0'))


def read(img_or_prim, back=None):
    if back is None:
        with open(img_or_prim, 'rb') as f:
            prim = f.read(34 * SECTOR); f.seek(BACKUP_LBA * SECTOR); bk = f.read(33 * SECTOR)
            size = os.fstat(f.fileno()).st_size
    else:
        prim, bk, size = open(img_or_prim, 'rb').read(), open(back, 'rb').read(), DISK * SECTOR
    return size, bytearray(prim), bytearray(bk)


def arr(prim):
    n, es = struct.unpack('<II', prim[SECTOR + 80:SECTOR + 88])
    return n, es


def entries(prim):
    n, es = arr(prim)
    a = prim[2 * SECTOR:2 * SECTOR + n * es]
    return {i + 1: parse_entry(bytes(a[i * es:(i + 1) * es])) for i in range(n)}


def write_entries(prim, bk, E):
    n, es = arr(prim)
    a = b''.join(E[i + 1] for i in range(n))
    prim[2 * SECTOR:2 * SECTOR + len(a)] = a
    bk[:len(a)] = a
    for buf, off in ((prim, SECTOR), (bk, 32 * SECTOR)):
        struct.pack_into('<I', buf, off + 88, crc(a))
        hs = struct.unpack('<I', buf[off + 12:off + 16])[0]
        struct.pack_into('<I', buf, off + 16, 0)
        struct.pack_into('<I', buf, off + 16, crc(bytes(buf[off:off + hs])))


def fake_guid(name):
    return str(uuid.uuid5(uuid.NAMESPACE_DNS, 'tissot-test-' + name))


def cmd_make(bprim, bback, layout, img, *opts):
    _, prim, bk = read(bprim, bback)
    E0 = entries(prim)
    byname = {e['name']: e for e in E0.values() if not e['empty']}
    sys_attr = {'a': byname['system_a']['attr'], 'b': byname['system_b']['attr']}
    E = {n: e['raw'] for n, e in E0.items()}
    for n in VAR:
        E[n] = b'\0' * 128
    for n, nm, f, l in LAYOUTS[layout]:
        base = byname.get('userdata' if nm.startswith('userdata') else nm)
        if nm == 'userdata_b':
            base = None
        if base:
            E[n] = entry(base['type'], base['guid'], f, l, base['attr'], nm)
        else:
            a = sys_attr[nm[-1]] if nm.startswith('vendor_') else 0
            E[n] = entry(LINUX, fake_guid(nm), f, l, a, nm)
    if '--p52-empty' in opts and 52 not in [x[0] for x in LAYOUTS[layout]]:
        E[52] = uuid.UUID('20117f86-e985-4357-b9ee-374bc1d8487d').bytes_le + b'\0' * 112
    if '--mutate' in opts:
        kind = opts[opts.index('--mutate') + 1]
        if kind == 'persist-moved':
            e = parse_entry(E[27]); E[27] = entry(e['type'], e['guid'], e['first'] + 2048, e['last'], e['attr'], e['name'])
        elif kind == 'unknown-name':
            e = parse_entry(E[51]); E[51] = entry(e['type'], e['guid'], e['first'], e['last'], e['attr'], 'cust')
        elif kind == 'outside-region':  # vendor_b in the free gap between mcfg and lksecapp
            e = parse_entry(E[51]); E[51] = entry(e['type'], e['guid'], 14233600, 14286847, e['attr'], e['name'])
        elif kind == 'odd52':
            E[52] = uuid.UUID('20117f86-e985-4357-b9ee-374bc1d8487d').bytes_le + b'\0' * 40 + 'X'.encode('utf-16le') + b'\0' * 70
        elif kind == 'no-system_b':
            E[26] = b'\0' * 128
        else:
            raise SystemExit('unknown mutation ' + kind)
    write_entries(prim, bk, E)
    if os.path.exists(img):
        os.unlink(img)
    with open(img, 'wb') as f:
        f.truncate(DISK * SECTOR)
        f.write(prim)
        f.seek(BACKUP_LBA * SECTOR)
        f.write(bk)
    return 0


def problems(size, prim, bk):
    p = []
    if size != DISK * SECTOR: p.append('size')
    for k, buf, off, lba in (('primary', prim, SECTOR, 1), ('backup', bk, 32 * SECTOR, DISK - 1)):
        h = bytes(buf[off:off + SECTOR])
        if h[:8] != b'EFI PART': p.append(k + ' signature')
        hs = struct.unpack('<I', h[12:16])[0]
        hh = bytearray(h[:hs]); hh[16:20] = b'\0' * 4
        if crc(bytes(hh)) != struct.unpack('<I', h[16:20])[0]: p.append(k + ' header CRC')
        n, es = struct.unpack('<II', h[80:88])
        a = bytes(prim[2 * SECTOR:2 * SECTOR + n * es]) if k == 'primary' else bytes(bk[:n * es])
        if crc(a) != struct.unpack('<I', h[88:92])[0]: p.append(k + ' array CRC')
        if struct.unpack('<Q', h[24:32])[0] != lba: p.append(k + ' self LBA')
    n, es = arr(prim)
    if prim[2 * SECTOR:2 * SECTOR + n * es] != bk[:n * es]: p.append('arrays differ')
    if prim[510:512] != b'\x55\xaa' or prim[450] != 0xee: p.append('protective MBR')
    return p


def cmd_check(before, after, layout):
    s0, p0, b0 = read(before)
    s1, p1, b1 = read(after)
    E0, E1 = entries(p0), entries(p1)
    bad = problems(s1, p1, b1)
    if p0[:SECTOR] != p1[:SECTOR]: bad.append('MBR changed')
    for off0, off1 in ((SECTOR, SECTOR), (32 * SECTOR, 32 * SECTOR)):
        h0, h1 = p0 if off0 == SECTOR else b0, p1 if off1 == SECTOR else b1
        # everything but the two CRC fields must be identical
        a, b = bytearray(h0[off0:off0 + 92]), bytearray(h1[off1:off1 + 92])
        for buf in (a, b):
            buf[16:20] = b'\0' * 4; buf[88:92] = b'\0' * 4
        if a != b: bad.append('header fields changed')
    for n in E0:
        if n not in VAR and E0[n]['raw'] != E1[n]['raw']:
            bad.append(f'fixed entry {n} changed')
    old = {}
    for n in VAR:
        e = E0[n]
        if not e['empty'] and e['name']:
            old['userdata' if e['name'] == 'userdata_a' else e['name']] = e
    want = {n: (nm, f, l) for n, nm, f, l in LAYOUTS[layout]}
    for n in VAR:
        e = E1[n]
        if n not in want:
            if e['raw'] != b'\0' * 128: bad.append(f'p{n} not an all-zero empty slot')
            continue
        nm, f, l = want[n]
        if (e['name'], e['first'], e['last']) != (nm, f, l):
            bad.append(f'p{n} is {e["name"]} {e["first"]}-{e["last"]}, want {nm} {f}-{l}')
        o = old.get(nm)
        if o:
            for k in ('type', 'guid', 'attr'):
                if e[k] != o[k]: bad.append(f'p{n} {nm} {k} not kept')
        else:
            if e['type'] != LINUX: bad.append(f'p{n} {nm} new type not Linux')
            if e['guid'] in [x['guid'] for x in E0.values()] or e['guid'] == str(uuid.UUID(int=0)):
                bad.append(f'p{n} {nm} GUID not fresh')
            wa = old[f'system_{nm[-1]}']['attr'] if nm.startswith('vendor_') else 0
            if e['attr'] != wa: bad.append(f'p{n} {nm} attributes {e["attr"]:x} want {wa:x}')
    used = sorted((e['first'], e['last'], n) for n, e in E1.items() if not e['empty'])
    ov = [(a[2], b[2]) for a, b in zip(used, used[1:]) if b[0] <= a[1]]
    if ov: bad.append(f'overlaps {ov}')
    # nothing outside the GPT areas
    fd = os.open(after, os.O_RDONLY); off = 0; nz = 0
    allowed = [(0, 34 * SECTOR), (BACKUP_LBA * SECTOR, DISK * SECTOR)]
    while True:
        try:
            d = os.lseek(fd, off, os.SEEK_DATA)
        except OSError:
            break
        h = os.lseek(fd, d, os.SEEK_HOLE); os.lseek(fd, d, os.SEEK_SET); data = os.read(fd, h - d)
        for i in range(0, len(data), SECTOR):
            if not any(a <= d + i < b for a, b in allowed) and data[i:i + SECTOR].strip(b'\0'):
                nz += 1
        off = h
    os.close(fd)
    if nz: bad.append(f'{nz} non-zero sectors outside GPT areas')
    print('   check:', 'PASS' if not bad else 'FAIL ' + '; '.join(bad))
    return 1 if bad else 0


def cmd_unchanged(a, b):
    _, p0, b0 = read(a)
    _, p1, b1 = read(b)
    return 0 if (p0, b0) == (p1, b1) else 1


def cmd_roundtrip(a, b):
    """A and B have identical entries except super's unique GUID."""
    _, p0, _ = read(a)
    _, p1, _ = read(b)
    E0, E1 = entries(p0), entries(p1)
    bad = []
    for n in E0:
        x, y = E0[n], E1[n]
        if x['name'] == 'super' and y['name'] == 'super':
            if (x['type'], x['first'], x['last'], x['attr']) != (y['type'], y['first'], y['last'], y['attr']):
                bad.append('super differs')
        elif x['raw'] != y['raw']:
            bad.append(f'p{n} differs')
    print('   roundtrip:', 'PASS' if not bad else 'FAIL ' + '; '.join(bad))
    return 1 if bad else 0


def cmd_layout(img):
    _, p, _ = read(img)
    for n, e in entries(p).items():
        if n in VAR and not e['empty']:
            print(f'  {n:3d} {e["name"]:<11} {e["first"]:>10}-{e["last"]:<10} {(e["last"] - e["first"] + 1) // 2048:>6} MiB')
    return 0


if __name__ == '__main__':
    c, a = sys.argv[1], sys.argv[2:]
    sys.exit({'make': cmd_make, 'check': cmd_check, 'unchanged': cmd_unchanged, 'roundtrip': cmd_roundtrip, 'layout': cmd_layout}[c](*a))

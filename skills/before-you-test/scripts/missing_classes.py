#!/usr/bin/env python3
"""List classes that an Android build's outside libraries need but the finished APK lacks.

    missing_classes.py app.apk vendor-sdk.aar [more.aar|.jar|folder ...] [--platform android.jar]

Give it every library file the vendor delivered, included in the build or not.
Exit 0 = nothing missing, 1 = something missing, 2 = could not check. Reads files only.
Limits: a class loaded by a name built at run time cannot be seen, and a class that is
present can still fail. A listed class may be optional: prove it from the vendor guide.
"""
import io, os, re, struct, sys, zipfile
from collections import defaultdict
from pathlib import Path

DOTTED = re.compile(r'^[a-z_][\w]*(\.[a-z_][\w]*)+\.[A-Z][\w$]*$')


def class_refs(data):
    """(own name, classes referenced directly, class-like strings) of one .class file."""
    if data[:4] != b'\xca\xfe\xba\xbe':
        raise ValueError('not a class file')
    count, pos, i = struct.unpack_from('>H', data, 8)[0], 10, 1
    utf, classes, strings, descs = {}, {}, [], []
    size = {3: 4, 4: 4, 5: 8, 6: 8, 7: 2, 8: 2, 9: 4, 10: 4, 11: 4, 12: 4, 15: 3, 16: 2, 17: 4, 18: 4, 19: 2, 20: 2}
    while i < count:
        tag = data[pos]
        pos += 1
        if tag == 1:
            n = struct.unpack_from('>H', data, pos)[0]
            utf[i] = data[pos + 2:pos + 2 + n].decode('utf-8', 'replace')
            pos += 2 + n
        else:
            if tag == 7:
                classes[i] = struct.unpack_from('>H', data, pos)[0]
            elif tag == 8:
                strings.append(struct.unpack_from('>H', data, pos)[0])
            elif tag == 12:
                descs.append(struct.unpack_from('>H', data, pos + 2)[0])
            pos += size[tag]
        i += 2 if tag in (5, 6) else 1
    own = utf[classes[struct.unpack_from('>H', data, pos + 2)[0]]].replace('/', '.')
    refs = set()
    for u in classes.values():
        n = utf[u]
        refs.update(re.findall(r'L([^;]+);', n) if n.startswith('[') else [n])
    for u in descs:
        refs.update(re.findall(r'L([^;<]+);', utf[u]))
    return own, {r.replace('/', '.') for r in refs}, {utf[s] for s in strings if DOTTED.match(utf[s])}


def dex_classes(data):
    if data[:4] != b'dex\n':
        raise ValueError('not a dex file')
    word = lambda o: struct.unpack_from('<I', data, o)[0]
    strings, types, (n, defs) = word(60), word(68), struct.unpack_from('<II', data, 96)
    out = set()
    for k in range(n):
        p = word(strings + word(types + word(defs + k * 32) * 4) * 4)
        while data[p] & 0x80:
            p += 1
        out.add(data[p + 2:data.index(0, p + 1) - 1].decode('utf-8', 'replace').replace('/', '.'))
    return out


def jars(path):
    """Yield (label, ZipFile) for each jar in a .jar, .aar or folder."""
    if path.is_dir():
        found = sorted(p for p in path.rglob('*') if p.suffix in ('.aar', '.jar'))
        if not found:
            raise ValueError(f'no .aar or .jar in {path}')
        for p in found:
            yield from jars(p)
        return
    z = zipfile.ZipFile(path)
    if path.suffix == '.aar':
        for n in z.namelist():
            if n.endswith('.jar'):
                yield path.name, zipfile.ZipFile(io.BytesIO(z.read(n)))
    else:
        yield path.name, z


def platform_jar():
    for home in (os.environ.get('ANDROID_HOME'), os.environ.get('ANDROID_SDK_ROOT'), Path.home() / 'Android/Sdk', Path.home() / 'Library/Android/sdk'):
        found = list(Path(home).glob('platforms/android-*/android.jar')) if home else []
        if found:
            return max(found, key=lambda p: [int(x) for x in re.findall(r'\d+', p.parent.name)])
    raise ValueError('no android.jar found; pass --platform')


def check(apk, libs, platform):
    with zipfile.ZipFile(apk) as z:
        dex = [n for n in z.namelist() if re.fullmatch(r'classes\d*\.dex', n)]
        if not dex:
            raise ValueError(f'{apk} has no dex files')
        have = set().union(*(dex_classes(z.read(n)) for n in dex))
    with zipfile.ZipFile(platform) as z:
        known = {n[:-6].replace('/', '.') for n in z.namelist() if n.endswith('.class')}
    delivered, need, named = defaultdict(set), defaultdict(set), defaultdict(set)
    for lib in libs:
        for label, z in jars(Path(lib)):
            for n in z.namelist():
                if n.endswith('.class') and not n.endswith(('module-info.class', 'package-info.class')):
                    own, refs, strs = class_refs(z.read(n))
                    delivered[label].add(own)
                    for r in refs:
                        need[r].add(f'{label}: {own}')
                    for s in strs:
                        named[s].add(f'{label}: {own}')
    if not delivered:
        raise ValueError('no classes found in the given libraries')
    absent = lambda d: {c: w for c, w in d.items() if c not in have and c not in known and not c.startswith(('java.', 'dalvik.'))}
    return have, delivered, absent(need), {c: w for c, w in absent(named).items() if c not in need}


def self_test():
    utf = lambda s: b'\x01' + struct.pack('>H', len(s)) + s.encode()
    pool = [utf('a/Own'), b'\x07\x00\x01', utf('b/Gone'), b'\x07\x00\x03', utf('c.d.ByName'), b'\x08\x00\x05', utf('x'), utf('(Le/Arg;)V'), b'\x0c\x00\x07\x00\x08']
    data = b'\xca\xfe\xba\xbe\0\0\0\x34' + struct.pack('>H', len(pool) + 1) + b''.join(pool) + b'\0\x21\0\x02\0\0'
    assert class_refs(data) == ('a.Own', {'a.Own', 'b.Gone', 'e.Arg'}, {'c.d.ByName'})
    print('self-test ok')


def main(argv):
    if argv == ['--self-test']:
        return self_test() or 0
    platform = None
    if '--platform' in argv:
        k = argv.index('--platform')
        platform, argv = argv[k + 1], argv[:k] + argv[k + 2:]
    if len(argv) < 2 or argv[0].startswith('-'):
        print(__doc__)
        return 2
    have, delivered, missing, named = check(argv[0], argv[1:], platform or platform_jar())
    print(f'{len(have)} classes in the app')
    for label, own in sorted(delivered.items()):
        inside = len(own & have)
        print(f'  {label}: {inside}/{len(own)} classes in the app' + ('  << NOT IN THE BUILD' if not inside else ''))
    absent = [l for l, own in delivered.items() if not own & have]
    hidden = set().union(*(delivered[l] for l in absent))
    for title, group in (('MISSING, referenced directly', missing), ('MISSING, named in text (may be loaded at run time)', named)):
        print(f'\n{title}: {len(group)}')
        inner = [c for c in group if c in hidden and all(w.split(': ')[0] in absent for w in group[c])]
        if inner:
            print(f'  {len(inner)} internal classes of the absent libraries above, not listed')
        for c, who in sorted((c, w) for c, w in group.items() if c not in inner):
            print(f'  {c}   <- {sorted(who)[0]}' + (f' (+{len(who) - 1})' if len(who) > 1 else ''))
    return 1 if missing or named or absent else 0


if __name__ == '__main__':
    try:
        sys.exit(main(sys.argv[1:]))
    except (OSError, ValueError, KeyError, IndexError, struct.error, zipfile.BadZipFile) as e:
        print(f'COULD NOT CHECK: {type(e).__name__}: {e}', file=sys.stderr)
        sys.exit(2)

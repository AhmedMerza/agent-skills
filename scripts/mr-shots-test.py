#!/usr/bin/env python3
"""Run: python3 -I scripts/mr-shots-test.py"""
import importlib.machinery
import importlib.util
import os
import struct
import sys
import tempfile
import zlib

_l = importlib.machinery.SourceFileLoader('mr_shots', os.path.join(os.path.dirname(os.path.realpath(__file__)), 'mr-shots'))
m = importlib.util.module_from_spec(importlib.util.spec_from_loader('mr_shots', _l))
sys.dont_write_bytecode = True
_l.exec_module(m)

SECRET = 'a' * 32
GOOD = f'/uploads/{SECRET}/a.png'
TYPED = f'/-/project/92/uploads/{SECRET}/a.png'
# Shapes as GitLab and GitHub really render them.
GOOD_HTML = (f'<a class="gfm" href="x"><img src="data:image/gif;base64,x" width="340" class="lazy gfm" '
             f'data-src="http://h{TYPED}" data-canonical-src="{GOOD}"></a>')
TYPED_HTML = f'<img src="data:image/gif;base64,x" class="lazy" data-src="{TYPED}">'
BLOB = 'https://github.com/o/r/blob/' + 'b' * 40 + '/1/a.png?raw=true'
ASSET = 'https://github.com/user-attachments/assets/0a1b2c3d-0000-1111-2222-333344445555'


def make_png(path, w, h, noisy=True):
    rows = b''.join(b'\x00' + bytes(((x * 7 + y * 13) % 251 if noisy else 255) for x in range(w * 3)) for y in range(h))
    chunk = lambda k, d: struct.pack('>I', len(d)) + k + d + struct.pack('>I', zlib.crc32(k + d))
    with open(path, 'wb') as f:
        f.write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0))
                + chunk(b'IDAT', zlib.compress(rows)) + chunk(b'IEND', b''))


def fails(fn, word):
    try:
        fn()
    except m.Fail as e:
        assert word in str(e), e
        return
    raise AssertionError(f'expected a failure mentioning {word!r}')


# render check
assert m.verify_html([GOOD], GOOD_HTML, True) == []
assert 'typed path' in m.verify_html([TYPED], TYPED_HTML, True)[0]
assert 'not rendered' in m.verify_html([GOOD], '<p>no image</p>', True)[0]
assert 'not rendered' in m.verify_html([GOOD, GOOD], GOOD_HTML, True)[0]  # counts must match
assert m.verify_html([BLOB], f'<img src="{BLOB}">', False, 'o/r') == []
assert m.verify_html([ASSET], '<img src="https://private-user-images.githubusercontent.com/1/2-0a1b2c3d-0000-1111-2222-333344445555.png?jwt=x">', False, 'o/r') == []
assert m.verify_html(['https://example.com/a.png'], '<img src="https://camo/x" data-canonical-src="https://example.com/a.png">', False, 'o/r')
assert m.verify_html([], '', True)

# description block
body = m.table([('![b](u){0}', '![a](v)', 'a | b', 390, 844)], False)
d = m.put_block('intro\n\nrest', body)
assert d.startswith('intro\n\nrest\n\n' + m.START) and 'a \\| b' in d
d2 = m.put_block(d + '\nafter the block\n', 'NEW')
assert d2 == f'intro\n\nrest\n\n{m.START}\nNEW\n{m.END}\n\nafter the block\n'
fails(lambda: m.put_block(f'x\n{m.START}\n', 'y'), 'markers')
assert m.put_block(f'the `{m.START}` marker', 'y').count(m.START) == 2  # a quoted marker is not a block
assert m.image_urls(f'![x](/outside)\n{m.START}\n![y]({GOOD}){{width=340}}\n<img src="{TYPED}">\n{m.END}\n') == [GOOD, TYPED]
assert m.image_urls(f'`![x](/code)`\n```\n![x](/fenced)\n```\n![y]({GOOD})') == [GOOD]
assert m.image_urls(f'![old]({TYPED})\n{m.START}\n![y]({GOOD})\n{m.END}\n') == [GOOD, TYPED]  # leftovers count
assert '{width=340}' in m.table([('a', 'b', 'c', 1080, 2400)], True)
wide = m.table([('a', 'b', 'c', 1440, 900)], True)
assert '{width=720}' in wide and '| Before | After |' not in wide  # wide shots stack

with tempfile.TemporaryDirectory() as tmp:
    a, b, c = (os.path.join(tmp, n) for n in ('a.png', 'b.png', 'c.png'))
    make_png(a, 40, 30)
    make_png(b, 40, 31)
    make_png(c, 40, 30, noisy=False)
    fails(lambda: m.check_pairs([(a, b, 'x')]), 'size mismatch')
    assert m.png(c)[2:] == ((255, 255, 255), 1.0) and m.png(a)[3] < 0.2
    assert m.check_pairs([(a, c, 'x')])[0][3:] == (40, 30)

    # whole run against a fake forge: upload, keep the rest of the description, verify
    class Fake:
        gitlab, repo, desc, uploads = True, 'g/p', 'keep me', 0

        def __init__(self, url):
            pass

        def read(self):
            return Fake.desc, ''.join(f'<img class="gfm" data-canonical-src="{u}">' for u in m.image_urls(Fake.desc))

        def write(self, text):
            Fake.desc = text

        def upload(self, path):
            Fake.uploads += 1
            return f'![s](/uploads/{Fake.uploads:032x}/s.png)'

        def fetch(self, url):
            return b'\x89PNG'

    m.GitLab = Fake
    fails(lambda: m.main(['http://h/g/p/-/merge_requests/1', '--pair', a, b, 'x']), 'size mismatch')
    assert Fake.uploads == 0  # refused before any upload
    for _ in range(2):  # a second run replaces the block
        assert m.main(['http://h/g/p/-/merge_requests/1', '--pair', a, a, 'x']) == 0
    assert Fake.desc.startswith('keep me') and Fake.desc.count(m.START) == 1
    Fake.fetch = lambda self, url: b'<html>sign in'
    fails(lambda: m.main(['http://h/g/p/-/merge_requests/1', '--check']), 'does not answer with an image')

print('mr-shots tests: all passed')

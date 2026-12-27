"""Compare indexed reads with Git and exercise exact pack record boundaries."""

from contextlib import contextmanager
from hashlib import sha1
from pathlib import Path
from tempfile import TemporaryDirectory
import re
import struct
import sys
import subprocess
import zlib

BAD = b"malformed"
MISSING = b"object is missing"
UNSUPPORTED = b"Unsupported"
IO = b"Cannot read"
BAD_PIN = b"file-pin requires 40 lowercase hexadecimal digits. The ID cannot be all zeros."


def word(value):
    return struct.pack(">I", value)


def digest(data):
    return sha1(data).digest()


def raw(kind, body):
    return kind + b" %d\0" % len(body) + body


def blob(body):
    return digest(raw(b"blob", body))


def record(kind, data, base=b""):
    n = len(data)
    byte = (kind << 4) | (n & 15)
    n >>= 4
    result = bytearray()
    while n:
        result.append(byte | 128)
        byte = n & 127
        n >>= 7
    return bytes(result) + bytes([byte]) + base + zlib.compress(data)


def pack(records):
    """Each pair gives the expected raw ID and the encoded record."""
    body = bytearray(b"PACK" + word(2) + word(len(records)))
    rows = []
    for oid, data in records:
        rows.append((oid, zlib.crc32(data), len(body)))
        body.extend(data)
    trailer = digest(body)
    rows.sort()
    fanout = [0] * 256
    for oid, _, _ in rows:
        fanout[oid[0]] += 1
    for i in range(1, 256):
        fanout[i] += fanout[i - 1]
    header = b"\xfftOc" + word(2) + struct.pack(">256I", *fanout)
    ids = b"".join(row[0] for row in rows)
    checks = b"".join(word(row[1]) for row in rows)
    offsets = b"".join(word(row[2]) for row in rows)
    index = header + ids + checks + offsets + trailer
    return bytes(body) + trailer, index + digest(index)


def change(data, pos, replacement):
    return data[:pos] + replacement + data[pos + len(replacement):]


def signed(index):
    return index[:-20] + digest(index[:-20])


class Repository:
    def __init__(self, path, run):
        self.path = path
        self.run = run
        self.packs = path / "objects/pack"
        self.packs.mkdir(parents=True)
        (path / "refs/heads").mkdir(parents=True)
        (path / "HEAD").write_bytes(b"ref: refs/heads/main\n")

    def loose_path(self, oid):
        key = oid.hex()
        return self.path / "objects" / key[:2] / key[2:]

    def loose(self, kind, data):
        obj = raw(kind, data)
        oid = digest(obj)
        path = self.loose_path(oid)
        path.parent.mkdir(exist_ok=True)
        path.write_bytes(zlib.compress(obj))
        return oid

    def select(self, body):
        tree = self.loose(b"tree", body)
        commit = self.loose(b"commit", b"tree %b\n\n" % tree.hex().encode())
        (self.path / "refs/heads/main").write_text(commit.hex() + "\n")
        return commit

    def install(self, encoded):
        data, index = encoded
        path = self.packs / ("pack-" + data[-20:].hex() + ".pack")
        path.write_bytes(data)
        path.with_suffix(".idx").write_bytes(index)
        return path

    def check(self, expected=None, failure=None, pin=None, path=None):
        command = "indexed" if pin is None else "indexed-pin"
        result = self.run(command, "HEAD" if pin is None else pin,
                          path or self.path, "a", failure=failure)
        assert result == (b"" if failure else expected), (result, expected)

    def file(self, expected=None, *, failure=None, pin=None, name="a"):
        command = "file" if pin is None else "file-pin"
        result = self.run(command, "HEAD" if pin is None else pin,
                          self.path, name, failure=failure)
        assert result == (b"" if failure else expected), (result, expected)


def check_index(repo, env):
    body = b"\0binary\xff"
    oid = blob(body)
    repo.select(b"100644 a\0" + oid)
    encoded = record(3, body)
    extra = record(3, b"extra")
    data, index = pack([(oid, encoded), (blob(b"extra"), extra)])
    path = repo.install((data, index))
    idx = path.with_suffix(".idx")
    repo.check(body)
    subprocess.run(["git", "verify-pack", idx], check=True, env=env, timeout=15)
    subprocess.run(["git", "index-pack", "--index-version=1", "-o", idx, path],
                   check=True, env=env, timeout=15, capture_output=True)
    assert idx.read_bytes()[:4] != b"\xfftOc"
    repo.check(failure=BAD)
    idx.unlink()
    repo.check(failure=BAD)
    assert not repo.run("first-parent", "HEAD", repo.path, "1", failure=BAD)
    assert not repo.run("ancestor", "HEAD", repo.path, "suffix=^0", failure=BAD)

    ids = index[1032:1072]
    offsets = 1080
    assert len(index) == offsets + 8 + 40
    for malformed in (
        change(index, 0, b"bad!"),
        change(index, 8, word(1)),
        # Assign the first ID to the preceding bucket. Counts stay monotone.
        change(index, 8 + 4 * (ids[0] - 1), word(1)),
        change(index, 1028, word(3)),
        change(index, 1032, ids[20:] + ids[:20]),
        change(index, 1032, ids[20:]),
        change(index, offsets, word(12) * 2),
        change(index, offsets, word(11)),
        change(index, offsets, word(len(data) - 20)),
        change(index, len(index) - 40, bytes(20)),
        index[:offsets] + index[offsets + 1:],
        index[:offsets] + b"x" + index[offsets:],
    ):
        idx.write_bytes(signed(malformed))
        repo.check(failure=BAD)

    idx.write_bytes(change(index, len(index) - 1, bytes([index[-1] ^ 1])))
    repo.check(failure=BAD)
    repo.file(failure=BAD)
    idx.write_bytes(signed(change(index, 4, word(3))))
    repo.check(failure=UNSUPPORTED)
    commit = repo.loose(b"commit", b"tree " + oid.hex().encode() +
                        b"\nauthor A\ncommitter B\n\n")
    assert not repo.run("local-info-pin", commit.hex(), repo.path, failure=UNSUPPORTED)
    assert not repo.run("leaves-pin", commit.hex(), repo.path, failure=UNSUPPORTED)
    assert not repo.run("entry-pin", commit.hex(), repo.path, "path=a", failure=UNSUPPORTED)
    assert not repo.run("object-pin", commit.hex(), repo.path, failure=UNSUPPORTED)
    assert not repo.run("peel-pin", commit.hex(), repo.path, failure=UNSUPPORTED)
    assert not repo.run("local-tag-pin", commit.hex(), repo.path, failure=UNSUPPORTED)
    assert not repo.run("diff-pins", commit.hex(), commit.hex(), repo.path,
                        failure=UNSUPPORTED)
    assert not repo.run("merge-bases", commit.hex(), commit.hex(), repo.path,
                        failure=UNSUPPORTED)
    assert not repo.run("commit-range", commit.hex(), commit.hex(), repo.path,
                        failure=UNSUPPORTED)
    large = change(index, offsets, word(1 << 31))
    idx.write_bytes(signed(large[:-40] + struct.pack(">Q", 1 << 31) + large[-40:]))
    repo.check(failure=UNSUPPORTED)
    idx.write_bytes(index)
    for pos, value, error in (
        (0, b"FAIL", BAD), (4, word(3), UNSUPPORTED), (8, word(1), BAD),
        (len(data) - 20, bytes(20), BAD),
    ):
        path.write_bytes(change(data, pos, value))
        repo.check(failure=error)
    # A damaged unrelated record fails the full reader's pack checksum.
    path.write_bytes(change(data, 12 + len(encoded), b"\0"))
    repo.check(body)
    repo.run("local", "HEAD", repo.path, "a", failure=BAD)
    path.write_bytes(data)
    # The decoded stream is one byte shorter than the size in the header.
    wrong = bytes([encoded[0] + 1]) + encoded[1:]
    bad = repo.install(pack([(oid, wrong)]))
    path.unlink()
    idx.unlink()
    repo.check(failure=BAD)
    repo.run("local", "HEAD", repo.path, "a", failure=BAD)
    bad.unlink()
    bad.with_suffix(".idx").unlink()
    repo.install((data, index))
    other = repo.packs / ("pack-" + ("0" * 40) + ".pack")
    path.rename(other)
    idx.rename(other.with_suffix(".idx"))
    repo.check(failure=BAD)
    other.unlink()
    repo.loose(b"blob", body)
    repo.check(body)  # Ignore orphan indexes.


def generated_index(repo, env, data, expected):
    source = repo.path / "objects.pack"
    source.write_bytes(data)
    name = "pack-" + data[-20:].hex()
    index = repo.run("index-pack", cwd=repo.path, stderr=name.encode() + b"\n")
    assert source.read_bytes() == data
    assert index == expected
    oracle = source.with_suffix(".idx")
    subprocess.run(["git", "index-pack", "--index-version=2", source],
                   check=True, env=env, stdout=subprocess.PIPE, timeout=15)
    assert index == oracle.read_bytes()
    oracle.unlink()
    path = repo.packs / (name + ".pack")
    path.write_bytes(data)
    idx = path.with_suffix(".idx")
    idx.write_bytes(index)
    subprocess.run(["git", "verify-pack", idx], check=True, env=env, timeout=15)
    return path


def check_index_pack(repo, env):
    def reject(*args, reason=b"Check the operation"):
        assert not repo.run(*args, failure=reason, cwd=repo.path)

    for prefix in ("check-", "shallow-", "check-shallow-"):
        reject(prefix + "index-pack")
    reject("index-pack", "extra")
    reject("index-pack", reason=b"Cannot read objects.pack")
    source = repo.path / "objects.pack"
    with source.open("wb") as out:
        out.truncate(67_108_865)
    reject("index-pack", reason=b"Cannot read objects.pack")
    source.write_bytes(pack([])[0][:-1])
    reject("index-pack", reason=BAD)

    def rows(values):
        return [(blob(v), record(3, v)) for v in values]

    generated_index(repo, env, *pack([]))
    generated_index(repo, env, *pack(rows([b""])))
    values = [b"401", b"105", b"125", b"407"]
    entries = rows(values)
    assert [oid.hex()[:4] for oid, _ in entries] == ["ffe7", "ffda", "00c9", "009b"]
    first = generated_index(repo, env, *pack(entries))
    stale = first.with_suffix(".idx").read_bytes()
    first.with_suffix(".idx").unlink()
    first.unlink()
    second = generated_index(repo, env, *pack(entries[::-1]))
    assert first != second
    idx = second.with_suffix(".idx")
    current = idx.read_bytes()
    idx.write_bytes(stale)
    assert not repo.run("object-pin", blob(values[0]).hex(), repo.path, failure=BAD)
    idx.write_bytes(current)
    for value in values:
        assert repo.run("object-pin", blob(value).hex(), repo.path) == b"blob 3\n" + value

    tree = digest(raw(b"tree", b""))
    commit = (b"tree " + tree.hex().encode() + b"\nparent " + b"1" * 40 +
              b"\nauthor A <a@b> 1 +0000\ncommitter A <a@b> 1 +0000\n\nmessage\n")
    tip = digest(raw(b"commit", commit))
    tag = b"object " + tip.hex().encode() + b"\ntype commit\ntag v1\n\nnote\n"
    mixed = [(digest(raw(b"tag", tag)), record(4, tag)), (tip, record(1, commit)),
             (tree, record(2, b"")), *rows([b"extra"])]
    generated_index(repo, env, *pack(mixed))


def check_empty_delta(repo, env):
    # Only the base size changes. The final zero declares an empty result.
    for n, code in ((3, b"\x03\0"), (128, b"\x80\x01\0"), (16384, b"\x80\x80\x01\0")):
        base = b"a" * n
        full = record(3, base)
        delta = record(6, code, bytes([len(full)]))
        data, index = pack([(blob(base), full), (blob(b""), delta)])
        check_empty_result(repo, env, data, index, n == 16384)


def check_distances(repo, env):
    # Dynamic block with just an end-of-block symbol. The low five
    # bits of the fourth byte store the distance count minus one.
    table = bytes.fromhex("01040000000010") + bytes(31) + b"\x80"
    for count in (31, 32, 30):
        header = bytes([0x78, 1, 5, 0xc0 | (count - 1)])
        stream = header + table + bytes(8 if count == 32 else 7) + b"\x01"
        data, index = pack([(blob(b""), b"\x30" + stream)])
        check_empty_result(repo, env, data, index, count == 30)


def check_empty_result(repo, env, data, index, accepted):
    pin = blob(b"").hex()
    if accepted:
        generated_index(repo, env, data, index)
        assert repo.run("object-pin", pin, repo.path) == b"blob 0\n"
    else:
        source = repo.path / "objects.pack"
        source.write_bytes(data)
        result = subprocess.run(["git", "index-pack", "--index-version=2", source],
                                env=env, capture_output=True, timeout=15)
        assert result.returncode != 0, result
        assert not repo.run("index-pack", cwd=repo.path, failure=BAD)
        path = repo.install((data, index))
        assert not repo.run("object-pin", pin, repo.path, failure=BAD)
        path.with_suffix(".idx").unlink()
        path.unlink()


def verify_selection(run, cwd, env, ids):
    source = cwd / "objects.pack"
    original = source.read_bytes()
    data = run("select-pack", *ids, cwd=cwd)
    assert source.read_bytes() == original
    assert data[:12] == b"PACK" + word(2) + word(len(ids))
    with TemporaryDirectory() as tmp:
        path = Path(tmp) / "selected.pack"
        path.write_bytes(data)
        subprocess.check_output(["git", "index-pack", path], cwd=tmp, env=env, timeout=15)
        report = subprocess.check_output(
            ["git", "verify-pack", "-v", "selected.idx"],
            cwd=tmp, env=env, timeout=15)
        rows = [line.split() for line in report.splitlines()]
        objects = [row for row in rows if row and re.fullmatch(rb"[0-9a-f]{40}", row[0])]
        assert all(len(row) == 5 for row in objects), report
        assert [row[0] for row in sorted(objects, key=lambda r: int(r[4]))] == list(ids)


def check_deltas(repo, env):
    # A forward REF delta points to an OFS delta with a two-byte distance.
    base = bytes(range(160))
    mid, final = b"123", b"456"
    full = record(3, base)
    distance = len(full)
    assert 128 <= distance < 256

    def ofs(n):
        return record(6, b"\xa0\x01\x03\x03123", bytes([128, n - 128]))

    def ref(oid):
        return record(7, b"\x03\x03\x03456", oid)

    rows = [(blob(final), ref(blob(mid))), (blob(base), full),
            (blob(mid), ofs(distance))]
    data, index = pack(rows)
    repo.select(b"100644 a\0" + blob(final))
    path = generated_index(repo, env, data, index)
    verify_selection(repo.run, repo.path, env, [blob(final).hex().encode()])
    idx = path.with_suffix(".idx")
    repo.check(final)
    repo.file(final)

    def raw_object(oid, **kwargs):
        return repo.run("object-pin", oid.hex(), repo.path, **kwargs)

    assert raw_object(blob(final)) == b"blob 3\n456"
    assert raw_object(blob(base)) == b"blob 160\n" + base
    assert not raw_object(blob(b"missing"), failure=MISSING)
    with as_link(repo.path):
        assert not raw_object(blob(final), failure=IO)
    with as_link(repo.path / "HEAD"):
        assert raw_object(blob(mid)) == b"blob 3\n123"
    for row in range(3):
        pos = 1032 + 60 + (4 * row)
        idx.write_bytes(signed(change(index, pos, bytes([index[pos] ^ 1]))))
        repo.check(failure=BAD)
        repo.file(failure=BAD)
        assert not raw_object(blob(final), failure=BAD)
    idx.unlink()
    path.unlink()
    repo.loose(b"blob", mid)
    repo.install(pack([(blob(mid), record(3, mid))]))
    repo.loose(b"blob", final)
    # The literal-only delta would produce the right bytes even if the
    # reader used an incorrect base or skipped its ID check.
    for invalid in (
        rows[:1],  # REF base exists loose and in a different pack only.
        [rows[0], (blob(mid), ref(blob(final)))],
        [*rows[:2], (blob(mid), ofs(distance - 1))],
        [rows[0], (blob(base), record(3, base[::-1])), rows[2]],
        [(blob(final), rows[0][1] + b"x"), *rows[1:]],
        [(blob(final), record(3, b"457"))],
    ):
        broken = repo.install(pack(invalid))
        repo.check(failure=BAD)
        assert not raw_object(blob(final), failure=BAD)
        broken.unlink()
        broken.with_suffix(".idx").unlink()

    # Two packs can offer the same object. Regardless of directory order,
    # use the first pack by name. A cached base in one cannot stand in
    # for the same ID in the other.
    first = next(repo.packs.glob("*.pack"))
    repo.select(b"100644 a\0" + blob(mid) + b"100644 b\0" + blob(final))
    for i in range(256):
        extra = bytes([i])
        duplicate = pack([*rows, (blob(extra), record(3, extra))])
        if duplicate[0][-20:].hex() > first.stem[5:]:
            break
    else:
        raise AssertionError("no later pack")
    later = repo.install(duplicate)
    repo.check(mid)
    for name in (later, first):
        idx = name.with_suffix(".idx")
        original = idx.read_bytes()
        n = int.from_bytes(original[1028:1032], "big")
        row = original[1032:1032 + n * 20].index(blob(mid)) // 20
        pos = 1032 + n * 20 + row * 4
        idx.write_bytes(signed(change(original, pos, bytes([original[pos] ^ 1]))))
        repo.check(failure=BAD)
        if name == later:
            repo.file(mid)
            repo.file(failure=BAD, name="b")
        else:
            repo.file(failure=BAD)
            repo.file(final, name="b")
        idx.write_bytes(original)


def check_depth(repo, env):
    chain = [bytes([i]) for i in range(66)]
    rows = [(blob(chain[0]), record(3, chain[0]))]
    for prev, data in zip(chain, chain[1:]):
        delta = record(7, b"\1\1\1" + data, blob(prev))
        rows.append((blob(data), delta))
    repo.install(pack(rows))
    for prefix in (b"", b"100644 A\0" + blob(chain[32])):
        repo.select(prefix + b"100644 a\0" + blob(chain[64]))
        repo.check(chain[64])
        repo.select(prefix + b"100644 a\0" + blob(chain[65]))
        repo.check(failure=BAD)


def check_tree(repo, env):
    body = b"contents"
    oid = repo.loose(b"blob", body)
    regular = b"100644 a\0" + oid
    cid = repo.select(regular)
    tag = cid
    for n in range(33):
        tag = repo.loose(b"tag", b"object %b\n" % tag.hex().encode())
        if n == 31:
            repo.check(body, pin=tag.hex())
            repo.file(body, pin=tag.hex())
    repo.check(failure=BAD, pin=tag.hex())
    repo.file(failure=BAD, pin=tag.hex())
    repo.file(failure=BAD_PIN, pin="0" * 40)
    repo.check(failure=UNSUPPORTED, pin=oid.hex())
    repo.file(failure=UNSUPPORTED, pin=oid.hex())
    repo.check(failure=MISSING, pin="0" * 40)
    repo.check(failure=b"edit is invalid", pin="A" * 40)
    head = repo.path / "HEAD"
    head.write_bytes(b"ref: refs/heads/unborn\n")
    repo.check(failure=b"ref is missing")
    repo.file(failure=b"ref is missing")
    head.write_bytes(b"bad\n")
    repo.check(failure=BAD)
    repo.file(failure=BAD)
    repo.check(body, pin=cid.hex())
    repo.file(body, pin=cid.hex())
    head.write_text(cid.hex() + "\n")
    repo.check(body)
    head.write_bytes(b"ref: refs/heads/main\n")
    corrupt = repo.loose(b"blob", b"other")
    repo.loose_path(corrupt).write_bytes(repo.loose_path(oid).read_bytes())
    repo.check(body)
    empty = repo.loose(b"tree", b"")
    bad = repo.loose(b"tree", b"bad")
    for suffix, failure in (
        (b"100644 b\0" + corrupt, BAD),
        (b"100644 b\0" + bytes(20), MISSING),
        (b"120000 b\0" + bytes(20), MISSING),
        (b"40000 b\0" + bad, BAD),
        (b"40000 b\0" + oid, BAD),
        (b"40000 b\0" + empty + b"100644 c\0" + empty, BAD),
    ):
        repo.select(regular + suffix)
        repo.check(failure=failure)
        repo.file(body)
    repo.select(b"40000 A\0" + oid + regular)
    repo.check(failure=BAD)
    repo.file(body)
    repo.select(regular + b"160000 b\0" + bytes(20))
    repo.check(body)


def check_single(repo, env):
    value = b"\0binary\xff"
    oid = repo.loose(b"blob", value)
    child = repo.loose(b"tree", b"100755 run\0" + oid)
    tree = b"40000 a\0" + child + b"100644 b\0" + bytes(20)
    cid = repo.select(tree)
    path = "a/run"
    git = ["git", "--git-dir", repo.path]
    expected = subprocess.check_output([*git, "show", "HEAD:" + path], env=env, timeout=15)
    assert expected == value
    repo.check(failure=MISSING)
    repo.file(expected, name=path)
    repo.file(expected, pin=cid.hex(), name=path)
    repo.file(failure=MISSING, name="b")
    for pin in (None, cid.hex()):
        repo.file(failure=b"valid path to a regular or executable file", pin=pin)
    repo.file(failure=b"path does not exist", name="a/missing")
    for op in ("shallow-file", "check-file", "check-file-pin"):
        assert not repo.run(op, "HEAD", repo.path, path, failure=b"Check the operation")
    repo.file(failure=BAD_PIN, pin="HEAD")
    repo.select(b"100644 a\0" + child)
    repo.file(failure=BAD)
    repo.select(b"40000 a\0" + oid)
    repo.file(failure=BAD, name=path)
    repo.select(b"40000 a\0" + bytes(20))
    repo.file(failure=MISSING, name=path)
    repo.select(b"40000 a\0" + child + b"bad")
    repo.file(failure=BAD, name=path)

    def listing(**kwargs):
        return repo.run("entries", "HEAD", repo.path, "dir=a", **kwargs)

    assert not listing(failure=BAD)
    missing = b"\x11" * 20
    repo.select(b"40000 a\0" + missing)
    assert not listing(failure=MISSING)

    def entry(name, **kwargs):
        return repo.run("entry", "HEAD", repo.path, "path=" + name, **kwargs)

    assert entry("a") == b"040000 " + missing.hex().encode() + b"\n"
    assert not entry(path, failure=MISSING)
    repo.select(b"40000 a\0" + child + b"40000 other\0" + missing)
    line = b"100755 " + oid.hex().encode() + b"\trun\0"
    with as_link(repo.loose_path(oid)):
        assert listing() == line
    with as_link(repo.path):
        assert not listing(failure=IO)

    # The child's one entry counts toward the 100,000-entry limit.
    prefix = b"40000 a\0" + child
    rows = b"".join(b"100644 b%05d\0" % n + oid for n in range(99_998))
    repo.select(prefix + rows)
    assert entry(path) == b"100755 " + oid.hex().encode() + b"\n"
    assert listing() == line
    repo.file(value, name=path)
    repo.select(prefix + rows + b"100644 c\0" + oid)
    assert not listing(failure=BAD)
    assert not entry(path, failure=BAD)
    repo.file(failure=BAD, name=path)
    assert repo.run("local", "HEAD", repo.path, path) == value


def check_export(repo, env):
    if sys.platform != "linux":
        return
    data = b"\0binary\xff"
    oid = repo.loose(b"blob", data)
    empty = repo.loose(b"tree", b"")
    child = repo.loose(b"tree", b"40000 empty\0" + empty + b"100755 run\0" + oid)
    missing = bytes([1]) * 20
    parent = repo.loose(b"tree", b"100644 file\0" + oid + b"40000 nested\0" + child)
    commit = repo.select(b"40000 a\0" + parent + b"100644 b\0" + missing)
    tag = repo.loose(b"tag", b"object %b\ntype commit\ntag v\n\nv\n" % commit.hex().encode())
    op = "indexed-export-dir"
    pin = op + "-pin"
    root = repo.path.parent
    dest = root / "chosen"
    repo.check(failure=MISSING)
    expected = subprocess.check_output(
        ["git", "--git-dir", repo.path, "show", "HEAD:a/nested/run"], env=env, timeout=15)
    assert not repo.run(op, "HEAD", repo.path, "dir=a", "out=chosen")
    assert (dest / "file").read_bytes() == expected
    assert not (dest / "file").stat().st_mode & 0o111
    assert (dest / "nested/run").read_bytes() == expected
    assert (dest / "nested/run").stat().st_mode & 0o111 == 0o111
    assert (dest / "nested/empty").is_dir()
    (dest / "file").write_bytes(b"retained")
    assert not repo.run(op, "HEAD", repo.path, "dir=a", "out=chosen", failure=b"export")
    assert (dest / "file").read_bytes() == b"retained"
    assert not repo.run(pin, tag.hex(), repo.path, "dir=a/nested", "out=peeled")
    assert (root / "peeled/run").read_bytes() == expected

    out = "out=no-output"
    for args, failure in (
        ((pin, "HEAD", repo.path, "dir=a", out), b"40 lowercase"),
        ((op, commit.hex(), repo.path, "dir=a", out), b"ref is missing"),
        ((op, "HEAD", repo.path, "dir=a"), b"Check"),
        ((op, "HEAD", repo.path, "dir=a", out, "extra"), b"Check"),
        (("check-" + op, "HEAD", repo.path, "dir=a", out), b"Check"),
        (("shallow-" + pin, commit.hex(), repo.path, "dir=a", out), b"Check"),
        ((op, "HEAD", repo.path, "dir=", out), b"dir=PATH"),
        ((op, "HEAD", repo.path, "a", out), b"dir=PATH"),
        ((op, "HEAD", repo.path, "dir=a", "out="), b"out=DEST"),
        ((op, "HEAD", repo.path, "dir=a", "bad=no-output"), b"out=DEST"),
        ((op, "HEAD", repo.path, "dir=absent", out), b"path does not exist"),
        ((op, "HEAD", repo.path, "dir=a/file", out), b"relative directory path"),
        ((op, "HEAD", repo.path, "dir=..", out), b"relative directory path"),
        ((op, "HEAD", repo.path, "dir=a\\b", out), b"relative directory path"),
    ):
        assert not repo.run(*args, failure=failure)
        assert not (root / "no-output").exists()

    def reject(failure):
        assert not repo.run(op, "HEAD", repo.path, "dir=a", out, failure=failure)
        assert not (root / "no-output").exists()

    with as_link(repo.loose_path(oid)):
        reject(IO)
    for suffix, failure in ((b"100644 z\0" + missing, MISSING),
                            (b"100644 z\0" + empty, BAD),
                            (b"40000 z\0" + oid, BAD),
                            (b"120000 z\0" + oid, UNSUPPORTED),
                            (b"160000 z\0" + missing, UNSUPPORTED)):
        sub = repo.loose(b"tree", b"100644 file\0" + oid + suffix)
        repo.select(b"40000 a\0" + sub)
        reject(failure)
    repo.select(b"40000 a\0" + missing)
    reject(MISSING)
    repo.select(b"40000 a\0" + parent)
    idx = repo.install(pack([(oid, record(3, data))])).with_suffix(".idx")
    assert not repo.run(op, "HEAD", repo.path, "dir=a", "out=packed")
    assert (root / "packed/file").read_bytes() == expected
    raw = idx.read_bytes()
    idx.write_bytes(signed(change(raw, 1052, bytes([raw[1052] ^ 1]))))
    reject(BAD)
    idx.write_bytes(raw)
    (repo.path / "HEAD").write_bytes(b"bad\n")
    reject(BAD)
    assert not repo.run(pin, commit.hex(), repo.path, "dir=a/nested/empty", "out=blank")
    assert list((root / "blank").iterdir()) == []


def check_history(repo, env):
    def commit(tree, *parents):
        body = b"tree %b\n" % tree.hex().encode()
        for parent in parents:
            body += b"parent %b\n" % parent.hex().encode()
        return repo.loose(b"commit", body + b"\n")

    missing = bytes([1]) * 20
    shared = b"100644 a\0" + missing
    root = repo.select(shared)
    tree_body = shared + b"100644 x\0" + missing
    tree = repo.loose(b"tree", tree_body)
    assert repo.run("object-pin", tree.hex(), repo.path) == (
        b"tree %d\n" % len(tree_body) + tree_body)
    tip = commit(tree, root, missing)
    head = repo.path / "HEAD"
    head.write_text(tip.hex() + "\n")
    assert repo.run("includes", "HEAD", repo.path, root.hex()) == b"included\n"
    assert not repo.run("includes", "HEAD", repo.path, missing.hex(), failure=MISSING)
    assert repo.run("added", "HEAD", repo.path, "dir=") == b"x\0"
    (repo.path / "shallow").write_text(tip.hex() + "\n")
    assert repo.run("includes", "HEAD", repo.path, root.hex()) == b"included\n"
    assert repo.run("added", "HEAD", repo.path, "dir=") == b"x\0"
    for op, arg in (("added", "dir="), ("includes", root.hex())):
        for command in ("check-" + op, "shallow-" + op):
            assert not repo.run(command, "HEAD", repo.path, arg, failure=b"Check")
        assert not repo.run(op, "HEAD", repo.path, arg, "extra", failure=b"Check")
        assert not repo.run(op + "-pin", "0" * 40, repo.path, arg, failure=b"40 lowercase")
        assert not repo.run(op, tip.hex(), repo.path, arg, failure=b"ref is missing")
    assert not repo.run("includes", "HEAD", repo.path, "0" * 40, failure=b"ancestor")
    assert not repo.run("added", "HEAD", repo.path, "x", failure=b"dir=")
    assert not repo.run("added", "HEAD", repo.path, "dir=..", failure=b"relative")
    head.write_bytes(b"bad\n")
    for op, arg in (("added", "dir="), ("includes", root.hex())):
        assert not repo.run(op, "HEAD", repo.path, arg, failure=BAD)
    assert repo.run("added-pin", tip.hex(), repo.path, "dir=") == b"x\0"
    assert repo.run("includes-pin", tip.hex(), repo.path, root.hex()) == b"included\n"

    absent = missing.hex().encode()
    legacy = b"object " + absent + b"\ntype blob\ntag old\n\n\xffbody\x00"
    old = repo.loose(b"tag", legacy)
    assert repo.run("local-tag-pin", old.hex(), repo.path) == legacy
    assert not repo.run("local-tag-pin", absent, repo.path, failure=MISSING)
    malformed_tag = repo.loose(b"tag", b"object " + absent + b"\n")
    assert not repo.run("local-tag-pin", malformed_tag.hex(), repo.path, failure=BAD)
    header = b"tree " + absent + b"\nparent " + absent + b"\n"
    author = b"A\xff <a@example.org> 1 +0530"
    committer = b"B <b@example.org> 2 -0400  "
    message = b"\xffraw\n\nmessage\x00"
    body = (header + b"author " + author + b"\ncommitter " + committer +
            b"\ngpgsig first\n second\n\n" + message)
    oid = repo.loose(b"commit", body).hex()
    assert repo.run("object-pin", oid, repo.path) == (
        b"commit %d\n" % len(body) + body)
    assert not repo.run("local-info", "HEAD", repo.path, failure=BAD)
    assert repo.run("local-info-pin", oid, repo.path) == b"\n".join([
        b" ".join([oid.encode(), absent, absent]), author, committer, message])
    assert not repo.run("local-times-pin", oid, repo.path, failure=BAD)
    valid = body.replace(committer, committer.rstrip())
    good = repo.loose(b"commit", valid).hex()
    assert repo.run("local-times-pin", good, repo.path) == b"1 330\n2 -240\n"
    bad = repo.loose(b"commit", valid.replace(b"1 +0530", b"1 +0560")).hex()
    assert not repo.run("local-times-pin", bad, repo.path, failure=BAD)
    assert not repo.run("local-info-pin", missing.hex(), repo.path, failure=MISSING)
    assert not repo.run("local-info-pin", tip.hex(), repo.path, failure=BAD)
    no_tree = commit(missing, root)
    assert repo.run("includes-pin", no_tree.hex(), repo.path, root.hex()) == b"included\n"
    def page(start, count, **kwargs):
        return repo.run("first-parent-pin", start.hex(), repo.path, count, **kwargs)

    def child(parent):
        return repo.loose(b"commit", b"tree " + absent + b"\nparent " +
                          parent.hex().encode() + b"\nauthor A\ncommitter C\n\n")

    orphan = child(missing)
    assert page(orphan, "1") == orphan.hex().encode() + b"\n"
    assert not page(orphan, "2", failure=MISSING)
    assert not page(tip, "1", failure=BAD)
    tag = repo.loose(b"tag", b"object " + oid.encode() + b"\ntype commit\n")
    malformed = child(tag)
    assert page(malformed, "1") == malformed.hex().encode() + b"\n"
    assert not page(malformed, "2", failure=UNSUPPORTED)
    assert not page(tag, "1", failure=UNSUPPORTED)
    head.write_text(malformed.hex() + "\n")
    assert repo.run("first-parent", "HEAD", repo.path, "1") == malformed.hex().encode() + b"\n"
    assert not repo.run("first-parent", "HEAD", repo.path, "2", failure=UNSUPPORTED)
    assert not repo.run("ancestor", "HEAD", repo.path, "suffix=^", failure=UNSUPPORTED)
    head.write_bytes(b"bad\n")
    invalid = repo.loose(b"commit", b"tree bad\n\n")
    def diff(a, b, **kwargs):
        return repo.run("diff-pins", a.hex(), b.hex(), repo.path, **kwargs)

    assert diff(root, tip) == b"\x00100644 " + absent + b"\x00x\x00"
    assert diff(no_tree, commit(missing)) == b""
    with as_link(repo.path):
        assert not diff(root, tip, failure=IO)
    for bad, reason in ((missing, MISSING), (no_tree, MISSING), (invalid, BAD),
                        (commit(tip), BAD)):
        assert not diff(root, bad, failure=reason)
        assert not diff(bad, root, failure=reason)
    for op in ("check-diff-pins", "shallow-diff-pins"):
        assert not repo.run(op, root.hex(), tip.hex(), repo.path, failure=b"Check")
    assert not repo.run("diff-pins", root.hex(), tip.hex(), repo.path, "extra",
                        failure=b"Check")
    for a, b in ((root, bytes(20)), (bytes(20), tip)):
        assert not diff(a, b, failure=b"40 lowercase")

    def bases(x, y, **kwargs):
        return repo.run("merge-bases", x.hex(), y.hex(), repo.path, **kwargs)

    assert bases(root, no_tree) == root.hex().encode() + b"\n"
    assert bases(tip, tip) == tip.hex().encode() + b"\n"

    def commits(x, y, **kwargs):
        return repo.run("commit-range", x.hex(), y.hex(), repo.path, **kwargs)

    assert commits(root, no_tree) == no_tree.hex().encode() + b"\n"
    assert commits(tip, tip) == b""
    zero_tree = commit(bytes(20))
    assert not commits(zero_tree, zero_tree, failure=BAD)
    assert not bases(zero_tree, zero_tree, failure=BAD)
    short = repo.loose(b"commit", b"tree " + absent + b"\nparent bad\n\n")
    for bad, reason in ((missing, MISSING), (invalid, BAD), (tip, MISSING),
                        (short, BAD), (commit(tree, invalid), BAD),
                        (commit(tree, tree), BAD), (commit(tree, bytes(20)), BAD)):
        assert not commits(root, bad, failure=reason)
        assert not commits(bad, root, failure=reason)
        assert not bases(root, bad, failure=reason)
        assert not bases(bad, root, failure=reason)
        assert not repo.run("ahead-behind", bad.hex(), root.hex(), repo.path,
                            failure=reason)
    with as_link(repo.path):
        assert not bases(root, no_tree, failure=IO)
        assert not commits(root, no_tree, failure=IO)
    for oid, failure in ((no_tree, MISSING), (commit(tree, no_tree), MISSING),
                         (commit(tree, missing, root), MISSING), (invalid, BAD),
                         (commit(tree, tree), BAD)):
        assert not repo.run("added-pin", oid.hex(), repo.path, "dir=", failure=failure)
    assert not repo.run("includes-pin", commit(tree, invalid).hex(), repo.path,
                        invalid.hex(), failure=BAD)
    for oid in (invalid, commit(tree, tree)):
        assert not repo.run("includes-pin", oid.hex(), repo.path, root.hex(), failure=BAD)

    with as_link(repo.loose_path(root)):
        assert not diff(root, tip, failure=IO)
        assert not diff(tip, root, failure=IO)
        assert not repo.run("includes-pin", tip.hex(), repo.path, root.hex(), failure=IO)
        assert not repo.run("added-pin", tip.hex(), repo.path, "dir=", failure=IO)

    # Force a CRC error on the packed parent even though it is also loose.
    body = zlib.decompress(repo.loose_path(root).read_bytes()).split(b"\0", 1)[1]
    path = repo.install(pack([(root, record(1, body))]))
    assert commits(root, no_tree) == no_tree.hex().encode() + b"\n"
    assert repo.run("includes-pin", tip.hex(), repo.path, root.hex()) == b"included\n"
    assert repo.run("added-pin", tip.hex(), repo.path, "dir=") == b"x\0"
    idx = path.with_suffix(".idx")
    data = idx.read_bytes()
    idx.write_bytes(signed(change(data, 1052, bytes([data[1052] ^ 1]))))
    assert not diff(root, tip, failure=BAD)
    assert not diff(tip, root, failure=BAD)
    assert not bases(root, no_tree, failure=BAD)
    assert not commits(root, no_tree, failure=BAD)
    assert not repo.run("includes-pin", tip.hex(), repo.path, root.hex(), failure=BAD)
    assert not repo.run("added-pin", tip.hex(), repo.path, "dir=", failure=BAD)


def check_paths(repo, env):
    data = b"abc"
    oid = repo.loose(b"blob", data)
    cid = repo.select(b"100644 a\0" + oid)
    loose = repo.loose_path(oid)
    pack_dir = repo.packs
    paths = [repo.path, repo.path / "objects", pack_dir, loose.parent, loose]
    for path in paths:
        link_check(repo, cid, path, data)

    repo.install(pack([]))
    for n in range(31):
        extra = bytes([n])
        path = repo.install(pack([(blob(extra), record(3, extra))]))
    repo.check(data)
    link_check(repo, cid, path, data)
    link_check(repo, cid, path.with_suffix(".idx"), data)
    repo.install(pack([(oid, record(3, data))]))
    repo.check(failure=BAD)


@contextmanager
def as_link(path):
    real = path.with_name(path.name + ".saved")
    path.rename(real)
    path.symlink_to(real)
    try:
        yield
    finally:
        path.unlink()
        real.rename(path)


def link_check(repo, cid, path, expected):
    with as_link(path):
        repo.check(failure=IO)
        repo.check(failure=IO, pin=cid.hex())
        repo.file(failure=IO, pin=cid.hex())
        repo.file(failure=IO)
    repo.check(expected)


def exercise_indexed(directory, run, env):
    for case in (check_index, check_index_pack, check_empty_delta, check_distances, check_deltas, check_depth,
                 check_tree, check_single, check_export, check_history, check_paths):
        case(Repository(directory / case.__name__, run), env)
        print("Verified indexed reads", case.__name__)

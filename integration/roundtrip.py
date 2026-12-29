"""Exercise the example against Git's stateless servers without a network."""

import hashlib
import io
import os
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile
import zlib

from indexed import as_link, exercise_indexed, verify_selection


if not __debug__:
    raise RuntimeError("Run with assertions enabled")


def packed_blobs(request):
    pos = int(request[:4], 16)
    assert request[pos:pos + 12] == b"0000PACK\0\0\0\2"
    count = int.from_bytes(request[pos + 12:pos + 16], "big")
    pos += 16
    blobs = []
    for _ in range(count):
        byte = request[pos]
        pos += 1
        kind = (byte >> 4) & 7
        assert kind in (1, 2, 3, 4)
        size, shift = byte & 15, 4
        while byte & 128:
            byte = request[pos]
            pos += 1
            size |= (byte & 127) << shift
            shift += 7
        decoder = zlib.decompressobj()
        raw = decoder.decompress(request[pos:])
        assert decoder.eof and len(raw) == size
        end = len(request) - len(decoder.unused_data)
        encoded = end - pos
        assert encoded <= 6 + size + 5 * max(1, (size + 65534) // 65535)
        if kind == 3:
            blobs.append((raw, encoded))
        pos = end
    assert pos + 20 == len(request)
    return blobs


def archive_pack(directory, git, run, env):
    work = directory / "tar"
    work.mkdir()
    objects = work / "objects.pack"

    def archive(pin, **kwargs):
        return run("offline-tar", pin, cwd=work, **kwargs)

    for bad in ("a" * 39, "a" * 41, "A" * 40, "g" * 40, "0" * 40):
        assert not archive(bad, failure=b"40 lowercase")
    valid = "a" * 40
    for args in (("offline-tar",), ("offline-tar", valid, "extra"),
                 ("check-offline-tar", valid), ("shallow-offline-tar", valid)):
        assert not run(*args, cwd=work, failure=b"Check the operation")
    assert not archive(valid, failure=b"Cannot read objects.pack")
    command = "offline-pack"
    for args in ((command,), (command, valid, "extra"),
                 ("check-" + command, valid), ("shallow-" + command, valid)):
        assert not run(*args, cwd=work, failure=b"Check the operation")
    for bad in ("HEAD", "A" * 40, "0" * 40):
        assert not run(command, bad, cwd=work, failure=b"40 lowercase")
    assert not run(command, valid, cwd=work, failure=b"Cannot read objects.pack")

    ids = []

    def save(*args, data=b""):
        oid = git(*args, data=data).strip()
        ids.append(oid)
        return oid

    def file(name, body, mode=b"100644"):
        oid = save("hash-object", "-w", "--stdin", data=body)
        return mode + b" blob " + oid + b"\t" + name + b"\0"

    def tree(*rows):
        return save("mktree", "-z", data=b"".join(rows))

    def subdir(name, oid):
        return b"040000 tree " + oid + b"\t" + name + b"\0"

    child = tree(file(b"x\n\xff", b"\0" * 1024 + b"end", b"100755"),
                 file(b"y", b"$Format:%H$"))
    root = tree(subdir(b"empty", tree()), subdir(b"n" * 100, child),
                file(b".gitattributes", b"ignored export-ignore\ny export-subst\n"),
                file(b"ignored", b"tracked"), file(b"zero", b""))
    parent = git("commit-tree", root, data=b"absent\n").strip()
    tip = save("commit-tree", root, "-p", parent, data=b"archive\n")
    tag = save("mktag", data=b"object " + tip + b"\ntype commit\ntag saved\n"
               b"tagger A <a@b> 1700000000 +0000\n\narchive\n")
    other = save("commit-tree", tree(file(b"other", b"separate")), data=b"other\n")
    linked = save("commit-tree", tree(file(b"link", b"path", b"120000")))
    pack = git("pack-objects", "--stdout", data=b"\n".join(ids) + b"\n")
    objects.write_bytes(pack)
    for pin in (tip, other):
        raw = archive(pin)
        assert raw == archive(pin)
        rows = git("ls-tree", "-rtz", pin).split(b"\0")[:-1]
        rows.sort(key=lambda row: not row.startswith(b"040000 "))
        length = 1024
        with tarfile.open(fileobj=io.BytesIO(raw), mode="r:", encoding="utf-8",
                          errors="surrogateescape") as stream:
            members = stream.getmembers()
            assert len(members) == len(rows)
            for member, row in zip(members, rows):
                meta, name = row.split(b"\t", 1)
                mode, kind, oid = meta.split()
                assert member.name.encode("utf-8", "surrogateescape") == name
                assert member.uid == member.gid == member.mtime == 0
                assert member.uname == member.gname == ""
                assert member.mode == (0o644 if mode == b"100644" else 0o755)
                if kind == b"tree":
                    assert member.isdir() and member.size == 0
                else:
                    assert member.isfile()
                    assert stream.extractfile(member).read() == git("cat-file", "blob", oid)
                length += 512 + ((member.size + 511) // 512) * 512
        assert len(raw) == length and raw[-1024:] == bytes(1024)
    assert not archive(tag, failure=b"Supply the commit ID")
    assert not archive(parent, failure=b"object is missing")
    assert not archive(linked, failure=b"Unsupported")
    objects.write_bytes(pack[:-1])
    assert not archive(tip, failure=b"malformed")
    print("Verified snapshot archives against Git and tarfile")
    assert not run(command, tip, cwd=work, failure=b"malformed")

    # Include the parent and a submodule target in the source pack.
    module = b"160000 commit " + other + b"\tmodule\0"
    repeated = tree(subdir(b"a", child), subdir(b"b", child), module)
    shared = save("commit-tree", repeated, "-p", parent, data=b"shared\n")
    ids.append(parent)
    source = git("pack-objects", "--stdout", data=b"\n".join(ids) + b"\n")
    objects.write_bytes(source)
    assert not run(command, tag, cwd=work, failure=b"Supply the commit ID")
    assert not run(command, valid, cwd=work, failure=b"object is missing")
    for pin in (tip, linked, shared, other):
        expected = {pin, git("rev-parse", pin + b"^{tree}").strip()}
        for row in git("ls-tree", "-rtz", pin).split(b"\0")[:-1]:
            mode, _, oid = row.split(b"\t", 1)[0].split()
            if mode != b"160000":
                expected.add(oid)
        data = run(command, pin, cwd=work)
        assert objects.read_bytes() == source
        verify_snapshot_pack(data, expected, env)
        with tempfile.TemporaryDirectory() as tmp:
            (Path(tmp) / "objects.pack").write_bytes(data)
            verify_snapshot_pack(run(command, pin, cwd=tmp), expected, env)
    missing = git("rev-parse", child + b":y").strip()
    partial = b"\n".join(oid for oid in ids if oid != missing) + b"\n"
    objects.write_bytes(git("pack-objects", "--stdout", data=partial))
    assert not run(command, tip, cwd=work, failure=b"object is missing")
    print("Verified snapshot packs without history against Git")


def verify_snapshot_pack(data, expected, env):
    with tempfile.TemporaryDirectory() as tmp:
        def clean(*args, body=b""):
            return subprocess.check_output(["git", *args], cwd=tmp, input=body,
                                           env=env, timeout=15)

        clean("init", "-q", "--bare", "--object-format=sha1", "--initial-branch=main")
        clean("index-pack", "--stdin", body=data)
        inventory = clean("cat-file", "--batch-all-objects", "--batch-check=%(objectname)")
        assert sorted(inventory.splitlines()) == sorted(expected)
        index, = (Path(tmp) / "objects" / "pack").glob("*.idx")
        rows = clean("verify-pack", "-v", index).splitlines()[:len(expected)]
        assert all(len(row.split()) == 5 for row in rows)
        assert sorted(row.split()[0] for row in rows) == sorted(expected)


def export_pack(directory, git, run, objects, pin):
    # Include a tag and one commit with its tree, but omit the parent.
    tag = git("mktag", data=b"object " + pin + b"\ntype commit\ntag saved\n"
              b"tagger CI Bot <ci@example.org> 1700000000 +0000\n\nSaved\n").strip()
    ids = tag + b"\n" + pin + b"\n" + git("rev-parse", "HEAD^{tree}")
    ids += git("ls-tree", "-rt", "--format=%(objectname)", "HEAD")
    pack = git("pack-objects", "--stdout", data=ids)
    whole = "offline-export"
    selected = "offline-export-dir"
    out = "out=unwritten"
    objects.write_bytes(pack)
    assert run("offline", tag, "docs/VERSION") == git("show", "HEAD:docs/VERSION")
    for root, source, command in (
        ("whole", "HEAD", [whole, pin, "out=whole"]),
        ("selected", "HEAD:docs", [selected, pin, "dir=docs", "out=selected"]),
    ):
        assert not run(*command)
        dest = directory / root
        paths = git("ls-tree", "-rz", "--name-only", source).split(b"\0")[:-1]
        actual = [os.fsencode(f.relative_to(dest)) for f in dest.rglob("*") if f.is_file()]
        assert sorted(actual) == sorted(paths)
        version = dest / ("docs/VERSION" if root == "whole" else "VERSION")
        assert version.stat().st_mode & 0o111
        assert version.read_bytes() == git("show", "HEAD:docs/VERSION")
        version.write_bytes(b"keep this file")
        assert not run(*command, failure=b"partial directory")
        assert version.read_bytes() == b"keep this file"
    for op, params in ((whole, []), (selected, ["dir=docs"])):
        for args in ([op, pin, *params], [op, pin, *params, out, "extra"],
                     [op, pin, *params, "out="], [op, pin, *params, "unwritten"],
                     ["check-" + op, pin, *params, out], ["shallow-" + op, pin, *params, out]):
            assert not run(*args, failure=b"Check the operation")
        assert not run(op, tag, *params, out, failure=b"Supply the commit ID for export")
        assert not run(op, git("rev-parse", "HEAD^").strip(), *params, out,
                       failure=b"object is missing")
    for invalid in ("dir=", "docs"):
        assert not run(selected, pin, invalid, out, failure=b"Check the operation")
    assert not run(selected, pin, "dir=absent", out, failure=b"path does not exist")
    objects.write_bytes(pack[:-1])
    assert not run(whole, pin, out, failure=b"malformed")
    assert not (directory / "unwritten").exists()
    print("Verified offline export from a single commit pack")


def pick_commit(git, run, repo, env):
    op = "pick-commit"
    dot = repo / ".git"

    def leaf(name, content, mode=b"100644"):
        blob = git("hash-object", "-w", "--stdin", data=content).strip()
        return mode + b" blob " + blob + b"\t" + name + b"\0"

    def tree(*entries):
        return git("mktree", "-z", data=b"".join(entries)).strip()

    def commit(root, *parents, picked=False):
        args = [item for parent in parents for item in ("-p", parent)]
        if not picked:
            return git("commit-tree", root, *args, data=b"other commit\n").strip()
        return git("commit-tree", root, *args, data=b"picked\n\nbody\n",
                   dates={"GIT_AUTHOR_NAME": "Original Author",
                          "GIT_AUTHOR_EMAIL": "author@example.org",
                          "GIT_AUTHOR_DATE": "1600000000 -0330",
                          "GIT_COMMITTER_NAME": "Original Committer",
                          "GIT_COMMITTER_EMAIL": "original@example.org",
                          "GIT_COMMITTER_DATE": "1650000000 +0200"}).strip()

    def folder(name, root):
        return b"040000 tree " + root + b"\t" + name + b"\0"

    def malformed(value, message, root=None):
        root = root or changed
        raw = (b"tree " + root + b"\nparent " + base + b"\nauthor " + value +
               b"\ncommitter Bot <ci@example.org> 1 +0000\n\n" + message)
        return git("hash-object", "--literally", "-w", "--stdin", "-t", "commit",
                   data=raw).strip()

    common = leaf(b"script", b"hi\n")
    old = leaf(b"old", b"remove\n")
    base = commit(tree(common, old))
    extra = leaf(b"other", b"keep\n")
    onto = commit(tree(common, old, extra), base)
    raw = leaf(b"name-\xff", b"payload\0")
    child = tree(raw, leaf(b"link", b"../script", b"120000"))
    executable = leaf(b"script", b"hi\n", b"100755")
    changed = tree(executable, folder(b"a", child), folder(b"b", child))
    source = commit(changed, base, picked=True)
    git("update-ref", "refs/heads/source", source)
    git("update-ref", "refs/heads/main", onto)
    git("reset", "--hard", "-q", onto)
    git("tag", "-a", "-m", "release", "v", source)
    tag = git("rev-parse", "refs/tags/v").strip()
    edited = leaf(b"script", b"other\n")
    rivals = [commit(tree(edited, old), base),
              commit(tree(common, leaf(b"old", b"edited\n")), base),
              commit(tree(common, old, leaf(b"a", b"file")), base)]
    merge = commit(changed, source, onto)
    empty_dir = commit(tree(folder(b"empty", tree())), base)
    absent = b"1" * 40
    for args in ((op, source, onto), (op, source, onto, dot, "extra"),
                 ("check-" + op, source, onto, dot), ("shallow-" + op, source, onto, dot)):
        assert not run(*args, failure=b"Check the operation")
    for a, b in ((b"HEAD", onto), (source, b"0" * 40)):
        assert not run(op, a, b, dot, failure=b"40 lowercase")
    for a in (base, merge):
        assert not run(op, a, onto, dot, failure=b"must have one parent")
    for a, b in ((tag, onto), (source, tag)):
        assert not run(op, a, b, dot, failure=b"invalid")
    missing_tree = malformed(b"A <b> 1 +0000", b"missing", absent)
    for a, b in ((source, absent), (absent, onto), (missing_tree, onto)):
        assert not run(op, a, b, dot, failure=b"object is missing")
    for a, b in ((empty_dir, onto), (source, empty_dir), (commit(changed, empty_dir), onto)):
        assert not run(op, a, b, dot, failure=b"malformed")
    for rival in rivals:
        assert not run(op, source, rival, dot, status=2, stderr=b"The tree changes conflict.\n")
    for bad, reason in ((malformed(b"Bad <> 1 +0000", b"message"), b"source author"),
                        (malformed(b"A <b> 1 +0000", b""), b"message and size")):
        for dest in (onto, source):
            assert not run(op, bad, dest, dot, failure=reason)
        assert not run(op, bad, rivals[0], dot, status=2, diagnostic=b"conflict")

    def state():
        return (git("show-ref", "--head"), (dot / "index").read_bytes(),
                git("status", "--porcelain", "-z", dates={"GIT_OPTIONAL_LOCKS": "0"}),
                sorted(git("cat-file", "--batch-all-objects",
                           "--batch-check=%(objectname)").splitlines()))

    def propose():
        before = state()
        assert not run(op, source, source, dot, status=3, diagnostic=b"unchanged")
        result = run(op, source, onto, dot, stderr=b"")
        assert result.startswith(b"PACK")
        assert before == state()
        return result

    loose = propose()
    git("repack", "-ad")
    packed = propose()
    objects = state()[-1]
    git("cherry-pick", source)
    picked = git("rev-parse", "HEAD").strip()
    root = git("rev-parse", "HEAD^{tree}").strip()
    assert picked not in objects
    assert root == tree(executable, extra, folder(b"a", child), folder(b"b", child))
    for pack in (loose, packed):
        verify_snapshot_pack(pack, [picked, root, child], env)
    assert not run(op, source, picked, dot, status=3, diagnostic=b"unchanged")
    print("Verified independent changes against git cherry-pick before and after repacking")


def exercise(directory, program):
    env = {
        "PATH": os.environ["PATH"],
        "HOME": str(directory),
        "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_AUTHOR_NAME": "CI Bot",
        "GIT_AUTHOR_EMAIL": "ci@example.org",
        "GIT_AUTHOR_DATE": "1700000000 +0000",
        "GIT_COMMITTER_NAME": "CI Bot",
        "GIT_COMMITTER_EMAIL": "ci@example.org",
        "GIT_COMMITTER_DATE": "1700000000 +0000",
    }

    def git(*args, data=b"", dates=None):
        return subprocess.check_output(
            ["git", *args], cwd=repo, input=data, env={**env, **(dates or {})},
            timeout=15
        )

    def run(*args, failure=None, cwd=directory, status=0, diagnostic=None,
            stderr=None, timeout=15):
        result = subprocess.run(
            [program, *args, "--ponymaxthreads=1"], cwd=cwd, env=env,
            capture_output=True, timeout=timeout
        )
        if failure is None:
            assert result.returncode == status, (args, result.stderr)
        else:
            assert result.returncode == 1 and failure in result.stderr, (
                args, result.returncode, result.stderr)
        if diagnostic is not None:
            assert diagnostic in result.stderr, result
        if stderr is not None:
            assert stderr == result.stderr, (args, result.stderr)
        return result.stdout

    def advertise(service, filename):
        (directory / filename).write_bytes(
            git(service, "--stateless-rpc", "--advertise-refs", ".")
        )

    def fetch(ref, shallow=False):
        prefix = "shallow-" if shallow else ""
        advertise("upload-pack", "upload.refs")
        want = run(prefix + "want", ref)
        pack = git("upload-pack", "--stateless-rpc", ".", data=want)
        (directory / "response").write_bytes(pack)
        assert run(prefix + "commit", ref) == git("rev-parse", ref + "^{commit}")

    def push(*args, race=False):
        advertise("receive-pack", "receive.refs")
        request = run(*args)
        if args[0] in ("delete", "delete-if", "delete-branch-if"):
            assert request.endswith(b"0000")
            assert request[4:44] == git("rev-parse", args[1]).strip()
        elif args[0] == "tag":
            assert request[-32:-20] == b"PACK\0\0\0\2\0\0\0\0"
        if race and args[0] == "create":
            winner = git("rev-parse", "HEAD")
            git("update-ref", args[1], winner.strip())
        elif race:
            git("read-tree", args[1])
            extra = git("hash-object", "-w", "--stdin", data=b"concurrent")
            git("update-index", "--add", "--cacheinfo", "100644", extra.strip(), "docs/other")
            tree = git("write-tree")
            tip = git("commit-tree", tree.strip(), "-p", args[1],
                      data=b"Competing writer\n")
            git("update-ref", args[1], tip.strip())
            winner = git("rev-parse", args[1])
        status = git("receive-pack", "--stateless-rpc", ".", data=request)
        (directory / "status").write_bytes(status)
        run("check-" + args[0], *args[1:], failure=b"rejected" if race else None)
        (directory / "status").unlink()
        if race:
            assert git("rev-parse", args[1]) == winner
            assert b"ng " + args[1].encode() + b" " in status
        else:
            assert b"unpack ok" in status
        print("Verified", *args, "(race)" if race else "")
        return request

    repo = directory / "pick"
    repo.mkdir()
    git("init", "-q", "--object-format=sha1", "--initial-branch=main")
    pick_commit(git, run, repo, env)

    repo = directory / "tar.git"
    repo.mkdir()
    git("init", "-q", "--bare", "--object-format=sha1", "--initial-branch=main")
    archive_pack(directory, git, run, env)

    repo = directory / "tags.git"
    repo.mkdir()
    git("init", "-q", "--bare", "--object-format=sha1", "--initial-branch=main")
    make_tag(directory, git, run)

    repo = directory / "loose.git"
    repo.mkdir()
    git("init", "-q", "--bare", "--object-format=sha1", "--initial-branch=main")
    loose_file(directory, git, run)

    repo = directory / "commits.git"
    repo.mkdir()
    git("init", "-q", "--bare", "--object-format=sha1", "--initial-branch=main")
    commit_tree(directory, git, run)
    commit_messages(git, run, repo)
    line_changes(directory, run, env)
    merge_lines(directory, run, env)
    repo = directory / "repo"
    repo.mkdir()
    git("init", "-q", "--initial-branch=main", "--object-format=sha1")

    def local(name, root, path, **kwargs):
        return run("local", name, root, path, **kwargs)

    dot = repo / ".git"
    exercise_indexed(directory, run, env)

    def local_id(name="HEAD", root=dot, **kwargs):
        return run("local-id", name, root, **kwargs)

    assert local_id(failure=b"ref is missing") == b""
    local("HEAD", dot, "VERSION", failure=b"Check")
    head = dot / "HEAD"
    symbolic = head.read_bytes()
    assert run("local-head", dot) == git("symbolic-ref", "--no-recurse", "HEAD")
    for command in ("check-local-head", "shallow-local-head"):
        assert not run(command, dot, failure=b"Check")
    assert not run("local-head", dot, "extra", failure=b"Check")
    with as_link(head):
        assert not run("local-head", dot, failure=b"Cannot read")
    alias = "refs/heads/alias"
    git("symbolic-ref", alias, "refs/heads/main")
    git("symbolic-ref", "HEAD", alias)
    assert run("local-head", dot) == git("symbolic-ref", "--no-recurse", "HEAD")
    assert run("local-head", dot) != git("symbolic-ref", "HEAD")
    (dot / alias).write_bytes(b"ref: refs/heads/alias\n")
    assert run("local-head", dot) == b"refs/heads/alias\n"
    (dot / alias).unlink()
    head.unlink()
    assert not run("local-head", dot, failure=b"malformed")
    assert local_id(failure=b"malformed") == b""
    local("HEAD", dot, "VERSION", failure=b"malformed")
    head.write_bytes(symbolic)

    for name in ("docs", "copy"):
        folder = repo / name
        folder.mkdir()
        (folder / "VERSION").write_bytes(b"0\n")
        (folder / "VERSION").chmod(0o755)
        (folder / "old").write_bytes(b"remove")
        (folder / "assets").mkdir()
        (folder / "assets/empty").write_bytes(b"")
    (repo / "docs.md").write_bytes(b"keep")
    (repo / "link").symlink_to("docs")
    git("add", ".")
    git("commit", "-qm", "Base")

    git("remote", "add", "-m", "main", "mirror", ".")
    alias_ref = "refs/remotes/mirror/HEAD"
    assert git("symbolic-ref", alias_ref) == b"refs/remotes/mirror/main\n"
    assert local("HEAD", dot, "docs/VERSION") == b"0\n"
    local(alias_ref, dot, "docs/VERSION", failure=b"Check")
    assert local_id(alias_ref, failure=b"ref is missing") == b""
    git("symbolic-ref", "--delete", alias_ref)
    git("remote", "remove", "mirror")
    topic = "refs/heads/topic./child"
    git("update-ref", topic, "HEAD")
    assert local_id() == git("rev-parse", "HEAD")
    assert local_id(topic) == git("rev-parse", topic)
    assert run("local-head", dot) == git("symbolic-ref", "--no-recurse", "HEAD")
    head.write_bytes(git("rev-parse", topic))
    assert run("local-head", dot) == git("rev-parse", "HEAD")
    head.write_bytes(symbolic)
    print("Verified immediate HEAD names and detached IDs against Git")
    for invalid in ("check-local-id", "shallow-local-id"):
        assert run(invalid, "HEAD", dot, failure=b"Check") == b""
    assert run("local-id", "HEAD", dot, "extra", failure=b"Check") == b""
    run("limited", "HEAD", dot, "docs/VERSION", failure=b"Cannot read")
    assert local(topic, dot, "docs/VERSION") == b"0\n"
    assert local("HEAD", dot, "docs/VERSION") == b"0\n"
    commit = git("rev-parse", "HEAD")
    assert run("indexed", "HEAD", dot, "docs/VERSION") == b"0\n"
    assert run("indexed-pin", commit.strip(), dot, "copy/old") == b"remove"
    for op, selector in (("indexed", "HEAD"), ("indexed-pin", commit.strip()),
                         ("file", "HEAD"), ("file-pin", commit.strip())):
        assert run(op, selector, dot, "copy/old", "extra", failure=b"Check") == b""
        assert run(op, selector, dot, "absent", failure=b"path does not exist") == b""
    for op in ("check-indexed", "shallow-indexed", "check-indexed-pin"):
        assert run(op, "HEAD", dot, "copy/old", failure=b"Check") == b""
    packed = dot / "packed-refs"
    packed.write_bytes(b"")
    assert local("HEAD", dot, "docs/VERSION") == b"0\n"
    records = b"".join(
        commit.strip() + b" refs/tags/t%05d\n" % i for i in range(99_998)
    )
    # Two loose branches and one loose override of a packed tag.
    packed.write_bytes(records)
    override = dot / "refs/tags/t00000"
    override.write_bytes(commit)
    assert local("refs/tags/t99997", dot, "docs/VERSION") == b"0\n"
    assert local_id("refs/tags/t99997") == commit
    packed.write_bytes(records + commit.strip() + b" refs/tags/t99998\n")
    assert local_id(failure=b"malformed") == b""
    local("HEAD", dot, "docs/VERSION", failure=b"malformed")
    override.unlink()
    record = commit.strip() + b" refs/tags/one\n"
    peel = b"^" + commit
    packed.write_bytes(record + peel)
    assert local_id("refs/tags/one") == commit
    assert local("refs/tags/one", dot, "copy/old") == b"remove"
    header = b"# pack-refs with: peeled \n"
    for invalid in (
        b"bad ref\n",
        (b"0" * 40) + b" refs/heads/main\n",
        (b"g" * 40) + b" refs/heads/main\n",
        record + b"^" + (b"0" * 40) + b"\n",
        record + b"^" + (b"g" * 40) + b"\n",
        peel,
        header + peel,
        record + peel + peel,
        record + header,
        record + b"# comment\n" + peel,
        header + header,
        b"# pack-refs with:\n",
    ):
        packed.write_bytes(invalid)
        assert local_id(failure=b"malformed") == b""
        assert local("HEAD", dot, "copy/old", failure=b"malformed") == b""

    loose = sum(p.stat().st_size for p in (dot / "refs").rglob("*") if p.is_file())
    room = (8 * 1024 * 1024) - head.stat().st_size - loose
    exact = header[:-1].ljust(room - 1) + b"\n"
    assert len(exact) == room
    packed.write_bytes(exact)
    assert local_id() == commit
    assert local("HEAD", dot, "copy/old") == b"remove"
    packed.write_bytes(exact[:-1] + b" \n")
    assert local_id(failure=b"malformed") == b""
    assert local("HEAD", dot, "copy/old", failure=b"malformed") == b""
    packed.unlink()
    detached = git("commit-tree", "HEAD^{tree}", "-m", "Detached")
    assert detached != commit
    head.write_bytes(detached)
    assert local_id() == git("rev-parse", "HEAD") == detached
    assert local("HEAD", dot, "copy/old") == b"remove"
    head.write_bytes(symbolic)
    ref_file = dot / "refs/heads/bad"
    target = "refs/heads/main"
    chain = []
    for i in range(17):
        if i == 16:
            assert local_id(target) == commit
            assert local(target, dot, "copy/old") == b"remove"
        link = f"refs/heads/link-{i}"
        (dot / link).write_bytes(b"ref: " + target.encode() + b"\n")
        chain.append(dot / link)
        target = link
    assert local_id(failure=b"malformed") == b""
    local("HEAD", dot, "copy/old", failure=b"malformed")
    for entry in chain:
        entry.unlink()
    for invalid in (b"ref: refs/heads/bad\n", (b"0" * 40) + b"\n", b"1234\n"):
        ref_file.write_bytes(invalid)
        assert local_id(failure=b"malformed") == b""
        local("HEAD", dot, "copy/old", failure=b"malformed")
    ref_file.unlink()
    ref_file.symlink_to(head)
    assert local_id(failure=b"Cannot read") == b""
    local("HEAD", dot, "copy/old", failure=b"Cannot read")
    ref_file.unlink()
    oid = git("rev-parse", "HEAD:docs/VERSION").strip().decode()
    blob = dot / "objects" / oid[:2] / oid[2:]
    alias = blob.with_name("0" * 38)
    alias.write_bytes(blob.read_bytes())
    assert local_id() == commit
    local("HEAD", dot, "copy/old", failure=b"malformed")
    alias.unlink()

    metadata = directory / "metadata.git"
    git("clone", "--bare", "-q", ".", str(metadata))

    def bare(*args):
        return git("--git-dir", str(metadata), *args)

    label = "refs/tags/release"
    bare("tag", "-a", "release", "-m", "release")
    bare("tag", "-a", "second", "-m", "second")
    bare("pack-refs", "--all", "--prune")
    second = "refs/tags/second"
    assert (metadata / "packed-refs").read_bytes().count(b"\n^") == 2
    assert local_id(second, metadata) == bare("rev-parse", second)
    assert local(second, metadata, "copy/old") == b"remove"
    tag = bare("rev-parse", label)
    assert tag != bare("rev-parse", label + "^{}")
    bare("update-ref", label, oid)
    assert bare("rev-parse", label) != tag
    assert local_id(label, metadata) == bare("rev-parse", label)
    (metadata / label).unlink()
    assert local_id(label, metadata) == tag
    bare("symbolic-ref", "refs/alias", label)
    assert local_id("refs/alias", metadata) == bare("rev-parse", "refs/alias")
    (metadata / "objects").rename(directory / "objects")
    assert local_id("HEAD", metadata) == commit
    assert local_id("refs/alias", metadata) == tag
    local("HEAD", metadata, "docs/VERSION", failure=b"Cannot read")
    print("Verified local IDs without objects")

    git("clone", "--bare", "-q", ".", str(directory / "server"))
    repo = directory / "server"
    main = "refs/heads/main"
    base = git("rev-parse", "HEAD")
    fetch(main)
    assert run("read", main, "docs/VERSION") == b"0\n"
    run("read", main, "link/VERSION", failure=b"Check")
    value = bytes(range(256)) * 260
    (directory / "value").write_bytes(value)
    request = push("edit", main, "docs/VERSION", "docs/old")
    [(content, size)] = packed_blobs(request)
    assert content == value and size < len(value)
    assert git("rev-parse", "HEAD^") == base
    assert git("show", "HEAD:docs/VERSION") == value
    assert git("show", "HEAD:copy/VERSION") == b"0\n"
    assert git("show", "HEAD:copy/old") == b"remove"
    assert git("show", "HEAD:docs.md") == b"keep"
    assert not git("ls-tree", "HEAD", "docs/old")
    assert git("ls-tree", "HEAD", "docs/VERSION").startswith(b"100755 ")
    assert git("ls-tree", "HEAD", "link").startswith(b"120000 ")
    assert git("commit-tree", "HEAD^{tree}", "-p", base.strip(),
               data=b"Update release files\n") == git("rev-parse", "HEAD")
    fetch(main)
    shallow = run("shallow-want", main)
    result = git("upload-pack", "--stateless-rpc", ".", data=shallow)
    assert b"shallow " in result
    (directory / "response").write_bytes(result)
    assert run("shallow-read", main, "docs/VERSION") == value
    fetch(main)
    assert run("read", main, "docs/VERSION") == value
    for kind, tag in (("tag", "tag"), ("annotate", "annotate"),
                      ("shallow-annotate", "releases/v2")):
        if kind == "shallow-annotate":
            fetch(main, shallow=True)
        ref = "refs/tags/" + tag
        push(kind, main, ref)
        fetch(ref)
        assert git("rev-parse", ref + "^{}") == git("rev-parse", main)
        assert (git("cat-file", "-t", ref) == b"tag\n") == (kind != "tag")
        if kind != "tag":
            expected = (
                b"object " + git("rev-parse", main)
                + b"type commit\ntag " + tag.encode()
                + b"\ntagger CI Bot <ci@example.org> 1700000000 +0000\n\n"
                + b"Version " + tag.encode() + b"\n"
            )
            assert git("cat-file", "tag", ref) == expected
        push("delete", ref)
        assert not git("tag", "-l", tag)
        fetch(main)
    (directory / "value").write_bytes(b"new")
    (directory / "old.refs").write_bytes((directory / "upload.refs").read_bytes())
    (directory / "old.response").write_bytes((directory / "response").read_bytes())
    push("edit", main, "docs/new", race=True)
    competing = git("rev-parse", main)
    fetch(main)
    push("replay", main, "docs/new")
    assert git("rev-parse", "HEAD^") == competing
    assert git("show", "HEAD:docs/other") == b"concurrent"
    assert git("show", "HEAD:docs/new") == b"new"
    fetch(main)
    request = push("edit", main, "nested/new")
    assert [data for data, _ in packed_blobs(request)] == [b"new"]
    assert git("show", "HEAD:nested/new") == b"new"
    fetch(main)
    run("export", main, "blocked", failure=b"format")
    assert not (directory / "blocked").exists()
    git("read-tree", "HEAD")
    git("update-index", "--index-info", data=b"0 " + b"0" * 40 + b"\tlink\n")
    tree = git("write-tree")
    plain = git("commit-tree", tree.strip(), "-p", "HEAD", data=b"Remove link\n")
    push("remove-symlink", main, "link")
    assert git("rev-parse", "HEAD") == plain
    assert not git("ls-tree", "HEAD", "link")
    assert git("show", "HEAD:docs/VERSION") == value
    fetch(main)
    if sys.platform == "linux":
        run("limited-export", main, "limited", failure=b"partial directory")
        assert not (directory / "limited").exists()
        run("export", main, "files")
        executable = directory / "files/docs/VERSION"
        assert executable.read_bytes() == value and executable.stat().st_mode & 0o111
        assert (directory / "files/nested/new").read_bytes() == b"new"
        run("export", main, "files", failure=b"partial directory")
    pack = git("pack-objects", "--stdout", "--revs", data=b"HEAD\n")
    objects = directory / "objects.pack"
    read = ("offline", plain.strip(), "docs/VERSION")
    assert run(*read, failure=b"Cannot read objects.pack") == b""
    with objects.open("wb") as stream:
        stream.truncate(64 * 1024 * 1024 + 1)
    assert run(*read, failure=b"Cannot read objects.pack") == b""
    with objects.open("r+b") as stream:
        stream.truncate(64 * 1024 * 1024)
    assert run(*read, failure=b"malformed") == b""
    objects.write_bytes(pack)
    assert run("offline", plain.strip(), "missing", failure=b"path does not exist") == b""
    assert run(*read) == value
    for args in (read[:-1], (*read, "extra"), ("check-offline", *read[1:]),
                 ("shallow-offline", *read[1:])):
        assert run(*args, failure=b"Check the operation") == b""
    if sys.platform == "linux":
        export_pack(directory, git, run, objects, plain.strip())
    git("fsck", "--strict", "--no-dangling")
    print("Git verified the object graph")

    git("tag", "-a", "pinned", "-m", "Pinned")
    pages = "refs/heads/generated-documentation"
    target = "api/index.html"
    html = b"<h1>API</h1>\n"
    (directory / "value").write_bytes(html)
    push("create", "refs/heads/competing", target, "value", race=True)
    css = b"body {color: black;}\n"
    (directory / "second").write_bytes(css)
    (directory / "marker").write_bytes(b"")
    request = push("create", pages, target, "value", "api/style.css", "second",
                   ".nojekyll", "marker", "stale.html", "value")
    assert sorted(data for data, _ in packed_blobs(request)) == sorted([html, css, b""])
    assert git("rev-list", "--count", pages) == b"1\n"
    assert git("ls-tree", "--name-only", "-r", pages) == b".nojekyll\napi/index.html\napi/style.css\nstale.html\n"
    assert git("show", pages + ":.nojekyll") == b""
    for filename in (target, "api/style.css", ".nojekyll"):
        assert git("ls-tree", pages, filename).startswith(b"100644 ")
    assert git("show", pages + ":api/style.css") == css
    assert git("show", pages + ":" + target) == html
    assert git("rev-parse", main) == plain
    pinned = competing.strip()
    git("tag", "-a", "-m", "Temporary", "temporary", pinned)
    advertise("upload-pack", "upload.refs")
    ad = (directory / "upload.refs").read_bytes()
    assert ad.count(pinned) == 1 and pinned + b" refs/tags/temporary^{}" in ad
    want = run("pin-want", pinned)
    assert b"want " + pinned + b" " in want and b"deepen 1\n" in want
    pack = git("upload-pack", "--stateless-rpc", ".", data=want)
    (directory / "response").write_bytes(pack)
    assert run("pin-info", pinned) == pinned + b" " + competing
    for excess, reason in ((0, b"malformed"), (1, b"Check the operation")):
        with (directory / "response").open("r+b") as response:
            response.truncate((72 * 1024 * 1024) + excess)
        run("pin-info", pinned, failure=reason)
    (directory / "response").write_bytes(pack)
    assert run("pin-read", pinned, "docs/other") == b"concurrent"
    run("pin-read", pinned, "docs/new", failure=b"The path does not exist")
    git("tag", "-d", "temporary")
    assert run("pin-read", pinned, "docs/other") == b"concurrent"
    advertise("upload-pack", "upload.refs")
    assert pinned not in (directory / "upload.refs").read_bytes()
    assert not run("pin-want", pinned, failure=b"Unsupported capability")
    upload = ("-c", "uploadpack.allowReachableSHA1InWant=true",
              "upload-pack", "--stateless-rpc")
    (directory / "upload.refs").write_bytes(git(*upload, "--advertise-refs", "."))
    assert run("pin-want", pinned) == want
    (directory / "response").write_bytes(git(*upload, ".", data=want))
    assert run("pin-read", pinned, "docs/other") == b"concurrent"
    git("tag", "docs", pages)
    advertise("upload-pack", "upload.refs")
    request = run("want-all")
    result = git("upload-pack", "--stateless-rpc", ".", data=request)
    (directory / "response").write_bytes(result)
    assert run("all", "refs/tags/pinned", "docs/VERSION") == value
    assert run("all", main, "docs/VERSION") == value
    assert run("all", pages, target) == html
    assert run("all", "refs/tags/docs", target) == html
    assert run("all-id", base.strip(), "docs/VERSION") == b"0\n"
    assert run("all", main, "docs/new") == b"new"
    run("all-id", competing.strip(), "docs/new", failure=b"Check")
    assert competing.strip() not in git("show-ref").split()
    assert run("all-id", competing.strip(), "docs/other") == b"concurrent"
    git("fsck", "--strict", "--no-dangling")
    print("Verified new branch and combined fetch with independent histories")
    offline = directory / "saved"
    bundle = offline / "repo.bundle"
    assert run("bundle") == b""
    encoded = bundle.read_bytes()
    run("bundle", failure=b"Cannot create")
    assert bundle.read_bytes() == encoded
    refresh = directory / "refresh"
    refresh.mkdir()
    ad_file = refresh / "upload.refs"
    ad_file.write_bytes((directory / "upload.refs").read_bytes())
    assert not run("want-refresh", cwd=refresh, failure=b"Check")
    saved = refresh / "repo.bundle"
    saved.write_bytes(encoded[:-1])
    assert not run("want-refresh", cwd=refresh, failure=b"malformed")
    saved.write_bytes(encoded)
    assert run("want-refresh", cwd=refresh, status=2) == b""
    for args in (("want-refresh", "other.bundle"), ("check-want-refresh",),
                 ("shallow-want-refresh",)):
        assert not run(*args, cwd=refresh, failure=b"Check")
    ad_file.write_bytes(b"0000")
    assert not run("want-refresh", cwd=refresh, failure=b"ref is missing")
    ad = (directory / "upload.refs").read_bytes()
    assert ad.endswith(b"0000")
    ad_file.write_bytes(ad[:-4] + b"0035shallow " + plain + b"0000")
    assert not run("want-refresh", cwd=refresh, failure=b"Unsupported")
    old = git("rev-parse", "refs/tags/docs").strip()
    git("update-ref", "refs/tags/docs", plain.strip(), old)
    ad_file.write_bytes(git("upload-pack", "--stateless-rpc", "--advertise-refs", "."))
    request = run("want-refresh", cwd=refresh)
    assert request and request == run("want-all", cwd=refresh)
    refreshed = git("upload-pack", "--stateless-rpc", ".", data=request)
    (refresh / "response").write_bytes(refreshed)
    assert run("bundle", cwd=refresh) == b""
    assert saved.read_bytes() == encoded
    assert run("bundle-read", "refs/tags/docs", "docs/VERSION",
               cwd=refresh / "saved") == value
    git("update-ref", "refs/tags/docs", old, plain.strip())
    print("Verified bundle refresh after moving a tag to an existing commit")
    limits = directory / "limits"
    limits.mkdir()
    for src, maximum in (("upload.refs", 8_388_608), ("response", 67_108_872)):
        for excess, reason in ((0, b"malformed"), (1, b"Check")):
            with (limits / src).open("wb") as out:
                out.truncate(maximum + excess)
            run("bundle", cwd=limits, failure=reason)
            assert not (limits / "saved").exists()
        (limits / src).write_bytes((directory / src).read_bytes())
    magic = b"# v2 git bundle\n"
    tip = git("rev-parse", "HEAD").strip()
    head = tip + b" HEAD\n"
    payload = encoded.split(b"\n\n", 1)[1]
    assert payload == result[int(result[:4], 16):]

    def header_limit(records):
        last = records.rstrip(b"\n").rsplit(b" ", 1)[1]
        for extra in (b"", b"x"):
            header = magic + head + records[:-1] + extra + b"\n\n"
            (limits / "repo.bundle").write_bytes(header + payload)
            info = run("bundle-info", last, cwd=limits,
                       failure=b"malformed" if extra else None)
            if not extra:
                assert info == tip + b" " + tip + b"\n"

    header_limit(tip + b" " + b"refs/tags/".ljust(1024, b"x") + b"\n")
    count = 8192
    size, rem = divmod(8_388_608 - len(magic + head + b"\n"), count)
    header_limit(b"".join(
        (tip + b" refs/tags/k%d" % i).ljust(size - 1 + (i < rem), b"x") + b"\n"
        for i in range(count)
    ))
    tags = b"".join(tip + b" refs/tags/k%d\n" % i for i in range(99_999))
    header = magic + head + tags
    (limits / "repo.bundle").write_bytes(header + b"\n" + payload)
    info = run("bundle-info", "refs/tags/k99998", cwd=limits)
    assert info == tip + b" " + tip + b"\n"
    (limits / "repo.bundle").write_bytes(header + tip + b" refs/tags/x\n\n" + payload)
    run("bundle-info", "HEAD", cwd=limits, failure=b"malformed")
    for excess, reason in ((0, b"malformed"), (1, b"Check")):
        with (limits / "repo.bundle").open("wb") as out:
            out.truncate(72 * 1024 * 1024 + excess)
        run("bundle-info", "HEAD", cwd=limits, failure=reason)
    print("Verified bundle name, header, ref count and file size limits")
    advertised = set(git("show-ref", "--head").splitlines())
    assert set(git("bundle", "list-heads", bundle).splitlines()) == advertised
    original_tag = git("rev-parse", "refs/tags/pinned").strip()
    source = repo
    repo = directory / "import.git"
    repo.mkdir()
    git("init", "-q", "--bare", "--object-format=sha1", "--initial-branch=main")
    git("fetch", "-q", bundle, "refs/heads/*:refs/heads/*", "refs/tags/*:refs/tags/*")
    assert set(git("show-ref", "--head").splitlines()) == advertised
    assert git("show", pages + ":" + target) == html
    assert git("show", main + ":docs/VERSION") == value
    git("fsck", "--strict", "--no-dangling")
    repo = source

    saved_objects(directory, git, run, env)
    external = directory / "from-git"
    external.mkdir()
    mirror = "refs/remotes/example/main"
    git("update-ref", mirror, competing.strip())
    git("bundle", "create", "--version=2", external / "repo.bundle", "--all")
    git("update-ref", "-d", mirror)
    assert run("bundle-read", mirror, "docs/other", cwd=external) == b"concurrent"
    first_site = git("rev-parse", pages)
    fetch(pages, shallow=True)
    fresh = b"site version 2\n"
    (directory / "fresh").write_bytes(fresh)
    publish = ("shallow-replace", pages, "api", "fresh", ".nojekyll/note", "value")
    request = push(*publish)
    assert [data for data, _ in packed_blobs(request)] == [fresh]
    second_site = git("rev-parse", pages)
    assert git("rev-parse", pages + "^@") == first_site
    assert git("ls-tree", "--name-only", "-r", pages) == b".nojekyll/note\napi\n"
    assert git("show", pages + ":api") == fresh
    assert git("show", pages + ":.nojekyll/note") == html
    for filename in ("api", ".nojekyll/note"):
        assert git("ls-tree", pages, filename).startswith(b"100644 ")

    fetch(pages)
    assert run("replace", *publish[1:], status=2, diagnostic=b"unchanged") == b""
    run("check-replace", *publish[1:], failure=b"unchanged")
    fetch(pages, shallow=True)
    assert b"shallow " + second_site.strip() in (directory / "response").read_bytes()
    advertise("receive-pack", "receive.refs")
    assert run(*publish, status=2, diagnostic=b"unchanged") == b""
    run(*publish, "api", "value", failure=b"invalid")
    # A failed seek must not turn a source file into an empty blob.
    status = Path("/proc/self/status")
    if sys.platform == "linux" and status.is_file():
        with status.open("rb") as source:
            try:
                source.seek(0, os.SEEK_END)
            except OSError:
                result = run("shallow-replace", pages, "x", status, failure=b"Check")
                assert result == b""
    run("check-shallow-replace", *publish[1:], failure=b"unchanged")
    push("shallow-replace", pages, "api", "value", race=True)
    assert git("rev-parse", pages + "^@") == second_site
    assert git("show", pages + ":docs/other") == b"concurrent"
    assert git("show", pages + ":api") == fresh
    assert git("rev-parse", "refs/tags/docs") == first_site
    assert git("show", "refs/tags/docs:" + target) == html
    assert git("rev-parse", main) == plain
    git("fsck", "--strict", "--no-dangling")
    print("Verified clean site replacement and concurrent publication")
    git("gc", "--quiet")
    assert run("file", topic, repo, "docs/VERSION") == b"0\n"
    assert run("file", "refs/tags/pinned", repo, "docs/VERSION") == value
    assert run("file-pin", commit.strip(), repo, "docs/VERSION") == b"0\n"
    assert run("indexed", topic, repo, "docs/VERSION") == b"0\n"
    assert run("indexed", "refs/tags/pinned", repo, "docs/VERSION") == value
    assert run("indexed-pin", commit.strip(), repo, "docs/VERSION") == b"0\n"
    assert local(topic, repo, "docs/VERSION") == b"0\n"
    assert local("refs/tags/pinned", repo, "docs/VERSION") == value
    assert run("pinned", commit.strip(), repo, "docs/VERSION") == b"0\n"
    git("update-ref", "refs/tags/pinned", commit.strip())
    assert local("refs/tags/pinned", repo, "docs/VERSION") == b"0\n"
    for cache in (offline, external):
        assert list(cache.iterdir()) == [cache / "repo.bundle"]
        info = run("bundle-info", "refs/tags/pinned", cwd=cache)
        assert info == original_tag + b" " + plain
        assert run("bundle-id", competing.strip(), "docs/other", cwd=cache) == b"concurrent"
        run("bundle-id", competing.strip(), "docs/new",
            failure=b"path does not exist", cwd=cache)
        run("bundle-info", "refs/tags/missing", failure=b"ref is missing", cwd=cache)
        assert run("bundle-read", "refs/tags/pinned", "docs/VERSION", cwd=cache) == value
        if sys.platform == "linux":
            run("bundle-export", plain.strip(), "snapshot", cwd=cache)
            assert (cache / "snapshot/docs/VERSION").read_bytes() == value
    if sys.platform == "linux":
        linked = git("rev-parse", plain.strip() + b"^").strip()
        assert git("ls-tree", linked, "link").startswith(b"120000 ")
        selected_export(offline, linked, original_tag, git, run)
    print("Verified bundle exchange with Git and offline pin after tag movement")
    source = repo
    repo = directory / "shallow.git"
    subprocess.run(["git", "clone", "--quiet", "--bare", "--depth=1",
                    source.as_uri(), repo], env=env, check=True, timeout=15)
    fetch(main)
    assert run("read", main, "docs/VERSION") == value
    repo = source
    packfile = next((repo / "objects/pack").glob("*.pack"))
    packfile.chmod(0o600)
    packfile.write_bytes(packfile.read_bytes()[:-1])
    local("HEAD", repo, "docs/VERSION", failure=b"malformed")
    print("Verified local loose and packed repositories")

    repo = directory / "rotation.git"
    repo.mkdir()
    git("init", "--bare", "-q", "--initial-branch=main", "--object-format=sha1")
    branch = "refs/heads/main"
    version = "version=1.2.3"
    draft = ".release-notes/next-release.md"
    archive = ".release-notes/1.2.3.md"
    release = b"Note\n\n\0binary\xff" * 100
    original = git("hash-object", "-w", "--stdin", data=release).strip()

    keep = git("hash-object", "-w", "--stdin", data=b"keep").strip()

    def rotation_base(mode=b"100644"):
        rows = b"100644 blob " + keep + b"\tkeep.md\n"
        if mode:
            rows += mode + b" blob " + original + b"\tnext-release.md\n"
        notes = git("mktree", data=rows).strip()
        tree = git("mktree", data=b"040000 tree " + notes + b"\t.release-notes\n")
        tip = git("commit-tree", tree.strip(), data=b"Before rotation").strip()
        git("update-ref", branch, tip)
        return tip

    for shallow in (False, True):
        old = rotation_base()
        fetch(branch, shallow)
        op = "shallow-rotate" if shallow else "rotate"
        request = push(op, branch, version)
        assert [body for body, _ in packed_blobs(request)] == [b""]
        assert git("show", "-s", "--format=%P", "HEAD").strip() == old
        assert git("rev-parse", "HEAD:" + archive).strip() == original
        assert git("show", "HEAD:" + draft) == b""
        assert git("show", "HEAD:.release-notes/keep.md") == b"keep"
        for path in (archive, draft):
            assert git("ls-tree", "HEAD", "--", path).startswith(b"100644 blob ")
        expected = git("commit-tree", "HEAD^{tree}", "-p", old,
                       data=b"Rotate release notes for 1.2.3\n")
        assert expected == git("rev-parse", "HEAD")
        fetch(branch, shallow)
        assert run(op, branch, version, failure=b"archive already exists") == b""
        request = push(op, branch, "version=1.2.4")
        assert packed_blobs(request) == []
        assert git("show", "HEAD:" + draft) == b""
        assert git("show", "HEAD:.release-notes/1.2.4.md") == b""
        assert git("rev-parse", "HEAD:" + archive).strip() == original

    rotation_base()
    fetch(branch)
    for args in ((), (version, "extra"), ("version=",), ("1.2.3",),
                 ("release=1.2.3",),
                 ("version=1..3",), ("version=1.2.x",), ("version=1.2.",),
                 ("version=1.2",), ("version=1.2.3.4",), ("version=../x",)):
        assert run("rotate", branch, *args, failure=b"edit is invalid") == b""
    assert run("rotate", "HEAD", version, failure=b"edit is invalid") == b""
    push("rotate", branch, version, race=True)
    assert git("show", "HEAD:" + draft) == release
    assert not git("ls-tree", "HEAD", "--", archive)
    fetch(branch)
    assert run("read", branch, draft) == release
    push("rotate", branch, version)
    assert git("show", "HEAD:" + draft) == b""
    assert git("show", "HEAD:" + archive) == release
    assert git("show", "HEAD:docs/other") == b"concurrent"

    rotation_base()
    fetch(branch)
    (directory / "value").write_bytes(release)
    push("edit", branch, archive, draft, race=True)
    competing = git("rev-parse", branch)
    for src, dest in (("upload.refs", "old.refs"), ("response", "old.response")):
        (directory / dest).write_bytes((directory / src).read_bytes())
    fetch(branch)
    request = push("replay", branch, archive, draft)
    assert packed_blobs(request) == []
    assert git("rev-parse", "HEAD^") == competing
    assert git("rev-parse", "HEAD:" + archive).strip() == original
    assert not git("ls-tree", "HEAD", "--", draft)
    assert git("show", "HEAD:docs/other") == b"concurrent"
    tree = git("mktree").strip()
    tip = git("commit-tree", tree, data=b"No notes").strip()
    git("update-ref", branch, tip)
    fetch(branch)
    assert run("rotate", branch, version, failure=b"path does not exist") == b""

    tip = rotation_base()
    fetch(branch)
    trees = git("rev-parse", "HEAD^{tree}", "HEAD:.release-notes")
    partial = git("pack-objects", "--stdout", data=tip + b"\n" + trees)
    (directory / "response").write_bytes(b"0008NAK\n" + partial)
    assert run("rotate", branch, version, failure=b"object is missing") == b""

    for mode in (None, b"100755"):
        rotation_base(mode)
        fetch(branch)
        error = b"edit is invalid" if mode else b"path does not exist"
        assert run("rotate", branch, version, failure=error) == b""
    git("fsck", "--strict", "--no-dangling")
    print("Verified release note rotation, pack reuse and concurrent update")

    repo = directory / "additions.git"
    repo.mkdir()
    git("init", "-q", "--bare", "--object-format=sha1", "--initial-branch=main")
    additions(directory, git, run, repo, env)
    if sys.platform == "linux":
        selection_limit(directory, git, run, repo)

    repo = directory / "listing.git"
    repo.mkdir()
    git("init", "-q", "--bare", "--object-format=sha1", "--initial-branch=main")
    advertise("upload-pack", "upload.refs")
    assert not run("remote-head")
    for op in ("shallow-remote-head", "check-remote-head"):
        assert not run(op, failure=b"Check")
    assert not run("remote-head", "extra", failure=b"Check")
    make_tree(directory, git, run)
    make_trees(directory, git, run, repo)
    merge_leaves(directory, git, run)
    exact_renames(git, run, repo)
    detect_renames(git, run, repo)
    origins(git, run, repo)
    similarity(directory, git, run)
    make_index(directory, git, run)
    make_index_v4(directory, git, run)
    object_ids = entries(git, run, repo)
    hash_object(directory, git, run, object_ids)
    loose_objects(directory, git, run, object_ids)

    git("update-ref", "refs/heads/alias", "HEAD")
    target = git("symbolic-ref", "HEAD")
    advertise("upload-pack", "upload.refs")
    assert run("remote-head") == target
    hidden = git("-c", "uploadpack.hideRefs=refs/heads/main",
                 "upload-pack", "--stateless-rpc", "--advertise-refs", ".")
    assert b" " + target not in hidden
    (directory / "upload.refs").write_bytes(hidden)
    assert run("remote-head") == target
    invalid = hidden.replace(b"symref=HEAD:refs/heads/main",
                             b"symref=HEAD:refs/heads/ma..")
    assert invalid != hidden
    (directory / "upload.refs").write_bytes(invalid)
    assert not run("remote-head", failure=b"malformed")
    git("update-ref", "--no-deref", "HEAD", "HEAD")
    advertise("upload-pack", "upload.refs")
    assert not run("remote-head")
    print("Verified symbolic HEAD, a hidden target, unborn HEAD and detached HEAD")

    repo = directory / "index-repo"
    repo.mkdir()
    git("init", "-q", "--initial-branch=main", "--object-format=sha1")
    staging_index(git, run, repo, env)

    repo = directory / "bases.git"
    repo.mkdir()
    git("init", "-q", "--bare", "--object-format=sha1", "--initial-branch=main")
    merge_bases(git, run, repo, env)

    repo = directory / "release.git"
    repo.mkdir()
    git("init", "-q", "--bare", "--object-format=sha1", "--initial-branch=main")
    release_flow(directory, repo, git, run, fetch, push)

    repo = directory / "advance.git"
    repo.mkdir()
    git("init", "-q", "--bare", "--object-format=sha1", "--initial-branch=main")
    fast_forward(directory, git, run, advertise, fetch, push)

    repo = directory / "branch.git"
    repo.mkdir()
    git("init", "-q", "--bare", "--object-format=sha1", "--initial-branch=main")
    new_branch(directory, git, run, advertise, fetch, push)

    repo = directory / "cleanup.git"
    repo.mkdir()
    git("init", "-q", "--bare", "--object-format=sha1", "--initial-branch=main")
    delete_branch(git, run, advertise, push)

    repo = directory / "move.git"
    repo.mkdir()
    git("init", "-q", "--bare", "--object-format=sha1", "--initial-branch=main")
    replace_tag(directory, git, run, advertise, fetch, push)

    repo = directory / "atomic.git"
    repo.mkdir()
    git("init", "-q", "--bare", "--object-format=sha1", "--initial-branch=main")
    atomic_tags(directory, git, run, advertise, fetch)


def invalid_short_ids(run, command, oid, *extra, **options):
    args = (oid, "4", *extra)
    for case in ((command, *args[:-1]), (command, *args, "extra"),
                 ("check-" + command, *args), ("shallow-" + command, *args)):
        assert not run(*case, failure=b"Check the operation", **options)
    for invalid in ("HEAD", "0" * 40, "A" * 40):
        assert not run(command, invalid, "4", *extra, failure=b"40 lowercase", **options)
    for invalid in ("", "+4", "04", "3", "41", "4a", "18446744073709551620"):
        assert not run(command, oid, invalid, *extra, failure=b"4 to 40", **options)


def saved_objects(directory, git, run, env):
    cache = directory / "assets"
    cache.mkdir()
    path = cache / "repo.bundle"
    command = "bundle-object"
    raw = "refs/tags/asset"
    annotated = "refs/tags/asset-info"
    blob = git("hash-object", "-w", "--stdin", data=b"\xffasset\0").strip()
    git("update-ref", raw, blob)
    git("tag", "-a", "asset-info", "-m", "asset", blob)
    tag = git("rev-parse", annotated).strip()
    commit = git("rev-parse", "refs/heads/main").strip()

    def check(ref, oid):
        git("bundle", "create", "--version=2", path, ref)
        assert git("bundle", "list-heads", path) == oid + b" " + ref.encode() + b"\n"
        compare(oid)

    def compare(oid, op=command):
        expected = git("cat-file", "--batch=%(objecttype) %(objectsize)", data=oid + b"\n")
        assert run(op, oid, cwd=cache) + b"\n" == expected

    assert not run(command, "HEAD", cwd=cache, failure=b"40 lowercase")
    check(raw, blob)
    for cmd in ("check-bundle-object", "shallow-bundle-object"):
        assert not run(cmd, blob, cwd=cache, failure=b"Check")
    assert not run(command, blob, "extra", cwd=cache, failure=b"Check")
    assert not run(command, commit, cwd=cache, failure=b"object is missing")
    check(annotated, tag)
    check("refs/heads/main", commit)
    compare(git("rev-parse", commit + b"^{tree}").strip())
    path.write_bytes(b"bad")
    assert not run(command, commit, cwd=cache, failure=b"malformed")
    git("update-ref", "-d", raw)
    git("update-ref", "-d", annotated)
    print("Verified bundle objects against Git")

    objects = cache / "objects.pack"
    select = "select-pack"
    for args in ((select,), ("check-" + select, tag), ("shallow-" + select, tag)):
        assert not run(*args, cwd=cache, failure=b"Check the operation")
    for invalid in ("HEAD", "0" * 40, "A" * 40):
        assert not run(select, tag, invalid, cwd=cache, failure=b"40 lowercase")
    assert not run(select, tag, cwd=cache, failure=b"Cannot read objects.pack")
    short = "pack-short-id"
    invalid_short_ids(run, short, tag, cwd=cache)
    assert not run(short, tag, "4", cwd=cache, failure=b"Cannot read objects.pack")
    listing = "pack-ids"
    for args in ((listing, "extra"), ("check-" + listing,), ("shallow-" + listing,)):
        assert not run(*args, cwd=cache, failure=b"Check the operation")
    assert not run(listing, cwd=cache, failure=b"Cannot read objects.pack")
    op = "pack-object"
    for args in ((op,), (op, tag, "extra"), ("check-" + op, tag), ("shallow-" + op, tag)):
        assert not run(*args, cwd=cache, failure=b"Check the operation")
    for invalid in ("HEAD", "0" * 40, "A" * 40):
        assert not run(op, invalid, cwd=cache, failure=b"40 lowercase")
    assert not run(op, tag, cwd=cache, failure=b"Cannot read objects.pack")
    objects.write_bytes(git("pack-objects", "--stdout", data=b""))
    assert run(listing, cwd=cache) == b""
    assert not run(short, blob, "40", cwd=cache, failure=b"object is missing")
    objects.write_bytes(git("pack-objects", "--stdout", data=blob + b"\n"))
    assert run(listing, cwd=cache) == blob + b"\n"
    assert run(short, blob, "5", cwd=cache) == blob[:5] + b"\n"
    assert not run(short, commit, "4", cwd=cache, failure=b"object is missing")
    compare(blob, op)
    assert not run(select, blob, commit, cwd=cache, failure=b"object is missing")
    assert not run(op, commit, cwd=cache, failure=b"object is missing")
    ids = (tag, blob, commit, git("rev-parse", commit + b"^{tree}").strip())
    pack = git("pack-objects", "--stdout", data=b"\n".join(ids) + b"\n")
    objects.write_bytes(pack)
    assert run(listing, cwd=cache) == b"".join(oid + b"\n" for oid in sorted(ids))
    for order in (ids, ids[::-1], (tag,)):
        verify_selection(run, cache, env, order)
    assert not run(select, tag, blob, tag, cwd=cache, failure=b"distinct object IDs")
    for oid in ids:
        compare(oid, op)
        for digits in (4, 5, 39, 40):
            prefix = next(oid[:n] for n in range(digits, 41)
                          if sum(other.startswith(oid[:n]) for other in ids) == 1)
            assert run(short, oid, str(digits), cwd=cache) == prefix + b"\n"
    objects.write_bytes(pack[:-1])
    assert not run(op, tag, cwd=cache, failure=b"malformed")
    assert not run(listing, cwd=cache, failure=b"malformed")
    assert not run(short, tag, "4", cwd=cache, failure=b"malformed")
    assert not run(select, tag, cwd=cache, failure=b"malformed")
    print("Verified saved pack objects and IDs against Git")


def make_tree(directory, git, run):
    command = "make-tree"
    path = directory / "tree.entries"
    unreadable = b"Cannot read tree.entries"
    invalid = b"Invalid tree entries"
    for args in (("check-" + command,), ("shallow-" + command,), (command, "extra")):
        assert not run(*args, failure=b"Check the operation")
    assert not run(command, failure=unreadable)

    def compare(rows):
        records = bytearray()
        oracle = bytearray()
        for i, (mode, name) in enumerate(rows):
            kind = {b"040000": b"tree", b"160000": b"commit"}.get(mode, b"blob")
            oid = b"%040x" % (i + 1)
            suffix = b" " + oid + b"\t" + name + b"\0"
            records.extend(mode + suffix)
            oracle.extend(mode + b" " + kind + suffix)
        tree = git("mktree", "-z", "--missing", data=oracle).strip()
        path.write_bytes(records)
        assert run(command, timeout=60) == git("cat-file", "tree", tree)

    compare([])
    compare([(b"100644", b"\tfirst\n"), (b"100755", b"a."), (b"120000", b"b."),
             (b"160000", b"commit"), (b"040000", b"a"), (b"100644", b"a0"),
             (b"100644", b" \xff")])
    oid = b"1" * 40
    valid = b"100644 " + oid + b"\ta\0"
    prefix = valid.replace(b"a", b"first")
    for bad in (b"\0", b"short\0", prefix, valid[:-1], valid.replace(b" ", b"-"),
                valid.replace(b"\t", b" "), valid.replace(b"a", b"a/b"),
                valid.replace(b"a", b""), valid.replace(b"100644", b"40000"),
                valid.replace(b"100644", b"100664"), valid.replace(oid, oid[1:]),
                valid.replace(oid, oid + b"1"), valid.replace(oid, b"A" * 40),
                valid.replace(oid, b"0" * 40)):
        path.write_bytes(prefix + bad)
        assert not run(command, failure=invalid)
    compare((b"100644", str(i).encode()) for i in range(100_000))
    with path.open("ab") as stream:
        stream.write(valid)
    assert not run(command, failure=b"100,000 entries", timeout=60)
    with path.open("wb") as stream:
        stream.write(valid[:-1])
        stream.write(b"x" * (67_108_864 - stream.tell()))
    assert not run(command, failure=invalid, timeout=60)
    with path.open("ab") as stream:
        stream.write(b"\0")
    assert not run(command, failure=unreadable)
    print("Verified tree construction against Git")


def listing(records):
    # Custom ls-tree formats can quote raw names even with -z.
    expected = bytearray()
    for row in records.split(b"\0")[:-1]:
        meta, path = row.split(b"\t", 1)
        mode, _, oid = meta.split()
        expected.extend(mode + b" " + oid + b"\t" + path + b"\0")
    return expected


def batch_objects(git, run, source, ids):
    op = "objects-pin"
    expected = git("cat-file", "--batch", data=b"\n".join(ids) + b"\n")
    assert run(op, source, *ids, stderr=b"") == expected
    repeated = [ids[1]] * 1000
    one = git("cat-file", "--batch", data=ids[1] + b"\n")
    assert run(op, source, *repeated, stderr=b"") == one * 1000
    assert not run(op, source, *repeated, ids[1], failure=b"Check the operation")
    assert not run(op, source, *ids, b"1" * 40, failure=b"object is missing")
    assert not run(op, source, *ids, "HEAD", failure=b"40 lowercase")
    assert not run(op, source, *ids, b"0" * 40, failure=b"40 lowercase")
    for args in ((op, source), ("check-" + op, source, ids[0]),
                 ("shallow-" + op, source, ids[0])):
        assert not run(*args, failure=b"Check the operation")


def merge_leaves(directory, git, run):
    command = "merge-leaves"
    files = [directory / (name + ".leaves") for name in ("base", "left", "right")]
    for args in (("check-" + command,), ("shallow-" + command,), (command, "extra")):
        assert not run(*args, failure=b"Check the operation")
    for path in files:
        path.write_bytes(b"")
    assert not run(command, stderr=b"")
    invalid = b"Invalid leaf listing.\n"
    for path in files:
        unreadable = b"Cannot read " + path.name.encode() + b". The limit is 24 MiB.\n"
        path.unlink()
        assert not run(command, status=1, stderr=unreadable)
        with path.open("wb") as stream:
            stream.truncate(24 * 1024 * 1024)
        malformed = b"Invalid leaf listing in " + path.name.encode() + b".\n"
        assert not run(command, status=1, stderr=malformed)
        with path.open("ab") as stream:
            stream.write(b"x")
        assert not run(command, status=1, stderr=unreadable)
        path.write_bytes(b"")

    a, b = [git("hash-object", "-w", "--stdin", data=body).strip() for body in (b"a", b"b")]
    commit = git("commit-tree", git("mktree").strip(), data=b"submodule\n").strip()

    def tree(*rows):
        return git("mktree", "-z", data=b"".join(
            mode + b" " + oid + b"\t" + name + b"\0" for mode, oid, name in rows)).strip()

    regular = b"100644 blob"
    old = (regular, a, b"edit")
    gone = (regular, b, b"gone")
    shared = (regular, b, b"both")
    child = tree((regular, a, b"\xff\tleaf"))
    base = tree(old, gone)
    left = tree(old, shared, (b"040000 tree", child, b"dir"))
    right = tree((b"100755 blob", b, b"edit"), gone, shared,
                 (b"120000 blob", a, b"link"), (b"160000 commit", commit, b"module"))
    index = {"GIT_INDEX_FILE": str(directory / "leaf-merge.index")}
    # Resolve the one-sided deletion in the temporary index.
    git("read-tree", "-i", "-m", "--aggressive", base, left, right, dates=index)
    root = git("write-tree", dates=index).strip()
    for path, oid in zip(files, (base, left, right)):
        records = listing(git("ls-tree", "-rz", oid)).split(b"\0")[:-1]
        path.write_bytes(b"\0".join(reversed(records)) + b"\0")
    merged = run(command, stderr=b"")
    assert merged == listing(git("ls-tree", "-rz", root))
    (directory / "tree.paths").write_bytes(merged)
    check_tree_pack(git, run("make-trees"), root)

    modes = "merge-modes"
    for args in (("check-" + modes,), ("shallow-" + modes,), (modes, "extra")):
        assert not run(*args, failure=b"Check the operation")
    assert run(modes, stderr=b"") == merged

    # Older Git versions can still build the expected tree with mktree.
    version = git("version").split()[2].split(b".")
    write_tree = (int(version[0]), int(version[1])) >= (2, 38)
    executable = b"100755 blob"
    for original, changed in ((regular, executable), (executable, regular)):
        for updated in (a, b):
            trees = [tree((mode, oid, b"run")) for mode, oid in
                     ((original, a), (original, b), (changed, updated))]
            expected = tree((changed, b, b"run"))
            if write_tree:
                old = git("commit-tree", trees[0], data=b"base\n").strip()
                tips = [git("commit-tree", item, "-p", old, data=b"side\n").strip()
                        for item in trees[1:]]
                assert git("merge-tree", "--write-tree", *tips).strip() == expected
            for path, item in zip(files, trees):
                path.write_bytes(listing(git("ls-tree", "-rz", item)))
            assert not run(command, status=2, stderr=b"The tree changes conflict.\n")
            assert run(modes, stderr=b"") == listing(git("ls-tree", "-rz", expected))
    print("Verified independent file modes with", "git merge-tree" if write_tree else "git mktree")

    row = b"100644 " + a + b"\tprivate"
    files[0].write_bytes(b"")
    files[1].write_bytes(row + b"\0")
    for other in (row.replace(a, b), row + b"/child"):
        files[2].write_bytes(other + b"\0")
        assert not run(command, status=2, stderr=b"The tree changes conflict.\n")
        assert not run(modes, status=2, stderr=b"The tree changes conflict.\n")
    files[0].write_bytes((row + b"\0") * 2)
    assert not run(command, status=1, stderr=invalid)
    assert not run(modes, status=1, stderr=invalid)
    files[0].write_bytes(b"".join(row + b"%d\0" % i for i in range(100_001)))
    assert not run(command, status=1, stderr=b"Invalid leaf listing in base.leaves.\n",
                   timeout=60)


def similarity(directory, git, run):
    before = directory / "before"
    after = directory / "after"
    op = "similarity"
    unreadable = b"Cannot read before or after. The limit is 16 MiB each.\n"
    for args in (("check-" + op,), ("shallow-" + op,), (op, "extra")):
        assert not run(*args, status=1, stderr=b"Use similarity with no arguments.\n")
    for path in (before, after):
        before.write_bytes(b"")
        after.write_bytes(b"")
        path.unlink()
        assert not run(op, status=1, stderr=unreadable)
        with path.open("wb") as stream:
            stream.truncate(16_777_217)
        assert not run(op, status=1, stderr=unreadable)
    for path in (before, after):
        with path.open("wb") as stream:
            stream.truncate(16_777_216)
    assert run(op, stderr=b"", timeout=60) == b"100\n"
    before.write_bytes(b"x\n")
    after.write_bytes(b"y\n")
    assert run(op, stderr=b"") == b"0\n"

    def tree(name, data):
        oid = git("hash-object", "-w", "--stdin", data=data).strip()
        return git("mktree", data=b"100644 blob " + oid + b"\t" + name + b"\n").strip()

    # Use complete lines because Git versions differ on unterminated tails.
    for a, b in ((b"a\nb\n", b"b\na\n"), (b"a\r\nb\r\n", b"a\nb\n"),
                 (b"x" * 64 + b"a\n", b"x" * 64 + b"b\n"),
                 (b"x\n" * 3, b"x\n" * 2 + b"y\n" * 3),
                 (b"a\r\n\0b\n", b"a\r\n\0c\n"),
                 (b"example-29018\n", b"example-1444305\n")):
        old = tree(b"a", a)
        new = tree(b"b", b)
        status, source, target, end = git(
            "diff", "-M1%", "--name-status", "-z", old, new).split(b"\0")
        assert status.startswith(b"R") and (source, target, end) == (b"a", b"b", b"")
        before.write_bytes(a)
        after.write_bytes(b)
        assert run(op, stderr=b"") == b"%d\n" % int(status[1:]), status
    before.unlink()
    after.unlink()
    print("Verified similarity percentages against git diff -M1%")


def origins(git, run, repo):
    op = "origins-pin"
    path = "origins.txt"

    def commit(body, *parents, mode=b"100644"):
        blob = git("hash-object", "-w", "--stdin", data=body).strip()
        entry = mode + b" blob " + blob + b"\t" + path.encode() + b"\0"
        tree = git("mktree", "-z", data=entry).strip()
        args = [arg for parent in parents for arg in ("-p", parent)]
        return git("commit-tree", tree, *args, data=b"history\n").strip()

    root = commit(b"A\nB\nC\nD\n")
    edit = commit(b"X\nA\nC\nY\nD\n", root)
    mode = commit(b"X\nA\nC\nY\nD\n", edit, mode=b"100755")
    body = b"X\nC\nZ\nD\n"
    side = commit(body, root)
    merge = commit(body, mode, side)
    tip = commit(body, merge, mode=b"100755")
    later = commit(b"X\nC\nZ\nE\nD\n", merge)
    raw = git("blame", "--first-parent", "--line-porcelain", tip, "--", path)
    ids = [row[:40] for row in raw.splitlines() if len(row) >= 41 and row[40:41] == b" "
           and all(c in b"0123456789abcdef" for c in row[:40])]
    assert ids == [edit, root, merge, root], ids

    def check(directory, pin, limit, expected):
        result = run(op, pin, directory, str(limit), path, stderr=b"")
        assert result == b"".join(line + b"\n" for line in expected), result

    packed = repo.parent / "origins.git"
    git("init", "--bare", "-q", "--object-format=sha1", packed)
    data = git("pack-objects", "--stdout", "--revs", data=tip + b"\n" + later + b"\n")
    git("--git-dir", packed, "index-pack", "--stdin", data=data)
    unknown = b"?"
    for directory in (repo, packed):
        check(directory, tip, 1, [unknown] * 4)
        for depth in (2, 3):
            check(directory, tip, depth, [unknown, unknown, merge, unknown])
        check(directory, tip, 4, ids)
        check(directory, later, 1, [unknown, unknown, unknown, later, unknown])
        check(directory, later, 2, [unknown, unknown, merge, later, unknown])
        check(directory, later, 1000, [edit, root, merge, later, root])
    partial = repo.parent / "partial-origins.git"
    git("init", "--bare", "-q", "--object-format=sha1", partial)
    objects = [later, git("rev-parse", later + b"^{tree}").strip(),
               git("rev-parse", later + b":origins.txt").strip(), merge,
               git("rev-parse", merge + b"^{tree}").strip(),
               git("rev-parse", merge + b":origins.txt").strip()]
    data = git("pack-objects", "--stdout", data=b"\n".join(objects) + b"\n")
    git("--git-dir", partial, "index-pack", "--stdin", data=data)
    check(partial, later, 1, [unknown, unknown, unknown, later, unknown])
    assert not run(op, later, partial, "2", path, failure=b"object is missing")
    args = (tip, repo, "2", path)
    for bad in ((op, *args[:-1]), (op, *args, "extra"), ("check-" + op, *args),
                ("shallow-" + op, *args)):
        assert not run(*bad, failure=b"Check the operation")
    for limit in ("0", "01", "1001"):
        assert not run(op, tip, repo, limit, path, failure=b"Use a limit")
    assert not run(op, "HEAD", repo, "1", path, failure=b"40 lowercase")
    assert not run(op, tip, repo, "1", "missing", failure=b"path does not exist")
    assert not run(op, b"1" * 40, repo, "1", path, failure=b"object is missing")
    print("Verified first-parent line origins and partial results")


def detect_renames(git, run, repo):
    op = "detect-renames"
    blobs = set()

    def commit(rows):
        def tree(entries):
            data = bytearray()
            for name, item in entries.items():
                if isinstance(item, dict):
                    header = b"040000 tree " + tree(item)
                else:
                    mode, body = item
                    oid = git("hash-object", "-w", "--stdin", data=body).strip()
                    blobs.add(oid)
                    header = mode + b" blob " + oid
                data.extend(header + b"\t" + name + b"\0")
            return git("mktree", "-z", data=data).strip()

        return git("commit-tree", tree(rows), data=b"moves\n").strip()

    regular = b"100644"
    exact = (regular, b"shared\nline\n")
    source = (regular, b"shared\nbefore\n")
    target = (b"100755", b"shared\nafter!\n")
    errors = (regular, b"expected\n")
    old = commit({
        b"a": {b"a.pony": exact},
        b"b": {b"b.pony": source, b"expected-compile-errors.txt": errors},
        b"same": (regular, b"before\n"),
        b"unpaired": (regular, b"deleted\n"),
        b"x\n\xff": (regular, b"left\nright\n"),
    })
    new = commit({
        b"c": {b"a.pony": exact, b"b.pony": target,
               b"expected-compile-errors.txt": errors},
        b"same": (regular, b"after\n"),
        b"y\t": (regular, b"right\nleft\n"),
    })

    def compare(directory):
        for a, b in ((old, new), (new, old)):
            expected = git("diff", "-M", "--name-status", "-z", a, b)
            actual = run(op, a, b, directory, stderr=b"")
            assert actual == expected, (actual, expected)
            if a == old:
                assert b"R100\0a/a.pony\0c/a.pony\0R050\0b/b.pony\0c/b.pony\0" in actual
                assert b"R100\0x\n\xff\0y\t\0" in actual

    compare(repo)
    packed = repo.parent / "move-pack.git"
    git("init", "--bare", "--object-format=sha1", "-q", packed)
    data = git("pack-objects", "--stdout", "--revs", data=old + b"\n" + new + b"\n")
    git("--git-dir", packed, "index-pack", "--stdin", data=data)
    index, = (packed / "objects" / "pack").glob("*.idx")
    listing = git("verify-pack", "-v", index)
    for oid in blobs:
        name = oid.decode("ascii")
        assert oid + b" blob" in listing
        assert not (packed / "objects" / name[:2] / name[2:]).exists()
    compare(packed)
    for args in ((op, old, new), (op, old, new, repo, "extra"),
                 ("check-" + op, old, new, repo), ("shallow-" + op, old, new, repo)):
        assert not run(*args, failure=b"Check the operation")
    assert not run(op, "bad", new, repo, failure=b"Each detect-renames ID")
    assert not run(op, old, b"1" * 40, repo, failure=b"object is missing")
    # Both trees resolve. Only detection needs the deleted file's body.
    broken = repo.parent / "move-incomplete.git"
    git("init", "--bare", "--object-format=sha1", "-q", broken)
    absent = git("hash-object", "--stdin", data=source[1]).strip()
    listing = git("rev-list", "--objects", "--no-object-names", old, new)
    ids = [oid for oid in listing.splitlines() if oid != absent]
    incomplete = git("pack-objects", "--stdout", data=b"\n".join(ids) + b"\n")
    git("--git-dir", broken, "index-pack", "--stdin", data=incomplete)
    assert run("match-renames", old, new, broken, stderr=b"")
    assert not run(op, old, new, broken, failure=b"object is missing")
    name = absent.decode("ascii")
    path = broken / "objects" / name[:2] / name[2:]
    path.parent.mkdir(exist_ok=True)
    path.write_bytes(b"broken")
    assert not run(op, old, new, broken, failure=b"malformed")
    print("Verified exact and edited renames in loose and packed stores")


def exact_renames(git, run, repo):
    operations = ("exact-renames", "match-renames")
    modes = (b"100644", b"100755", b"120000", b"160000")
    regular, executable, link, module = modes
    blob = git("hash-object", "-w", "--stdin", data=b"body").strip()
    empty = git("hash-object", "-w", "--stdin").strip()
    missing = b"1" * 40

    def commit(*rows):
        data = bytearray()
        for path, mode, oid in rows:
            kind = b"commit" if mode == module else b"blob"
            data.extend(mode + b" " + kind + b" " + oid + b"\t" + path + b"\0")
        tree = git("mktree", "-z", "--missing", data=data).strip()
        return git("commit-tree", tree, data=b"test\n").strip()

    def compare(before, after, commands=operations):
        expected = git("diff", "-M100%", "--name-status", "-z", before, after)
        for op in commands:
            assert run(op, before, after, repo, stderr=b"") == expected

    root = commit()
    compare(root, root)
    for old in modes:
        for new in modes:
            # A single local object cannot be both a commit and a blob.
            if old == new == module:
                oid = root
            elif module in (old, new):
                oid = missing
            else:
                oid = blob
            compare(commit((b"z\n", old, oid)), commit((b"a\t\xff", new, oid)))

    left = commit((b"z", regular, empty), (b"b", regular, blob))
    for mode in (executable, link):
        right = commit((b"a", regular, empty), (b"b", mode, blob))
        compare(left, right)
        compare(right, left)
    compare(commit((b"a", regular, empty)), commit((b"z", regular, blob)))
    compare(commit((b"a", link, empty)), commit((b"a", link, blob)))
    compare(commit((b"a", module, root)), commit((b"a", module, left)))

    # Match the complete diff. Filtering out the first source would
    # leave an apparently unique move within the test directory.
    def suite(name):
        child = git("mktree", "-z", data=b"100644 blob " + blob + b"\t" + name + b"\0")
        return b"040000 tree " + child.strip() + b"\ttest\0"

    a = git("mktree", "-z", data=b"100644 blob " + blob + b"\tother\0" + suite(b"a"))
    b = git("mktree", "-z", data=suite(b"b"))
    before = git("commit-tree", a.strip(), data=b"a\n").strip()
    after = git("commit-tree", b.strip(), data=b"b\n").strip()
    assert run("exact-renames", before, after, repo) == b"D\0other\0D\0test/a\0A\0test/b\0"
    compare(before, after, ("match-renames",))

    def nested(*paths):
        directories = {}
        for path in paths:
            directory, name = path.split(b"/")
            row = b"100644 blob " + blob + b"\t" + name + b"\0"
            directories.setdefault(directory, bytearray()).extend(row)
        data = bytearray()
        for directory, entries in directories.items():
            child = git("mktree", "-z", data=entries).strip()
            data.extend(b"040000 tree " + child + b"\t" + directory + b"\0")
        tree = git("mktree", "-z", data=data).strip()
        return git("commit-tree", tree, data=b"test\n").strip()

    old = nested(b"a/x", b"b/y")
    new = nested(b"c/z", b"d/x")
    compare(old, new, ("match-renames",))
    compare(new, old, ("match-renames",))
    many = nested(*(b"s/%03d" % i for i in range(101)))
    for names in ((b"t/099",), (b"t/100",), (b"t/050", b"u/100", b"v/miss")):
        compare(many, nested(*names), ("match-renames",))

    before = commit((b"a", regular, blob))
    after = commit((b"a", link, blob), (b"b", regular, blob))
    for op in operations:
        assert run(op, before, after, repo) == b"T\0a\0A\0b\0"
        for args in ((op, root, root), (op, root, root, repo, "extra"),
                     ("check-" + op, root, root, repo), ("shallow-" + op, root, root, repo)):
            assert not run(*args, failure=b"Check the operation")
        assert not run(op, "bad", root, repo, failure=f"Each {op} ID".encode())
        assert not run(op, root, missing, repo, failure=b"object is missing")
    print("Verified exact renames against git diff -M100%")


def check_tree_pack(git, pack, root):
    # Git also lists submodule commits with -rd.
    listing = git("ls-tree", "-rd", "--format=%(objecttype) %(objectname)", root)
    expected = {oid for kind, oid in map(bytes.split, listing.splitlines()) if kind == b"tree"}
    expected.add(root)
    assert pack[:8] == b"PACK\0\0\0\2"
    assert int.from_bytes(pack[8:12], "big") == len(expected)
    assert hashlib.sha1(pack[:-20]).digest() == pack[-20:]
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "staged.pack"
        path.write_bytes(pack)
        git("index-pack", str(path))
        records = git("verify-pack", "-v", str(path.with_suffix(".idx"))).splitlines()
    rows = [line.split() for line in records[:len(expected)]]
    assert all(row[1] == b"tree" for row in rows)
    assert sorted(row[0] for row in rows) == sorted(expected)


def make_trees(directory, git, run, local):
    command = "make-trees"
    path = directory / "tree.paths"
    unreadable = b"Cannot read tree.paths. The limit is 24 MiB.\n"
    invalid = b"Invalid tree paths. Check paths, modes, IDs and limits.\n"
    for args in (("check-" + command,), ("shallow-" + command,), (command, "extra")):
        assert not run(*args, failure=b"Check the operation")
    assert not run(command, status=1, stderr=unreadable)
    path.write_bytes(b"")
    check_tree_pack(git, run(command), git("mktree").strip())

    oid = b"1" * 40
    head = b"100644 " + oid + b"\t"
    valid = head + b"private\0"
    for bad in (valid, head + b"private/sub\0", head + b"private/../tail\0",
                head + b"tail", b"short\0", head + b"\0", head.replace(b" ", b"-") + b"x\0",
                head.replace(b"\t", b" ") + b"x\0", head.replace(b"\t", b" 0\t") + b"x\0",
                head.replace(oid, b"blob " + oid) + b"x\0", head.replace(oid, oid[1:]) + b"x\0",
                head.replace(oid, b"0" * 40) + b"x\0", head.replace(oid, b"A" * 40) + b"x\0",
                head.replace(b"100644", b"040000") + b"x\0"):
        path.write_bytes(valid + bad)
        assert not run(command, status=1, stderr=invalid)
    path.write_bytes(head + b"a/file\0" + head + b"b/file\0")
    item = b"100644 blob " + oid + b"\t"
    child = git("mktree", "--missing", "-z", data=item + b"file\0").strip()
    tree = b"040000 tree " + child + b"\t"
    root = git("mktree", "-z", data=tree + b"a\0" + tree + b"b\0").strip()
    check_tree_pack(git, run(command), root)

    # A directory counts toward the reader's entry budget only.
    names = [b"%06d\0" % i for i in reversed(range(100_000))]
    path.write_bytes(b"".join(head + b"d/" + name for name in names))
    child = git("mktree", "--missing", "-z", data=b"".join(item + name for name in names)).strip()
    root = git("mktree", "-z", data=b"040000 tree " + child + b"\td\0").strip()
    pack = run(command, timeout=60)
    check_tree_pack(git, pack, root)
    with tempfile.TemporaryDirectory() as tmp:
        (Path(tmp) / "objects.pack").write_bytes(pack)
        expected = b"".join(head + name for name in reversed(names))
        assert run("pack-tree-entries", root, "dir=d", cwd=tmp, timeout=60) == expected
        assert run("tree-entries", child, local, "dir=", timeout=60) == expected
        assert not run("tree-entries", root, local, "dir=d", failure=b"malformed", timeout=60)
        arg = "path=d/000000"
        for cmd in ("tree-entry", "tree-file"):
            assert not run(cmd, root, local, arg, failure=b"malformed", timeout=60)
        assert run("pack-tree-entry", root, arg, cwd=tmp, timeout=60) == head[:-1] + b"\n"
        assert not run("pack-tree-file", root, arg, cwd=tmp, failure=b"object is missing",
                       timeout=60)
        for prefix, args in (("", [local]), ("pack-", [])):
            assert not run(prefix + "tree-leaves", root, *args, cwd=tmp,
                           failure=b"malformed", timeout=60)
    with path.open("ab") as stream:
        stream.write(valid)
    assert not run(command, status=1, stderr=b"Supply at most 100,000 leaves.\n", timeout=60)

    # Exactly 16 MiB of paths, excluding headers and NULs.
    names = [(b"%04d" % i) + (b"x" * 4092) + b"\0" for i in range(4096)]
    path.write_bytes(b"".join(head + name for name in names))
    root = git("mktree", "--missing", "-z", data=b"".join(item + name for name in names)).strip()
    check_tree_pack(git, run(command, timeout=90), root)
    # Both trees fit separately. The extra path costs one byte in the result.
    base = git("commit-tree", git("mktree").strip(), data=b"base").strip()
    source = git("commit-tree", root, "-p", base, data=b"full").strip()
    extra = git("mktree", "--missing", "-z", data=item + b"z\0").strip()
    onto = git("commit-tree", extra, "-p", base, data=b"extra").strip()
    assert not run("pick-commit", source, onto, local, status=1, timeout=90,
                   stderr=b"Cannot build the result tree.\n")
    with path.open("ab") as stream:
        stream.write(head + b"z\0")
    assert not run(command, status=1, stderr=invalid, timeout=60)
    with path.open("wb") as stream:
        stream.write(head)
        stream.truncate(24 * 1024 * 1024)
    assert not run(command, status=1, stderr=invalid, timeout=60)
    with path.open("ab") as stream:
        stream.write(b"x")
    assert not run(command, status=1, stderr=unreadable, timeout=60)
    print("Verified manifest limits and compared tree packs with Git")


def entries(git, run, repo):
    empty = git("mktree").strip()
    previous = git("commit-tree", empty, data=b"initial").strip()
    blob = git("hash-object", "-w", "--stdin", data=b"run").strip()
    regular = git("hash-object", "-w", "--stdin", data=b"left\0right\xff").strip()
    child = git("mktree", "-z", data=(
        b"100755 blob " + blob + b"\trun\n\t\xff\0" +
        b"120000 blob " + blob + b"\tlink\0" +
        b"160000 commit " + previous + b"\tproject\0")).strip()
    tree = git("mktree", "-z", data=(
        b"040000 tree " + child + b"\tdir\0" +
        b"040000 tree " + empty + b"\tempty\0" +
        b"100644 blob " + regular + b"\tdir.txt\0")).strip()
    tip = git("commit-tree", tree, "-p", previous, data=b"files").strip()
    git("update-ref", "refs/heads/main", tip)
    git("tag", "-a", "-m", "Listing", "saved", tip)
    tag = git("rev-parse", "saved").strip()

    git("update-ref", "refs/heads/old", previous)

    def annotate(name, target):
        git("-c", "advice.nestedTag=false", "tag", "-a", "-m", name, name, target)
        return git("rev-parse", "refs/tags/" + name).strip()

    leaf = annotate("asset", blob)
    folder = annotate("folder", child)
    nested = annotate("nested", leaf)
    for cmd in ("check-peel-pin", "shallow-peel-pin"):
        assert not run(cmd, tag, repo, failure=b"Check")
    assert not run("peel-pin", "HEAD", repo, failure=b"40 lowercase")
    assert not run("peel-pin", nested, repo, "extra", failure=b"Check")
    assert not run("peel-pin", "1" * 40, repo, failure=b"object is missing")

    invalid_short_ids(run, "short-id", blob, repo)

    def abbreviation(oid, digits):
        return run("short-id", oid, str(digits), repo)

    def matches(prefix):
        expected = git("rev-parse", b"--disambiguate=" + prefix)
        assert run("matching-ids", prefix, repo) == expected, prefix

    loose = repo / "objects" / blob[:2].decode() / blob[2:].decode()
    data = loose.read_bytes()
    for bad in ("", "a", "abc", "ABCD", "0" * 41, "012x"):
        assert not run("matching-ids", bad, repo, failure=b"4 to 40")
    for bad in ("check-matching-ids", "shallow-matching-ids"):
        assert not run(bad, blob, repo, failure=b"Check")
    assert not run("matching-ids", blob, repo, "extra", failure=b"Check")

    for command in ("shallow-entry", "check-entry-pin"):
        assert not run(command, tip, repo, "path=dir", failure=b"Check")
    assert not run("entry-pin", "HEAD", repo, "path=dir", failure=b"40 lowercase")
    assert not run("entry", "HEAD", repo, "dir", failure=b"path=PATH")
    assert not run("entry-pin", tip, repo, "path=dir", "extra", failure=b"Check")
    for path in ("", "dir/..", "dir/link/sub", "dir/project/sub"):
        assert not run("entry", "HEAD", repo, "path=" + path, failure=b"path=PATH")
    assert not run("entry", "HEAD", repo, "path=absent", failure=b"path does not exist")

    for cmd in ("check-parse-pin", "shallow-parse-pin"):
        assert not run(cmd, tip, repo, failure=b"Check")
    assert not run("parse-pin", "HEAD", repo, failure=b"40 lowercase")
    assert not run("parse-pin", blob, repo, "extra", failure=b"Check")
    assert not run("parse-pin", "0" * 40, repo, failure=b"all zeros")
    assert not run("parse-pin", "1" * 40, repo, failure=b"object is missing")
    assert not run("leaves-pin", "HEAD", repo, failure=b"40 lowercase")
    assert not run("leaves", "HEAD", repo, "extra", failure=b"Check")
    for cmd in ("check-leaves", "shallow-leaves-pin"):
        assert not run(cmd, tip, repo, failure=b"Check")

    def literal(prefix, extra, cwd):
        def read(cmd, root, *args, **kw):
            return run(prefix + "tree-" + cmd, root, *extra, *args, cwd=cwd, **kw)

        for root in (tree, child, empty):
            assert read("leaves", root) == listing(git("ls-tree", "-rz", root))
            assert read("entries", root, "dir=") == listing(git("ls-tree", "-z", root))
            for row in git("ls-tree", "-rtz", root).split(b"\0")[:-1]:
                meta, path = row.split(b"\t", 1)
                mode, kind, oid = meta.split()
                arg = b"path=" + path
                assert read("entry", root, arg) == mode + b" " + oid + b"\n"
                if kind == b"tree":
                    expected = listing(git("ls-tree", "-z", oid))
                    assert read("entries", root, b"dir=" + path) == expected
                if mode in (b"100644", b"100755"):
                    assert read("file", root, arg) == git("cat-file", "blob", oid)
                else:
                    assert not read("file", root, arg, failure=b"regular or executable")
        for cmd, suffix in (("leaves", []), ("entries", ["dir="]),
                            ("entry", ["path=dir"]), ("file", ["path=dir.txt"])):
            op = prefix + "tree-" + cmd
            args = [tree, *extra, *suffix]
            for case in ((op, *args[:-1]), (op, *args, "extra"),
                         ("check-" + op, *args), ("shallow-" + op, *args)):
                assert not run(*case, cwd=cwd, failure=b"Check the operation")
            assert not read(cmd, "HEAD", *suffix, failure=b"40 lowercase")
            assert not read(cmd, folder, *suffix, failure=b"Unsupported")
        assert not read("file", tree, "dir=dir", failure=b"path=PATH")
        assert not read("entry", tree, "path=../a", failure=b"path=PATH")
        assert not read("entries", tree, "path=dir", failure=b"dir=PATH")

    with tempfile.TemporaryDirectory() as tmp:
        assert not run("pack-tree-leaves", "HEAD", cwd=tmp, failure=b"40 lowercase")
        assert not run("pack-tree-entries", tree, "path=dir", cwd=tmp, failure=b"dir=PATH")
        assert not run("pack-tree-leaves", tree, cwd=tmp, failure=b"Cannot read objects.pack")
        pack = Path(tmp) / "objects.pack"
        pack.write_bytes(b"bad")
        assert not run("pack-tree-leaves", tree, cwd=tmp, failure=b"malformed")
        ids = (tree, child, empty, regular, blob, folder)
        pack.write_bytes(git("pack-objects", "--stdout", data=b"\n".join(ids) + b"\n"))
        literal("pack-", [], tmp)

    def verify():
        assert run("parse-pin", tip, repo) == git("rev-parse", tip + b"^{tree}")
        target = git("cat-file", "tag", tag).split(b"\n", 1)[0]
        assert run("parse-pin", tag, repo) == target.split(b" ", 1)[1] + b"\n"
        assert run("parse-pin", blob, repo) == git("cat-file", "-s", blob)
        for oid in (tip, child, blob, tag, leaf, folder, nested):
            expected = git("rev-parse", "--verify", oid + b"^{}")
            assert run("peel-pin", oid, repo) == expected
        recursive = listing(git("ls-tree", "-rz", tip))
        assert not run("leaves", "refs/heads/old", repo)
        assert run("leaves", "HEAD", repo) == recursive
        assert run("leaves", "refs/tags/saved", repo) == recursive
        assert run("leaves-pin", tag, repo) == recursive
        assert not run("leaves-pin", previous, repo)
        assert not run("leaves-pin", tree, repo, failure=b"Unsupported")
        for row in git("ls-tree", "-rtz", tip).split(b"\0")[:-1]:
            meta, path = row.split(b"\t", 1)
            mode, _, oid = meta.split()
            expected = mode + b" " + oid + b"\n"
            for name in ("HEAD", "refs/tags/saved"):
                assert run("entry", name, repo, b"path=" + path) == expected
            for pin in (tag, tip):
                assert run("entry-pin", pin, repo, b"path=" + path) == expected
        for oid in (tip, child, tag, blob, previous):
            for digits in (4, 5, 39, 40):
                matches(oid[:digits])
                assert abbreviation(oid, digits) == git("rev-parse", f"--short={digits}", oid)
        matches(b"00000000")
        assert not run("entry", "refs/heads/old", repo, "path=dir", failure=b"path does not exist")
        assert not run("entries", "refs/heads/old", repo, "dir=")
        assert not run("entries-pin", previous, repo, "dir=")
        assert not run("entries", tip, repo, "dir=", failure=b"ref is missing")
        assert not run("entries-pin", blob, repo, "dir=", failure=b"Unsupported")
        expected_tip = git("rev-parse", "--short=4", tip)
        head = repo / "HEAD"
        saved = head.read_bytes()
        direct = listing(git("ls-tree", "-z", tree))
        head.write_bytes(b"invalid")
        assert run("tree-leaves", tree, repo) == recursive
        assert run("tree-entries", tree, repo, "dir=") == direct
        assert run("tree-entry", tree, repo, "path=dir") == b"040000 " + child + b"\n"
        assert run("tree-file", tree, repo, "path=dir.txt") == b"left\0right\xff"
        assert abbreviation(tip, 4) == expected_tip
        assert not run("entries", "HEAD", repo, "dir=", failure=b"malformed")
        assert run("parse-pin", tip, repo) == tree + b"\n"
        assert run("peel-pin", nested, repo) == blob + b"\n"
        assert not run("leaves", "HEAD", repo, failure=b"malformed")
        assert run("leaves-pin", tip, repo) == recursive
        assert run("entry-pin", tip, repo, "path=dir") == b"040000 " + child + b"\n"
        assert run("entries-pin", tip, repo, "dir=")
        assert run("matching-ids", tip, repo) == tip + b"\n"
        head.write_bytes(saved)
        for path in (b"", b"dir", b"empty"):
            expected = listing(git("ls-tree", "-z", tip + b":" + path))
            directory = git("rev-parse", tip + b":" + path).strip()
            assert run("parse-pin", directory, repo) == expected
            for name in ("HEAD", "refs/tags/saved"):
                actual = run("entries", name, repo, b"dir=" + path)
                assert actual == expected, (name, path, actual, expected)
                (repo.parent / "tree.entries").write_bytes(actual)
                assert run("make-tree") == git("cat-file", "tree", directory)
            for oid in (tip, tag):
                assert run("entries-pin", oid, repo, b"dir=" + path) == expected

    # Rebuilding from leaves drops the empty subdirectory.
    rebuilt = git("mktree", "-z", data=(
        b"040000 tree " + child + b"\tdir\0" +
        b"100644 blob " + regular + b"\tdir.txt\0")).strip()
    assert rebuilt != tree
    leaves = run("leaves", "HEAD", repo)
    assert leaves == listing(git("ls-tree", "-rz", tip))
    reverse = b"\0".join(reversed(leaves[:-1].split(b"\0"))) + b"\0"
    for manifest in (leaves, reverse):
        (repo.parent / "tree.paths").write_bytes(manifest)
        check_tree_pack(git, run("make-trees"), rebuilt)

    literal("", [repo], repo.parent)
    verify()
    git("repack", "-ad")
    git("prune-packed")
    verify()
    literal("", [repo], repo.parent)
    assert not loose.exists()
    loose.parent.mkdir(exist_ok=True)
    # A stale loose name can extend the abbreviation of a packed object.
    sibling = loose.name[:-1] + ("1" if loose.name.endswith("0") else "0")
    other = blob[:2] + sibling.encode()
    for n in ("4", "39", "40"):
        assert not run("short-id", other, n, repo, failure=b"object is missing")
    loose.with_name(sibling).write_bytes(b"bad")
    for key in (blob, other):
        for digits in (39, 40):
            assert abbreviation(key, digits) == key + b"\n"
    loose.with_name(sibling).unlink()
    expected = git("rev-parse", "--short=4", blob)
    loose.write_bytes(data)
    assert abbreviation(blob, 4) == expected
    loose.with_name(sibling).write_bytes(b"bad")
    loose.with_name(loose.name[:-1] + "x").write_bytes(b"bad")
    matches(blob[:5])
    matches(blob[:39])
    matches(blob)
    print("Verified object names against git rev-parse --disambiguate")
    for path in ("dir.txt", "dir/project", "dir/link", "dir/link/x", ".."):
        assert not run("entries", "HEAD", repo, "dir=" + path, failure=b"dir=PATH")
    assert not run("entries", "HEAD", repo, "dir", failure=b"dir=PATH")
    assert not run("entries", "HEAD", repo, "dir=x", failure=b"path does not exist")
    assert not run("entries-pin", "HEAD", repo, "dir=", failure=b"40 lowercase")
    for cmd in ("check-entries", "shallow-entries-pin"):
        assert not run(cmd, tip, repo, "dir=", failure=b"Check")
    for kind in ("tree", "tag", "commit"):
        oid = git("hash-object", "--literally", "-t", kind, "-w", "--stdin",
                  data=b"bad").strip()
        assert not run("parse-pin", oid, repo, failure=b"malformed")
        assert run("object-pin", oid, repo) == kind.encode() + b" 3\nbad"
        record = oid + b" " + kind.encode() + b" 3\nbad\n"
        assert run("objects-pin", repo, oid, oid) == record * 2
    wrong = b"object " + blob + b"\ntype tree\ntag invalid\n\nnote"
    bad = git("hash-object", "--literally", "-t", "tag", "-w", "--stdin",
              data=wrong).strip()
    assert not run("peel-pin", bad, repo, failure=b"malformed")
    print("Verified parsed and peeled objects and immediate and recursive listings against Git")
    return (("blob", blob), ("tree", tree), ("commit", tip), ("tag", tag))


def loose_file(directory, git, run):
    work = directory / "loose-input"
    work.mkdir()
    store = Path(os.fsdecode(git("rev-parse", "--absolute-git-dir").strip()))
    blob = git("hash-object", "-w", "--stdin", data=b"\0\xffhi").strip()
    other = git("hash-object", "-w", "--stdin", data=b"other").strip()
    child = git("mktree", data=b"100755 blob " + blob + b"\tf\n").strip()
    root = git("mktree", data=b"100644 blob " + blob + b"\t--ponyhelp\n"
               + b"040000 tree " + child + b"\td\n"
               + b"100644 blob " + other + b"\tg\n").strip()
    parent = git("commit-tree", root, data=b"base").strip()
    tip = git("commit-tree", root, "-p", parent, data=b"tip").strip()
    git("tag", "-a", "-m", "note", "v1", tip)
    note = git("rev-parse", "refs/tags/v1").strip()

    def source(oid):
        text = oid.decode()
        return (store / "objects" / text[:2] / text[2:]).read_bytes()

    def dest(oid):
        return work / (oid.decode() + ".zlib")

    for oid in (note, tip, root, child, blob):
        dest(oid).write_bytes(source(oid))
    op = "loose-file"
    path = "path=d/f"
    args = (tip, path, root, child, blob)
    expected = git("cat-file", "blob", tip + b":d/f")
    assert run(op, *args, cwd=work) == expected
    assert run(op, tip, "path=--ponyhelp", root, blob, cwd=work) == expected
    for bad in ("d/f", "path="):
        assert not run(op, tip, bad, root, child, blob, cwd=work, failure=b"path=PATH")
    assert run(op, note, path, blob, child, root, tip, cwd=work) == expected
    for bad in ((op,), (op, tip), ("check-" + op, *args), ("shallow-" + op, *args)):
        assert not run(*bad, cwd=work, failure=b"Check the operation")
    for bad in (b"0" * 40, b"A" * 40, tip[:-1], tip + b"1"):
        assert not run(op, bad, path, cwd=work, failure=b"40 lowercase")
        assert not run(op, *args, bad, cwd=work, failure=b"40 lowercase")
    for missing in ((tip, path), (note, path, root), args[:-1], (tip, path, root, blob)):
        assert not run(op, *missing, cwd=work, failure=b"object is missing")
    assert not run(op, tip, "path=missing", root, cwd=work, failure=b"path does not exist")
    extras = []
    for i in range(1021):
        payload = str(i).encode()
        raw = b"blob %d" % len(payload) + b"\0" + payload
        oid = hashlib.sha1(raw).hexdigest().encode()
        dest(oid).write_bytes(zlib.compress(raw))
        extras.append(oid)
    assert run(op, *args, *extras[:-1], cwd=work) == expected
    dest(extras[-1]).unlink()
    assert not run(op, *args, *extras, cwd=work, failure=b"Check the operation")
    assert not run(op, tip, "path=d", root, child, cwd=work,
                   failure=b"regular or executable")
    for repeated in (tip, child):
        assert not run(op, *args, repeated, cwd=work, failure=b"distinct")
    unreadable = b"Cannot read a loose object"
    malformed = b"Cannot decode a loose object"
    assert not run(op, *args, other, cwd=work, failure=unreadable)
    dest(other).write_bytes(source(blob))
    assert not run(op, *args, other, cwd=work, failure=b"does not match")
    dest(other).write_bytes(source(other)[:-1])
    assert not run(op, *args, other, cwd=work, failure=malformed)
    with dest(other).open("wb") as stream:
        stream.truncate(67_108_864 - len(source(tip)))
    assert not run(op, tip, path, other, cwd=work, failure=malformed, timeout=60)
    with dest(other).open("ab") as stream:
        stream.write(b"x")
    assert not run(op, tip, path, other, cwd=work, failure=unreadable)
    print("Verified an in-memory selection of loose objects against Git")


def loose_objects(directory, git, run, object_ids):
    source = directory / "loose-from-git"
    dest = directory / "loose-from-pony"
    for store in (source, dest):
        git("init", "--bare", "-q", "--object-format=sha1", store)
    encode, decode = "encode-loose", "decode-loose"
    body = directory / "object.body"
    data = directory / "object.zlib"
    assert not run(decode, failure=b"Cannot decode object.zlib")
    for kind, oid in object_ids:
        content = git("cat-file", kind, oid)
        name = oid.decode()
        path = Path("objects") / name[:2] / name[2:]
        saved = git("--git-dir", source, "hash-object", "-w", "-t", kind,
                    "--stdin", data=content)
        assert saved == oid + b"\n"
        data.write_bytes((source / path).read_bytes())
        assert run(decode) == kind.encode() + b" %d\n" % len(content) + content
        body.write_bytes(content)
        encoded = run(encode, kind)
        stream = zlib.decompressobj()
        expected = kind.encode() + b" %d\0" % len(content) + content
        assert stream.decompress(encoded) == expected
        assert stream.eof and not stream.unused_data
        (dest / path).parent.mkdir(exist_ok=True)
        (dest / path).write_bytes(encoded)
        assert git("--git-dir", dest, "cat-file", kind, oid) == content
    for prefix in ("check-", "shallow-"):
        assert not run(prefix + encode, "blob", failure=b"Run encode-loose")
        assert not run(prefix + decode, failure=b"Run decode-loose")
    for args in ((), ("Blob",), ("blob", "extra")):
        assert not run(encode, *args, failure=b"Run encode-loose")
    assert not run(decode, "extra", failure=b"Run decode-loose")
    data.write_bytes(encoded + b"!")
    assert not run(decode, failure=b"Cannot decode object.zlib")
    # A body at the input limit can exceed the output limit after compression.
    body.write_bytes(hashlib.shake_128(b"loose").digest(67_108_864))
    assert not run(encode, "blob", failure=b"compressed object exceeds 64 MiB", timeout=90)
    print("Verified loose objects against Git and zlib")


def hash_object(directory, git, run, object_ids):
    path = directory / "object.body"
    failed = b"Cannot read object.body. The limit is 64 MiB."
    usage = b"hash-object with blob, tree, commit or tag"
    assert not run("hash-object", "blob", failure=failed)
    for kind, oid in object_ids:
        path.write_bytes(git("cat-file", kind, oid))
        assert run("hash-object", kind) == oid + b"\n"
        for size in (0, 1, 9, 10, 47, 48, 55, 56, 99, 100, 256):
            data = bytes(range(size))
            path.write_bytes(data)
            expected = git("hash-object", "-t", kind, "--literally", "--stdin", data=data)
            assert run("hash-object", kind) == expected, (kind, size)
    for op in ("check-hash-object", "shallow-hash-object"):
        assert not run(op, "blob", failure=usage)
    assert not run("hash-object", failure=usage)
    assert not run("hash-object", "Blob", failure=usage)
    assert not run("hash-object", "blob", "extra", failure=usage)
    with path.open("wb") as body:
        body.truncate(67_108_864)
    assert run("hash-object", "blob") == git("hash-object", "--no-filters", path)
    with path.open("ab") as body:
        body.write(b"x")
    assert not run("hash-object", "blob", failure=failed)
    path.unlink()
    print("Verified all four object kinds against git hash-object")


def commit_messages(git, run, repo):
    op = "local-message-pin"
    tree = git("mktree").strip()
    who = b"CI Bot <ci@example.org> 1700000000 +0000\n"
    header = b"tree " + tree + b"\nauthor " + who + b"committer " + who + b"\n"
    for msg in (b"", b"\n \t\r\n", b"\n a \nsecond\n\n\n b \n\n",
                b"\xff\n\x0b\n\nbody", b"a \r\n b\r\n\r\n\ttext\r\n", b"no LF",
                b"one\ntwo \t"):
        pin = git("hash-object", "-w", "-t", "commit", "--stdin", data=header + msg).strip()
        expected = git("show", "-s", "--encoding=none", "--format=format:%s%n%b", pin)
        assert run(op, pin, repo, stderr=b"") == expected
    assert not run(op, "HEAD", repo, failure=b"40 lowercase")
    assert not run(op, pin, repo, "extra", failure=b"Check")
    assert not run("check-" + op, pin, repo, failure=b"Check")
    print("Verified commit subjects and bodies against Git")


def commit_tree(directory, git, run):
    work = directory / "commit-input"
    work.mkdir()
    path = work / "commit.message"
    tree = git("mktree").strip()
    command = "commit-tree"
    unreadable = b"Cannot read commit.message"
    invalid = b"Invalid commit"
    shifted = "commit-tree-offsets"
    stored = "commit-tree-author"
    for op in (command, shifted, stored):
        for args in ((op,), ("check-" + op, tree), ("shallow-" + op, tree)):
            assert not run(*args, cwd=work, failure=b"Check the operation")
        assert not run(op, tree, cwd=work, failure=unreadable)

    def compare(msg, *parents, operation=command, dates=None):
        args = [arg for parent in parents for arg in ("-p", parent)]
        oid = git(command, tree, *args, data=msg, dates=dates).strip()
        path.write_bytes(msg)
        actual = run(operation, tree, *parents, cwd=work)
        assert actual == git("cat-file", "commit", oid)
        assert oid == git("hash-object", "-t", "commit", "--stdin", data=actual).strip()
        return oid

    root = compare(b"first")
    author = work / "commit.author"
    problem = b"Cannot read or parse commit.author.\n"
    assert not run(stored, tree, cwd=work, status=1, stderr=problem)
    value = b"Alice Example <alice@example.org> 1700000123 -0330"
    author.write_bytes(value)
    compare(b"copy\n", root, operation=stored,
            dates={"GIT_AUTHOR_DATE": "1700000123 -0330",
                   "GIT_AUTHOR_NAME": "Alice Example", "GIT_AUTHOR_EMAIL": "alice@example.org"})
    # Git can normalize -0000 to +0000 in commit-tree. Compare the raw object.
    minus = value[:-5] + b"-0000"
    author.write_bytes(minus)
    expected = (b"tree " + tree + b"\nauthor " + minus +
                b"\ncommitter CI Bot <ci@example.org> 1700000000 +0000\n\ncopy\n")
    pin = git("hash-object", "-w", "-t", "commit", "--stdin", data=expected).strip()
    assert run(stored, tree, cwd=work, stderr=b"") == git("cat-file", "commit", pin)
    maximum = b"A" * 1024 + b" <" + b"b" * 1024 + b"> 18446744073709551615 -2359"
    assert len(maximum) == 2078
    author.write_bytes(maximum)
    assert run(stored, tree, cwd=work, stderr=b"") == expected.replace(minus, maximum)
    for invalid_author in (b"", maximum + b"x", value + b"\n", value + b"\ncommitter " + value,
                           b"Bad <> 1 -0000", value[:-5] + b"+2460"):
        author.write_bytes(invalid_author)
        assert not run(stored, tree, cwd=work, status=1, stderr=problem)
    print("Verified stored author bytes and independent committer")
    dates = {"GIT_AUTHOR_DATE": "1700000000 -0330",
             "GIT_COMMITTER_DATE": "1700000000 +0545"}
    msg = b"\nleft\r\n"
    oid = compare(msg, root, operation=shifted, dates=dates)
    left = compare(msg, root)
    assert left != oid
    right = compare("right π\n\n".encode(), root)
    compare(b"merge", right, left)
    compare(b"reverse", left, right)
    for bad in (b"0" * 40, b"A" * 40, tree[:-1], tree + b"1"):
        for args in ((bad,), (tree, left, bad)):
            assert not run(command, *args, cwd=work, failure=b"40 lowercase")
    assert not run(command, tree, left, right, left, cwd=work, failure=invalid)
    for msg in (b"", b"before\0after"):
        path.write_bytes(msg)
        assert not run(command, tree, cwd=work, failure=invalid)

    who = b"CI Bot <ci@example.org> 1700000000 +0000\n"
    header = b"tree " + tree + b"\nauthor " + who + b"committer " + who + b"\n"
    # commit-tree can recode invalid UTF-8. Hash these bytes directly.
    path.write_bytes(b"\xff")
    oid = git("hash-object", "-w", "-t", "commit", "--stdin", data=header + b"\xff")
    assert run(command, tree, cwd=work) == git("cat-file", "commit", oid.strip())

    limit = 67_108_864
    path.write_bytes(b"x" * (limit - len(header)))
    result = run(command, tree, cwd=work, timeout=90)
    assert len(result) == limit and result.startswith(header)
    assert result.count(b"x", len(header)) == limit - len(header)
    del result
    with path.open("ab") as stream:
        stream.write(b"x")
    assert not run(command, tree, cwd=work, failure=invalid, timeout=60)
    with path.open("ab") as stream:
        stream.write(b"x" * len(header))
    assert not run(command, tree, cwd=work, failure=unreadable)
    print("Verified commit construction against Git")


def make_tag(directory, git, run):
    work = directory / "tag-input"
    work.mkdir()
    path = work / "tag.message"
    blob = git("hash-object", "-w", "--stdin", data=b"value").strip()
    tree = git("mktree").strip()
    commit = git("commit-tree", tree, data=b"base").strip()
    command = "make-tag"
    full = "refs/tags/test"
    args = (command, "blob", blob, full)
    unreadable = b"Cannot read tag.message"
    invalid = b"Invalid tag"
    assert not run(*args, cwd=work, failure=unreadable)

    def compare(kind, target, name, msg):
        git("-c", "advice.nestedTag=false", "tag", "-a", "--cleanup=verbatim",
            "-F", "-", name, target, data=msg)
        ref = "refs/tags/" + name
        oid = git("rev-parse", ref).strip()
        path.write_bytes(msg)
        actual = run(command, kind, target, ref, cwd=work)
        assert actual == git("cat-file", "tag", oid)
        assert oid == git("hash-object", "-t", "tag", "--stdin", data=actual).strip()
        return oid

    inner = compare("blob", blob, "objects/v1", b"hello\x00\xff")
    compare("tag", inner, "v2", b"")
    compare("tree", tree, "refs/tags/v3", b"tree\n\n")
    compare("commit", commit, "v4", b"commit")
    for bad in (args[:-1], (*args, "x"), ("check-" + command, *args[1:]),
                ("shallow-" + command, *args[1:])):
        assert not run(*bad, cwd=work, failure=b"Check the operation")
    for bad in (b"0" * 40, b"A" * 40, blob[:-1], blob + b"1"):
        assert not run(command, "blob", bad, full, cwd=work, failure=b"40 lowercase")
    assert not run(command, "unknown", blob, full, cwd=work, failure=b"target kind")
    for bad in ("test", "refs/heads/test", "refs/tags/a.lock"):
        assert not run(command, "blob", blob, bad, cwd=work, failure=invalid)

    header = (b"object " + blob + b"\ntype blob\ntag test\n"
              b"tagger CI Bot <ci@example.org> 1700000000 +0000\n\n")
    limit = 67_108_864
    with path.open("wb") as stream:
        stream.truncate(limit - len(header))
    result = run(*args, cwd=work, timeout=90)
    assert len(result) == limit and result.startswith(header)
    assert result.count(b"\0", len(header)) == limit - len(header)
    del result
    for size in (limit - len(header) + 1, limit, limit + 1):
        with path.open("ab") as stream:
            stream.truncate(size)
        failure = invalid if size <= limit else unreadable
        assert not run(*args, cwd=work, failure=failure, timeout=60)
    print("Verified annotated tag construction against Git")


def merge_lines(directory, run, env):
    work = directory / "merge"
    work.mkdir()
    paths = [work / name for name in ("base", "left", "right")]
    for args in (("merge-lines", "extra"), ("check-merge-lines",), ("shallow-merge-lines",)):
        assert not run(*args, cwd=work, failure=b"Use merge-lines with no arguments.")

    def write(base, left, right):
        for path, data in zip(paths, (base, left, right)):
            path.write_bytes(data)

    def compare(base, left, right, conflict=False):
        write(base, left, right)
        result = subprocess.run(
            ["git", "merge-file", "-p", "left", "base", "right"],
            env=env, cwd=work, capture_output=True, timeout=15)
        assert result.returncode == int(conflict), result
        if conflict:
            assert not run("merge-lines", cwd=work, status=2,
                           stderr=b"The line changes conflict.\n")
        else:
            assert run("merge-lines", cwd=work, stderr=b"") == result.stdout

    compare(b"original\n", b"", b"")
    compare(b"", b"new", b"")
    compare(b"a\nb\nc\n", b"x\nb\nc\n", b"a\nb\ny")
    compare(b"a\nb\nc\n", b"b\nc\n", b"a\nb\nc\nmore\n")
    compare(b"base\n", b"private\n", b"other\n", conflict=True)
    compare(b"a\nb\nc\n", b"x\nb\nprivate\n", b"a\nb\nother\n", conflict=True)
    compare(b"a\nb\n", b"x\nb\n", b"a\ny\n", conflict=True)
    compare(b"a\n", b"x\na\n", b"y\na\n", conflict=True)
    middle = b"<<<<<<< left\n\x00\xff\r\n"
    write(b"a\n" + middle + b"b\n", b"x\n" + middle + b"b\n", b"a\n" + middle + b"y")
    assert run("merge-lines", cwd=work, stderr=b"") == b"x\n" + middle + b"y"

    unreadable = b"Cannot read base, left or right. The limit is 16 MiB each.\n"
    for path in paths:
        path.unlink()
        assert not run("merge-lines", cwd=work, status=1, stderr=unreadable)
        with path.open("wb") as stream:
            stream.truncate(16_777_217)
        assert not run("merge-lines", cwd=work, status=1, stderr=unreadable)
        path.write_bytes(b"")
    write(b"a\n", b"a\n", b"b\n" * 2050)
    assert not run("merge-lines", cwd=work, status=1, stderr=b"Line merge exceeded a limit.\n")
    print("Verified three-way line merges against git merge-file")


def line_changes(directory, run, env):
    before = directory / "before"
    after = directory / "after"
    patch = directory / "hunks"
    invalid = b"Cannot apply hunks. Check format, base and limits.\n"
    for op, source in (("apply-hunks", before), ("reverse-hunks", after)):
        usage = f"Use {op} with no arguments.\n".encode()
        unreadable = f"Cannot read {source.name} or hunks. Limits are 16 and 40 MiB.\n".encode()
        for args in (("check-" + op,), ("shallow-" + op,), (op, "extra")):
            assert not run(*args, status=1, stderr=usage)
        for path, limit in ((source, 16), (patch, 40)):
            source.write_bytes(b"")
            patch.write_bytes(b"")
            path.unlink()
            assert not run(op, status=1, stderr=unreadable)
            with path.open("wb") as stream:
                stream.truncate(limit * 1024 * 1024 + 1)
            assert not run(op, status=1, stderr=unreadable)
    after.write_bytes(b"b\n")
    patch.write_bytes(b"@@ -1 +1 @@\n-private\n+b\n@@ -2 +2 @@\n")
    assert not run("reverse-hunks", status=1, stderr=invalid)
    after.unlink()
    command = "apply-hunks"
    before.write_bytes(b"a\n")
    patch.write_bytes(b"@@ -1 +1 @@\n-a\n+private\n@@ -2 +2 @@\n")
    assert not run(command, status=1, stderr=invalid)
    long = b"x" * (16_777_216 - 1) + b"\n"
    before.write_bytes(long)
    patch.write_bytes(b"@@ -1 +1 @@\n-" + long + b"+short\n")
    assert run(command, stderr=b"", timeout=60) == b"short\n"
    before.unlink()
    after.write_bytes(long)
    patch.write_bytes(b"@@ -1 +1 @@\n-short\n+" + long)
    assert run("reverse-hunks", stderr=b"", timeout=60) == b"short\n"
    with after.open("r+b") as stream:
        stream.seek(-2, 2)
        stream.write(b"y")
    assert not run("reverse-hunks", status=1, stderr=invalid, timeout=60)
    after.unlink()
    failed = b"Cannot read before or after"
    for command in ("diff-lines", "diff-hunks", "diff-stat", "diff-check", "diff-numstat"):
        usage = b"Use " + command.encode()
        for args in ((command, "extra"), ("check-" + command,), ("shallow-" + command,)):
            assert not run(*args, failure=usage)
        after.write_bytes(b"")
        assert not run(command, failure=failed)
        after.unlink()
        before.write_bytes(b"")
        assert not run(command, failure=failed)
        before.unlink()

    def check_lines(a, b):
        before.write_bytes(a)
        after.write_bytes(b)
        checked = subprocess.run(
            ["git", "diff", "--no-index", "--check", "--no-color", "--", "before", "after"],
            env={**env, "LC_ALL": "C"}, cwd=directory, capture_output=True, timeout=15)
        assert checked.returncode in (0, 1, 2, 3) and not checked.stderr, checked
        findings = {}
        for row in checked.stdout.split(b"\n"):
            if not row or row.startswith(b"+"):
                continue
            path, line, errors = row.split(b":", 2)
            assert path == b"after", row
            flags = findings.setdefault(int(line) - 1, set())
            for message in errors.strip().rstrip(b".").split(b", "):
                flags.add({b"trailing whitespace": b"trailing",
                           b"space before tab in indent": b"indent",
                           b"leftover conflict marker": b"marker",
                           b"new blank line at EOF": b"blank"}[message])
        expected = bytearray()
        for offset, flags in sorted(findings.items()):
            expected.extend(str(offset).encode())
            for flag in (b"trailing", b"indent", b"marker", b"blank"):
                if flag in flags:
                    expected.extend(b" " + flag)
            expected.extend(b"\n")
        actual = run("diff-check", stderr=b"")
        assert actual == expected, (actual, expected)

    for a, b in ((b"same \n", b"same \n"), (b"gone \n", b""),
                 (b"", b" \tprivate \n \t\nend\n"),
                 (b"one\n", b"one\n\n"),
                 (b"bad \nend\n", b"bad \nx\t\nend\n \tprivate"),
                 (b"", b"<<<<<<< ours\n||||||| base\n=======\n>>>>>>> theirs\n"),
                 (b"", b" x \ttext\n<<<<<<<< other\n>>>>>>> label\nend\r\n")):
        check_lines(a, b)
    before.write_bytes(b"")
    after.write_bytes(b"<<<<<<< ours \n \n")
    assert run("diff-check", stderr=b"") == b"0 trailing marker\n1 trailing blank\n"
    # Git versions disagree about unlabeled opening and closing markers.
    after.write_bytes(b"<<<<<<<\n>>>>>>>\n<<<<<<<\tname\n>>>>>>>\tname\n")
    assert not run("diff-check", stderr=b"")
    after.write_bytes(b"secret\x00 \n")
    assert run("diff-check", stderr=b"") == b"0 trailing\n"
    after.write_bytes(b"\n\n")
    assert run("diff-check", stderr=b"") == b"0 blank\n"
    print("Verified line diagnostics against git diff --check")

    def write_pair_and_check_numstat(a, b):
        before.write_bytes(a)
        after.write_bytes(b)
        result = subprocess.run(
            ["git", "diff", "--no-index", "--minimal", "--numstat", "--", "before", "after"],
            env=env, cwd=directory, capture_output=True, timeout=15)
        assert result.returncode == int(a != b) and not result.stderr, result
        expected = b""
        if a != b:
            added, deleted, path = result.stdout.split(b"\t", 2)
            assert path.endswith(b"\n")
            expected = added + b"\t" + deleted + b"\n"
        else:
            assert not result.stdout
        assert run("diff-numstat", stderr=b"") == expected

    for n in (0, 7999, 8000):
        content = b"x" * n + b"\0"
        write_pair_and_check_numstat(content, content)
        write_pair_and_check_numstat(b"", content)
        write_pair_and_check_numstat(content, b"new\nlines")
    print("Verified binary changes and text line counts against git diff --numstat")

    def coordinates(field):
        start, _, count = field[1:].partition(b",")
        size = int(count or b"1")
        # A zero-length range gives the number of preceding lines.
        return int(start) - int(size > 0), size

    def diff(context, changed):
        result = subprocess.run(
            ["git", "diff", "--no-index", "--text", "--minimal", "--no-indent-heuristic",
             "--no-color", f"-U{context}", "--", "before", "after"],
            env={**env, "LC_ALL": "C"}, cwd=directory, capture_output=True, timeout=15)
        assert result.returncode == int(changed), result
        return result.stdout.split(b"\n")

    def compare(a, b):
        write_pair_and_check_numstat(a, b)
        expected = bytearray()
        insertions = deletions = 0
        for row in diff(0, a != b):
            if row.startswith(b"@@ "):
                _, left, right, _ = row.split(b" ", 3)
                fields = (*coordinates(left), *coordinates(right))
                deletions += fields[1]
                insertions += fields[3]
                expected.extend(b"%d %d %d %d\n" % fields)
        assert run("diff-lines") == expected, (a, b, expected)
        result = subprocess.run(
            ["git", "diff", "--no-index", "--text", "--minimal", "--numstat",
             "--", "before", "after"],
            env=env, cwd=directory, capture_output=True, timeout=15)
        assert result.returncode == int(a != b), result
        counts = b"%d\t%d" % (insertions, deletions)
        if a == b:
            assert result.stdout == b""
        elif result.stdout.startswith(b"-\t-\t"):
            # Git can report binary numstat fields even with --text.
            # The zero-context hunk counts still include these lines.
            assert b"\0" in a or b"\0" in b
        else:
            assert result.stdout.startswith(counts + b"\t")
        assert run("diff-stat", stderr=b"") == counts + b"\n"

        hunks = []
        for row in diff(3, a != b):
            if row.startswith(b"@@ "):
                # Git can append a function heading after the range.
                row = row[:row.index(b" @@", 3) + 3]
            elif not hunks:
                continue
            hunks.append(row)
        rendered = run("diff-hunks")
        normalized = b"\n".join(hunks)
        assert rendered == normalized, (a, b)
        patch.write_bytes(normalized)
        assert run("apply-hunks", stderr=b"") == b
        assert run("reverse-hunks", stderr=b"") == a
        if rendered:
            target = directory / "replay"
            target.write_bytes(a)
            subprocess.run(
                ["git", "apply", "--unidiff-zero", "--whitespace=nowarn", "-"],
                input=b"--- a/replay\n+++ b/replay\n" + rendered,
                cwd=directory, env=env, check=True, timeout=15)
            assert target.read_bytes() == b
            subprocess.run(
                ["git", "apply", "-R", "--unidiff-zero", "--whitespace=nowarn", "-"],
                input=b"--- a/replay\n+++ b/replay\n" + rendered,
                cwd=directory, env=env, check=True, timeout=15)
            assert target.read_bytes() == a
            target.unlink()

    for n in (6, 7):
        gap = b"".join(b"item%d\n" % i for i in range(n))
        compare(b"a\n" + gap + b"b", b"x\ny\n" + gap + b"z")
    for a, b in ((b"", b""), (b"", b"\n\nunterminated"), (b"same", b"same"),
                 (b"a\nb\nc\nd\n", b"x\na\ny\nz\nc\n"),
                 (b"a\nb\n", b"a\nb"), (b"a\r\nb\n", b"a\nb\n"),
                 (b"x\np\x00\xff\n", b"x\np\x00\xfe\n")):
        compare(a, b)
        compare(b, a)
    compare(b"a\n" * 1024, b"b\n" * 1024)
    before.write_bytes(b"a\n" * 1025)
    for command in ("diff-lines", "diff-hunks", "diff-stat", "diff-check", "diff-numstat"):
        assert not run(command, failure=b"Line comparison exceeded a limit")
    with after.open("wb") as out:
        out.truncate(16_777_217)
    assert not run("diff-lines", failure=failed)
    assert not run("diff-hunks", failure=failed)
    assert not run("diff-stat", failure=failed)
    assert not run("diff-numstat", failure=failed)
    assert not run("diff-check", failure=failed)
    before.unlink()
    after.unlink()
    patch.unlink()
    print("Verified line changes against git diff and git apply")


def diff_fields(raw):
    fields = raw.split(b"\0")
    assert fields.pop() == b"" and len(fields) % 2 == 0
    expected = bytearray()
    for i in range(0, len(fields), 2):
        left, right, old, new, _ = fields[i][1:].split()
        for mode, oid in ((left, old), (right, new)):
            if mode != b"000000":
                expected.extend(mode + b" " + oid)
            expected.append(0)
        expected.extend(fields[i + 1] + b"\0")
    return expected


def git_index(git, scratch, manifest):
    target = Path(scratch) / "expected.index"
    assert not target.exists()
    git("update-index", "-z", "--index-info", data=manifest,
        dates={"GIT_INDEX_FILE": str(target), "GIT_INDEX_VERSION": "2"})
    return target.read_bytes()


def make_index_v4(directory, git, run):
    work = directory / "manifest-index-v4"
    work.mkdir()
    op = "make-index-v4"
    path = work / "tree.paths"
    path.write_bytes(b"")
    for args in (("check-" + op,), ("shallow-" + op,), (op, "extra")):
        assert not run(*args, cwd=work, failure=b"Check the operation")
    header = b"DIRC\0\0\0\4\0\0\0\0"
    assert run(op, cwd=work) == header + hashlib.sha1(header).digest()
    modes = [b"100644", b"100755", b"120000", b"160000"]
    names = [b"a", b"ab", b"ac", b"dir/\xff\t\n", b"dir/\xfe"]
    names.extend(bytes([97 + i]) * n for i, n in enumerate(
        (127, 128, 255, 256, 4095, 4096), start=4))
    names.append(b"z")
    records = [modes[i % 4] + b" " + b"%040x" % i + b"\t" + name + b"\0"
               for i, name in enumerate(names, start=1)]
    manifest = b"".join(reversed(records))
    path.write_bytes(manifest)
    target = work / "saved.index"
    settings = {"GIT_INDEX_FILE": str(target), "GIT_INDEX_VERSION": "4"}
    git("update-index", "-z", "--index-info", data=manifest, dates=settings)
    actual = run(op, cwd=work, stderr=b"")
    assert actual == target.read_bytes()
    assert run("read-index", cwd=work) == git("ls-files", "--stage", "-z", dates=settings)
    path.write_bytes(manifest + records[0])
    assert not run(op, cwd=work, failure=b"Invalid tree paths")
    print("Verified version 4 index bytes and entries against Git")


def make_index(directory, git, run):
    work = directory / "manifest-index"
    work.mkdir()
    path = work / "tree.paths"
    unreadable = b"Cannot read tree.paths. The limit is 24 MiB.\n"
    invalid = b"Invalid tree paths. Check paths, modes, IDs and limits.\n"
    for args in (("check-make-index",), ("shallow-make-index",), ("make-index", "extra")):
        assert not run(*args, cwd=work, failure=b"Check the operation")

    def encode(**kwargs):
        return run("make-index", cwd=work, timeout=90, **kwargs)

    assert not encode(status=1, stderr=unreadable)
    path.write_bytes(b"")
    header = b"DIRC\0\0\0\2\0\0\0\0"
    assert encode() == header + hashlib.sha1(header).digest()
    head = b"100644 " + b"1" * 40 + b"\t"
    first = head + b"private\0"
    for tail in (head + b"private.\0" + head + b"private/file\0", first, head + b"unfinished",
                 head + b"../bad\0", head.replace(b"100644", b"040000") + b"a\0",
                 head.replace(b"1" * 40, b"0" * 40) + b"a\0"):
        path.write_bytes(first + tail)
        assert not encode(status=1, stderr=invalid)
    path.write_bytes(b"".join(head + b"%06d\0" % i for i in range(100_001)))
    assert not encode(status=1, stderr=b"Supply at most 100,000 leaves.\n")
    with path.open("wb") as stream:
        stream.truncate(24 * 1024 * 1024 + 1)
    assert not encode(status=1, stderr=unreadable)

    # Header and checksum plus 4,032 padded records of 4,160 bytes
    # and one of 4,064 bytes fill the index exactly.
    manifest = b"".join(head + b"%04d" % i + b"x" * 4092 + b"\0" for i in range(4032))
    manifest += head + b"z" * 4001 + b"\0"
    path.write_bytes(manifest)
    expected = git_index(git, work, manifest)
    assert len(expected) == 16 * 1024 * 1024
    assert encode() == expected
    listing = git("ls-files", "--stage", "-z",
                  dates={"GIT_INDEX_FILE": str(work / "expected.index")})
    saved = work / "saved.index"
    saved.write_bytes(expected)
    assert run("read-index", cwd=work, timeout=90) == listing
    assert saved.read_bytes() == expected
    with saved.open("ab") as stream:
        stream.write(b"x")
    assert not run("read-index", cwd=work, failure=b"Cannot read saved.index")
    path.write_bytes(manifest[:-1] + b"z\0")
    assert not encode(status=1, stderr=invalid)
    print("Verified the manifest index size limit and compared index bytes with Git")


def build_index(git, run, repo, env, tip, tag, tree):
    dot = repo / ".git"
    prior = (dot / "index").read_bytes()
    data = run("build-index-pin", tip, dot)
    assert data[:8] == b"DIRC\0\0\0\2"
    assert data[-20:] == hashlib.sha1(data[:-20]).digest()
    assert run("build-index", "refs/tags/base", dot) == data
    assert run("build-index-pin", tag, dot) == data
    assert not run("build-index-pin", tree, dot, failure=b"Unsupported")
    assert not run("build-index-pin", "HEAD", dot, failure=b"40 lowercase")
    assert not run("build-index", "refs/heads/absent", dot, failure=b"ref is missing")
    assert not run("check-build-index", "refs/tags/base", dot, failure=b"Check")
    assert not run("shallow-build-index-pin", tip, dot, failure=b"Check")
    assert not run("build-index-pin", tip, dot, "extra", failure=b"Check")
    assert (dot / "index").read_bytes() == prior
    with as_link(dot / "index"):
        assert run("build-index-pin", tip, dot) == data
    (dot / "index").write_bytes(b"bad")
    assert run("build-index", "refs/tags/base", dot) == data
    assert run("build-index-pin", tip, dot) == data
    (dot / "index").write_bytes(prior)
    expected = bytearray()
    records = []
    for line in git("ls-tree", "-rz", tip).split(b"\0")[:-1]:
        info, path = line.split(b"\t", 1)
        mode, _, oid = info.split()
        records.append(mode + b" " + oid + b"\t" + path + b"\0")
        expected.extend(mode + b" " + oid + b" 0\t" + path + b"\0")
    with tempfile.TemporaryDirectory(dir=repo.parent) as tmp:
        path = Path(tmp) / "index"
        manifest = b"".join(reversed(records))
        (Path(tmp) / "tree.paths").write_bytes(manifest)
        fresh = run("make-index", cwd=tmp)
        assert fresh == data == git_index(git, tmp, b"".join(records))
        assert (dot / "index").read_bytes() == prior
        path.write_bytes(fresh)
        assert run("index", tmp) == expected
        assert run("staged-tree-id", tmp) == tree + b"\n"
        def scratch(*args):
            return subprocess.check_output(["git", *args], cwd=repo, timeout=15,
                                           env=dict(env, GIT_INDEX_FILE=str(path)))
        assert scratch("ls-files", "--stage", "-z") == expected
        assert scratch("write-tree", "--missing-ok").strip() == tree


def staging_index(git, run, repo, env):
    dot = repo / ".git"
    index = dot / "index"

    with tempfile.TemporaryDirectory() as tmp:
        saved = Path(tmp) / "saved.index"
        for args in (("check-read-index",), ("shallow-read-index",), ("read-index", "extra")):
            assert not run(*args, cwd=tmp, failure=b"Check the operation")
        assert not run("read-index", cwd=tmp, failure=b"Cannot read saved.index")
        header = b"DIRC\0\0\0\5\0\0\0\0"
        for bad in (b"", b"short", header + b"x" * 20):
            saved.write_bytes(bad)
            assert not run("read-index", cwd=tmp, failure=b"malformed")
        for unsupported in (header + hashlib.sha1(header).digest(), header + b"\0" * 20):
            saved.write_bytes(unsupported)
            assert not run("read-index", cwd=tmp, failure=b"Unsupported")

    def verify(version, conflict=False):
        git("update-index", "--index-version=" + str(version))
        data = index.read_bytes()
        assert data[:8] == b"DIRC" + version.to_bytes(4, "big")
        expected = git("ls-files", "--stage", "-z")
        assert run("index", dot) == expected
        with tempfile.TemporaryDirectory() as tmp:
            saved = Path(tmp) / "saved.index"
            saved.write_bytes(data)
            assert run("read-index", cwd=tmp) == expected
            assert saved.read_bytes() == data
        if conflict:
            assert not run("staged-tree-id", dot, failure=b"Unsupported")
            assert not run("staged-tree-pack", dot, failure=b"Unsupported")
        else:
            actual = run("staged-tree-id", dot)
            pack = run("staged-tree-pack", dot)
            assert index.read_bytes() == data
            assert actual == git("write-tree", "--missing-ok")
            check_tree_pack(git, pack, actual.strip())

    def compare(base, pin):
        raw = git("diff", "--cached", "--ita-invisible-in-index", "--raw",
                  "--no-renames", "--no-abbrev", "-z", base)
        assert run("diff-staged", pin, dot) == diff_fields(raw)

    assert not run("index", dot)
    assert run("staged-tree-id", dot) == git("mktree")
    check_tree_pack(git, run("staged-tree-pack", dot), git("mktree").strip())
    assert not index.exists()
    for args in ((), (dot, "extra")):
        assert not run("staged-tree-pack", *args, failure=b"Check")
    for command in ("check-staged-tree-pack", "shallow-staged-tree-pack"):
        assert not run(command, dot, failure=b"Check")
    for command in ("check-staged-tree-id", "shallow-staged-tree-id"):
        assert not run(command, dot, failure=b"Check")
    assert not run("staged-tree-id", dot, "extra", failure=b"Check")
    assert not run("diff-staged", "empty", dot)
    assert not run("diff-staged", "1" * 40, dot, failure=b"object is missing")
    assert not run("diff-staged", "HEAD", dot, failure=b"40 lowercase")
    for cmd in ("check-diff-staged", "shallow-diff-staged"):
        assert not run(cmd, "empty", dot, failure=b"Check")
    assert not run("diff-staged", "empty", dot, "extra", failure=b"Check")
    empty_tree = git("mktree").strip()
    with_directory = git("mktree", data=b"040000 tree " + empty_tree + b"\tempty\n").strip()
    with_empty = git("commit-tree", with_directory, data=b"empty directory").strip()
    git("read-tree", with_directory)
    assert not run("diff-staged", with_empty, dot)
    assert with_directory != empty_tree
    assert not git("ls-files", "--stage")
    assert run("staged-tree-id", dot) == empty_tree + b"\n"
    check_tree_pack(git, run("staged-tree-pack", dot), empty_tree)
    git("read-tree", "--empty")
    verify(2)
    blob = git("hash-object", "-w", "--stdin", data=b"file").strip()
    parent = git("commit-tree", git("mktree").strip(), data=b"initial").strip()
    rows = [
        b"100644 " + blob + b"\talso/a",
        b"100755 " + blob + b"\talso/b",
        b"100644 " + blob + b"\tbin/lib/a",
        b"100755 " + blob + b"\tbin/lib/b",
        b"100644 " + blob + b"\tbin/next",
        b"100755 " + blob + b"\tbin/run",
        b"120000 " + blob + b"\tlink",
        b"160000 " + parent + b"\tmodule",
        b"100644 " + blob + b"\tlong/" + (b"x" * 180),
        b"100644 " + blob + b"\traw/\xff\n\t",
    ]
    git("update-index", "-z", "--index-info", data=b"\0".join(rows) + b"\0")
    original = git("write-tree").strip()
    verify(2)
    compare(parent, "empty")
    tip = git("commit-tree", original, data=b"base").strip()
    git("tag", "-a", "base", "-m", "base", tip)
    tag = git("rev-parse", "refs/tags/base").strip()
    compare(tip, tag)
    verify(4)
    build_index(git, run, repo, env, tip, tag, original)
    index.unlink()
    assert run("diff-staged", tip, dot) == run("diff-pins", tip, parent, dot)
    other = git("hash-object", "-w", "--stdin", data=b"changed").strip()
    changes = [
        b"100644 " + other + b"\ta",
        b"100644 " + blob + b"\tbin/run",
        b"100644 " + blob + b"\tlink",
        b"100644 " + blob + b"\tlong",
        b"100644 " + other + b"\tmodule/child",
        b"100644 " + other + b"\traw/\xff\n\t",
        b"100644 " + other + b"\tz",
    ]
    git("update-index", "-z", "--index-info", data=b"\0".join(changes) + b"\0")
    compare(tip, tip)
    git("update-index", "--skip-worktree", "bin/run")
    git("update-index", "--assume-unchanged", "link")
    (repo / "future").write_bytes(b"intent")
    git("add", "-N", "future")
    verify(3)
    compare(parent, "empty")
    compare(tip, tag)
    verify(4)
    git("repack", "-adq")
    build_index(git, run, repo, env, tip, tag, original)
    compare(tip, tag)
    missing = git("hash-object", "--stdin", data=b"absent").strip()
    git("update-index", "--add", "--cacheinfo", "100644", missing, "missing")
    git("update-index", "--add", "--cacheinfo", "100644", missing, "unwritten/file")
    staged = run("staged-tree-id", dot).strip()
    original_index = index.read_bytes()
    inventory = git("cat-file", "--batch-all-objects", "--batch-check")
    pack = run("staged-tree-pack", dot)
    with tempfile.TemporaryDirectory() as tmp:
        (Path(tmp) / "objects.pack").write_bytes(pack)
        assert run("pack-tree-entry", staged, "path=a", cwd=tmp) == b"100644 " + other + b"\n"
        assert not run("pack-tree-file", staged, "path=a", cwd=tmp, failure=b"object is missing")
    assert index.read_bytes() == original_index
    assert git("cat-file", "--batch-all-objects", "--batch-check") == inventory
    assert not run("diff-trees", "empty", staged, dot, failure=b"object is missing")
    compare(tip, tip)
    empty = run("diff-staged", "empty", dot)
    tree = git("write-tree", "--missing-ok")
    assert tree == staged + b"\n"
    check_tree_pack(git, pack, staged)
    with as_link(index):
        assert run("diff-trees", "empty", staged, dot) == empty
    with as_link(dot / "objects"):
        assert not run("diff-trees", "empty", "empty", dot, failure=b"Cannot read")
        assert run("staged-tree-id", dot) == tree
        offline = run("staged-tree-pack", dot)
        assert not run("diff-staged", tip, dot, failure=b"Cannot read")
        assert run("diff-staged", "empty", dot) == empty
    check_tree_pack(git, offline, staged)
    clean = index.read_bytes()
    for stages in ((1,), (2,), (3,), (1, 2, 3)):
        index.write_bytes(clean)
        conflicts = b"".join(
            b"100644 " + blob + b" %d\tconflict\0" % stage for stage in stages)
        git("update-index", "-z", "--index-info", data=conflicts)
        verify(4, conflict=True)
        for base in ("empty", tip):
            assert not run("diff-staged", base, dot, failure=b"Unsupported")
    good = index.read_bytes()
    with as_link(index):
        assert not run("staged-tree-pack", dot, failure=b"Cannot read")
        assert not run("diff-staged", "empty", dot, failure=b"Cannot read")
        assert not run("index", dot, failure=b"Cannot read")
    with as_link(dot):
        assert not run("index", dot, failure=b"Cannot read")
    index.write_bytes(good[:-1] + bytes([good[-1] ^ 1]))
    assert not run("index", dot, failure=b"malformed")
    assert not run("staged-tree-id", dot, failure=b"malformed")
    assert not run("staged-tree-pack", dot, failure=b"malformed")
    assert not run("diff-staged", "empty", dot, failure=b"malformed")
    index.write_bytes(good[:-20] + bytes(20))
    assert not run("index", dot, failure=b"Unsupported")
    for extra in (0, 1):
        size = (16 << 20) + extra - 40
        header = b"DIRC" + (2).to_bytes(4, "big") + bytes(4)
        body = header + b"TEST" + size.to_bytes(4, "big") + bytes(size)
        index.write_bytes(body + hashlib.sha1(body).digest())
        assert not run("index", dot, failure=b"malformed" if extra else None)
    index.write_bytes(good)
    for command in ("check-index", "shallow-index"):
        assert not run(command, dot, failure=b"Check")
    assert not run("index", dot, "extra", failure=b"Check")
    git("update-index", "--split-index")
    assert not run("index", dot, failure=b"Unsupported")
    print("Verified staging indexes against Git")


def verify_range(git, local, upstream, output):
    verify_walk(git, local + b".." + upstream, output)


def verify_walk(git, revision, output):
    parents = git("rev-list", "--parents", revision)
    rows = [line.split() for line in parents.splitlines()]
    ids = output.splitlines()
    assert output == b"".join(oid + b"\n" for oid in ids)
    assert sorted(ids) == sorted(row[0] for row in rows)
    positions = {oid: i for i, oid in enumerate(ids)}
    for child, *links in rows:
        for parent in links:
            if parent in positions:
                assert positions[child] < positions[parent]


def merge_bases(git, run, repo, env):
    tree = git("mktree").strip()

    def commit(label, *parents, timestamp=1700000000):
        args = [arg for parent in parents for arg in ("-p", parent)]
        dates = dict(env, GIT_COMMITTER_DATE=f"{timestamp} +0000")
        return subprocess.check_output(
            ["git", "commit-tree", tree, *args], input=label, cwd=repo,
            env=dates, timeout=15).strip()

    # The newest timestamp belongs to the oldest common ancestor.
    root = commit(b"root", timestamp=1700000040)
    a = commit(b"a", root, timestamp=1700000030)
    b = commit(b"b", root, timestamp=1700000020)
    c = commit(b"c", root, timestamp=1700000010)
    intermediate = commit(b"intermediate", b)
    left = commit(b"left", a, intermediate, c)
    right = commit(b"right", c, a, b)
    later = commit(b"later", left, right)
    orphan = commit(b"orphan")
    git("update-ref", "refs/heads/main", later)
    git("update-ref", "refs/heads/other", orphan)
    git("tag", "-a", "saved", "-m", "saved", right)
    tag = git("rev-parse", "saved").strip()

    def verify():
        for name in ("HEAD", "refs/tags/saved"):
            verify_walk(git, name, run("reachable", name, repo))
        for pin in (root, later, tag):
            verify_walk(git, pin, run("reachable-pin", pin, repo))
        checked = set()
        for x, y in ((left, tag), (tag, left), (right, tag), (left, a),
                     (root, later), (a, b), (left, right), (later, left),
                     (later, orphan)):
            reference = subprocess.run(
                ["git", "merge-base", "--all", x, y], cwd=repo, env=env,
                capture_output=True, timeout=15)
            assert reference.returncode == (1 if y == orphan else 0)
            expected = sorted(reference.stdout.splitlines(keepends=True))
            actual = run("merge-bases", x, y, repo)
            assert sorted(actual.splitlines(keepends=True)) == expected, (x, y, actual)

            for local, upstream in ((x, y), (y, x)):
                if (local, upstream) in checked:
                    continue
                checked.add((local, upstream))
                counts = git("rev-list", "--left-right", "--count",
                             local + b"..." + upstream)
                assert run("ahead-behind", local, upstream, repo) == counts.replace(b"\t", b" ")

                verify_range(git, local, upstream, run("commit-range", local, upstream, repo))

    verify()
    git("repack", "-ad")
    verify()
    for cmd, target in (("reachable", "HEAD"), ("reachable-pin", tag)):
        for args in ((cmd, target), (cmd, target, repo, "extra"),
                     ("check-" + cmd, target, repo), ("shallow-" + cmd, target, repo)):
            assert not run(*args, failure=b"Check the operation")
    assert not run("reachable", "refs/heads/absent", repo, failure=b"ref is missing")
    assert not run("reachable-pin", "HEAD", repo, failure=b"40 lowercase")
    print("Verified reachable commits and parent order against Git")
    for cmd in ("check-commit-range", "shallow-commit-range"):
        assert not run(cmd, left, right, repo, failure=b"Check")
    assert not run("commit-range", left, right, repo, "extra", failure=b"Check")
    for x, y in ((left, b"0" * 40), (b"not-an-id", right)):
        assert not run("commit-range", x, y, repo, failure=b"40 lowercase")
    print("Verified two-dot commit ranges and parent order against Git")
    for cmd in ("check-ahead-behind", "shallow-ahead-behind"):
        assert not run(cmd, left, right, repo, failure=b"Check")
    assert not run("ahead-behind", left, right, repo, "extra", failure=b"Check")
    for x, y in ((left, b"0" * 40), (b"not-an-id", right)):
        assert not run("ahead-behind", x, y, repo, failure=b"40 lowercase")
    print("Verified ahead and behind counts against Git")
    for cmd in ("check-merge-bases", "shallow-merge-bases"):
        assert not run(cmd, left, right, repo, failure=b"Check")
    assert not run("merge-bases", left, right, repo, "extra", failure=b"Check")
    for x, y in ((left, b"0" * 40), (b"not-an-id", right)):
        assert not run("merge-bases", x, y, repo, failure=b"40 lowercase")
    print("Verified all best common ancestors against Git")


def selection_limit(directory, git, run, repo):
    blob = git("hash-object", "-w", "--stdin", data=b"value").strip()
    line = b"100644 blob " + blob + b"\t"
    files = b"".join(line + b"a%05d\n" % i for i in range(49999))

    def tree(entries, child):
        return git("mktree", data=entries + b"040000 tree " + child + b"\tz\n").strip()

    shared = git("mktree", data=files).strip()
    repeated = b"".join(b"040000 tree " + shared + b"\t" + name + b"\n"
                        for name in (b"x", b"y"))
    for extra in (b"", line + b"b\n"):
        root = git("mktree", data=repeated + extra).strip()
        pin = git("commit-tree", root, data=b"Index limit").strip()
        if extra:
            assert not run("leaves-pin", pin, repo, failure=b"malformed")
            assert not run("build-index-pin", pin, repo, failure=b"malformed")
        else:
            assert run("leaves-pin", pin, repo).count(b"\0") == 99_998
            data = run("build-index-pin", pin, repo)
            assert data[8:12] == (99_998).to_bytes(4, "big")
            assert data[74:].startswith(b"x/a00000\0")
            assert data[:-20].rstrip(b"\0").endswith(b"y/a49998")

    selected = git("mktree", data=line + b"marker\n").strip()
    nested = tree(files, selected)
    for count in (100000, 100001):
        cache = directory / ("selection-" + str(count))
        cache.mkdir()
        root = tree(files if count == 100000 else files + line + b"b\n", nested)
        pin = git("commit-tree", root, data=b"Lookup budget").strip()
        git("update-ref", "refs/heads/lookup", pin)
        git("bundle", "create", str(cache / "repo.bundle"), "refs/heads/lookup")
        failure = None if count == 100000 else b"malformed"
        run("bundle-export-dir", pin, "dir=z/z", "out=result", cwd=cache, failure=failure)
        assert not run("indexed-export-dir-pin", pin, repo, "dir=z/z", "out=local",
                       cwd=cache, failure=failure)
        if count == 100000:
            assert (cache / "result/marker").read_bytes() == b"value"
            assert (cache / "local/marker").read_bytes() == b"value"
        else:
            assert not (cache / "result").exists()
            assert not (cache / "local").exists()
    limit = files + files.replace(b"\ta", b"\tb") + line + b"c\n" + line + b"d\n"
    exact = git("mktree", data=limit).strip()
    assert run("parse-pin", exact, repo).count(b"\0") == 100_000
    wide = git("mktree", data=limit + line + b"e\n").strip()
    assert not run("parse-pin", wide, repo, failure=b"malformed")
    pin = git("commit-tree", wide, data=b"Wide tree").strip()
    assert run("path-history-pin", pin, repo, "1", "e") == pin + b"\n"
    print("Verified aggregate directory lookup limit")


def selected_export(cache, pin, tag, git, run):
    command = "bundle-export-dir"
    name = "--ponyhelp"
    out = "out=" + name
    dest = cache / name
    run("bundle-export", pin, "whole", cwd=cache, failure=b"format")
    for args in [(pin, "docs", out), (pin, "dir=docs", "bare"), (pin, "dir=", out),
                 (pin, "dir=link", out), (pin, "dir=docs", out, "extra"),
                 (tag, "dir=docs", out), (pin, "dir=docs", "out="),
                 (pin, "dir=docs")]:
        assert not run(command, *args, cwd=cache, failure=b"is invalid")
    for prefix in ("check-", "shallow-"):
        assert not run(prefix + command, pin, "dir=docs", out, cwd=cache,
                       failure=b"is invalid")
    run(command, pin, "dir=absent", out, cwd=cache, failure=b"path does not exist")
    assert not dest.exists() and not (cache / "whole").exists()
    assert not (cache / "bare").exists()
    assert not run(command, pin, "dir=docs", out, cwd=cache)
    expected = set()
    for record in git("ls-tree", "-rz", pin, "docs").split(b"\0")[:-1]:
        meta, path = record.split(b"\t")
        assert path.startswith(b"docs/")
        file = dest / path[len(b"docs/"):].decode()
        assert file.read_bytes() == git("show", pin + b":" + path)
        assert bool(file.stat().st_mode & 0o111) == meta.startswith(b"100755 ")
        expected.add(file)
    assert expected and expected == {f for f in dest.rglob("*") if f.is_file()}
    run(command, pin, "dir=copy", out, cwd=cache, failure=b"partial directory")
    assert (dest / "VERSION").read_bytes() == git("show", pin + b":docs/VERSION")
    print("Verified selected export against Git despite sibling link")


def release_flow(directory, repo, git, run, fetch, push):
    branch = "refs/heads/main"
    trigger = "refs/tags/release-0.8.1"
    version = "refs/tags/0.8.1"
    announcement = "refs/tags/announce-0.8.1"
    files = {
        "VERSION": b"0.8.0\n",
        "corral.json": b'{"version":"0.8.0"}\n',
        "README.md": b"Install version 0.8.0.\n",
        "CHANGELOG.md": b"## [Unreleased]\n\nAn update.\n\n## [0.8.0]\n",
    }

    def tree():
        entries = []
        for path, value in files.items():
            oid = git("hash-object", "-w", "--stdin", data=value).strip()
            entries.append(b"100644 blob " + oid + b"\t" + path.encode() + b"\n")
        return git("mktree", data=b"".join(entries)).strip()

    start = git("commit-tree", tree(), data=b"Start\n").strip()
    git("update-ref", branch, start)
    fetch(branch, shallow=True)
    push("shallow-tag", branch, trigger)
    assert git("rev-parse", trigger).strip() == start
    fetch(branch, shallow=True)
    (directory / "old.refs").write_bytes((directory / "upload.refs").read_bytes())

    tip = start
    for path, old in files.items():
        if path == "CHANGELOG.md":
            value = old.replace(b"[Unreleased]", b"[0.8.1]")
        else:
            value = old.replace(b"0.8.0", b"0.8.1")
        (directory / "value").write_bytes(value)
        push("shallow-edit", branch, path)
        files[path] = value
        parent, tip = tip, git("rev-parse", branch).strip()
        assert git("show", "-s", "--format=%P", tip).strip() == parent
        assert git("show", "HEAD:" + path) == value
        assert git("rev-parse", "HEAD^{tree}").strip() == tree()
        fetch(branch, shallow=True)

    push("shallow-atomic-if", branch, version, trigger, b"id=" + start)
    assert not git("tag", "-l", "release-0.8.1")
    body = (b"object " + tip + b"\ntype commit\ntag 0.8.1\n"
            b"tagger CI Bot <ci@example.org> 1700000000 +0000\n\nVersion 0.8.1\n")
    assert git("cat-file", "tag", version) == body
    fetch(branch, shallow=True)
    push("shallow-tag", branch, announcement)
    assert git("rev-parse", announcement).strip() == tip
    fetch(branch, shallow=True)
    push("delete-if", announcement, b"id=" + tip)
    assert git("tag", "-l") == b"0.8.1\n"
    assert git("cat-file", "tag", version) == body
    assert git("rev-parse", branch).strip() == tip

    git("repack", "-ad")
    git("fsck", "--strict", "--no-dangling")
    assert run("includes", version, repo, start) == b"included\n"
    assert run("file", version, repo, "VERSION") == files["VERSION"]
    print("Verified shallow release edits, version and announcement tags")


def fast_forward(directory, git, run, advertise, fetch, push):
    main = "refs/heads/main"
    branch = "refs/heads/stable"
    source = "refs/tags/candidate"
    tree = git("mktree").strip()
    base = git("commit-tree", tree, data=b"root").strip()
    left = git("commit-tree", tree, "-p", base, data=b"left").strip()
    old = git("commit-tree", tree, "-p", base, data=b"right").strip()
    tip = git("commit-tree", tree, "-p", left, "-p", old, data=b"merge").strip()
    other = git("commit-tree", tree, data=b"unrelated").strip()
    git("update-ref", main, tip)
    git("update-ref", branch, old)
    git("update-ref", "refs/heads/other", other)
    git("tag", "-a", "-m", "candidate", "candidate", tip)
    op = "fast-forward"
    stale = b"differs from the expected value"
    args = (source, branch, b"id=" + old)
    fetch(main, shallow=True)
    assert not run("shallow-" + op, main, *args[1:], failure=b"object is missing")
    fetch(source)
    advertise("receive-pack", "receive.refs")
    assert not run(op, source, main, b"id=" + tip, status=2, diagnostic=b"unchanged")
    assert not run("check-" + op, source, main, b"id=" + tip, failure=b"unchanged")
    assert not run(op, source, "refs/heads/other", b"id=" + other,
                   failure=b"not a fast-forward")
    assert not run(op, source, source, args[2], failure=b"invalid")
    assert not run(op, source, "refs/heads/gone", args[2], failure=b"ref is missing")
    assert not run(op, source, branch, failure=b"last argument")
    assert not run(op, *args, "extra", failure=b"last argument")
    assert not run(op, source, branch, b"id=0", failure=b"direct branch ID")
    response = directory / "response"
    saved = response.read_bytes()
    response.write_bytes(b"")
    for command in (op, "check-" + op):
        assert not run(command, source, branch, b"id=" + tip, failure=stale)
    response.write_bytes(saved)
    request = run(op, *args)
    assert request[4:44] == old and request[45:85] == tip
    assert request[-32:-20] == b"PACK\0\0\0\2\0\0\0\0"
    git("update-ref", branch, left, old)
    reply = git("receive-pack", "--stateless-rpc", ".", data=request)
    (directory / "status").write_bytes(reply)
    assert not run("check-" + op, source, branch, b"id=" + left, failure=stale)
    assert not run("check-" + op, *args, failure=b"rejected")
    (directory / "status").unlink()
    assert git("rev-parse", branch).strip() == left
    advertise("receive-pack", "receive.refs")
    assert not run(op, *args, failure=stale)
    git("update-ref", branch, old, left)
    push(op, *args)
    assert git("rev-parse", branch).strip() == tip
    original = "refs/heads/original"
    git("update-ref", original, base)
    fetch(main)
    push(op, main, original, b"id=" + base)
    assert git("rev-parse", original).strip() == tip
    git("update-ref", "refs/heads/before", old)
    fetch("refs/heads/before")
    assert not run(op, "refs/heads/before", branch, b"id=" + tip,
                   failure=b"not a fast-forward")
    git("fsck", "--strict", "--no-dangling")
    print("Verified fast-forward through second parent, races and divergence")


def new_branch(directory, git, run, advertise, fetch, push):
    branch = "refs/heads/main"
    source = "refs/tags/start"
    blob = git("hash-object", "-w", "--stdin", data=b"unchanged").strip()
    tree = git("mktree", data=b"100644 blob " + blob + b"\tkeep\n").strip()
    base = git("commit-tree", tree, data=b"original").strip()
    git("update-ref", branch, base)
    git("tag", "-a", "-m", "Source", "start", base)
    fetch(source)
    assert not run("edit-mode", source, "keep", "120000", failure=b"invalid")
    empty = directory / "no-messages"
    empty.mkdir()
    assert not run("edit-mode", branch, "keep", "120000", cwd=empty,
                   failure=b"100644 or 100755")
    first = "refs/heads/from-tag"
    request = push("branch", source, first)
    assert request[4:44] == b"0" * 40 and request[45:85] == base
    assert request[-32:-20] == b"PACK\0\0\0\2\0\0\0\0"
    assert git("rev-parse", first).strip() == base
    advertise("receive-pack", "receive.refs")
    assert not run("branch", source, first, failure=b"differs")
    assert not run("branch", source, first, "extra", failure=b"invalid")
    assert not run("branch", source, source, failure=b"invalid")

    fetch(branch, shallow=True)
    (directory / "archive").write_bytes(b"\xff\0lib")
    (directory / "revision").write_bytes(b"unchanged")
    topic = "refs/heads/update"
    args = ("shallow-edit-new-branch", branch, topic)
    assert not run(*args, "keep", "revision", status=2, diagnostic=b"unchanged")
    assert not run(*args, failure=b"invalid")
    assert not run(*args, "missing", failure=b"invalid")
    assert not run(*args, "a", "archive", "b", failure=b"invalid")
    with (directory / "oversize").open("wb") as stream:
        stream.truncate(64 * 1024 * 1024)
    assert not run(*args, "a", "archive", "b", "oversize", failure=b"Check the operation")
    edits = ("lib/file", "archive", "lib/version", "revision")
    request = run(*args, *edits)
    assert request[4:44] == b"0" * 40
    git("update-ref", topic, base)
    reply = git("receive-pack", "--stateless-rpc", ".", data=request)
    (directory / "status").write_bytes(reply)
    assert not run("check-" + args[0], *args[1:], *edits, failure=b"rejected")
    (directory / "status").unlink()
    assert git("rev-parse", topic).strip() == base
    advertise("receive-pack", "receive.refs")
    assert not run(*args, *edits, failure=b"differs")
    git("update-ref", "-d", topic, base)
    request = push(*args, *edits)
    child = git("rev-parse", topic).strip()
    assert request[45:85] == child
    assert git("rev-list", "-1", "--parents", topic).split() == [child, base]
    assert git("show", topic + ":lib/file") == b"\xff\0lib"
    assert git("show", topic + ":lib/version") == b"unchanged"
    assert git("show", topic + ":keep") == b"unchanged"
    assert git("rev-parse", branch).strip() == base
    git("fsck", "--strict", "--no-dangling")
    print("Verified branch creation from a snapshot and competing creators")

    fetch(branch)
    op = ("edit-mode", branch, "keep")
    with (directory / "value").open("wb") as stream:
        stream.truncate((64 * 1024 * 1024) + 1)
    assert not run(*op, "100755", failure=b"Cannot read value")
    assert not run("edit", branch, "keep", failure=b"Cannot read value")
    (directory / "value").write_bytes(b"unchanged")
    assert not run(*op, failure=b"invalid")
    assert not run(*op, "100755", "extra", failure=b"invalid")
    assert not run(*op, "120000", failure=b"100644 or 100755")
    assert not run(*op, "100644", status=2, diagnostic=b"unchanged")
    for mode in ("100755", "100644"):
        request = push(*op, mode)
        assert not packed_blobs(request)
        line = git("ls-tree", branch, "keep")
        assert line == mode.encode() + b" blob " + blob + b"\tkeep\n"
        fetch(branch)
        assert not run(*op, mode, status=2, diagnostic=b"unchanged")
    fetch(branch, shallow=True)
    (directory / "value").write_bytes(b"new file\n")
    push("shallow-edit-mode", branch, "bin/run", "100755")
    assert git("ls-tree", branch, "bin/run").startswith(b"100755 blob ")
    assert git("show", branch + ":bin/run") == b"new file\n"
    git("fsck", "--strict", "--no-dangling")
    print("Verified executable files and mode-only changes")


def delete_branch(git, run, advertise, push):
    name = "refs/heads/temp/build"
    main = "refs/heads/main"
    tag = "refs/tags/temp/build"
    base = git("commit-tree", git("mktree").strip(), data=b"build").strip()
    for ref in (main, name, tag):
        git("update-ref", ref, base)
    op = "delete-branch-if"
    event = b"id=" + base
    advertise("upload-pack", "upload.refs")
    advertise("receive-pack", "receive.refs")
    for command in (op, "check-" + op):
        assert not run(command, name, failure=b"last argument")
        assert not run(command, name, event, "extra", failure=b"last argument")
        assert not run(command, name, base, failure=b"40 lowercase")
        assert not run(command, name, b"id=" + b"0" * 40, failure=b"40 lowercase")
        assert not run(command, tag, event, failure=b"invalid")
        assert not run(command, "refs/heads/gone", event, failure=b"missing")
    assert not run("shallow-" + op, name, event, failure=b"invalid")
    push(op, name, event, race=True)
    winner = git("rev-parse", name).strip()
    assert winner != base
    advertise("receive-pack", "receive.refs")
    for command in (op, "check-" + op):
        assert not run(command, name, event, failure=b"differs")
    advertise("upload-pack", "upload.refs")
    for command in (op, "check-" + op):
        assert not run(command, name, event, failure=b"differs")
    request = push(op, name, b"id=" + winner)
    assert request[45:85] == b"0" * 40
    assert not git("for-each-ref", name)
    assert git("rev-parse", main, tag).splitlines() == [base, base]
    git("fsck", "--strict", "--no-dangling")
    print("Verified guarded branch deletion and competing writer")


def replace_tag(directory, git, run, advertise, fetch, push):
    branch = "refs/heads/main"
    tag = "refs/tags/latest-release"
    tree = git("mktree").strip()
    old = git("commit-tree", tree, data=b"previous").strip()
    tip = git("commit-tree", tree, "-p", old, data=b"current").strip()
    winner = git("commit-tree", tree, "-p", old, data=b"competing").strip()
    git("update-ref", branch, tip)
    git("update-ref", tag, old)
    git("update-ref", "refs/heads/other", winner)
    fetch(branch, shallow=True)
    op = "shallow-replace-tag-if"
    expected = b"id=" + old
    args = (op, branch, tag, expected)
    stale = b"differs from the expected value"
    advertise("receive-pack", "receive.refs")
    request = run(*args)
    assert request[4:44] == old and request[45:85] == tip
    assert request[86:].startswith(tag.encode() + b"\0report-status\n0000PACK")
    assert request[-32:-20] == b"PACK\0\0\0\2\0\0\0\0"
    for invalid, diagnostic in (
        ((op, branch, tag), b"last argument"),
        ((*args, "extra"), b"last argument"),
        ((op, branch, tag, b"id=" + b"0" * 40), b"40 lowercase"),
        ((op, branch, tag, b"id=" + tip), stale),
        ((op, branch, branch, expected), b"invalid"),
        ((op, branch, "refs/tags/gone", expected), b"missing"),
    ):
        assert not run(*invalid, failure=diagnostic)
    git("update-ref", tag, winner, old)
    status = git("receive-pack", "--stateless-rpc", ".", data=request)
    (directory / "status").write_bytes(status)
    assert not run("check-" + op, branch, tag, b"id=" + tip, failure=stale)
    assert not run("check-" + op, *args[1:], failure=b"rejected")
    (directory / "status").unlink()
    assert git("rev-parse", tag).strip() == winner
    advertise("receive-pack", "receive.refs")
    assert not run(*args, failure=stale)
    git("update-ref", "-d", tag, winner)
    advertise("receive-pack", "receive.refs")
    assert not run(*args, failure=stale)
    git("update-ref", tag, old)
    push(*args)
    assert git("rev-parse", tag).strip() == tip
    assert not run("check-" + op, *args[1:], failure=b"incomplete")
    fetch(branch)
    args = ("replace-tag-if", branch, tag, b"id=" + tip)
    assert not run(*args, status=2, diagnostic=b"unchanged")
    assert not run("check-replace-tag-if", *args[1:], failure=b"unchanged")

    # The annotation and the branch peel to the same commit.
    git("tag", "-f", "-a", "latest-release", "-m", "release", tip)
    annotated = git("rev-parse", tag).strip()
    assert annotated != tip
    fetch(branch)
    assert not run(*args, failure=stale)
    push("replace-tag-if", branch, tag, b"id=" + annotated)
    assert git("rev-parse", tag).strip() == tip
    assert git("rev-parse", branch).strip() == tip
    assert git("rev-parse", "refs/heads/other").strip() == winner
    git("fsck", "--strict", "--no-dangling")
    print("Verified guarded tag replacement and competing updates")


def atomic_tags(directory, git, run, advertise, fetch):
    branch = "refs/heads/main"
    trigger = "refs/tags/release-1"
    version = "refs/tags/v1"
    args = (branch, version, trigger)
    tree = git("mktree").strip()
    base = git("commit-tree", tree, data=b"start").strip()
    tip = git("commit-tree", tree, "-p", base, data=b"release").strip()
    git("update-ref", branch, tip)
    git("tag", "-a", "release-1", base, "-m", "original")
    original = git("rev-parse", trigger).strip()
    advertise("upload-pack", "old.refs")

    def invalid(*params):
        assert not run("atomic", *params, failure=b"is invalid")

    advertise("receive-pack", "receive.refs")
    stale = b"differs from the expected value"
    event = b"id=" + original
    peeled = b"id=" + base
    fetch(branch)
    for prefix in ("", "check-"):
        assert not run(prefix + "delete", trigger, event, failure=b"invalid")
        for op, params in (("delete-if", (trigger,)), ("atomic-if", args)):
            for bad in ((), (event, b"extra")):
                assert not run(prefix + op, *params, *bad, failure=b"last argument")
            for bad in (original, b"id=", b"xx=" + original,
                        b"id=" + b"0" * 40, b"id=" + b"A" * 40):
                assert not run(prefix + op, *params, bad, failure=b"40 lowercase")
            assert not run(prefix + op, *params, peeled, failure=stale)
    assert not run("shallow-delete-if", trigger, event, failure=b"invalid")
    assert not run("delete-if", "refs/tags/lost", event, failure=b"missing")
    assert not run("delete-if", branch, event, failure=b"invalid")
    assert run("delete-if", trigger, event) == run("delete", trigger)
    fetch("HEAD")
    invalid("HEAD", version, trigger)
    fetch(branch, shallow=True)
    shallow_request = run("shallow-atomic", *args)
    assert run("shallow-atomic-if", *args, event) == shallow_request
    assert not run("shallow-atomic-if", *args, peeled, failure=stale)
    shallow_response = (directory / "response").read_bytes()
    shallow_refs = (directory / "upload.refs").read_bytes()
    fetch(branch)
    invalid(*args, "extra")
    invalid(branch, trigger, trigger)
    assert not run("atomic", branch, version, "refs/tags/absent", failure=b"missing")
    (directory / "old.refs").write_bytes(b"0002")
    assert not run("atomic", *args, failure=b"malformed")
    advertise("upload-pack", "old.refs")
    git("tag", "-f", "-a", "release-1", base, "-m", "changed")
    changed = git("rev-parse", trigger).strip()
    assert changed != original and git("rev-parse", trigger + "^{}").strip() == base
    fetch(branch)
    advertise("receive-pack", "receive.refs")
    assert not run("atomic", *args, failure=b"differs from the expected value")
    assert not run("atomic-if", *args, event, failure=stale)
    assert not run("atomic-if", *args, b"id=" + changed, failure=stale)
    advertise("upload-pack", "old.refs")
    # Both listings now agree on the replacement. The event still names
    # the first annotation, which points to the same commit.
    assert not run("atomic-if", *args, event, failure=stale)
    assert not run("delete-if", trigger, event, failure=stale)
    git("update-ref", trigger, original)
    advertise("receive-pack", "receive.refs")
    assert not run("delete-if", trigger, b"id=" + changed, failure=stale)
    advertise("upload-pack", "old.refs")
    fetch(branch)
    git("config", "receive.advertiseAtomic", "false")
    advertise("receive-pack", "receive.refs")
    assert not run("atomic", *args, failure=b"Unsupported")
    git("config", "receive.advertiseAtomic", "true")
    advertise("receive-pack", "receive.refs")
    request = run("atomic", *args)
    assert run("atomic-if", *args, event) == request
    assert request == shallow_request and b"report-status atomic\n" in request
    body = (b"object " + tip + b"\ntype commit\ntag v1\n"
            b"tagger CI Bot <ci@example.org> 1700000000 +0000\n\nVersion v1\n")
    expected = git("hash-object", "-t", "tag", "--stdin", data=body).strip()
    assert request[45:85] == expected
    assert git("cat-file", "--batch-check", data=expected + b"\n") == expected + b" missing\n"
    status = directory / "status"
    for race in (None, trigger, version):
        if race == trigger:
            git("update-ref", trigger, changed)
        if race == version:
            git("update-ref", version, base)
        before = git("show-ref", "--head")
        result = git("receive-pack", "--stateless-rpc", ".", data=request)
        status.write_bytes(result)
        if race is None:
            run("check-atomic", *args)
            assert not run("check-atomic-if", *args, event)
            assert not run("check-atomic-if", *args, peeled, failure=stale)
            uploaded = directory / "upload.refs"
            response = directory / "response"
            full_refs, full_response = uploaded.read_bytes(), response.read_bytes()
            uploaded.write_bytes(shallow_refs)
            response.write_bytes(shallow_response)
            assert not run("check-shallow-atomic", *args)
            assert not run("check-shallow-atomic-if", *args, peeled, failure=stale)
            status.write_bytes(result[:-1])
            assert not run("check-shallow-atomic", *args, failure=b"incomplete")
            uploaded.write_bytes(full_refs)
            response.write_bytes(full_response)
            assert git("cat-file", "tag", version) == body
            assert git("rev-parse", version).strip() == expected
            assert git("show-ref", "--head") == before.replace(
                original + b" " + trigger.encode(), expected + b" " + version.encode()
            )
            status.unlink()
            run("check-atomic", *args, failure=b"incomplete")
            status.write_bytes(result[:-1])
            run("check-atomic", *args, failure=b"incomplete")
            with status.open("wb") as output:
                output.truncate(8_388_609)
            run("check-atomic", *args, failure=b"incomplete")
        else:
            assert b"ng " + trigger.encode() + b" " in result
            assert b"ng " + version.encode() + b" " in result
            run("check-atomic", *args, failure=b"rejected")
            assert git("show-ref", "--head") == before
        status.unlink()
        git("update-ref", "-d", version)
        git("update-ref", trigger, original)
    advertise("upload-pack", "upload.refs")
    advertise("receive-pack", "receive.refs")
    deletion = run("delete-if", trigger, event)
    status.write_bytes(git("receive-pack", "--stateless-rpc", ".", data=deletion))
    assert not run("check-delete-if", trigger, event)
    assert not run("check-delete-if", trigger, peeled, failure=stale)
    assert not git("tag", "-l", "release-1")
    git("fsck", "--strict", "--no-dangling")
    print("Verified atomic tags, stale trigger, unsupported server and both races")


def literal_trees(git, run, loose, packed, history, trees, root, side, tree_tag):
    work = history / "trees"
    work.mkdir()
    missing = b"1" * 40
    saved = work / "objects.pack"
    for cmd, extra in (("diff-trees", (work,)), ("pack-diff-trees", ())):
        args = (cmd, "empty", "empty", *extra)
        for invalid in (args[:-1], (*args, "extra"), ("check-" + cmd, *args[1:]),
                        ("shallow-" + cmd, *args[1:])):
            assert not run(*invalid, cwd=work, failure=b"Check the operation")
        for bad in ("0" * 40, "A" * 40, "HEAD", "emptyx", ""):
            for pair in ((bad, "empty"), ("empty", bad)):
                assert not run(cmd, *pair, *extra, cwd=work, failure=b"40 lowercase")
    assert not run("pack-diff-trees", "empty", "empty", cwd=work, failure=b"Cannot read")
    saved.write_bytes(b"bad")
    assert not run("pack-diff-trees", "empty", "empty", cwd=work, failure=b"malformed")

    def compare(a, b, store, **kwargs):
        if store is None:
            return run("pack-diff-trees", a, b, cwd=work, **kwargs)
        return run("diff-trees", a, b, store, **kwargs)

    def save(ids):
        data = b"\n".join(sorted(ids)) + b"\n"
        saved.write_bytes(git("pack-objects", "--stdout", data=data))

    save(trees | {root, tree_tag})
    for store in (None, loose, packed):
        for oid in (root, tree_tag):
            assert not compare(oid, oid, store, failure=b"Unsupported")
        assert not compare(missing, missing, store, failure=b"object is missing")
    save(trees)
    for oid in (root, tree_tag):
        assert not compare("empty", oid, None, failure=b"object is missing")

    old = git("rev-parse", root + b"^{tree}").strip()
    new = git("rev-parse", side + b"^{tree}").strip()
    sub = git("rev-parse", root + b":dir").strip()
    other = git("rev-parse", side + b":file").strip()
    empty = git("mktree").strip()
    for a, b in ((old, new), (new, old), (sub, other), (other, sub), (sub, sub),
                 (b"empty", new), (old, b"empty"), (b"empty", b"empty")):
        left = empty if a == b"empty" else a
        right = empty if b == b"empty" else b
        raw = git("diff-tree", "--no-renames", "-r", "--raw", "-z", "--no-abbrev",
                  left, right)
        expected = diff_fields(raw)
        for store in (None, loose, packed):
            actual = compare(a, b, store)
            assert actual == expected, (a, b, store, actual, expected)
    print("Verified literal tree comparisons against git diff-tree")


def additions(directory, git, run, repo, env):
    cache = directory / "events"
    cache.mkdir()

    def commit(paths, *parents, content=b"original"):
        git("read-tree", "--empty")
        index = bytearray()
        for path in [*paths, b"shared/file"]:
            body = b"note" if path.startswith(b".release-notes/") else path
            if path == b"shared/file":
                body = content
            blob = git("hash-object", "-w", "--stdin", data=body).strip()
            index.extend(b"100644 " + blob + b"\t" + path + b"\0")
        git("update-index", "-z", "--index-info", data=bytes(index))
        args = [arg for parent in parents for arg in ("-p", parent)]
        return git("commit-tree", git("write-tree").strip(), *args, data=b"Event").strip()

    initial = [b".release-notes/first", b"file", b"dir/x"]
    moved = [b".release-notes/moved", b"file/x", b"dir", b"a.", b"a/n", b"a0",
             b"--ponynoscale/x", b"raw/\xff", b"raw/line\nbreak", b"raw/back\\slash"]
    root = commit(initial)
    saved = env.copy()
    env.update(GIT_AUTHOR_NAME="A", GIT_AUTHOR_EMAIL="a@example.org",
               GIT_AUTHOR_DATE="1600000000 +0545", GIT_COMMITTER_DATE="1600000042 -0330")
    side = commit(moved, root, content=b"edited")
    env.update(saved)
    main = commit(initial + [b"other"], root)
    merge = commit(moved + [b"other"], main, side)
    git("update-ref", "refs/heads/main", merge)
    git("tag", "-a", "-m", "Tag", "event", side)
    annotation = git("rev-parse", "event").strip()
    git("tag", "light", main)
    git("-c", "advice.nestedTag=false", "tag", "-a", "-m", "Outer", "outer", annotation)
    outer = git("rev-parse", "outer").strip()
    git("tag", "-a", "-m", "Tree", "tree-tag", side + b"^{tree}")
    tree_tag = git("rev-parse", "tree-tag").strip()

    git("update-ref", "refs/heads/root", root)

    git("tag", "a=b", main)
    git("tag", "another", main)
    git("tag", "ci", merge)
    child = git("commit-tree", merge + b"^{tree}", "-p", merge, data=b"Child").strip()
    git("update-ref", "refs/heads/child", child)

    def check_nearest(source=None):
        tags = {}
        named = [b"HEAD=" + merge, b"refs/heads/root=" + root, b"refs/heads/child=" + child]
        for row in git("for-each-ref", "--format=%(refname) %(objectname)",
                       "refs/tags/").splitlines():
            name, direct = row.split()
            target = git("rev-parse", "--verify", direct + b"^{}").strip()
            named.append(name + b"=" + direct)
            tags.setdefault(target, []).append(name)
        cases = ((child, "refs/heads/child", None),
                 (merge, "HEAD", None), (merge, "HEAD", b""),
                 (merge, "HEAD", b"a="), (merge, "HEAD", b"light"),
                 (merge, "HEAD", b"event"), (main, "refs/tags/light", None),
                 (main, "refs/tags/light", b"a"), (side, "refs/tags/outer", None),
                 (side, "refs/tags/outer", b"ev"), (root, "refs/heads/root", None))
        histories = {oid: git("rev-list", "--first-parent", oid).splitlines()
                     for oid in {case[0] for case in cases}}
        for start, ref, prefix in cases:
            options = [] if prefix is None else [b"prefix=" + prefix]
            expected = b""
            for distance, oid in enumerate(histories[start]):
                matches = [name for name in tags.get(oid, ())
                           if name.startswith(b"refs/tags/" + (prefix or b""))]
                if matches:
                    expected = oid + b" " + str(distance).encode() + b"\n"
                    expected += b"".join(name + b"\n" for name in sorted(matches))
                    break
            if source is None:
                assert pack_tags(ref, *options, *named) == expected
            else:
                assert run("nearest-tags-pin", start, source, *options) == expected
                assert run("nearest-tags", ref, source, *options) == expected
        if source is None:
            return
        assert not run("nearest-tags-pin", annotation, source, failure=b"Unsupported")
        assert not run("nearest-tags-pin", "0" * 40, source, failure=b"40 lowercase")
        assert not run("nearest-tags", "absent", source, failure=b"ref is missing")
        assert not run("nearest-tags", "HEAD", source, "extra", failure=b"Check the operation")

        assert not run("nearest-tags-pin", main, source, "prefix=a", "prefix=b",
                       failure=b"Check the operation")
        assert not run("local-tag", "HEAD", source, "prefix=v", failure=b"Check the operation")

    history = directory / "commits"
    history.mkdir()
    objects = history / "objects.pack"

    def pack_tags(*args, **kwargs):
        return run("pack-nearest-tags", *args, cwd=history, **kwargs)

    head = b"HEAD=" + merge
    for op in ("pack-nearest-tags", "check-pack-nearest-tags", "shallow-pack-nearest-tags"):
        args = [] if op == "pack-nearest-tags" else [head]
        assert not run(op, "HEAD", *args, cwd=history, failure=b"Check the operation")
    assert not pack_tags("HEAD", "prefix=v", failure=b"Check the operation")
    assert not pack_tags("HEAD", head, "prefix=v", failure=b"Supply each ref")
    assert not pack_tags("HEAD", "prefix=v", "prefix=v", head, failure=b"Supply each ref")
    assert not pack_tags("HEAD", head, failure=b"Cannot read objects.pack")
    objects.write_bytes(b"bad")
    assert not pack_tags("HEAD", head, failure=b"malformed")
    objects.write_bytes(git("pack-objects", "--stdout", data=merge + b"\n"))
    assert not pack_tags("HEAD", head, stderr=b"")
    exact = b"refs/tags/hit=" + merge
    assert pack_tags("HEAD", head, exact, b"refs/heads/missing=" + side) == (
        merge + b" 0\nrefs/tags/hit\n")
    assert not pack_tags("HEAD", "prefix=v", head, stderr=b"")
    assert pack_tags("HEAD", "prefix=h", head, exact, b"refs/tags/missing=" + side) == (
        merge + b" 0\nrefs/tags/hit\n")
    assert not pack_tags("HEAD", head, exact, b"refs/tags/missing=" + side, status=1,
                         stderr=b"A required Git object is missing.\n")
    assert not pack_tags("HEAD", exact, status=1,
                         stderr=b"The ref is missing from the available refs.\n")
    for arg in (head, b"HEAD=" + main, b"no-separator", b"refs/tags/v=",
                b"refs/tags/v=" + (b"A" * 40), b"refs/tags/v=" + (b"0" * 40)):
        assert not pack_tags("HEAD", head, arg, status=1,
                             stderr=b"Supply each ref once as NAME=ID.\n")
    for key in (b"", b"refs/private..name"):
        assert not pack_tags("HEAD", head, key + b"=" + side, status=1,
                             stderr=b"The name, ID, count, limit, suffix, metadata "
                                    b"or file edit is invalid.\n")
    selected = (child, merge, main, side, root, annotation, outer, tree_tag,
                git("rev-parse", side + b"^{tree}").strip())
    objects.write_bytes(git("pack-objects", "--stdout", data=b"\n".join(selected) + b"\n"))
    check_nearest()
    print("Verified first-parent tags from a pack with supplied refs")
    objects.unlink()

    def page(*args, **kwargs):
        return run("pack-log", *args, cwd=history, **kwargs)

    for args in ((merge,), (merge, "1", "extra")):
        assert not page(*args, failure=b"Check the operation")
    for prefix in ("check-", "shallow-"):
        assert not run(prefix + "pack-log", merge, "1", cwd=history,
                       failure=b"Check the operation")
    for invalid in ("HEAD", "0" * 40, "A" * 40):
        assert not page(invalid, "1", status=1, stderr=(
            b"The commit ID requires 40 lowercase hexadecimal digits. "
            b"The ID cannot be all zeros.\n"))
    for count in ("0", "01", "-1", "1001", "10000", "1_0", "2x", ""):
        assert not page(merge, count, status=1, stderr=(
            b"Use a limit from 1 to 1000 in decimal without leading zeros.\n"))
    assert not page(merge, "1", failure=b"Cannot read objects.pack")
    objects.write_bytes(b"bad")
    assert not page(merge, "1", failure=b"malformed")
    objects.write_bytes(git("pack-objects", "--stdout", data=merge + b"\n"))
    assert page(merge, "1") == merge + b"\n"
    assert not page(merge, "2", failure=b"object is missing")
    assert not page(main, "1", failure=b"object is missing")
    commits = (merge, main, side, root)
    objects.write_bytes(git("pack-objects", "--stdout", data=b"\n".join(commits) + b"\n"))
    for start in commits:
        for limit in ("1", "2", "1000"):
            expected = git("rev-list", "--first-parent", "--max-count=" + limit, start)
            assert page(start, limit) == expected
    objects.write_bytes(git("pack-objects", "--stdout", data=annotation + b"\n" + side + b"\n"))
    assert not page(annotation, "1", failure=b"Unsupported")
    print("Verified first-parent pages from a commit-only pack against git rev-list")

    objects.unlink()
    for args in (("pack-reachable",), ("pack-reachable", main, "extra"),
                 ("check-pack-reachable", main), ("shallow-pack-reachable", main)):
        assert not run(*args, cwd=history, failure=b"Check the operation")
    assert not run("pack-reachable", "0" * 40, cwd=history, failure=b"40 lowercase")
    assert not run("pack-reachable", main, cwd=history, failure=b"Cannot read objects.pack")
    objects.write_bytes(b"bad")
    assert not run("pack-reachable", main, cwd=history, failure=b"malformed")
    partial = b"\n".join((merge, main, root)) + b"\n"
    objects.write_bytes(git("pack-objects", "--stdout", data=partial))
    verify_walk(git, main, run("pack-reachable", main, cwd=history))
    assert not run("pack-reachable", merge, cwd=history, failure=b"object is missing")
    objects.unlink()

    for cmd in ("pack-ahead-behind", "pack-range", "pack-diff"):
        for args in ((cmd, main), (cmd, main, merge, "extra"),
                     ("check-" + cmd, main, merge), ("shallow-" + cmd, main, merge)):
            assert not run(*args, cwd=history, failure=b"Check the operation")
        for a, b in ((main, "0" * 40), ("HEAD", merge)):
            assert not run(cmd, a, b, cwd=history, failure=b"40 lowercase")
        assert not run(cmd, main, merge, cwd=history, failure=b"Cannot read objects.pack")
        objects.write_bytes(b"bad")
        assert not run(cmd, main, merge, cwd=history, failure=b"malformed")
        partial = git("pack-objects", "--stdout", data=merge + b"\n" + main + b"\n")
        objects.write_bytes(partial)
        assert not run(cmd, main, merge, cwd=history, failure=b"object is missing")
        objects.unlink()

    ids = (*commits, annotation, outer)
    objects.write_bytes(git("pack-objects", "--stdout", data=b"\n".join(ids) + b"\n"))
    for pin in ids:
        verify_walk(git, pin, run("pack-reachable", pin, cwd=history))
    print("Verified reachable commits from a pack without trees against git rev-list")
    for a, b in ((merge, main), (main, merge), (main, side), (main, main),
                 (outer, annotation), (root, outer), (annotation, merge)):
        counts = git("rev-list", "--left-right", "--count", a + b"..." + b)
        assert run("pack-ahead-behind", a, b, cwd=history) == counts.replace(b"\t", b" ")
        verify_range(git, a, b, run("pack-range", a, b, cwd=history))
    print("Verified history counts and ranges from a pack without trees against git rev-list")

    def expected_info(oid):
        headers, message = git("cat-file", "commit", oid).split(b"\n\n", 1)
        fields = [line.split(b" ", 1)[1] for line in headers.split(b"\n")]
        return b"\n".join([b" ".join([oid, *fields[:-2]]), *fields[-2:], message])

    def expected_times(oid):
        lines = git("log", "-1", "--format=%at %ai%n%ct %ci", oid).splitlines()
        expected = bytearray()
        for line in lines:
            seconds, _, _, offset = line.split()
            minutes = int(offset[1:3]) * 60 + int(offset[3:])
            if offset.startswith(b"-"):
                minutes = -minutes
            expected.extend(b"%s %d\n" % (seconds, minutes))
        return bytes(expected)

    git("read-tree", root)
    blob = git("rev-parse", root + b":file").strip()
    git("update-index", "--cacheinfo", "100755", blob, "file")
    script = git("commit-tree", git("write-tree").strip(), "-p", root, data=b"mode").strip()
    git("update-ref", "refs/heads/script", script)

    def pack_path(*args, **kwargs):
        return run("pack-path-history", *args, cwd=history, **kwargs)

    def check_paths(source=None):
        for start, path in ((merge, b"dir/x"), (merge, b"file/x"), (merge, b"raw"),
                            (merge, b"raw/*"), (merge, b"raw/\xff"), (merge, b"other"),
                            (merge, b"shared/file"), (script, b"file"), (side, b"shared"),
                            (side, b"shared/file")):
            expected = git("--literal-pathspecs", "log", "--first-parent", "--format=%H",
                           "--no-renames", start, "--", path)
            if source is None:
                actual = pack_path(start, "1000", path)
            else:
                actual = run("path-history-pin", start, source, "1000", path)
            assert actual == expected, (start, path, expected, actual)

    def check_info(source):
        check_nearest(source)
        tree = git("rev-parse", merge + b"^{tree}").strip()
        blob = git("rev-parse", merge + b":shared/file").strip()
        batch_objects(git, run, source, [outer, blob, tree, merge, blob, annotation])
        for oid in (merge, tree, blob, annotation, outer):
            record = git("cat-file", "--batch=%(objecttype) %(objectsize)",
                         data=oid + b"\n")
            assert record.endswith(b"\n")
            assert run("object-pin", oid, source) == record[:-1]
        for cmd in ("check-object-pin", "shallow-object-pin"):
            assert not run(cmd, blob, source, failure=b"Check")
        assert not run("object-pin", "HEAD", source, failure=b"40 lowercase")
        assert not run("object-pin", blob, source, "extra", failure=b"Check")

        for name, oid in (("event", annotation), ("outer", outer), ("tree-tag", tree_tag)):
            expected = git("cat-file", "tag", oid)
            assert run("local-tag", "refs/tags/" + name, source) == expected
            assert run("local-tag-pin", oid, source) == expected
        assert run("local-tag", "refs/tags/light", source) == b""
        assert run("local-tag-pin", main, source) == b""
        assert not run("local-tag", "refs/tags/gone", source, failure=b"ref is missing")

        for oid in (root, main, side, merge):
            assert run("local-info-pin", oid, source) == expected_info(oid)
            assert run("local-times-pin", oid, source) == expected_times(oid)
        assert run("local-times", "refs/tags/event", source) == expected_times(side)
        assert run("local-times-pin", annotation, source) == expected_times(side)
        assert run("local-info", "HEAD", source) == expected_info(merge)
        assert run("local-info", "refs/tags/event", source) == expected_info(side)
        assert run("local-info-pin", annotation, source) == expected_info(side)
        for oid in (merge, annotation):
            expected = git("show", "-s", "--encoding=none", "--format=format:%s%n%b",
                           oid + b"^{commit}")
            assert run("local-message-pin", oid, source, stderr=b"") == expected

        for start, suffix in (
                (merge, b"^"), (merge, b"^02"), (merge, b"^2~1"),
                (merge, b"~~"), (merge, b"^0^~"), (outer, b"^0"),
                (annotation, b"~0"), (annotation, b"^"), (root, b"~0")):
            expected = git("rev-parse", "--verify", start + suffix)
            assert run("ancestor-pin", start, source, b"suffix=" + suffix) == expected
        assert run("ancestor", "HEAD", source, "suffix=^2") == side + b"\n"
        assert run("ancestor", "refs/tags/event", source, "suffix=~") == root + b"\n"
        assert run("ancestor-pin", root, source, "suffix=^") == b"\n"
        assert run("ancestor", "HEAD", source, "suffix=^3") == b"\n"
        assert not run("ancestor-pin", tree_tag, source, "suffix=^0", failure=b"Unsupported")

        for start, count in ((merge, "1"), (merge, "2"), (merge, "1000"),
                             (main, "3"), (root, "1")):
            expected = git("rev-list", "--first-parent", "--max-count=" + count, start)
            assert run("first-parent-pin", start, source, count) == expected
        assert run("first-parent", "HEAD", source, "2") == merge + b"\n" + main + b"\n"
        assert run("first-parent", "refs/tags/event", source, "2") == (
            side + b"\n" + root + b"\n")
        assert not run("first-parent-pin", annotation, source, "1", failure=b"Unsupported")

        check_paths(source)
        assert run("path-history", "HEAD", source, "1", "other") == b"next=" + main + b"\n"
        assert run("path-history-pin", main, source, "2", "other") == main + b"\n"
        assert run("path-history", "refs/tags/event", source, "1", "shared/file") == (
            side + b"\nnext=" + root + b"\n")
        assert not run("path-history-pin", annotation, source, "1", "dir", failure=b"Unsupported")

    def check_diff(source=None):
        for base, tip in ((root, side), (side, root), (merge, main), (main, merge),
                          (annotation, main), (root, annotation), (side, side)):
            raw = git("diff-tree", "--no-renames", "-r", "--raw", "-z",
                      "--no-abbrev", base, tip)
            expected = diff_fields(raw)
            if source is None:
                actual = run("pack-diff", base, tip, cwd=history)
            else:
                actual = run("diff-pins", base, tip, source)
            assert actual == expected, (base, tip, actual, expected)

    # Equal roots need no trees. Changed paths need trees but no blobs.
    assert not run("pack-diff", outer, side, cwd=history)
    assert not run("pack-diff", root, side, cwd=history, failure=b"object is missing")
    assert not pack_path(merge, "1", "file", failure=b"object is missing")
    objects.unlink()
    for args in ((merge, "1"), (merge, "1", "file", "extra")):
        assert not pack_path(*args, failure=b"Check the operation")
    for prefix in ("check-", "shallow-"):
        assert not run(prefix + "pack-path-history", merge, "1", "file",
                       cwd=history, failure=b"Check the operation")
    assert not pack_path("HEAD", "1", "file", failure=b"40 lowercase")
    assert not pack_path(merge, "0", "file", failure=b"limit from 1 to 1000")
    assert not pack_path(merge, "1", "file", failure=b"Cannot read objects.pack")
    objects.write_bytes(b"bad")
    assert not pack_path(merge, "1", "file", failure=b"malformed")

    trees = set()
    for start in commits:
        trees.add(git("rev-parse", start + b"^{tree}").strip())
        trees.update(git("ls-tree", "-rd", "--format=%(objectname)", start).splitlines())
    script_tree = git("rev-parse", script + b"^{tree}").strip()
    selected = b"\n".join((*ids, script, *sorted(trees | {script_tree}))) + b"\n"
    objects.write_bytes(git("pack-objects", "--stdout", data=selected))
    check_paths()
    assert pack_path(merge, "1", "other") == b"next=" + main + b"\n"
    assert pack_path(main, "2", "other") == main + b"\n"
    assert not pack_path(merge, "1", "../x", failure=b"repository-relative")
    assert not pack_path(annotation, "1", "dir", failure=b"Unsupported")
    print("Verified path history from a pack without blobs against git log")
    check_diff()
    print("Verified changes from a pack without blobs against git diff-tree")

    check_diff(repo)
    check_info(repo)
    packed = directory / "packed-events"
    git("clone", "--bare", "--no-local", "-q", ".", str(packed))
    assert any((packed / "objects/pack").glob("*.idx"))
    check_info(packed)
    print("Verified loose and packed raw objects against git cat-file")
    check_diff(packed)
    literal_trees(git, run, repo, packed, history, trees, root, side, tree_tag)
    print("Verified changes against git diff-tree for loose and packed commits")
    for count in ("0", "-1", "01", "1_0", "1001", "10000", "2x", ""):
        assert not run("first-parent", "HEAD", repo, count, failure=b"limit from 1 to 1000")
    absent = "refs/heads/absent"
    assert not run("first-parent", absent, repo, "1", failure=b"ref is missing")
    for count in ("0", "1001"):
        assert not run("first-parent", absent, repo, count, failure=b"limit from 1 to 1000")
    assert not run("first-parent-pin", "0" * 40, repo, "1", failure=b"40 lowercase")
    assert not run("shallow-first-parent", "HEAD", repo, "1", failure=b"Check")
    assert not run("path-history", absent, repo, "1", "../x", failure=b"repository-relative")
    assert not run("path-history", absent, repo, "0", "dir", failure=b"limit from 1 to 1000")
    assert not run("path-history", "HEAD", repo, "1", failure=b"Check")
    assert not run("path-history-pin", "HEAD", repo, "1", "x", failure=b"40 lowercase")
    print("Verified path history against git log")
    print("Verified first-parent pages against git rev-list")
    for suffix in ("", "^-1", "~1001", "^2x", "^@"):
        assert not run("ancestor", absent, repo, "suffix=" + suffix, failure=b"Use a suffix")
    assert not run("ancestor", absent, repo, "suffix=^", failure=b"ref is missing")
    assert not run("ancestor-pin", "1" * 40, repo, "suffix=^", failure=b"object is missing")
    assert not run("ancestor-pin", "HEAD", repo, "suffix=^", failure=b"40 lowercase")
    for command in ("check-ancestor", "shallow-ancestor"):
        assert not run(command, "HEAD", repo, "suffix=^", failure=b"Check")
    assert not run("ancestor", "HEAD", repo, "^", failure=b"Check")
    assert not run("ancestor", "HEAD", repo, "suffix=^", "extra", failure=b"Check")
    print("Verified ancestor selection against git rev-parse")
    assert not run("local-tag", "HEAD", repo, "extra", failure=b"Check")
    assert not run("local-tag-pin", "0" * 40, repo, failure=b"40 lowercase")
    print("Verified tag metadata against git cat-file")
    for op in ("check-local-info", "shallow-local-info", "check-local-info-pin"):
        assert not run(op, "HEAD", repo, failure=b"Check")
    assert not run("local-info", "HEAD", repo, "extra", failure=b"Check")
    assert not run("local-info-pin", "0" * 40, repo, failure=b"40 lowercase")
    assert not run("local-times", "HEAD", repo, "extra", failure=b"Check")
    assert not run("local-times-pin", "0" * 40, repo, failure=b"40 lowercase")
    print("Verified loose and packed commit metadata and dates against Git")
    git("bundle", "create", "--version=2", cache / "repo.bundle", "--all")
    git("tag", "-f", "event", main)
    for ancestor, tip in ((main, merge), (side, merge), (root, merge),
                          (side, main), (merge, root), (side, side)):
        result = subprocess.run(["git", "-C", repo, "merge-base", "--is-ancestor",
                                 ancestor, tip], env=env, timeout=15)
        assert result.returncode in (0, 1)
        expected = b"absent\n" if result.returncode else b"included\n"
        assert run("includes-pin", tip, repo, ancestor) == expected
        if tip == merge:
            assert run("includes", "HEAD", repo, ancestor) == expected
    assert run("includes-pin", annotation, repo, side) == b"included\n"
    assert run("includes", "refs/tags/event", repo, side) == b"absent\n"
    for tip, parent in ((root, None), (main, root), (side, root), (merge, main)):
        base = parent or "--root"
        diff = git("diff-tree", "-r", "--no-renames", "--diff-filter=A", "--name-only",
                   "-z", "--no-commit-id", base, tip)
        for selector in (b"", b"a", b".release-notes", b"--ponynoscale", b"absent", b"raw"):
            expected = b"".join(
                path + b"\0" for path in diff.split(b"\0")
                if path and (not selector or path.startswith(selector + b"/"))
            )
            actual = run("bundle-added", tip, b"dir=" + selector, cwd=cache)
            assert actual == expected, (tip, selector, actual, expected)
            assert run("added-pin", tip, repo, b"dir=" + selector) == expected
            if tip == merge:
                assert run("added", "HEAD", repo, b"dir=" + selector) == expected
            if tip == side:
                assert run("added-pin", annotation, repo, b"dir=" + selector) == expected
    for op in ("check-bundle-added", "shallow-bundle-added"):
        assert not run(op, side, "dir=", failure=b"invalid", cwd=cache)
    for args in ((annotation, "dir="), ("bad", "dir="), (side,), (side, "a"), (side, "--ponynoscale"),
                 (side, "dir=.."), (side, "dir=", "extra")):
        assert not run("bundle-added", *args, failure=b"invalid", cwd=cache)
    git("fsck", "--strict", "--no-dangling")
    print("Verified added paths against Git for root, move, merge and raw names")



if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        exercise(Path(tmp), Path(sys.argv[1]).resolve())

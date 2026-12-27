"""Run the retry example against a sequence of real Git transactions."""

import re
import subprocess


BRANCH = "refs/heads/entries"
ORIGINAL = b"private\x00bytes"
FETCH = [("GET", "/a/r.git/info/refs?service=git-upload-pack"),
         ("POST", "/a/r.git/git-upload-pack")]
DISCOVER = ("GET", "/a/r.git/info/refs?service=git-receive-pack")
PUSH = ("POST", "/a/r.git/git-receive-pack")


def single_want(oid, level):
    line = b"want " + oid + b" ofs-delta no-progress"
    depth = b""
    if level:
        line += b" shallow"
        deepen = b"deepen %d\n" % level
        depth = b"%04x" % (4 + len(deepen)) + deepen
    line += b"\n"
    return b"%04x" % (4 + len(line)) + line + depth + b"00000009done\n"


class Retry:
    def __init__(self, root, git, program, port, cert, env, requests):
        self.git = git
        self.args = [program, "--push", "localhost", port, "/a/r.git", BRANCH]
        self.cert = cert
        self.root = root
        self.env = env
        self.requests = requests
        self.sibling = git("hash-object", "-w", "--stdin", data=b"sibling").strip()
        self.hooks = root / "reject"
        self.hooks.mkdir(exist_ok=True)
        hook = self.hooks / "pre-receive"
        hook.write_text("#!/bin/sh\nexit 1\n")
        hook.chmod(0o700)

    def commit(self, contents, mode=b"100755", parent=None):
        tree = b"100644 blob " + self.sibling + b"\tsibling\n"
        if contents is not None:
            blob = self.git("hash-object", "-w", "--stdin", data=contents).strip()
            tree += mode + b" blob " + blob + b"\t" + self.path.encode() + b"\n"
        tree_id = self.git("mktree", data=tree).strip()
        parents = [] if parent is None else ["-p", parent]
        oid = self.git("commit-tree", tree_id, *parents, data=b"Other").strip()
        self.git("update-ref", BRANCH, oid)
        self.tip = oid
        self.contents = contents

    def advance(self, remove=False):
        data = None if remove else self.contents + b" concurrent"
        self.commit(data, parent=self.tip)

    def advertise(self):
        self.index += 1
        action = self.steps[self.index]
        if action in ("stale", "remove"):
            self.advance(action == "remove")
        return action != "refused"

    def receive(self, data, reject=False):
        flags = ["-c", f"core.hooksPath={self.hooks}"] if reject else []
        return self.git(*flags, "receive-pack", "--stateless-rpc", ".", data=data)

    def applied(self, proposed):
        assert self.git("rev-parse", BRANCH).strip() == proposed
        assert self.git("show", "-s", "--format=%P", proposed).strip() == self.tip
        self.tip = proposed
        self.contents += self.entry.encode() + b"\n"
        self.check_tip()

    def check_tip(self):
        assert self.git("rev-parse", BRANCH).strip() == self.tip
        assert self.git("show", BRANCH + ":sibling") == b"sibling"
        entry = self.git("ls-tree", self.tip, "--", self.path)
        if self.contents is None:
            assert not entry
        else:
            assert entry.startswith(self.mode + b" blob ")
            assert self.git("show", BRANCH + ":" + self.path) == self.contents

    def post(self, service, data):
        if service == "git-upload-pack":
            depth = int(re.search(rb"deepen (\d+)\n", data)[1])
            assert data == single_want(self.tip, depth), data
            self.depths.append(depth)
            if depth == self.fail_depth:
                return 503
            result = self.git("upload-pack", "--stateless-rpc", ".", data=data)
            if self.pending:
                # The push can succeed after verification reads the old tip.
                self.receive(self.pending)
                self.pending = None
                self.applied(self.posts[self.index])
            return result

        old, proposed, name = data[4:].split(b"\0", 1)[0].split(b" ")
        assert old == self.tip and name == BRANCH.encode()
        self.posts[self.index] = proposed
        action = self.steps[self.index]
        if action == "late":
            self.pending = data
            return None
        if action == "absent":
            return None
        if action == "same":
            self.same()
            assert proposed != self.tip
            return None
        if action == "race":
            self.advance()
        result = self.receive(data, reject=action == "reject")
        if action in ("race", "reject"):
            assert b"ng " + name in result
            return result
        self.applied(proposed)
        if action == "drop":
            for i in range(self.descendants):
                self.commit(b"later %d\n" % i, parent=self.tip)
            return None
        assert action == "ok"
        return result

    def same(self):
        self.commit(self.contents + self.entry.encode() + b"\n", parent=self.tip)

    def run(self, args, *, trusted=True):
        self.requests.clear()
        if trusted:
            args = [*args, "ca=" + str(self.cert)]
        result = subprocess.run(
            [*args, "--ponymaxthreads=1"],
            env=self.env, cwd=self.root, timeout=20, capture_output=True,
        )
        assert ORIGINAL not in result.stdout + result.stderr
        return result

    def check(self, steps, status, verify=(), *, descendants=0, fail_depth=0,
              path="history", entry="private-event", mode=b"100755"):
        self.path, self.entry, self.mode = path, entry, mode
        self.steps, self.index = steps, -1
        self.descendants, self.fail_depth = descendants, fail_depth
        self.pending = None
        self.depths = []
        self.posts = {}
        self.commit(ORIGINAL, mode)
        args = self.args + ["file=" + path, "entry=" + entry]
        result = self.run(args)
        assert entry.encode() not in result.stdout + result.stderr
        self.check_exchange(result, status, verify)
        self.check_tip()
        print("Verified", steps, "depths", self.depths, "exit", status, flush=True)

    def check_exchange(self, result, status, verify, *, pinned=False, unchanged=False):
        steps = self.steps
        assert result.returncode == status, (steps, result, self.requests)
        proposed = re.findall(rb"^Proposed ([a-f0-9]{40})$", result.stderr, re.M)
        assert len(proposed) == len(steps), (steps, result)
        expected = FETCH.copy() if pinned else []
        for i, action in enumerate(steps):
            expected.extend(FETCH)
            expected.append(DISCOVER)
            if action not in ("stale", "remove", "refused"):
                expected.append(PUSH)
                assert self.posts[i] == proposed[i]
        reads = list(verify)
        if not steps or steps[-1] == "remove":
            reads.append(1)
        expected.extend(FETCH * len(reads))
        assert self.requests == expected, (steps, self.requests, expected)
        assert self.depths == ([1] * len(steps)) + reads, (steps, self.depths)
        if unchanged:
            assert status == 0 and result.stdout == b"unchanged\n", result
        elif status == 0:
            assert result.stdout == proposed[-1] + b"\n"
        else:
            assert not result.stdout
            if status == 2:
                assert result.stderr.endswith(b"Unresolved " + proposed[-1] + b"\n")
            else:
                assert b"Unresolved" not in result.stderr

    def exercise(self):
        valid = self.args + ["file=history", "entry=event"]
        untrusted = self.run(valid, trusted=False)
        assert untrusted.returncode == 1 and not self.requests and not untrusted.stdout
        assert untrusted.stderr == b"The HTTPS exchange failed.\n"
        for index, value in ((1, "push"), (3, "0"), (3, hex(int(valid[3]))),
                             (5, "HEAD"), (5, "refs/heads/"),
                             (5, "refs/tags/base"), (6, "history"),
                             (7, "event"), (6, "file="), (7, "entry=")):
            args = valid.copy()
            args[index] = value
            assert self.run(args).returncode == 1 and not self.requests
        assert self.run(valid[:1] + valid[2:]).returncode == 1 and not self.requests

        for invalid in (str(self.cert), "ca="):
            bad = self.run(valid + [invalid], trusted=False)
            assert bad.returncode == 1 and not self.requests
            assert b"Check TLS" in bad.stderr
        self.check(["ok"], 0, path="--ponyhelp", entry="--ponyhelp")
        self.check(["ok"], 0, entry="  event=42  ")
        self.check(["stale", "ok"], 0, path="--ponyhelp")
        self.check(["race", "ok"], 0, entry="--ponyhelp")
        self.check(["remove"], 1)
        self.check(["refused"], 1)
        self.check([], 1, fail_depth=1)
        self.check([], 1, mode=b"120000")
        self.check(["stale"] * 6, 1)
        self.check(["reject"] * 6, 1)
        mixed = ["stale", "reject"] * 3
        self.check(mixed, 1)

        for action in ("late", "absent", "same"):
            self.check([action], 2, [2])
        for count in range(5):
            depths = [2] if count < 2 else [2, 4]
            self.check(["drop"], 2 if count == 4 else 0, depths, descendants=count)
        self.check(["drop"], 2, [2, 4], descendants=2, fail_depth=4)
        self.check(mixed[:5] + ["drop"], 0, [2])
        self.check(mixed[:5] + ["absent"], 2, [2, 4])
        self.check(mixed[:5] + ["drop"], 2, [2], fail_depth=2)


class NoteRetry(Retry):
    target = "next-release.md"
    nested = True

    def tree(self):
        """Build a whole expected tree independently of the client."""
        def tree(rows):
            return self.git("mktree", "-z", data=b"".join(rows)).strip()

        if not self.files:
            return tree([b"100644 blob " + self.sibling + b"\tsibling\0"])
        rows = []
        if self.nested:
            nested = tree([b"100644 blob " + self.sibling + b"\tother.md\0"])
            rows.append(b"040000 tree " + nested + b"\tnested\0")
        ids = {}
        for name, (mode, data) in self.files.items():
            if data not in ids:
                ids[data] = self.git("hash-object", "-w", "--stdin", data=data).strip()
            rows.append(mode + b" blob " + ids[data] + b"\t" + name.encode() + b"\0")
        notes = tree(rows)
        return tree([b"040000 tree " + notes + b"\t.release-notes\0",
                     b"100644 blob " + self.sibling + b"\tsibling\0"])

    def publish(self, parent=None):
        parents = [] if parent is None else ["-p", parent]
        self.tip = self.git("commit-tree", self.tree(), *parents, data=b"Base").strip()
        self.git("update-ref", BRANCH, self.tip)

    def advance(self, remove=False):
        self.files[self.target] = (b"100755", b"competing writer\n")
        if remove:
            del self.files[self.names[-1]]
        else:
            self.files[self.names[0]] = (b"100644", b"revised fragment\n")
        self.publish(self.tip)

    def applied(self, proposed):
        assert self.git("rev-parse", BRANCH).strip() == proposed
        assert self.git("show", "-s", "--format=%P", proposed).strip() == self.tip
        mode, data = self.files.get(self.target, (b"100644", b""))
        for name in self.names:
            _, note = self.files.pop(name)
            data += note.rstrip() + b"\n\n"
        self.files[self.target] = (mode, data)
        self.tip = proposed
        self.check_tip()

    def check_tip(self):
        assert self.git("rev-parse", BRANCH).strip() == self.tip
        actual = self.git("rev-parse", BRANCH + "^{tree}").strip()
        assert self.tree() == actual
        if self.target in self.files:
            path = BRANCH + ":.release-notes/" + self.target
            assert self.git("show", path) == self.files[self.target][1]

    def check_notes(self, names, steps, status=0, *, initial=None, verify=(),
                    diagnostic=None):
        self.names = names
        self.steps, self.index = steps, -1
        self.pending, self.fail_depth, self.descendants = None, 0, 0
        self.depths, self.posts = [], {}
        self.files = {
            "skip.md": (b"100644", b"keep"),
            "1.0.0.md": (b"100644", b"old release"),
        }
        if initial == {}:
            self.files.clear()
        elif initial is None:
            self.files.update({
                self.target: (b"100755", ORIGINAL + b"\n"),
                "z.md": (b"100644", b"  private note  \t\r\n"),
                "a.md": (b"100755", b"second\0line\f\v"),
                "empty.md": (b"100644", b""),
            })
        else:
            self.files.update(initial)
        self.publish()
        result = self.run(self.args + ["note=" + name for name in names])
        for private in (b"private note", b"revised fragment", b"competing writer"):
            assert private not in result.stdout + result.stderr
        self.check_exchange(result, status, verify)
        if status == 1:
            assert diagnostic and diagnostic in result.stderr, result
        self.check_tip()
        print("Verified notes", len(names), steps, status, flush=True)

    def exercise(self):
        self.args[1] = "--push-notes"
        limit = "x" * (4096 - len(".release-notes/.md")) + ".md"
        for bad, diagnostic in (
            ([], b"1 to 100"),
            (["note="], b".md filename"),
            (["note=.md"], b".md filename"),
            (["note=bad.txt"], b".md filename"),
            (["note=next-release.md"], b"version files"),
            (["note=0.00.123.md"], b"version files"),
            (["note=nested/x.md"], b".md filename"),
            (["note=..\\x.md"], b".md filename"),
            (["note=a.md", "note=a.md"], b"only once"),
            (["note=a.md", "entry=x"], b"Use note="),
            (["ca=x", "note=a.md"], b"Use note="),
            (["note=x" + limit], b"4096 bytes"),
            (["note=%d.md" % n for n in range(101)], b"1 to 100"),
        ):
            result = self.run(self.args + bad)
            assert result.returncode == 1 and diagnostic in result.stderr, result
            assert not self.requests and not result.stdout
        missing = b"path does not exist"
        invalid = b"edit is invalid"
        names = ["z.md", "a.md", "empty.md"]
        self.check_notes(names, ["ok"])
        self.check_notes(names, ["stale", "ok"])
        self.check_notes(names, ["race", "ok"])
        self.check_notes(names, ["remove"], 1, diagnostic=missing)
        self.check_notes(names, ["drop"], verify=[2])
        self.check_notes(names, ["absent"], 2, verify=[2])
        self.check_notes(["z.md", "missing.md"], [], 1, diagnostic=missing)
        self.check_notes(["x.md"], [], 1, initial={}, diagnostic=missing)
        self.check_notes(["x.md"], [], 1, diagnostic=invalid,
                         initial={"x.md": (b"120000", b"skip.md")})
        self.check_notes(["skip.md"], [], 1, diagnostic=invalid,
                         initial={self.target: (b"120000", b"skip.md")})
        many = {str(i) + ".md": (b"100644", b"small") for i in range(97)}
        many["1.2..md"] = (b"100644", b"valid")
        many["1.2.x.md"] = (b"100644", b"valid")
        many[limit] = (b"100644", b"last")
        self.check_notes(list(many), ["ok"], initial=many)
        # Whitespace trims to an empty fragment, so the independent edit
        # budget cannot mask a missing aggregate input check.
        chunk = b" " * (1024 * 1024)
        repeated = {str(i) + ".md": (b"100644", chunk) for i in range(64)}
        self.check_notes(list(repeated), ["ok"], initial=repeated)
        over = {**repeated, self.target: (b"100644", b"!")}
        self.check_notes(list(repeated), [], 1, initial=over, diagnostic=invalid)
        # The final separator exceeds the output limit. If that check
        # disappears, the next lookup fails with a different diagnostic.
        text = b"a" * len(chunk)
        full = {name: (b"100644", text) for name in repeated}
        last = str(len(full) - 1) + ".md"
        full[last] = (b"100644", text[:1 - (2 * len(full))])
        self.check_notes([*full, "absent.md"], [], 1, initial=full,
                         diagnostic=invalid)


class PinnedRetry(NoteRetry):
    def incomplete(self, ref, commit):
        trees = self.git("rev-parse", ref + "^{tree}", ref + ":.release-notes")
        pack = self.git("pack-objects", "--stdout", data=commit + b"\n" + trees)
        return b"00000008NAK\n" + pack

    def post(self, service, data):
        if service == "git-upload-pack" and not self.read_pin:
            assert data == single_want(self.pin, 1), data
            self.read_pin = True
            if self.change == "partial":
                return self.incomplete(self.source, self.pin)
            if self.change == "refused":
                return b"0010ERR withheld"
            return self.git("upload-pack", "--stateless-rpc", ".", data=data)
        if service == "git-upload-pack" and self.read_pin and self.change == "branch-pack":
            assert data == single_want(self.tip, 1)
            self.depths.append(1)
            return self.incomplete(BRANCH, self.tip)
        return super().post(service, data)

    def start(self, steps, change):
        self.steps, self.index = steps, -1
        self.pending, self.fail_depth, self.descendants = None, 0, 0
        self.depths, self.posts = [], {}
        self.change, self.read_pin = change, False

    def save_pin(self):
        self.publish()
        self.pin = self.tip
        self.git("update-ref", self.source, self.pin)

    def check_pinned(self, result, status, verify, diagnostic, failed_source, prefix,
                     *, unchanged=False):
        assert self.read_pin and self.requests[:2] == FETCH, result
        assert self.git("rev-parse", self.source).strip() == self.pin
        if diagnostic:
            assert diagnostic in result.stderr, result
        assert (prefix in result.stderr) == failed_source
        if failed_source:
            assert b"Proposed " not in result.stderr
            assert result.returncode == 1 and not result.stdout, result
            assert self.requests == FETCH and not self.posts
        else:
            self.check_exchange(result, status, verify, pinned=True, unchanged=unchanged)
        self.check_tip()


class RotationRetry(PinnedRetry):
    source = "refs/tags/published"

    def advance(self, remove=False):
        if self.change == "race":
            self.files[self.target] = (b"100644", b"next release")
        else:
            self.files["keep.md"] = (b"100755", b"changed")
        self.publish(self.tip)

    def applied(self, proposed):
        assert self.git("show", "-s", "--format=%P", proposed).strip() == self.tip
        self.files[self.archive] = self.files[self.target]
        self.files[self.target] = (b"100644", b"")
        self.tip = proposed
        self.check_tip()

    def rotate(self, steps, status=0, change=None, verify=(), diagnostic=None,
               version="1.2.3"):
        self.start(steps, change)
        self.archive = version + ".md"
        self.files = {"keep.md": (b"100644", b"unchanged")}
        if change == "no-directory":
            self.files = {}
        elif change != "missing-source":
            mode = b"100755" if change == "mode-source" else b"100644"
            self.files[self.target] = (mode, b"" if change == "empty" else ORIGINAL)
        self.save_pin()
        if change == "newer":
            self.files[self.target] = (b"100644", b"next release")
        elif change == "mode":
            self.files[self.target] = (b"100755", ORIGINAL)
        elif change == "missing":
            del self.files[self.target]
        elif change == "exists":
            del self.files[self.target]
            self.files[self.archive] = (b"100644", b"earlier release")
        self.files["new.md"] = (b"100644", b"late addition")
        self.publish(self.tip)

        args = ["version=" + version, "announced=" + self.pin.decode()]
        result = self.run(self.args + args)
        assert b"next release" not in result.stdout + result.stderr
        failed_source = change in ("partial", "refused", "mode-source", "missing-source",
                                   "no-directory")
        self.check_pinned(result, status, verify, diagnostic, failed_source,
                          b"Cannot read the announced draft.")
        print("Verified rotation", steps, change, status, flush=True)

    def exercise(self):
        self.args[1] = "--push-rotate"
        maximum = "1.2." + "3" * (4096 - len(".release-notes/1.2..md"))
        good = "announced=" + "1" * 40
        version = "version=1.2.3"
        for args in ([version], [version, "announced=" + "0" * 40],
                     [version, "announced=" + "A" * 40], [version, good, good],
                     [version, "id=" + "1" * 40], ["version=1.2", good],
                     ["version=" + maximum + "3", good]):
            result = self.run(self.args + args)
            assert not self.requests and result.returncode == 1 and not result.stdout, result
        self.rotate(["ok"])
        self.rotate(["ok"], change="empty")
        self.rotate(["stale", "ok"])
        self.rotate(["reject", "ok"])
        self.rotate(["race", "ok"])
        self.rotate(["drop"], verify=[2])
        self.rotate(["absent"], 2, verify=[2])
        conflict = b"The branch or an edited path changed."
        self.rotate(["race"], 1, "race", [1], conflict)
        self.rotate(["stale"], 1, "race", [1], conflict)
        self.rotate([], 1, "newer", diagnostic=conflict)
        self.rotate([], 1, "exists", diagnostic=b"archive already exists")
        self.rotate([], 1, "refused", diagnostic=b"server rejected the fetch")
        self.rotate([], 1, "partial", diagnostic=b"object is missing")
        self.rotate(["stale", "ok"], version=maximum)
        for change in ("missing", "missing-source", "no-directory"):
            self.rotate([], 1, change, diagnostic=b"path does not exist")
        for change in ("mode", "mode-source"):
            self.rotate([], 1, change, diagnostic=b"edit is invalid")


class RemovalRetry(PinnedRetry):
    source = "refs/tags/event"

    def advance(self, remove=False):
        if remove:
            del self.files[self.names[-1]]
        elif self.change == "race":
            self.files[self.names[-1]] = (b"100755", b"later edit")
        else:
            self.files[self.target] = (b"100644", b"later draft")
        self.publish(self.tip)

    def applied(self, proposed):
        assert self.git("show", "-s", "--format=%P", proposed).strip() == self.tip
        for name in self.names:
            del self.files[name]
        self.tip = proposed
        self.check_tip()

    def remove(self, steps, status=0, change=None, verify=(), diagnostic=None):
        self.start(steps, change)
        self.names = ["a.md"] if change in ("one", "partial", "branch-pack") else ["a.md", "z.md"]
        self.files = {"a.md": (b"100644", b""), "z.md": (b"100755", ORIGINAL)}
        self.nested = change != "last"
        if self.nested:
            self.files["skip.md"] = (b"100644", b"keep")
            self.files["1.2.3.md"] = (b"100644", b"archive")
            if change != "absent-draft":
                self.files[self.target] = (b"100755", b"draft")
        if change == "many":
            for i in range(98):
                name = str(i) + ".md"
                self.files[name] = (b"100644", b"more")
                self.names.append(name)
        elif change == "missing-source":
            del self.files["z.md"]
        elif change == "link-source":
            self.files["z.md"] = (b"120000", b"skip.md")
        branch = self.files
        if change == "no-source-dir":
            self.files = {}
        self.save_pin()
        self.files = branch
        if change == "no-branch-dir":
            self.files = {}
        elif change in ("link-source", "missing-source"):
            self.files["z.md"] = (b"100755", ORIGINAL)
        elif change == "newer":
            self.files["z.md"] = (b"100755", b"later edit")
        elif change == "mode":
            self.files["z.md"] = (b"100644", ORIGINAL)
        elif change == "link":
            self.files["z.md"] = (b"120000", b"skip.md")
        self.publish(self.tip)
        args = ["event=" + self.pin.decode(), *("note=" + name for name in self.names)]
        result = self.run(self.args + args)
        assert b"later edit" not in result.stdout + result.stderr
        failed_source = change in ("partial", "refused", "link-source", "missing-source",
                                   "no-source-dir")
        self.check_pinned(result, status, verify, diagnostic, failed_source,
                          b"Cannot read the notes at the event commit.")
        print("Verified removal", steps, change, status, flush=True)

    def exercise(self):
        self.args[1] = "--push-remove-notes"
        pin = "event=" + "1" * 40
        note = "note=a.md"
        for args in ([pin], [note], ["event=" + "0" * 40, note],
                     ["event=" + "A" * 40, note], ["id=" + "1" * 40, note],
                     [pin, "note=next-release.md"], [pin, "note=1.2.3.md"],
                     [pin, "note=x/a.md"], [pin, note, note],
                     [pin, *("note=%d.md" % i for i in range(101))]):
            result = self.run(self.args + args)
            assert not self.requests and result.returncode == 1 and not result.stdout, result
            if args == [note]:
                assert b"Supply event=HEX" in result.stderr, result
        for change in (None, "one", "many", "last", "absent-draft"):
            self.remove(["ok"], change=change)
        for action in ("stale", "reject", "race"):
            self.remove([action, "ok"])
        self.remove(["drop"], verify=[2])
        self.remove(["absent"], 2, verify=[2])
        conflict = b"The branch or an edited path changed."
        self.remove(["race"], 1, "race", [1], conflict)
        self.remove(["stale"], 1, "race", [1], conflict)
        self.remove(["remove"], 1, diagnostic=b"path does not exist")
        for change in ("mode", "newer"):
            self.remove([], 1, change, diagnostic=conflict)
        for change in ("link", "link-source"):
            self.remove([], 1, change, diagnostic=b"edit is invalid")
        for change in ("missing-source", "no-source-dir", "no-branch-dir"):
            self.remove([], 1, change, diagnostic=b"path does not exist")
        self.remove([], 1, "refused", diagnostic=b"server rejected the fetch")
        for change in ("partial", "branch-pack"):
            self.remove([], 1, change, diagnostic=b"object is missing")


class VersionRetry(PinnedRetry):
    source = "refs/tags/release-1.2.3"
    target = "VERSION"

    def tree(self):
        rows = []
        for name, (mode, data) in self.files.items():
            oid = self.git("hash-object", "-w", "--stdin", data=data).strip()
            rows.append(mode + b" blob " + oid + b"\t" + name.encode() + b"\n")
        return self.git("mktree", data=b"".join(rows)).strip()

    def incomplete(self, ref, commit):
        ids = self.git("rev-parse", ref + "^{tree}", ref + ":sibling")
        pack = self.git("pack-objects", "--stdout", data=commit + b"\n" + ids)
        return b"00000008NAK\n" + pack

    def check_tip(self):
        assert self.git("rev-parse", BRANCH).strip() == self.tip
        assert self.git("rev-parse", BRANCH + "^{tree}").strip() == self.tree()

    def replace(self):
        self.files[self.target] = (self.files[self.target][0], self.desired)

    def same(self):
        self.replace()
        self.publish(self.tip)

    def advance(self, remove=False):
        self.files["sibling"] = (b"100644", b"later edit")
        if remove:
            del self.files[self.target]
        elif self.change == "concurrent":
            self.replace()
        elif self.change == "conflict":
            self.files[self.target] = (b"100644", b"another release\n")
        else:
            self.files[self.target] = (b"100755", self.files[self.target][1])
        self.publish(self.tip)

    def applied(self, proposed):
        assert self.git("show", "-s", "--format=%P", proposed).strip() == self.tip
        raw = self.git("cat-file", "commit", proposed)
        assert raw.split(b"\n\n", 1)[1] == (
            b"Update VERSION in preparation for " + self.desired[:-1] + b" release\n")
        self.replace()
        self.tip = proposed
        self.check_tip()

    def update(self, steps, status=0, change=None, verify=(), *, unchanged=False,
               old=b"snapshot\n", mode=b"100644", version="1.2.3", diagnostic=None):
        self.start(steps, change)
        self.desired = version.encode() + b"\n"
        self.files = {"sibling": (b"100644", b"keep")}
        if change == "link-source":
            self.files[self.target] = (b"120000", self.desired)
        elif change != "missing-source":
            self.files[self.target] = (mode, old)
        source_files = self.files.copy()
        failed_source = change in ("missing-source", "link-source", "partial", "refused")
        self.save_pin()
        if failed_source:
            self.files[self.target] = (b"100644", b"valid\n")
        elif change == "missing":
            del self.files[self.target]
        elif change == "link":
            self.files[self.target] = (b"120000", self.desired)
        elif change in ("current", "branch-pack", "tag"):
            self.replace()
        elif change == "different":
            self.files[self.target] = (b"100644", ORIGINAL + b"changed")
        elif change == "no-lf":
            self.files[self.target] = (b"100644", self.desired[:-1])
        if self.files != source_files:
            self.publish(self.tip)
        if change == "tag":
            self.git("tag", "-a", "indirect", "-m", "Indirect", self.tip)
            self.git("symbolic-ref", BRANCH, "refs/tags/indirect")
            self.tip = self.git("rev-parse", BRANCH).strip()
        result = self.run(self.args + ["version=" + version, "event=" + self.pin.decode()])
        assert b"private" not in result.stdout + result.stderr
        self.check_pinned(result, status, verify, diagnostic, failed_source,
                          b"Cannot read VERSION at the event commit.", unchanged=unchanged)
        if change == "tag":
            self.git("update-ref", "--no-deref", BRANCH, self.tip + b"^{}")
        print("Verified VERSION", steps, change, status, flush=True)

    def exercise(self):
        self.args[1] = "--push-version"
        maximum = "01.2." + "3" * (1024 - len("refs/tags/release-01.2."))
        event = "event=" + "1" * 40
        version = "version=1.2.3"
        for args in ([version], [version, event, event], [version, "event="],
                     [version, "event=" + "0" * 40], [version, "event=" + "A" * 40],
                     [version, event[:-1]], [version, "id=" + "1" * 40],
                     ["release=1.2.3", event],
                     ["version=1..2", event], ["version=1.2.٣", event],
                     ["version=" + maximum + "3", event]):
            result = self.run(self.args + args)
            assert not self.requests and result.returncode == 1 and not result.stdout, result

        result = self.run(self.args[:5] + ["refs/tags/base", version, event])
        assert not self.requests and result.returncode == 1 and not result.stdout, result

        self.update(["ok"], old=ORIGINAL, mode=b"100755")
        self.update(["ok"])
        self.update(["ok"], old=b"", version=maximum)
        self.update(["ok"], old=b"1.2.3")
        self.update([], old=b"1.2.3\n", unchanged=True)
        self.update([], change="current", unchanged=True)
        self.update(["stale", "ok"])
        self.update(["race", "ok"])
        self.update(["race"], 0, "concurrent", [1], unchanged=True)
        self.update(["reject"] * 5 + ["race"], 1, "concurrent")
        conflict = b"edited path changed"
        self.update([], 1, "different", old=ORIGINAL, diagnostic=conflict)
        self.update([], 1, "no-lf", diagnostic=conflict)
        self.update(["stale"], 1, "conflict", [1], diagnostic=conflict)
        self.update(["remove"], 1, diagnostic=b"path does not exist")
        self.update([], 1, "refused")
        for change in ("missing-source", "missing"):
            self.update([], 1, change, diagnostic=b"path does not exist")
        for change in ("link-source", "link", "tag"):
            self.update([], 1, change, diagnostic=b"edit is invalid")
        for change in ("partial", "branch-pack"):
            self.update([], 1, change, diagnostic=b"object is missing")
        self.update(["drop"], 0, verify=[2])
        self.update(["same"], 2, verify=[2])

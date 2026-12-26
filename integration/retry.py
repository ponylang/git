"""Run the retry example against a sequence of real Git transactions."""

import re
import subprocess


BRANCH = "refs/heads/entries"
ORIGINAL = b"private\x00bytes"
FETCH = [("GET", "/a/r.git/info/refs?service=git-upload-pack"),
         ("POST", "/a/r.git/git-upload-pack")]
DISCOVER = ("GET", "/a/r.git/info/refs?service=git-receive-pack")
PUSH = ("POST", "/a/r.git/git-receive-pack")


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
        self.hooks.mkdir()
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
            assert data[4:].startswith(b"want " + self.tip + b" ")
            depth = int(re.search(rb"deepen (\d+)\n", data)[1])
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
            self.commit(self.contents + self.entry.encode() + b"\n", parent=self.tip)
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
        assert result.returncode == status, (steps, result, self.requests)
        assert entry.encode() not in result.stdout + result.stderr
        proposed = re.findall(rb"^Proposed ([a-f0-9]{40})$", result.stderr, re.M)
        assert len(proposed) == len(steps), (steps, result)
        expected = []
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
        if status == 0:
            assert result.stdout == proposed[-1] + b"\n"
        else:
            assert not result.stdout
            if status == 2:
                assert result.stderr.endswith(b"Unresolved " + proposed[-1] + b"\n")
            else:
                assert b"Unresolved" not in result.stderr
        self.check_tip()
        print("Verified", steps, "depths", self.depths, "exit", status, flush=True)

    def exercise(self):
        main = self.git("rev-parse", "HEAD")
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
        assert self.git("rev-parse", "HEAD") == main

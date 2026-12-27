"""Exercise the HTTPS adapter against Git on a disposable TLS server."""

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import os
from pathlib import Path
import ssl
import subprocess
import sys
import tempfile
import threading

from retry import NoteRetry, RemovalRetry, Retry, RotationRetry, VersionRetry, single_want


if not __debug__:
    raise RuntimeError("Run with assertions enabled")


def certificate(root, name):
    config = root / "cert.conf"
    config.write_text(
        "[req]\ndistinguished_name=dn\nx509_extensions=ext\nprompt=no\n"
        f"[dn]\nCN={name}\n[ext]\nsubjectAltName=DNS:{name}\n"
    )
    cert = root / (name + ".crt")
    key = root / (name + ".key")
    subprocess.run(
        ["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
         "-keyout", key, "-out", cert, "-config", config],
        capture_output=True, check=True, timeout=15,
    )
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(cert, key)
    return ctx, cert


def test(root, program, retry_program):
    env = {"PATH": os.environ["PATH"], "HOME": str(root), "GIT_CONFIG_NOSYSTEM": "1"}

    repo = root

    def git(*args, data=b""):
        return subprocess.check_output(
            ["git", "-c", "user.name=CI", "-c", "user.email=ci@example.org", *args],
            cwd=repo, env=env, input=data, timeout=15,
        )

    git("init", "-q", "--initial-branch=main", "--object-format=sha1")
    version = root / "VERSION"
    version.write_bytes(b"1")
    git("add", "VERSION")
    git("commit", "-qm", "Start")
    git("tag", "base")
    version.write_bytes(b"2")
    git("commit", "-qam", "Next")
    git("clone", "--quiet", "--bare", ".", "server.git")
    repo = root / "server.git"

    pin_modes = {"pin": 1, "pin-full": 0, "added": 2, "added-one": 1}

    batch_modes = {"batch": 1, "batch-full": 0, "--added": 2}
    batch_ids = []
    private_uploads = []
    pack_uploads = []
    pack_modes = {"--pack", "pack-commit-full", "pack-full"}
    history_wants = []
    selected_tag = b"refs/tags/0.8.0"
    moving = {"move-selection", "refuse-selection", "wrong-selection"}

    def rpc(service, *args, data=b""):
        opts = []
        if (mode in pin_modes or mode in batch_modes or mode in pack_modes) and case != "no-support":
            opts = ["-c", "uploadpack.allowReachableSHA1InWant=true"]
        if case == "no-atomic" and service == "git-receive-pack":
            opts = ["-c", "receive.advertiseAtomic=false"]
        if case == "hidden-target":
            opts = ["-c", "uploadpack.hideRefs=refs/heads/trunk"]
        if case == "hidden-head":
            opts = ["-c", "uploadpack.hideRefs=HEAD"]
        return git(*opts, service[4:], "--stateless-rpc", *args, ".", data=data)

    def advance():
        tip = git("commit-tree", "HEAD^{tree}", "-p", "HEAD", data=b"Concurrent")
        git("update-ref", "refs/heads/main", tip.strip())

    ctx, cert = certificate(root, "localhost")
    other, wrong = certificate(root, "other.invalid")

    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, *args):
            pass

        def do_GET(self):
            service = self.path.split("=")[-1]
            requests.append((self.command, self.path))
            assert service in ("git-upload-pack", "git-receive-pack")
            assert self.path == "/a/r.git/info/refs?service=" + service
            if mode == "retry" and service == "git-receive-pack":
                if not retry.advertise():
                    self.send_error(503)
                    return
            if case == "moved-tag" and service == "git-receive-pack":
                git("update-ref", "refs/tags/trigger", "HEAD")
            if case == "stale" and service == "git-receive-pack":
                advance()
            line = ("# service=" + service + "\n").encode()
            if case == "no-lf":
                line = line.rstrip(b"\n")
            data = b"%04x" % (4 + len(line)) + line + b"0000"
            if case == "raw" or (case == "raw-push" and service == "git-receive-pack"):
                data = b""
            if case == "empty":
                data += b"0000"
            else:
                ad = rpc(service, "--advertise-refs")
                if case == "conflicting-head":
                    size = int(ad[:4], 16)
                    extra = b" symref=HEAD:refs/heads/main"
                    ad = (b"%04x" % (size + len(extra)) + ad[4:size-1] +
                          extra + ad[size-1:])
                if case == "wrong-head":
                    assert ad[4:44] != pin and ad[44:49] == b" HEAD"
                    ad = ad[:4] + pin + ad[44:]
                data += ad
                if case in moving:
                    # A second discovery would now return a different ID.
                    git("update-ref", selected_tag, "HEAD")
                if case == "no-shallow":
                    assert b" shallow " in data
                    data = data.replace(b" shallow ", b" unknown ", 1)
                if case == "boundary":
                    record = b"shallow " + git("rev-parse", "HEAD")
                    assert data.endswith(b"0000")
                    data = data[:-4] + b"%04x" % (4 + len(record)) + record + b"0000"
                if mode in pin_modes:
                    assert pin not in data
            self.reply(service, "advertisement", data)

        def do_POST(self):
            service = self.path.split("/")[-1]
            requests.append((self.command, self.path))
            assert service in ("git-upload-pack", "git-receive-pack")
            assert self.path == "/a/r.git/" + service
            assert self.headers["Content-Type"] == "application/x-" + service + "-request"
            data = self.rfile.read(int(self.headers["Content-Length"]))
            if case == "race" and service == "git-receive-pack":
                advance()
            if mode == "retry":
                result = retry.post(service, data)
                if result is None:
                    self.close_connection = True
                    return
                if result == 503:
                    self.send_error(503)
                    return
            else:
                if mode in pin_modes or mode in batch_modes:
                    if mode in pin_modes:
                        ids, level = [pin], pin_modes[mode]
                    else:
                        ids, level = list(dict.fromkeys(batch_ids)), batch_modes[mode]
                    options = b" ofs-delta no-progress"
                    depth = b""
                    if level:
                        options += b" shallow"
                        depth = b"000ddeepen %d\n" % level
                    wants = []
                    for oid in ids:
                        line = b"want " + oid + options + b"\n"
                        wants.append(b"%04x" % (4 + len(line)) + line)
                        options = b""
                    end = depth + b"00000009done\n"
                    want = b"".join(wants) + end
                    assert data == want, (data, want)
                    if case == "too-shallow":
                        data = data.replace(b"deepen 2", b"deepen 1")
                    if case == "subset":
                        data = wants[0] + end
                if case == "wrong-selection":
                    current = git("rev-parse", "HEAD").strip()
                    result = rpc(service, data=single_want(current, 1))
                elif case in ("refused", "refuse-selection"):
                    result = b"0010ERR withheld"
                else:
                    result = rpc(service, data=data)
            if mode == "--includes":
                history_wants.append(data)
            if mode == "private":
                private_uploads.append((data, result))
            if mode in pack_modes or mode in ("--select", "--refresh-pack", "listing"):
                pack_uploads.append((data, result))
            self.reply(service, "result", result)

        def reply(self, service, kind, data):
            phase = (service, kind)
            assert self.headers["Host"] == "localhost:" + port
            media = "application/x-" + service + "-" + kind
            assert self.headers["Accept"] == media
            auth = "Basic dGVzdDphOmI=" if mode in ("auth", "listing") else None
            assert self.headers.get("Authorization") == auth
            self.close_connection = True
            push = phase == ("git-receive-pack", "result")
            if case == "post-status" and kind == "result":
                self.send_response(503)
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            if case == "bad-pack" and kind == "result":
                data = data[:-1]
            if case == "stall":
                release.wait(12)
                return
            if case == "early" or (push and case == "drop"):
                return
            if case == "malformed":
                self.wfile.write(b"bad status\r\n\r\n")
                return
            if case in ("201", "204", "307") or (push and case == "redirect"):
                self.send_response(307 if push else int(case))
                self.send_header("Location", "/elsewhere")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            self.send_response(200)
            if case != "absent":
                wrong_type = case == "type" or (case == "post-type" and kind == "result")
                self.send_header("Content-Type", "text/html" if wrong_type else media)
            if case == "double":
                self.send_header("Content-Type", media)
            if case == "encoded":
                self.send_header("Content-Encoding", "gzip")
            if case == "transfer":
                self.send_header("Transfer-Encoding", "gzip")
            if case in ("large", "overflow"):
                try:
                    extra = b"x" * (1 << 23)
                    if case == "overflow":
                        self.send_header("Transfer-Encoding", "chunked")
                        self.end_headers()
                        self.wfile.write(b"%x\r\n" % len(data) + data + b"\r\n")
                        self.wfile.write(b"800000\r\n" + extra + b"\r\n0\r\n\r\n")
                    else:
                        self.send_header("Content-Length", str(len(data) + len(extra)))
                        self.end_headers()
                        self.wfile.write(data + extra)
                except (BrokenPipeError, ConnectionResetError, ssl.SSLEOFError):
                    pass
                return
            if case == "chunked":
                self.send_header("Transfer-Encoding", "chunked")
                self.end_headers()
                self.wfile.write(b"%x\r\n" % len(data) + data + b"\r\n")
                self.wfile.write(b"0\r\n\r\n")
                return
            if case != "close":
                size = len(data) + (case == "short")
                self.send_header("Content-Length", str(size))
            self.end_headers()
            self.wfile.write(data)

    failures = []

    class Server(ThreadingHTTPServer):
        daemon_threads = False

        def handle_error(self, request, client_address):
            failures.append(sys.exc_info()[1])

        def get_request(self):
            connection, address = super().get_request()
            connection.settimeout(8)
            return context.wrap_socket(connection, server_side=True), address

    error = b"The HTTPS exchange failed."
    unknown = b"The push result is incomplete or invalid. Check the remote."
    with Server(("127.0.0.1", 0), Handler) as server:
        port = str(server.server_port)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        requests = []
        release = threading.Event()
        context = ctx

        def check(scenario, action, expected, count, oid=None):
            nonlocal case, mode, context
            case, mode = scenario, action
            requests.clear()
            context = other if case == "wrong" else ctx
            idle = "250" if case == "stall" else "5000"
            args = [program, mode, port, idle]
            if case != "untrusted":
                args.append(wrong if case in ("wrong", "other-root") else cert)
            if oid is not None:
                args.append(oid)
                refs = git("show-ref")
            before = git("show", "HEAD:VERSION")
            cwd = root
            if mode == "bundle":
                cwd = root / ("bundle-" + case)
                cwd.mkdir()
            try:
                result = subprocess.run(
                    [*args, "--ponymaxthreads=1"],
                    env=env, cwd=cwd, timeout=7, capture_output=True,
                )
            finally:
                if case == "stall":
                    release.set()
            assert result.returncode == 0 and result.stdout == expected + b"\n", (
                case, mode, requests, result
            )
            assert len(requests) == count, (case, mode, requests)
            if oid is not None:
                assert b"withheld" not in result.stderr
                assert refs == git("show-ref")
            if mode == "bundle" or oid is not None:
                exchange = [("GET", "/a/r.git/info/refs?service=git-upload-pack"),
                            ("POST", "/a/r.git/git-upload-pack")]
                assert requests == exchange[:count]
                if mode == "bundle":
                    assert (cwd / "saved.bundle").exists() == (case == "normal")
            applied = expected in (b"ok", unknown)
            assert git("show", "HEAD:VERSION") == before + (b"!" if applied else b"")
            print("Verified", scenario, action, flush=True)

        def pack_tests():
            selector = b"id=" + pin
            branch = b"ref=refs/heads/main"
            head = git("rev-parse", "HEAD").strip()
            usage = b"Supply one ref=NAME or id=HEX after --pack."

            def run(*args, scenario="normal", action="--pack", count=2,
                    oid=None, failure=None, blocked=False, limited=False):
                nonlocal mode, case
                mode, case = action, scenario
                requests.clear()
                pack_uploads.clear()
                refs = git("show-ref")
                with tempfile.TemporaryDirectory() as work:
                    saved = Path(work) / "saved"
                    target = saved / "objects.pack"
                    if blocked:
                        saved.mkdir()
                        target.write_bytes(b"retained")
                    cmd = [program, mode, port, "5000", cert, *args, "--ponymaxthreads=1"]
                    if limited:
                        # Set the file size limit only in the client process.
                        setup = (
                            "import os, resource, signal, sys\n"
                            "signal.signal(signal.SIGXFSZ, signal.SIG_IGN)\n"
                            "resource.setrlimit(resource.RLIMIT_FSIZE, (16, 16))\n"
                            "os.execv(sys.argv[1], sys.argv[1:])"
                        )
                        cmd = [sys.executable, "-c", setup, *cmd]
                    result = subprocess.run(
                        cmd, env=env, cwd=work, timeout=7, capture_output=True,
                    )
                    exchange = [("GET", "/a/r.git/info/refs?service=git-upload-pack"),
                                ("POST", "/a/r.git/git-upload-pack")]
                    assert requests == exchange[:count], (case, mode, requests)
                    assert refs == git("show-ref")
                    if failure is None:
                        assert result.returncode == 0, result
                        assert result.stdout == oid + b"\n" and not result.stderr, result
                        [(want, reply)] = pack_uploads
                        name = args[0].removeprefix(b"ref=").removeprefix(b"id=")
                        direct = git("rev-parse", name).strip()
                        assert want == single_want(direct, int(action == "--pack"))
                        assert target.read_bytes() == reply[reply.index(b"PACK"):]
                        git("index-pack", target)
                    else:
                        assert result.returncode == 1 and not result.stdout, result
                        assert result.stderr == failure + b"\n", result
                        if blocked:
                            assert target.read_bytes() == b"retained"
                        elif limited:
                            assert target.stat().st_size == 16
                        else:
                            assert not saved.exists()
                print("Verified pack", action, scenario, args, flush=True)

            run(selector, oid=pin)
            run(branch, oid=head)
            run(pin, action="pack-commit-full", oid=pin)
            run(b"refs/heads/main", action="pack-full", oid=head)
            write_error = b"Cannot create saved/objects.pack. Check the path."
            run(selector, blocked=True, failure=write_error)
            if os.name == "posix":
                run(selector, limited=True, failure=write_error)
            run(selector, scenario="no-support", count=1, failure=missing)
            run(selector, scenario="refused", failure=b"The server rejected the fetch.")
            run(selector, scenario="bad-pack", failure=invalid)
            run(branch, scenario="post-status", failure=b"HTTP 503")
            run(branch, scenario="raw", count=1, failure=invalid)
            run(b"id=bad", count=1, failure=bad_id)
            run(b"ref=refs/tags/absent", count=1,
                failure=b"The ref is missing from the available refs.")
            for args in ((), (b"id=",), (b"ref=",), (pin,), (branch, selector)):
                run(*args, count=0, failure=usage)
            git("tag", "-a", "-m", "tag", "marked", pin)
            run(b"ref=refs/tags/marked", oid=pin)
            git("tag", "-d", "marked")

        def selection_tests():
            before = git("show-ref")
            head = git("rev-parse", "HEAD").strip()
            git("tag", "-a", "-m", "version", "0.8.0", pin)
            tag = git("rev-parse", selected_tag).strip()
            git("update-ref", "refs/tags/keep", tag)
            git("tag", "0.7.0", head)
            blob = git("rev-parse", "HEAD:VERSION").strip()
            git("tag", "blob", blob)
            refs = git("show-ref")
            get = ("GET", "/a/r.git/info/refs?service=git-upload-pack")
            post = ("POST", "/a/r.git/git-upload-pack")

            def run(work, action, args, scenario, wants, discover=True):
                nonlocal mode, case
                mode, case = action, scenario
                requests.clear()
                pack_uploads.clear()
                result = subprocess.run(
                    [program, mode, port, "5000", cert, *args, "--ponymaxthreads=1"],
                    env=env, cwd=work, timeout=7, capture_output=True,
                )
                assert requests == [get] * discover + [post] * len(wants), (scenario, requests)
                assert sorted(w for w, _ in pack_uploads) == sorted(wants), pack_uploads
                if scenario in moving:
                    git("update-ref", selected_tag, tag, head)
                assert git("show-ref") == refs
                return result

            def listing(task, scenario, wants, expected):
                result = run(root, "listing", [task], scenario, wants)
                assert result.returncode == 0 and not result.stderr, result
                lines = result.stdout.splitlines()
                if task == "reuse":
                    lines.sort()
                    expected.sort()
                assert lines == expected, result
                print("Verified selection", task, scenario, flush=True)

            first = b"tag=0.8.0"
            second = b"tag=0.7.0"
            no_ref = b"The ref is missing from the available refs."
            selected = selected_tag + b" " + tag + b" " + pin + b" 1"
            full = b"full refs/heads/main " + head + b" " + head + b" 2"
            one = single_want(tag, 1)
            all_history = single_want(head, 0)
            listing("move", "move-selection", [one],
                    [b"listed " + tag, b"selected " + selected])
            listing("reuse", "normal", [single_want(tag, 2), all_history],
                    [b"head " + head, b"branch " + head, b"two " + selected, full])
            listing("local", "no-shallow", [all_history],
                    [b"absent " + no_ref, b"shallow " + missing, b"returned", full])
            listing("blob", "normal", [single_want(blob, 0)], [b"blob " + missing])

            def choose(args, *, scenario="normal", want=one, oid=pin,
                       failure=None, discover=True, blocked=False):
                with tempfile.TemporaryDirectory() as work:
                    saved = Path(work) / "saved"
                    path = saved / "objects.pack"
                    if blocked:
                        saved.mkdir()
                        path.write_bytes(b"untouched")
                    wants = [want] if want else []
                    result = run(work, "--select", args, scenario, wants, discover)
                    if failure is None:
                        assert result.returncode == 0 and not result.stderr, result
                        assert result.stdout == oid + b"\n", result
                        [(_, reply)] = pack_uploads
                        assert path.read_bytes() == reply[reply.index(b"PACK"):]
                        git("index-pack", path)
                    else:
                        assert result.returncode == 1 and not result.stdout, result
                        assert result.stderr == failure + b"\n", result
                        if blocked:
                            assert path.read_bytes() == b"untouched"
                        else:
                            assert not saved.exists()

                print("Verified selection", args, scenario, flush=True)

            options = [first, second]
            choose([first])
            choose([b"tag=absent", b"tag=main", b"tag=keep", second])
            choose(options, scenario="move-selection")
            choose([second, first], want=single_want(head, 1), oid=head)
            choose([b"tag=absent", first])
            choose([b"tag=main", b"tag=absent"], want=None, failure=no_ref)
            choose([first], blocked=True, failure=b"Cannot create saved/objects.pack. Check the path.")
            for scenario, failure in (("raw", invalid), ("307", b"HTTP 307"),
                                      ("no-shallow", missing)):
                choose(options, scenario=scenario, want=None, failure=failure)
            for scenario, failure in (("refuse-selection", b"The server rejected the fetch."),
                                      ("wrong-selection", b"A required Git object is missing."),
                                      ("bad-pack", invalid), ("post-type", error),
                                      ("post-status", b"HTTP 503")):
                choose(options, scenario=scenario, failure=failure)
            default = [b"default-branch"]
            for args in ([], [b"tag="], [b"ref=main"], [first, b"id=bad"],
                         default + [first], [first] + default):
                choose(args, want=None, discover=False,
                       failure=b"Use --select with default-branch or one or more tag=NAME values.")

            git("update-ref", "refs/heads/trunk", head)
            git("symbolic-ref", "HEAD", "refs/heads/trunk")
            refs = git("show-ref")
            for scenario in ("normal", "hidden-target", "hidden-head"):
                listing("target", scenario, [], [b"refs/heads/trunk"])
            listing("target", "conflicting-head", [], [b"invalid"])
            choose(default, want=single_want(head, 1), oid=head)
            for scenario, message in (("hidden-target", no_ref), ("hidden-head", no_ref),
                                      ("conflicting-head", invalid), ("wrong-head", invalid),
                                      ("no-shallow", missing)):
                choose(default, scenario=scenario, want=None, failure=message)
            git("update-ref", "refs/heads/trunk", pin, head)
            refs = git("show-ref")
            choose(default, want=single_want(pin, 1), oid=pin)
            no_branch = b"HEAD does not identify an advertised branch."
            git("symbolic-ref", "HEAD", "refs/tags/0.7.0")
            listing("target", "normal", [], [b"refs/tags/0.7.0"])
            choose(default, want=None, failure=no_branch)
            git("update-ref", "--no-deref", "HEAD", head)
            listing("target", "normal", [], [b"absent"])
            choose(default, want=None, failure=no_branch)
            git("symbolic-ref", "HEAD", "refs/heads/main")
            git("update-ref", "-d", "refs/heads/trunk")
            refs = git("show-ref")

            def packed(*ids):
                return git("pack-objects", "--stdout", data=b"".join(oid + b"\n" for oid in ids))

            tagged = git("pack-objects", "--stdout", "--revs", data=tag + b"\n")
            branch = git("pack-objects", "--stdout", "--revs", data=head + b"\n")
            marked = [b"ref=" + selected_tag]
            main = [b"ref=refs/heads/main"]

            def refresh(data, args=marked, *, scenario="normal", want=None,
                        oid=pin, failure=None, discover=True, blocked=False):
                with tempfile.TemporaryDirectory() as work:
                    source = Path(work) / "objects.pack"
                    saved = Path(work) / "saved"
                    path = saved / "objects.pack"
                    if data is not None:
                        source.write_bytes(data)
                    if blocked:
                        saved.mkdir()
                        path.write_bytes(b"retained")
                    result = run(work, "--refresh-pack", args, scenario,
                                 [want] if want else [], discover)
                    if failure is None:
                        assert result.returncode == 0 and not result.stderr, result
                        prefix = b"" if want else b"cached "
                        assert result.stdout == prefix + oid + b"\n", result
                    else:
                        assert result.returncode == 1 and not result.stdout, result
                        assert failure in result.stderr, result
                    if blocked:
                        assert path.read_bytes() == b"retained"
                    elif want and failure is None:
                        [(_, reply)] = pack_uploads
                        assert path.read_bytes() == reply[reply.index(b"PACK"):]
                        git("index-pack", path)
                    else:
                        assert not saved.exists()
                    if data is not None:
                        assert source.read_bytes() == data

            refresh(tagged)
            refresh(tagged, scenario="307", failure=b"HTTP 307")
            refresh(tagged, scenario="raw", failure=invalid)
            refresh(branch, main, oid=head)
            refresh(branch, [b"ref=HEAD"], oid=head, scenario="no-shallow")
            refresh(branch, want=one, scenario="move-selection")
            refresh(tagged, main, want=single_want(head, 1), oid=head)
            # A missing tag target or root also needs a fresh pack.
            refresh(packed(tag), want=one)
            refresh(packed(tag, pin), want=one)
            refresh(branch, [b"ref=refs/tags/absent"], failure=no_ref)
            refresh(branch, scenario="no-shallow", failure=missing)
            refresh(branch, scenario="refuse-selection", want=one,
                    failure=b"The server rejected the fetch.")
            refresh(branch, scenario="bad-pack", want=one, failure=invalid)
            refresh(branch, blocked=True, want=one, failure=b"Cannot create saved/")
            refresh(tagged[:-1], failure=invalid)
            refresh(None, discover=False, failure=b"Cannot read objects.pack")
            for args in ([], [b"ref="], [first], marked + main):
                refresh(None, args, discover=False, failure=b"Supply one ref=NAME")
            with tempfile.TemporaryDirectory() as work:
                source = Path(work) / "objects.pack"
                limit = 64 * 1024 * 1024
                for size, message in ((limit + 1, b"Cannot read objects.pack"),
                                      (limit, invalid)):
                    with source.open("wb") as stream:
                        stream.truncate(size)
                    result = run(work, "--refresh-pack", marked, "normal", [],
                                 discover=(size == limit))
                    assert result.returncode == 1 and not result.stdout, result
                    assert message in result.stderr, result
                    assert source.stat().st_size == size
                    assert not (Path(work) / "saved").exists()
            print("Verified single-pack cache hits, replacements and failures", flush=True)
            git("tag", "-d", "keep", "0.8.0", "0.7.0", "blob")
            assert git("show-ref") == before

        def history_tests(parent):
            branch = b"ref=refs/heads/main"
            tip = git("rev-parse", "HEAD").strip()
            other = git("commit-tree", "HEAD^{tree}", data=b"Unrelated").strip()
            usage = b"Supply ref=refs/heads/BRANCH id=HEX depth=0..65535."

            def run(args, expected, *, failure=False, count=2, scenario="normal"):
                nonlocal case, mode
                case, mode = scenario, "--includes"
                requests.clear()
                history_wants.clear()
                refs = git("show-ref")
                result = subprocess.run(
                    [program, mode, port, "5000", cert, *args, "--ponymaxthreads=1"],
                    env=env, cwd=root, timeout=7, capture_output=True,
                )
                exchange = [("GET", "/a/r.git/info/refs?service=git-upload-pack"),
                            ("POST", "/a/r.git/git-upload-pack")]
                assert requests == exchange[:count] and refs == git("show-ref")
                assert result.returncode == int(failure), result
                output = expected + b"\n"
                assert result.stdout == (b"" if failure else output), result
                assert result.stderr == (output if failure else b""), result
                if count == 2:
                    level = int(args[2][6:])
                    assert history_wants == [single_want(tip, level)], history_wants
                print("Verified history", args, expected, flush=True)

            for oid, level in ((tip, 1), (parent, 2), (parent, 0), (parent, 65535),
                               (other, 0)):
                match = subprocess.run(
                    ["git", "merge-base", "--is-ancestor", oid, tip],
                    cwd=repo, env=env, timeout=7, check=False,
                )
                assert match.returncode in (0, 1)
                run([branch, b"id=" + oid, b"depth=%d" % level],
                    b"absent" if match.returncode else b"included")
            selector = b"id=" + parent
            args = [branch, selector, b"depth=1"]
            run(args, b"A required Git object is missing.", failure=True)
            run(args, b"HTTP 503", failure=True, scenario="post-status")
            run(args, invalid, failure=True, scenario="bad-pack")
            run(args, b"The server rejected the fetch.", failure=True, scenario="refused")
            run([b"ref=refs/heads/missing", *args[1:]],
                b"The ref is missing from the available refs.", failure=True, count=1)
            for bad in ([], args[:-1], [*args, b"extra"], [b"ref=HEAD", *args[1:]],
                        [b"ref=refs/tags/base", *args[1:]], [b"ref=refs/heads/", *args[1:]],
                        [branch, b"xx=" + parent, args[2]],
                        [branch, parent, args[2]], [branch, b"id=bad", args[2]],
                        [branch, b"id=" + (b"0" * 40), args[2]],
                        [branch, selector, b"level=1"]):
                run(bad, usage, failure=True, count=0)
            for level in (b"", b"+1", b"-1", b"1_1", b"1 ", b"000001", b"65536", b"99999"):
                run([branch, selector, b"depth=" + level], usage, failure=True, count=0)

        def batch_tests():

            def run(scenario, action, commits, expected, count=2, failure=None, args=None):
                nonlocal case, mode, batch_ids
                case, mode, batch_ids = scenario, action, commits
                requests.clear()
                before = git("show-ref", "--head")
                result = subprocess.run(
                    [program, action, port, "5000", cert,
                     *(args if args is not None else commits), "--ponymaxthreads=1"],
                    env=env, cwd=root, timeout=60, capture_output=True,
                )
                assert result.returncode == int(failure is not None), (
                    scenario, action, result.returncode, result.stderr
                )
                assert result.stdout == expected, (
                    scenario, action, len(result.stdout), result.stdout[:128],
                    len(expected), expected[:128], result.stderr
                )
                if failure is not None:
                    assert result.stderr == failure + b"\n", result.stderr
                assert b"withheld" not in result.stderr
                exchange = [("GET", "/a/r.git/info/refs?service=git-upload-pack"),
                            ("POST", "/a/r.git/git-upload-pack")]
                assert requests == exchange[:count], (scenario, action, requests)
                assert before == git("show-ref", "--head")
                print("Verified", scenario, action, len(commits), len(expected), flush=True)

            def commit(tree, *parents):
                args = [part for parent in parents for part in ("-p", parent)]
                return git("commit-tree", tree.strip(), *args, data=b"Test").strip()

            blob = git("hash-object", "-w", "--stdin", data=b"Batch").strip()

            def leaf(name):
                return b"100644 blob " + blob + b"\t" + name + b"\0"

            def folder(name):
                return b"040000 tree " + sub + b"\t" + name + b"\0"

            sub = git("mktree", "-z", data=leaf(b"new\n\xff")).strip()
            name = b"--ponynoscale"
            initial = commit(git("mktree", "-z", data=leaf(name)))
            left = commit(git("mktree", "-z", data=leaf(b"left")), initial)
            right_tree = git("mktree", "-z", data=folder(name) + folder(name + b"2"))
            right = commit(right_tree, initial)
            merged = commit(right_tree, left, right)
            git("update-ref", "refs/heads/event", merged)
            ids = [merged, initial, right, merged]
            lines = b"".join(oid + b"\n" for oid in ids)
            run("normal", "batch", ids, lines)
            run("normal", "batch-full", ids, lines)
            run("normal", "batch", [], bad_id + b"\n", 1)
            run("raw", "batch", [b"bad"], invalid + b"\n", 1)
            run("normal", "batch", [merged, b"bad"], bad_id + b"\n", 1)
            run("no-support", "batch", ids, missing + b"\n", 1)
            run("refused", "batch", ids, b"The server rejected the fetch.\n")
            run("bad-pack", "batch", ids, invalid + b"\n")
            run("307", "batch", ids, b"HTTP 307\n", 1)
            run("post-status", "batch", ids, b"HTTP 503\n")
            run("post-type", "batch", ids, error + b"\n")
            absent = b"A required Git object is missing."
            run("subset", "batch", [initial, merged], absent + b"\n")

            def group(oid, directory):
                parents = git("rev-list", "-1", "--parents", oid).split()[1:]
                base = parents[:1] or ["--root"]
                raw = git("diff-tree", "--name-only", "--no-commit-id", "-r",
                          "--no-renames", "--diff-filter=A", "-z", *base, oid)
                return b"".join(
                    path + b"\0" for path in raw.split(b"\0") if path
                    and (not directory or path.startswith(directory + b"/"))
                ) + b"\0"

            def added(commits, directory=b"", scenario="normal", failure=None):
                args = [b"dir=" + directory, *(b"id=" + oid for oid in commits)]
                expected = b""
                if failure is None:
                    groups = {oid: group(oid, directory) for oid in set(commits)}
                    expected = b"".join(groups[oid] for oid in commits)
                run(scenario, "--added", commits, expected, failure=failure, args=args)

            usage = b"Expected dir=DIR and 1 through 2048 id=HEX arguments."
            for args in ([], [b"dir="], [b"dir=", merged], [name, b"id=" + merged]):
                run("usage", "--added", [], b"", 0, usage, args)
            run("usage", "--added", [], b"", 0, usage, [b"other", b"id=" + merged])
            too_many = [b"dir="] + [b"id=" + initial] * 2049
            run("usage", "--added", [], b"", 0, usage, too_many)
            added([initial] * 2048)
            added([merged], scenario="refused", failure=b"The server rejected the fetch.")
            added(ids)
            added(ids, name)
            added([initial, merged])
            added([initial, merged], scenario="too-shallow", failure=absent)
            paths = [b"%03d" % i + b"x" * 252 for i in range(512)]
            paths[-1] = paths[-1][:-1]
            wide_tree = git("mktree", "-z", data=b"".join(map(leaf, paths)))
            wide = commit(wide_tree)
            unchanged = commit(wide_tree, wide)
            git("update-ref", "refs/heads/event", unchanged)
            assert len(group(wide, b"")) * 128 == 16 * 1024 * 1024
            added([wide] * 128)
            for extra in (unchanged, wide):
                added(([wide] * 128) + [extra],
                      failure=b"Cannot collect added paths within 16 MiB.")
            git("update-ref", "-d", "refs/heads/event")

        def atomic(scenario, expected, applied):
            nonlocal case, mode
            case, mode = scenario, "atomic"
            trigger, version = "refs/tags/trigger", "refs/tags/v1"
            head = git("rev-parse", "HEAD")
            git("tag", "-a", "trigger", "base", "-m", "Original")
            assert git("rev-parse", trigger + "^{}") != head
            before = git("show-ref", "--head")
            requests.clear()
            result = subprocess.run(
                [program, mode, port, "5000", cert, "--ponymaxthreads=1"],
                env=env, cwd=root, timeout=10, capture_output=True,
            )
            assert result.returncode == 0 and result.stdout == expected + b"\n", result
            exchange = [("GET", "/a/r.git/info/refs?service=git-upload-pack"),
                        ("POST", "/a/r.git/git-upload-pack"),
                        ("GET", "/a/r.git/info/refs?service=git-receive-pack")]
            if applied:
                exchange.append(("POST", "/a/r.git/git-receive-pack"))
                assert git("cat-file", "-t", version) == b"tag\n"
                assert git("rev-parse", version + "^{}") == head
                assert b" " + trigger.encode() + b"\n" not in git("show-ref")
                git("update-ref", "-d", version)
            else:
                if case == "moved-tag":
                    assert git("rev-parse", trigger) == head
                    assert b" " + version.encode() + b"\n" not in git("show-ref")
                else:
                    assert git("show-ref", "--head") == before
                git("update-ref", "-d", trigger)
            assert requests == exchange, (case, requests)
            assert git("rev-parse", "HEAD") == head
            print("Verified", scenario, mode, flush=True)

        def refresh(scenario, work, count, *, output=None, failure=None, private=False):
            nonlocal case, mode
            case, mode = scenario, "private" if private else "refresh"
            requests.clear()
            before = git("show-ref")
            result = subprocess.run(
                [program, mode, port, "5000", cert, "--ponymaxthreads=1"],
                env=env, cwd=work, timeout=7, capture_output=True,
            )
            if failure is None:
                assert result.returncode == 0 and result.stdout == output + b"\n", result
            else:
                assert result.returncode == 1 and not result.stdout, result
                if private:
                    assert result.stderr == failure + b"\n", result
                    assert not (work / "saved").exists()
                else:
                    assert result.stderr.count(failure) == 1, result
            exchange = [("GET", "/a/r.git/info/refs?service=git-upload-pack"),
                        ("POST", "/a/r.git/git-upload-pack")]
            assert requests == exchange[:count], (scenario, requests)
            assert git("show-ref") == before
            print("Verified refresh", scenario, requests, flush=True)

        def private_refresh(work):
            def offline(where, oid, path, expected):
                before = requests.copy()
                result = subprocess.run(
                    [program, "offline", oid, path, "--ponymaxthreads=1"],
                    env=env, cwd=where, timeout=7, capture_output=True,
                )
                assert result.returncode == 0 and result.stdout == expected, result
                assert requests == before

            def verify(bundle):
                names = git("bundle", "list-heads", bundle)
                assert set(names.splitlines()) == set(git("show-ref", "--head").splitlines())
                imported = bundle.parent / "import.git"
                git("init", "--bare", "-q", "--object-format=sha1",
                    "--initial-branch=main", imported)
                git("-C", imported, "fetch", "-q", bundle, "refs/heads/*:refs/heads/*",
                    "refs/tags/*:refs/tags/*")
                git("-C", imported, "fsck", "--strict", "--no-dangling")
                assert git("-C", imported, "show", "HEAD:VERSION") == b"2"

            def packet(line):
                return b"%04x" % (4 + len(line)) + line

            before = git("rev-parse", "HEAD").strip()
            old = git("commit-tree", "HEAD^{tree}", data=b"Retired").strip()
            git("update-ref", "refs/heads/retired", old)
            start = work / "repo.bundle"
            start.write_bytes(b"bad")
            refresh("normal", work, 0, failure=invalid, private=True)
            start.unlink()
            git("bundle", "create", start, "--all")
            original = start.read_bytes()
            refresh("normal", work, 1, output=b"unchanged", private=True)
            refresh("307", work, 1, failure=b"HTTP 307", private=True)
            refresh("empty", work, 1, private=True,
                    failure=b"The ref is missing from the available refs.")
            refresh("boundary", work, 1, private=True,
                    failure=b"Unsupported capability, object type or format.")
            git("update-ref", "-d", "refs/heads/retired")
            saved = "saved/repo.bundle"
            refresh("normal", work, 1, output=saved.encode(), private=True)
            renamed = work / saved
            assert start.read_bytes() == original
            header_only = renamed.read_bytes()
            assert original.split(b"\n\n", 1)[1] == header_only.split(b"\n\n", 1)[1]
            offline(renamed.parent, old, "VERSION", b"2")
            verify(renamed)
            shared = git("rev-parse", "HEAD:VERSION").strip()
            new = git("hash-object", "-w", "--stdin", data=b"fresh").strip()
            tree = git("mktree", data=b"100644 blob " + shared + b"\tVERSION\n"
                       + b"100644 blob " + new + b"\tnew\n").strip()
            tip = git("commit-tree", tree, "-p", before, data=b"Next").strip()
            git("update-ref", "refs/heads/main", tip)
            want = packet(b"want " + tip + b" ofs-delta no-progress\n") + b"0000"
            done = packet(b"done\n")
            request = want + packet(b"have " + before + b"\n") + done
            for scenario, failure in [
                ("refused", b"The server rejected the fetch."),
                ("bad-pack", invalid), ("post-type", error), ("post-status", b"HTTP 503"),
            ]:
                refresh(scenario, renamed.parent, 2, failure=failure, private=True)
            refresh("normal", renamed.parent, 2, output=saved.encode(), private=True)
            assert [data for data, _ in private_uploads] == [request] * 5
            ack = packet(b"ACK " + before + b"\n")
            reply = private_uploads[-1][1]
            assert reply.startswith(ack + b"PACK")
            full = rpc("git-upload-pack", data=want + done)
            assert full.startswith(b"0008NAK\nPACK")
            assert int.from_bytes(reply[len(ack)+8:len(ack)+12], "big") < int.from_bytes(
                full[16:20], "big")
            assert renamed.read_bytes() == header_only
            updated = renamed.parent / saved
            verify(updated)
            offline(updated.parent, old, "VERSION", b"2")
            offline(updated.parent, tip, "VERSION", b"2")
            offline(updated.parent, tip, "new", b"fresh")
            git("update-ref", "refs/heads/main", before)
            print("Verified private bundle updates and retained history", flush=True)

        case = mode = ""
        try:
            alias = root / "alias"
            alias.symlink_to(cert)
            for flag, pem in (("no-read", cert), ("no-stat", cert), ("nul", cert),
                              ("read", alias), ("read", root), ("read", version)):
                result = subprocess.run(
                    [program, flag, port, "5000", pem, "--ponymaxthreads=1"],
                    env=env, cwd=root, timeout=7, capture_output=True,
                )
                assert result.returncode == 2 and not requests, (flag, pem, result)
            invalid = b"The data is malformed or exceeds a processing limit."
            check("raw", "read", invalid, 1)
            check("raw-push", "push", invalid, 3)
            for name in ("untrusted", "wrong", "other-root"):
                check(name, "read", error, 0)
            check("empty", "bundle", b"The ref is missing from the available refs.", 1)
            check("bad-pack", "bundle", invalid, 2)
            check("307", "bundle", b"HTTP 307", 1)
            check("post-status", "bundle", b"HTTP 503", 2)
            check("post-type", "bundle", error, 2)
            check("normal", "bundle", b"2", 2)
            with tempfile.TemporaryDirectory() as standalone:
                private_refresh(Path(standalone))
            original = (root / "bundle-normal/saved.bundle").read_bytes()
            work = root / "refresh"
            work.mkdir()
            saved = work / "repo.bundle"
            refresh("normal", work, 0, failure=b"Cannot read")
            saved.write_bytes(original[:-1])
            refresh("normal", work, 0, failure=invalid)
            saved.write_bytes(original)
            refresh("normal", work, 1, output=b"unchanged")
            refresh("empty", work, 1, failure=b"ref is missing")
            refresh("boundary", work, 1, failure=b"Unsupported")
            refresh("307", work, 1, failure=b"HTTP 307")
            blob = git("hash-object", "-w", "--stdin", data=b"fresh").strip()
            tree = git("mktree", data=b"100644 blob " + blob + b"\tVERSION\n").strip()
            tip = git("commit-tree", tree, "-p", "HEAD", data=b"Refresh").strip()
            git("tag", "alias", tip)
            refresh("bad-pack", work, 2, failure=invalid)
            refresh("post-status", work, 2, failure=b"HTTP 503")
            assert not (work / "saved").exists()
            refresh("normal", work, 2, output=b"saved/repo.bundle")
            output = work / "saved/repo.bundle"
            names = git("bundle", "list-heads", output)
            assert set(names.splitlines()) == set(git("show-ref", "--head").splitlines())
            imported = work / "import.git"
            git("init", "--bare", "-q", "--object-format=sha1",
                "--initial-branch=main", imported)

            def inspect(*args):
                return git("-C", imported, *args)

            inspect("fetch", "-q", output, "refs/heads/*:refs/heads/*",
                    "refs/tags/*:refs/tags/*")
            assert inspect("show", "refs/tags/alias:VERSION") == b"fresh"
            inspect("fsck", "--strict", "--no-dangling")
            replacement = output.read_bytes()
            git("tag", "-d", "alias")
            refresh("normal", work, 1, output=b"unchanged")
            git("tag", "different")
            refresh("normal", work, 2, failure=b"Cannot create")
            git("tag", "-d", "different")
            assert output.read_bytes() == replacement and saved.read_bytes() == original
            check("normal", "all", b"1 to 2", 2)
            check("empty", "all", b"The ref is missing from the available refs.", 1)
            check("bad-pack", "all", invalid, 2)
            check("307", "all", b"HTTP 307", 1)
            check("post-status", "all", b"HTTP 503", 2)
            pin = git("rev-parse", "refs/tags/base").strip()
            history_tests(pin)
            git("tag", "-d", "base")
            bad_id = b"The name, ID, count, limit, suffix, metadata or file edit is invalid."
            missing = b"Unsupported capability, object type or format."
            pack_tests()
            selection_tests()
            check("normal", "pin", pin + b" 1", 2, pin)
            check("normal", "pin-full", pin + b" 1", 2, pin)
            check("raw", "pin", invalid, 1, b"bad")
            check("normal", "pin", bad_id, 1, b"bad")
            check("no-support", "pin", missing, 1, pin)
            check("refused", "pin", b"The server rejected the fetch.", 2, pin)
            check("bad-pack", "pin", invalid, 2, pin)
            check("post-status", "pin", b"HTTP 503", 2, pin)
            git("tag", "base", pin)

            blob = git("hash-object", "-w", "--stdin", data=b"Note").strip()
            notes = git("mktree", data=b"100644 blob " + blob + b"\tnew.md\n").strip()
            tree = git("mktree", data=b"040000 tree " + notes + b"\t.release-notes\n")
            pin = git("commit-tree", tree.strip(), "-p", "HEAD", data=b"Add note").strip()
            tip = git("commit-tree", "HEAD^{tree}", "-p", pin, data=b"Remove note")
            git("update-ref", "refs/heads/event", tip.strip())
            check("normal", "added", b".release-notes/new.md", 2, pin)
            check("normal", "added-one", b"A required Git object is missing.", 2, pin)
            git("update-ref", "-d", "refs/heads/event")
            batch_tests()
            check("normal", "read", b"full 2", 3)
            check("chunked", "read", b"full 2", 3)
            check("normal", "shallow", b"A required Git object is missing.", 3)
            check("normal", "missing", b"The ref is missing from the available refs.", 1)
            for name in ("201", "204", "307"):
                check(name, "push", b"HTTP " + name.encode(), 1)
            for name in ("type", "absent", "double", "encoded", "transfer", "large",
                         "overflow", "early", "short", "malformed", "stall"):
                check(name, "read", error, 1)
            check("stale", "push", b"The advertised ref differs from the expected value.", 3)
            check("race", "push", b"The server rejected the push.", 4)
            check("normal", "auth", b"ok", 4)
            check("no-lf", "push", b"ok", 4)
            check("close", "push", b"ok", 4)
            check("redirect", "push", unknown, 4)
            check("drop", "push", unknown, 4)
            atomic("normal", b"ok", True)
            atomic("no-atomic", b"Unsupported capability, object type or format.", False)
            atomic("moved-tag", b"The advertised ref differs from the expected value.", False)
            atomic("drop", unknown, True)
            case, mode = "normal", "retry"
            original_head = git("rev-parse", "HEAD")
            retry = Retry(root, git, retry_program, port, cert, env, requests)
            retry.exercise()
            assert git("rev-parse", "HEAD") == original_head
            retry = NoteRetry(root, git, retry_program, port, cert, env, requests)
            retry.exercise()
            assert git("rev-parse", "HEAD") == original_head
            retry = RotationRetry(root, git, retry_program, port, cert, env, requests)
            retry.exercise()
            assert git("rev-parse", "HEAD") == original_head
            retry = RemovalRetry(root, git, retry_program, port, cert, env, requests)
            retry.exercise()
            assert git("rev-parse", "HEAD") == original_head
            retry = VersionRetry(root, git, retry_program, port, cert, env, requests)
            retry.exercise()
            assert git("rev-parse", "HEAD") == original_head
            git("fsck", "--strict", "--no-dangling")
        finally:
            server.shutdown()
            thread.join()
    if failures:
        raise failures[0]
    repo = root / "import.git"
    repo.mkdir()
    git("init", "--bare", "-q", "--initial-branch=main", "--object-format=sha1")
    git("fetch", "-q", root / "bundle-normal/saved.bundle",
        "refs/heads/main:refs/heads/main",
        "refs/tags/base:refs/tags/base")
    assert git("show", "main:VERSION") == b"2"
    assert git("show", "base:VERSION") == b"1"
    git("fsck", "--strict", "--no-dangling")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        test(Path(tmp), Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve())

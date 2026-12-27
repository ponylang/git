use ".."
use "files"
use "net"
use "time"
use git = "../../git"
use https = "../../git/https"

type _Pinned is (_CheckDraft | _CheckNotes | _CheckVersion)
type _Operation is (_Line | _Notes | _Rotate | _RemoveNotes | _SetVersion)

actor Main
  new create(env: Env) =>
    try
      let args = env.args
      let last = args.size() - 1
      let with_ca = args(last)?.at("ca=")
      let stop = if with_ca then last else args.size() end
      let operation: (_Line | _Notes | _Pinned) =
        match args(1)?
        | "--push" if stop == 8 =>
          _Line(_value(args(6)?, "file=")?, _value(args(7)?, "entry=")?)
        | "--push-version" if stop == 8 =>
          let version = _value(args(6)?, "version=")?
          if (version.size() > (1024 - "refs/tags/release-".size())) or
            not ReleaseVersion(version)
          then
            error
          end
          _CheckVersion(
            git.ObjectId.from_hex(_value(args(7)?, "event=")?)?, version)
        | "--push-rotate" if stop == 8 =>
          let version = _value(args(6)?, "version=")?
          if (version.size() > (4096 - ".release-notes/.md".size())) or
            not ReleaseVersion(version)
          then
            error
          end
          _CheckDraft(
            git.ObjectId.from_hex(_value(args(7)?, "announced=")?)?, version)
        | "--push-notes" | "--push-remove-notes" =>
          let event =
            if args(1)? == "--push-remove-notes" then
              try
                git.ObjectId.from_hex(_value(args(6)?, "event=")?)?
              else
                env.err.print("Supply event=HEX with the push head commit ID.")
                env.exitcode(1)
                return
              end
            end
          let start: USize = if event is None then 6 else 7 end
          match \exhaustive\ _ReadNotes(args, start, stop)?
          | let names: Array[String] val =>
            match \exhaustive\ event
            | let id: git.ObjectId => _CheckNotes(id, names)
            | None => _Notes(names)
            end
          | let diagnostic: String =>
            env.err.print(diagnostic)
            env.exitcode(1)
            return
          end
        else error
        end
      let port = args(3)?.u16()?
      if args(3)? != port.string() then error end
      let branch = args(5)?
      if not branch.at("refs/heads/") or (branch.size() <= 11) then error end
      let roots =
        if with_ca then
          let caps =
            recover val FileCaps .> set(FileRead) .> set(FileStat) end
          FilePath(FileAuth(env.root), _value(args(last)?, "ca=")?, caps)
        end
      let server =
        https.Server(
          TCPConnectAuth(env.root), args(2)?, args(4)?, port
          where roots = roots)?
      let author =
        git.Signature("CI Bot", "ci@example.org", Time.now()._1.u64())?
      match \exhaustive\ operation
      | let request: _Pinned =>
        server.fetch_commit(
          request.source().hex,
          {(result: (git.Snapshot | https.Failure))(client: Main tag = this) =>
            client._source(env, server, branch, request, author, result)
          } val)
      | let edit: (_Line | _Notes) =>
        _Retry(env, server, branch, edit, author)
      end
    else
      env.err.print(
        "Check TLS and arguments. Use --push HOST PORT /path.git " +
        "refs/heads/BRANCH file=PATH entry=TEXT [ca=CA_FILE] " +
        "or --push-notes HOST PORT /path.git refs/heads/BRANCH " +
        "note=NAME.md [note=...] [ca=CA_FILE] or --push-remove-notes " +
        "HOST PORT /path.git refs/heads/BRANCH event=HEX " +
        "note=NAME.md [note=...] [ca=CA_FILE] or --push-rotate " +
        "HOST PORT /path.git refs/heads/BRANCH version=X.Y.Z " +
        "announced=HEX [ca=CA_FILE] or --push-version HOST PORT " +
        "/path.git refs/heads/BRANCH version=X.Y.Z event=HEX [ca=CA_FILE]")
      env.exitcode(1)
    end

  be _source(
    env: Env,
    server: https.Server,
    branch: String,
    request: _Pinned,
    author: git.Signature,
    result: (git.Snapshot | https.Failure))
  =>
    let prepared =
      match \exhaustive\ result
      | let snapshot: git.Snapshot =>
        match \exhaustive\ request
        | let version: _CheckVersion => version.prepare(snapshot)
        | let draft: _CheckDraft => draft.prepare(snapshot)
        | let notes: _CheckNotes => notes.prepare(snapshot)
        end
      | let err: https.Failure => err
      end
    match \exhaustive\ prepared
    | let edit: (_Rotate | _RemoveNotes | _SetVersion) =>
      _Retry(env, server, branch, edit, author)
    | let err: https.Failure =>
      env.err.print(request.diagnostic() + err.string())
      env.exitcode(1)
    end

  fun _value(arg: String, prefix: String): String ? =>
    if not arg.at(prefix) or (arg.size() == prefix.size()) then error end
    arg.trim(prefix.size())

actor _Retry
  let _env: Env
  let _server: https.Server
  let _branch: String
  let _operation: _Operation
  let _author: git.Signature

  new create(
    env: Env,
    server: https.Server,
    branch: String,
    operation: _Operation,
    author: git.Signature)
  =>
    _env = env
    _server = server
    _branch = branch
    _operation = operation
    _author = author
    _fetch(5)

  fun _fetch(retries: USize) =>
    _server.fetch(
      _branch,
      {(result: (git.Snapshot | https.Failure))(client: _Retry tag = this) =>
        client._prepare(result, retries)
      } val
      where depth = 1)

  be _prepare(result: (git.Snapshot | https.Failure), retries: USize) =>
    let proposal =
      match \exhaustive\ result
      | let snapshot: git.Snapshot => _operation(snapshot, _author)
      | let err: https.Failure => err
      end
    match \exhaustive\ proposal
    | let err: https.Failure => _fail(err)
    | _VersionCurrent => _env.out.print("unchanged")
    | ArchiveExists =>
      _env.err.print(ArchiveExists.string())
      _env.exitcode(1)
    | let update: git.Update =>
      match \exhaustive\ update.new_id
      | None => _fail(git.InvalidRequest)
      | let id: git.ObjectId =>
        _env.err.print("Proposed " + id.hex)
        _server.push(
          update,
          {(reply: (None | https.Failure))(client: _Retry tag = this) =>
            client._pushed(reply, id, retries)
          } val)
      end
    end

  be _pushed(
    reply: (None | https.Failure),
    id: git.ObjectId,
    retries: USize)
  =>
    match \exhaustive\ reply
    | None => _env.out.print(id.hex)
    | git.UnknownOutcome => _verify(id, 2)
    | let err: https.Failure =>
      if ((err is git.StaleRef) or (err is git.Rejected)) and (retries > 0)
      then
        // Another writer can change any file on the branch.
        _fetch(retries - 1)
      else
        _fail(err)
      end
    end

  fun _verify(id: git.ObjectId, depth: U16) =>
    _server.fetch(
      _branch,
      {(result: (git.Snapshot | https.Failure))(client: _Retry tag = this) =>
        client._verified(result, id, depth)
      } val
      where depth = depth)

  be _verified(
    result: (git.Snapshot | https.Failure),
    id: git.ObjectId,
    depth: U16)
  =>
    match result
    | let snapshot: git.Snapshot =>
      match snapshot.includes(id)
      | true =>
        _env.out.print(id.hex)
        return
      | git.MissingObject if depth == 2 =>
        _verify(id, 4)
        return
      end
    end
    // Even a complete negative search can race a push still in flight.
    _env.err.print("Unresolved " + id.hex)
    _env.exitcode(2)

  fun _fail(err: https.Failure) =>
    if err is git.Conflict then
      _env.err.print("The branch or an edited path changed.")
    else
      _env.err.print(err.string())
    end
    _env.exitcode(1)

class val _Line
  let _file: String
  let _line: String

  new val create(file: String, entry: String) =>
    _file = file
    _line = entry + "\n"

  fun apply(snapshot: git.Snapshot, author: git.Signature)
    : (git.Update | git.GitError)
  =>
    match \exhaustive\ snapshot.file(_file)
    | let old: String =>
      let put = git.Put(_file, old + _line)
      snapshot.edit([put], author, "Append CI entry\n")
    | let err: git.GitError => err
    end

use "files"
use "net"
use "time"
use git = "../../git"
use https = "../../git/https"

actor Main
  new create(env: Env) =>
    try
      let args = env.args
      if ((args.size() != 8) and (args.size() != 9)) or
        (args(1)? != "--push")
      then
        error
      end
      let port = args(3)?.u16()?
      if args(3)? != port.string() then error end
      let branch = args(5)?
      if not branch.at("refs/heads/") or (branch.size() <= 11) then error end
      let file = _value(args(6)?, "file=")?
      let entry = _value(args(7)?, "entry=")?
      let roots =
        if args.size() == 9 then
          let caps =
            recover val FileCaps .> set(FileRead) .> set(FileStat) end
          FilePath(FileAuth(env.root), _value(args(8)?, "ca=")?, caps)
        end
      let server =
        https.Server(
          TCPConnectAuth(env.root), args(2)?, args(4)?, port
          where roots = roots)?
      let author =
        git.Signature("CI Bot", "ci@example.org", Time.now()._1.u64())?
      _Append(env, server, branch, file, entry, author)
    else
      env.err.print(
        "Check TLS and arguments. Use --push HOST PORT /path.git " +
        "refs/heads/BRANCH file=PATH entry=TEXT [ca=CA_FILE]")
      env.exitcode(1)
    end

  fun _value(arg: String, prefix: String): String ? =>
    if not arg.at(prefix) or (arg.size() == prefix.size()) then error end
    arg.trim(prefix.size())

actor _Append
  let _env: Env
  let _server: https.Server
  let _branch: String
  let _file: String
  let _line: String
  let _author: git.Signature

  new create(
    env: Env,
    server: https.Server,
    branch: String,
    file: String,
    entry: String,
    author: git.Signature)
  =>
    _env = env
    _server = server
    _branch = branch
    _file = file
    _line = entry + "\n"
    _author = author
    _fetch(5)

  fun _fetch(retries: USize) =>
    _server.fetch(
      _branch,
      {(result: (git.Snapshot | https.Failure))(client: _Append tag = this) =>
        client._prepare(result, retries)
      } val
      where depth = 1)

  be _prepare(result: (git.Snapshot | https.Failure), retries: USize) =>
    let proposal =
      match \exhaustive\ result
      | let snapshot: git.Snapshot => _edit(snapshot)
      | let err: https.Failure => err
      end
    match \exhaustive\ proposal
    | let err: https.Failure => _fail(err)
    | let update: git.Update =>
      match \exhaustive\ update.new_id
      | None => _fail(git.InvalidRequest)
      | let id: git.ObjectId =>
        _env.err.print("Proposed " + id.hex)
        _server.push(
          update,
          {(reply: (None | https.Failure))(client: _Append tag = this) =>
            client._pushed(reply, id, retries)
          } val)
      end
    end

  fun _edit(snapshot: git.Snapshot): (git.Update | git.GitError) =>
    match \exhaustive\ snapshot.file(_file)
    | let old: String =>
      let put = git.Put(_file, old + _line)
      snapshot.edit([put], _author, "Append CI entry\n")
    | let err: git.GitError => err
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
        // Another run can change the same file. Recompute from its bytes.
        _fetch(retries - 1)
      else
        _fail(err)
      end
    end

  fun _verify(id: git.ObjectId, depth: U16) =>
    _server.fetch(
      _branch,
      {(result: (git.Snapshot | https.Failure))(client: _Append tag = this) =>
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
    _env.err.print(err.string())
    _env.exitcode(1)

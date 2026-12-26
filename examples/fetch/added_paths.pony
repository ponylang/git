use git = "../../git"
use https = "../../git/https"

actor AddedPaths
  """
  Emit one NUL-terminated group of NUL-terminated paths per commit.
  Check the exit code and the group count before using the result.
  """
  let _env: Env
  let _directory: String
  var _output: String iso = recover iso String end

  new create(env: Env, server: https.Server, start: USize) =>
    """
    Start at the dir=DIR argument in env.args. Read each following
    argument as id=HEX.
    """
    _env = env
    let args = env.args
    try
      let dir = args(start)?
      if (not dir.at("dir=")) or (args.size() <= (start + 1)) or
        (args.size() > (start + 2049))
      then
        error
      end
      let ids = recover iso Array[String](args.size() - (start + 1)) end
      var i = start + 1
      while i < args.size() do
        let id = args(i)?
        if not id.at("id=") then error end
        ids.push(id.trim(3))
        i = i + 1
      end
      _directory = dir.trim(4)
      server.fetch_commits(
        consume ids,
        {(result: (Array[git.Snapshot] val | https.Failure))
          (client: AddedPaths tag = this)
        =>
          client._next(result, 0)
        } val,
        2)
    else
      _directory = ""
      _fail("Expected dir=DIR and 1 through 2048 id=HEX arguments.")
    end

  be _next(result: (Array[git.Snapshot] val | https.Failure), i: USize) =>
    match \exhaustive\ result
    | let err: https.Failure => _fail(err.string())
    | let views: Array[git.Snapshot] val =>
      if i == views.size() then
        _env.out.write(_output = recover iso String end)
        return
      end
      try
        match \exhaustive\ views(i)?.additions(_directory)
        | let err: git.GitError => _fail(err.string())
        | let added: Array[git.Addition] val =>
          let limit: USize = 16 * 1024 * 1024
          for item in added.values() do
            if (item.path.size() + 1) > (limit - _output.size()) then error end
            _output .> append(item.path) .> push(0)
          end
          if _output.size() == limit then error end
          _output.push(0)
          _next(views, i + 1)
        end
      else
        _fail("Cannot collect added paths within 16 MiB.")
      end
    end

  fun _fail(message: String) =>
    _env.err.print(message)
    _env.exitcode(1)

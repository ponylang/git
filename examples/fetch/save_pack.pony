use ".."
use git = "../../git"
use https = "../../git/https"

actor SavePack
  """
  Fetch a single revision at depth one in a private working directory.
  Print the commit ID after saving the pack.
  """
  new create(env: Env, server: https.Server, index: USize) =>
    """
    Supply the index of the only remaining argument, ref=NAME or id=HEX.
    """
    let done =
      {(result: (git.PackedSnapshot | https.Failure))
        (client: SavePack tag = this)
      =>
        client._finish(env, result)
      } val
    try
      let arg = env.args(index)?
      if env.args.size() != (index + 1) then error end
      if arg.at("ref=") and (arg.size() > 4) then
        server.fetch_pack(arg.trim(4), done)
      elseif arg.at("id=") and (arg.size() > 3) then
        server.fetch_commit_pack(arg.trim(3), done)
      else
        error
      end
    else
      env.err.print("Supply one ref=NAME or id=HEX after --pack.")
      env.exitcode(1)
    end

  be _finish(env: Env, result: (git.PackedSnapshot | https.Failure)) =>
    match \exhaustive\ result
    | let saved: git.PackedSnapshot => SaveSnapshot(env, saved)
    | let err: https.Failure =>
      env.err.print(err.string())
      env.exitcode(1)
    end

use git = "../../git"
use https = "../../git/https"

actor CheckHistory
  """
  Look for a saved commit ID in a branch after a lost push reply.
  Absence cannot rule out a push still in progress.
  """

  new create(env: Env, server: https.Server, start: USize) =>
    """
    Read ref=refs/heads/BRANCH id=HEX depth=N from env.args at start.
    """
    let args = env.args
    try
      if args.size() != (start + 3) then error end
      let branch = args(start)?
      let id = args(start + 1)?
      let level = args(start + 2)?
      if not branch.at("ref=refs/heads/") or (branch.size() <= 15) or
        not id.at("id=") or not level.at("depth=")
      then
        error
      end
      let commit = git.ObjectId.from_hex(id.trim(3))?
      let depth = _depth(level.trim(6))?
      server.fetch(
        branch.trim(4),
        {(result: (git.Snapshot | https.Failure))
          (client: CheckHistory tag = this)
        =>
          client._received(env, commit, result)
        } val,
        depth)
    else
      env.err.print("Supply ref=refs/heads/BRANCH id=HEX depth=0..65535.")
      env.exitcode(1)
    end

  fun _depth(text: String): U16 ? =>
    if (text.size() == 0) or (text.size() > 5) then error end
    var n: U16 = 0
    for digit in text.values() do
      if (digit < '0') or (digit > '9') then error end
      n = (n *? 10) +? (digit - '0').u16()
    end
    n

  be _received(
    env: Env,
    commit: git.ObjectId,
    result: (git.Snapshot | https.Failure))
  =>
    let found =
      match \exhaustive\ result
      | let view: git.Snapshot => view.includes(commit)
      | let err: https.Failure => err
      end
    match \exhaustive\ found
    | true => env.out.print("included")
    | false => env.out.print("absent")
    | let err: https.Failure =>
      env.err.print(err.string())
      env.exitcode(1)
    end

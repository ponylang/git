use ".."
use git = "../../git"
use https = "../../git/https"

actor SavePack
  """
  Fetch a single revision at depth one in a private working directory.
  Print the commit ID after saving a pack. Prefix the ID with "cached "
  when reusing a pack.
  """
  new create(env: Env, server: https.Server, index: USize) =>
    """
    Supply the index of the only remaining argument, ref=NAME or id=HEX.
    """
    let done = _completion(env)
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

  new refresh(env: Env, server: https.Server, index: USize) =>
    """
    Reuse a trusted objects.pack from the same server and repository
    with the same access rights. Supply the index of the ref=NAME argument.
    """
    let name =
      try
        let arg = env.args(index)?
        if (env.args.size() != (index + 1)) or not arg.at("ref=") or
          (arg.size() == 4)
        then
          error
        end
        arg.trim(4)
      else
        env.err.print("Supply one ref=NAME after --refresh-pack.")
        env.exitcode(1)
        return
      end
    let data =
      try ReadInput.pack(env)?
      else
        env.err.print("Cannot read objects.pack. Check the path and size.")
        env.exitcode(1)
        return
      end
    server.discover_for_fetch(
      {(result: (https.AdvertisedRefs | https.Failure))
        (client: SavePack tag = this)
      =>
        client._refresh(env, name, data, result)
      } val)

  be _refresh(
    env: Env,
    name: String,
    data: String,
    result: (https.AdvertisedRefs | https.Failure))
  =>
    match \exhaustive\ result
    | let listing: https.AdvertisedRefs =>
      let id =
        try listing.refs(name)?
        else
          _finish(env, git.MissingRef)
          return
        end
      match \exhaustive\ git.ReadPack(data, id.hex)
      | let view: git.Snapshot => env.out.print("cached " + view.commit.hex)
      | git.MissingObject => listing.fetch_pack(name, _completion(env))
      | let err: git.GitError => _finish(env, err)
      end
    | let err: https.Failure => _finish(env, err)
    end

  new select(env: Env, server: https.Server, index: USize) =>
    """
    Choose the first available tag in caller order. Supply the index
    of the first tag=NAME argument.
    """
    try
      if index >= env.args.size() then error end
      let tags = recover iso Array[String](env.args.size() - index) end
      for arg in env.args.trim(index).values() do
        if not arg.at("tag=") or (arg.size() == 4) then error end
        tags.push("refs/tags/" + arg.trim(4))
      end
      let names: Array[String] val = consume tags
      server.discover_for_fetch(
        {(result: (https.AdvertisedRefs | https.Failure))
          (client: SavePack tag = this)
        =>
          client._choose(env, names, result)
        } val)
    else
      env.err.print("Supply one or more tag=NAME arguments after --select.")
      env.exitcode(1)
    end

  be _choose(
    env: Env,
    names: Array[String] val,
    result: (https.AdvertisedRefs | https.Failure))
  =>
    match \exhaustive\ result
    | let listing: https.AdvertisedRefs =>
      for name in names.values() do
        if listing.refs.contains(name) then
          listing.fetch_pack(name, _completion(env))
          return
        end
      end
      _finish(env, git.MissingRef)
    | let err: https.Failure => _finish(env, err)
    end

  fun tag _completion(env: Env): {((git.PackedSnapshot | https.Failure))} val =>
    {(result: (git.PackedSnapshot | https.Failure))
      (client: SavePack tag = this)
    =>
      client._finish(env, result)
    } val

  be _finish(env: Env, result: (git.PackedSnapshot | https.Failure)) =>
    match \exhaustive\ result
    | let saved: git.PackedSnapshot => SaveSnapshot(env, saved)
    | let err: https.Failure =>
      env.err.print(err.string())
      env.exitcode(1)
    end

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
    Choose the default branch or the first available tag in caller
    order. Supply the index of default-branch or the first tag=NAME.
    """
    try
      let names: (Array[String] val | None) =
        if env.args(index)? == "default-branch" then
          if env.args.size() != (index + 1) then error end
          None
        else
          let tags = recover iso Array[String](env.args.size() - index) end
          for arg in env.args.trim(index).values() do
            if not arg.at("tag=") or (arg.size() == 4) then error end
            tags.push("refs/tags/" + arg.trim(4))
          end
          consume tags
        end
      server.discover_for_fetch(
        {(result: (https.AdvertisedRefs | https.Failure))
          (client: SavePack tag = this)
        =>
          client._choose(env, names, result)
        } val)
    else
      env.err.print(
        "Use --select with default-branch or one or more tag=NAME values.")
      env.exitcode(1)
    end

  be _choose(
    env: Env,
    names: (Array[String] val | None),
    result: (https.AdvertisedRefs | https.Failure))
  =>
    match \exhaustive\ result
    | let listing: https.AdvertisedRefs =>
      match \exhaustive\ names
      | None => _default_branch(env, listing)
      | let tags: Array[String] val =>
        for name in tags.values() do
          if listing.refs.contains(name) then
            listing.fetch_pack(name, _completion(env))
            return
          end
        end
        _finish(env, git.MissingRef)
      end
    | let err: https.Failure => _finish(env, err)
    end

  fun tag _default_branch(env: Env, listing: https.AdvertisedRefs) =>
    match \exhaustive\ listing.head_target()
    | git.InvalidData => _finish(env, git.InvalidData)
    | None => _no_branch(env)
    | let name: String =>
      if not name.at("refs/heads/") then
        _no_branch(env)
        return
      end
      try
        if listing.refs("HEAD")? != listing.refs(name)? then
          _finish(env, git.InvalidData)
          return
        end
        listing.fetch_pack(name, _completion(env))
      else
        _finish(env, git.MissingRef)
      end
    end

  fun tag _no_branch(env: Env) =>
    env.err.print("HEAD does not identify an advertised branch.")
    env.exitcode(1)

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

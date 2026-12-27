use git = "../../git"
use https = "../../git/https"

actor \nodoc\ _Listing
  let _env: Env

  new create(env: Env, server: https.Server, mode: String) =>
    _env = env
    server.discover_for_fetch(
      {(result: (https.AdvertisedRefs | https.Failure))
        (client: _Listing tag = this)
      =>
        client._choose(result, mode)
      } val)

  be _choose(result: (https.AdvertisedRefs | https.Failure), mode: String) =>
    match \exhaustive\ result
    | let err: https.Failure => _env.out.print(err.string())
    | let ad: https.AdvertisedRefs =>
      let tagname = "refs/tags/0.8.0"
      let branch = "refs/heads/main"
      match mode
      | "target" =>
        match \exhaustive\ ad.head_target()
        | let name: String => _env.out.print(name)
        | None => _env.out.print("absent")
        | git.InvalidData => _env.out.print("invalid")
        end
      | "local" =>
        ad.fetch_pack("refs/tags/absent", _done("absent"))
        ad.fetch_pack(tagname, _done("shallow"))
        _marker()
        ad.fetch_pack(branch, _done("full"), 0)
      | "reuse" =>
        try
          _env.out.print("head " + ad.refs("HEAD")?.hex)
          _env.out.print("branch " + ad.refs(branch)?.hex)
        else
          _env.exitcode(2)
        end
        ad.fetch_pack(tagname, _done("two"), 2)
        ad.fetch_pack(branch, _done("full"), 0)
      | "blob" =>
        ad.fetch_pack("refs/tags/blob", _done("blob"), 0)
      else
        try
          _env.out.print("listed " + ad.refs(tagname)?.hex)
          ad.fetch_pack(tagname, _done("selected"))
        else
          _env.exitcode(2)
        end
      end
    end

  fun tag _done(label: String): {((git.PackedSnapshot | https.Failure))} val =>
    {(result: (git.PackedSnapshot | https.Failure))
      (client: _Listing tag = this)
    =>
      client._report(label, result)
    } val

  be _marker() => _env.out.print("returned")

  be _report(label: String, result: (git.PackedSnapshot | https.Failure)) =>
    match \exhaustive\ result
    | let err: https.Failure => _env.out.print(label + " " + err.string())
    | let saved: git.PackedSnapshot =>
      try
        let view = saved.snapshot
        let copy = git.ReadPack(saved.pack, view.commit.hex) as git.Snapshot
        let version = copy.file("VERSION") as String
        _env.out.print(
          label + " " + view.name + " " + view.tip.hex + " " +
            view.commit.hex + " " + version)
      else
        _env.exitcode(3)
      end
    end

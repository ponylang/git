use ".."
use "net"
use git = "../../git"
use https = "../../git/https"

actor Main
  new create(env: Env) =>
    try
      let args = env.args
      let server = https.Server(TCPConnectAuth(env.root), args(1)?, args(2)?)?
      if (args.size() == 4) and (args(3)? == "--refresh-private") then
        RefreshBundle(env, server where private_cache = true)
        return
      end
      if (args.size() == 4) and (args(3)? == "--refresh") then
        RefreshBundle(env, server)
        return
      end
      if (args.size() == 4) and (args(3)? == "--bundle") then
        server.fetch_bundle(
          {(result: (git.Bundle | https.Failure))(client: Main tag = this) =>
            match \exhaustive\ result
            | let bundle: git.Bundle => client._save(env, bundle)
            | let err: https.Failure =>
              env.err.print(err.string())
              env.exitcode(1)
            end
          } val)
        return
      end
      if args(3)? == "--select" then
        SavePack.select(env, server, 4)
        return
      end
      if args(3)? == "--refresh-pack" then
        SavePack.refresh(env, server, 4)
        return
      end
      if args(3)? == "--pack" then
        SavePack(env, server, 4)
        return
      end
      if args(3)? == "--includes" then
        CheckHistory(env, server, 4)
        return
      end
      if args(3)? == "--added" then
        AddedPaths(env, server, 4)
        return
      end
      let pin = args(3)? == "--commit"
      let path = if pin then args(5)? else args(4)? end
      let done =
        {(result: (git.Snapshot | https.Failure)) =>
          let data =
            match \exhaustive\ result
            | let snapshot: git.Snapshot => snapshot.file(path)
            | let err: https.Failure => err
            end
          match \exhaustive\ data
          | let bytes: String => env.out.write(bytes)
          | let err: https.Failure =>
            env.err.print(err.string())
            env.exitcode(1)
          end
        } val
      if pin then
        server.fetch_commit(args(4)?, done)
      else
        server.fetch(args(3)?, done where depth = 1)
      end
    else
      env.err.print("Check the host, repo, ref or ID, file and TLS setup.")
      env.exitcode(1)
    end

  be _save(env: Env, bundle: git.Bundle) =>
    SaveBundle(env, bundle)

use ".."
use "net"
use git = "../../git"
use https = "../../git/https"

actor Main
  new create(env: Env) =>
    try
      let args = env.args
      let server = https.Server(TCPConnectAuth(env.root), args(1)?, args(2)?)?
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
      let path = args(4)?
      server.fetch(
        args(3)?,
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
        where depth = 1)
    else
      env.err.print("Check the host, repository path, ref, file and TLS setup.")
      env.exitcode(1)
    end

  be _save(env: Env, bundle: git.Bundle) =>
    SaveBundle(env, bundle)

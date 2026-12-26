use ".."
use git = "../../git"
use https = "../../git/https"

actor RefreshBundle
  """
  Check a trusted repo.bundle from this server. Print unchanged or
  the replacement path on success. On failure, exit with status 1.
  """

  new create(env: Env, server: https.Server) =>
    """
    Read the input before connecting. Write a replacement only if
    the advertised refs differ.
    """
    try
      let data = ReadInput.bundle(env)?
      match \exhaustive\ git.ReadBundle(data)
      | let saved: git.Repository =>
        server.refresh_bundle(
          saved,
          {(result: (git.RefsUnchanged | git.Bundle | https.Failure))
            (client: RefreshBundle tag = this) =>
            client._finish(env, result)
          } val)
      | let err: git.GitError =>
        env.err.print(err.string())
        env.exitcode(1)
      end
    else
      env.err.print("Cannot read repo.bundle. Check the path and size.")
      env.exitcode(1)
    end

  be _finish(
    env: Env,
    result: (git.RefsUnchanged | git.Bundle | https.Failure))
  =>
    match \exhaustive\ result
    | git.RefsUnchanged => env.out.print("unchanged")
    | let bundle: git.Bundle => SaveBundle(env, bundle where report = true)
    | let err: https.Failure =>
      env.err.print(err.string())
      env.exitcode(1)
    end

use ".."
use git = "../../git"
use https = "../../git/https"

actor RefreshBundle
  """
  Check a trusted repo.bundle from this server. Print unchanged or
  the replacement path on success. On failure, exit with status 1.
  """

  new create(env: Env, server: https.Server, private_cache: Bool = false) =>
    """
    Read the input before connecting. Write a replacement only if
    the advertised refs differ. Private mode can send old IDs to the
    server and retain old objects after ref deletion.
    """
    try
      let data = ReadInput.bundle(env)?
      let done =
        {(result: (git.RefsUnchanged | git.Bundle | https.Failure))
          (client: RefreshBundle tag = this)
        =>
          client._finish(env, result)
        } val
      if private_cache then
        match \exhaustive\ git.ReadBundle.retain(data)
        | let bundle: git.Bundle => server.refresh_private_bundle(bundle, done)
        | let err: git.GitError => done(err)
        end
      else
        match \exhaustive\ git.ReadBundle(data)
        | let repo: git.Repository => server.refresh_bundle(repo, done)
        | let err: git.GitError => done(err)
        end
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

use "files"
use git = "../git"

primitive SaveBundle
  """
  Save a bundle under a private working directory. A failed write can
  leave a partial file. Never reuse a directory from a previous run.
  """
  fun apply(env: Env, bundle: git.Bundle) =>
    let dir = FilePath(FileAuth(env.root), "saved")
    try
      if not dir.mkdir(true) then error end
      let file = CreateFile(dir.join("repo.bundle")?) as File
      let ok = file.writev(bundle.chunks)
      file.dispose()
      if not ok or (file.errno() isnt FileOK) then error end
    else
      env.err.print("Cannot create saved/repo.bundle. Check the path.")
      env.exitcode(1)
    end
